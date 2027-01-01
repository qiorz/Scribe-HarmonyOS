#include "audio.h"

#include <algorithm>
#include <cerrno>
#include <memory>
#include <stdexcept>
#include <sys/stat.h>
#include <unistd.h>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/avstring.h>
#include <libavutil/common.h>
#include <libavutil/intreadwrite.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>
}

namespace scribe {
namespace {
constexpr int rate = 16000;
constexpr AVRational sampleTime{1, rate};
constexpr AVRational msTime{1, 1000};
constexpr AVRational usTime{1, AV_TIME_BASE};
using Emit = std::function<bool(const float*, int, int64_t)>;

int check(int result, const char* operation) {
    if (result < 0) {
        if (result == AVERROR_INVALIDDATA) {
            throw std::runtime_error(std::string(operation) + "：数据无效，请检查文件是否完整");
        }
        char message[AV_ERROR_MAX_STRING_SIZE]{};
        av_strerror(result, message, sizeof(message));
        throw std::runtime_error(std::string(operation) + ": " + message);
    }
    return result;
}

template <auto Release> struct Free {
    template <typename T> void operator()(T* p) const { Release(&p); }
};

// Independent logical cursor even when playback and recognition share one fd.
struct Input {
    int fd;
    int64_t size = 0, pos = 0;
    AVIOContext* io = nullptr;
    AVFormatContext* fmt = nullptr;

    ~Input() {
        avformat_close_input(&fmt);
        if (io) {
            av_freep(&io->buffer); // Probing can replace the original buffer.
            avio_context_free(&io);
        }
    }

    static int readBytes(void* opaque, uint8_t* dst, int count) {
        auto& in = *static_cast<Input*>(opaque);
        ssize_t n;
        do { n = pread(in.fd, dst, count, in.pos); } while (n < 0 && errno == EINTR);
        if (n < 0) return AVERROR(errno);
        if (!n) return AVERROR_EOF;
        in.pos += n;
        return static_cast<int>(n);
    }

    static int64_t seek(void* opaque, int64_t offset, int whence) {
        auto& in = *static_cast<Input*>(opaque);
        int64_t base;
        switch (whence & ~AVSEEK_FORCE) {
            case AVSEEK_SIZE: return in.size;
            case SEEK_SET: base = 0; break;
            case SEEK_CUR: base = in.pos; break;
            case SEEK_END: base = in.size; break;
            default: return AVERROR(EINVAL);
        }
        if (offset < -base || offset > INT64_MAX - base) return AVERROR(EINVAL);
        return in.pos = base + offset;
    }

    void open(int file) {
        fd = file;
        struct stat st{};
        if (fstat(fd, &st) < 0) check(AVERROR(errno), "fstat");
        size = st.st_size;
        constexpr int capacity = 65536;
        auto* buf = static_cast<uint8_t*>(av_malloc(capacity));
        if (!buf) throw std::runtime_error("Cannot allocate input buffer");
        io = avio_alloc_context(buf, capacity, 0, this, readBytes, nullptr, seek);
        if (!io) {
            av_free(buf);
            throw std::runtime_error("Cannot allocate AVIO context");
        }
        fmt = avformat_alloc_context();
        if (!fmt) throw std::runtime_error("Cannot allocate demuxer");
        fmt->pb = io;
        fmt->flags |= AVFMT_FLAG_CUSTOM_IO;
        fmt->io_open = [](AVFormatContext*, AVIOContext**, const char*, int, AVDictionary**) {
            return AVERROR(EACCES); // Never follow embedded file or playlist references.
        };
        check(avformat_open_input(&fmt, nullptr, nullptr, nullptr), "无法打开音视频，请检查格式或文件是否完整");
        check(avformat_find_stream_info(fmt, nullptr), "无法解析音轨");
    }

    AVStream* audio(int index) const {
        if (index == -1) {
            index = check(av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0),
                          "Find audio");
        }
        if (index < 0 || static_cast<unsigned>(index) >= fmt->nb_streams ||
            fmt->streams[index]->codecpar->codec_type != AVMEDIA_TYPE_AUDIO) {
            throw std::runtime_error("Invalid audio stream index");
        }
        return fmt->streams[index];
    }

    int64_t originUs() const {
        return fmt->start_time == AV_NOPTS_VALUE ? 0 : fmt->start_time;
    }
};

std::string tag(const AVStream* stream, const char* key) {
    auto* entry = av_dict_get(stream->metadata, key, nullptr, 0);
    return entry ? entry->value : "";
}

class Output {
    const Emit& emit;
    const int64_t first, origin;
    const AVRational clock;
    SwrContext* swr = nullptr;
    AVChannelLayout layout{};
    int inputRate = 0, format = -1;
    int64_t cursor = AV_NOPTS_VALUE;
    int64_t endSample = INT64_MAX;
    std::vector<float> samples;

    bool convert(const AVFrame* frame) {
        const int n = frame ? frame->nb_samples : 0;
        int capacity = std::max(256, check(swr_get_out_samples(swr, n), "Size resampler"));
        samples.resize(capacity);
        auto* dst = reinterpret_cast<uint8_t*>(samples.data());
        int count = check(swr_convert(swr, &dst, capacity, frame ? frame->extended_data : nullptr, n),
                          "Resample audio");
        if (endSample != INT64_MAX) {
            count = static_cast<int>(std::clamp<int64_t>(av_sat_sub64(endSample, cursor), 0, count));
        }
        int skip = static_cast<int>(std::clamp<int64_t>(av_sat_sub64(first, cursor), 0, count));
        int64_t start = av_sat_add64(cursor, skip);
        cursor = av_sat_add64(cursor, count);
        return skip == count || emit(samples.data() + skip, count - skip, start);
    }

public:
    Output(const Emit& callback, int64_t fromMs, int64_t originUs, AVRational timeBase)
        : emit(callback), first(fromMs * (rate / 1000)),
          origin(av_rescale_q(originUs, usTime, sampleTime)), clock(timeBase) {}

    ~Output() {
        swr_free(&swr);
        av_channel_layout_uninit(&layout);
    }

    bool finish() { return !swr || convert(nullptr); }

    bool push(AVFrame* frame, bool partialTail) {
        int64_t pts = frame->best_effort_timestamp;
        if (pts != AV_NOPTS_VALUE) {
            pts = av_sat_sub64(av_rescale_q(pts, clock, sampleTime), origin);
        }
        // Allow timestamp quantization (notably millisecond Matroska time bases).
        // At discontinuities, drain the old segment before moving the output clock.
        const bool jump = swr && pts != AV_NOPTS_VALUE &&
            av_sat_sub64(pts, av_sat_add64(cursor, swr_get_delay(swr, rate))) > 32;
        if (!swr || jump || frame->sample_rate != inputRate || frame->format != format ||
            av_channel_layout_compare(&layout, &frame->ch_layout)) {
            if (!finish()) return false;
            swr_free(&swr);
            av_channel_layout_uninit(&layout);
            check(av_channel_layout_copy(&layout, &frame->ch_layout), "Copy channel layout");
            inputRate = frame->sample_rate;
            format = frame->format;
            AVChannelLayout mono = AV_CHANNEL_LAYOUT_MONO;
            check(swr_alloc_set_opts2(&swr, &mono, AV_SAMPLE_FMT_FLT, rate, &layout,
                                      static_cast<AVSampleFormat>(format), inputRate, 0, nullptr),
                  "Configure resampler");
            // Float output otherwise permits a +3 dB gain on identical stereo channels.
            check(av_opt_set_double(swr, "rematrix_maxval", 1.0, 0), "Normalize downmix");
            check(swr_init(swr), "Initialize resampler");
            if (pts != AV_NOPTS_VALUE) cursor = pts;
            if (cursor == AV_NOPTS_VALUE) cursor = 0;
        }
        // A seek changes the resampler phase. Bound both this frame and its drain
        // by the same absolute end, not by rounding the remaining duration.
        endSample = INT64_MAX;
        if (partialTail) {
            frame->nb_samples = static_cast<int>(frame->duration);
            const int64_t end = av_sat_add64(frame->pts, frame->duration);
            endSample = av_sat_sub64(av_rescale_q_rnd(end, clock, sampleTime, AV_ROUND_UP), origin);
        }
        return convert(frame);
    }
};
} // namespace

std::vector<Track> tracks(int fd, std::string* container) {
    Input input;
    input.open(fd);
    if (container) {
        const std::string names = input.fmt->iformat->name;
        *container = names.substr(0, names.find(','));
    }
    std::vector<Track> result;
    for (unsigned i = 0; i < input.fmt->nb_streams; ++i) {
        const AVStream* s = input.fmt->streams[i];
        if (s->codecpar->codec_type != AVMEDIA_TYPE_AUDIO) continue;
        if (!avcodec_find_decoder(s->codecpar->codec_id)) continue;
        int64_t duration = s->duration > 0 ? av_rescale_q(s->duration, s->time_base, msTime)
                           : input.fmt->duration > 0 ? av_rescale_q(input.fmt->duration, usTime, msTime)
                           : 0;
        result.push_back({s->index, tag(s, "language"), tag(s, "title"),
                          avcodec_get_name(s->codecpar->codec_id), duration});
    }
    return result;
}

void decodeAudio(int fd, int trackIndex, int64_t fromMs, const Emit& emit) {
    if (!emit) throw std::runtime_error("Invalid audio callback");
    detail::decodeSamples(fd, trackIndex, fromMs, [&](const float* src, int count, int64_t start) {
        return emit(src, count, start / (rate / 1000));
    });
}

void detail::decodeSamples(int fd, int trackIndex, int64_t fromMs, const Emit& emit) {
    if (!emit || fromMs < 0 || fromMs > INT64_MAX / 1000) {
        throw std::runtime_error("Invalid audio decode parameters");
    }
    auto input = std::make_unique<Input>();
    input->open(fd);
    AVStream* stream = input->audio(trackIndex);
    if (fromMs > 1000) {
        // Preroll for compressed codecs. Trim in output samples, not packet units.
        int64_t target = av_sat_add64(input->originUs(), (fromMs - 1000) * 1000);
        if (av_seek_frame(input->fmt, stream->index, av_rescale_q(target, usTime, stream->time_base),
                          AVSEEK_FLAG_BACKWARD) < 0) {
            // A failed seek can leave a demuxer between packets. Restart sequentially.
            input = std::make_unique<Input>();
            input->open(fd);
            stream = input->audio(trackIndex);
        }
    }
    const AVCodec* codec = avcodec_find_decoder(stream->codecpar->codec_id);
    if (!codec) throw std::runtime_error("Unsupported audio codec");
    std::unique_ptr<AVCodecContext, Free<avcodec_free_context>> ctx(avcodec_alloc_context3(codec));
    std::unique_ptr<AVPacket, Free<av_packet_free>> packet(av_packet_alloc());
    std::unique_ptr<AVFrame, Free<av_frame_free>> frame(av_frame_alloc());
    if (!ctx || !packet || !frame) throw std::runtime_error("Cannot allocate decoder");
    check(avcodec_parameters_to_context(ctx.get(), stream->codecpar), "Read audio parameters");
    ctx->pkt_timebase = stream->time_base;
    // Only native FLAC has a STREAMINFO sample count in this exact time base.
    // Never use an estimated duration, or the duration of an enclosing video.
    int64_t flacSamples = 0;
    if (codec->id == AV_CODEC_ID_FLAC && av_match_name("flac", input->fmt->iformat->name) &&
        ctx->extradata_size == 34 && stream->time_base.num == 1 && stream->time_base.den == ctx->sample_rate) {
        flacSamples = AV_RB64(ctx->extradata + 10) & ((1LL << 36) - 1);
        ctx->err_recognition |= AV_EF_CRCCHECK | AV_EF_EXPLODE;
        // Keep each output frame paired with its physical packet, including at EOF.
        if (flacSamples) ctx->thread_count = 1;
    }
    check(avcodec_open2(ctx.get(), codec, nullptr), "Open audio codec");
    const bool movAac = stream->codecpar->codec_id == AV_CODEC_ID_AAC &&
                        av_match_name("mov", input->fmt->iformat->name);
    Output output(emit, fromMs, input->originUs(), stream->time_base);
    // Count samples, starting at the first decoded timestamp after a seek.
    int64_t decodedEnd = fromMs > 1000 ? AV_NOPTS_VALUE : 0;
    auto decode = [&](const AVPacket* pkt) {
        check(avcodec_send_packet(ctx.get(), pkt), "音频解码失败");
        for (;;) {
            int ret = avcodec_receive_frame(ctx.get(), frame.get());
            if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) return true;
            check(ret, "音频解码失败");
            if (flacSamples) {
                if (decodedEnd == AV_NOPTS_VALUE) decodedEnd = frame->pts;
                if (decodedEnd >= 0) decodedEnd = av_sat_add64(decodedEnd, frame->nb_samples);
            }
            // MOV may present only part of the final AAC frame. Trim before resampling
            // only when the sample clock, frame duration and track end agree exactly.
            // Track duration alone can be estimated and does not include a delayed start.
            const bool partialTail = movAac && stream->time_base.num == 1 &&
                stream->time_base.den == frame->sample_rate &&
                stream->start_time != AV_NOPTS_VALUE && frame->pts != AV_NOPTS_VALUE &&
                frame->pts == frame->best_effort_timestamp && frame->duration > 0 &&
                frame->duration < frame->nb_samples && frame->duration <= stream->duration &&
                av_sat_sub64(frame->pts, stream->start_time) == stream->duration - frame->duration;
            if (!output.push(frame.get(), partialTail)) return false;
            // The FLAC parser may append non-audio trailing bytes to the last packet.
            // After the CRC-checked final frame, drain the resampler instead of asking
            // the decoder to interpret that suffix as another frame.
            if (flacSamples && pkt && pkt->pos >= 0 && pkt->pos == input->size - pkt->size &&
                frame->pts >= 0 && frame->pts == flacSamples - frame->nb_samples &&
                frame->sample_rate == stream->time_base.den && decodedEnd == flacSamples) {
                output.finish();
                return false;
            }
            av_frame_unref(frame.get());
        }
    };
    for (;;) {
        int ret = av_read_frame(input->fmt, packet.get());
        if (ret == AVERROR_EOF) {
            if (input->io->error != AVERROR_EOF) check(input->io->error, "读取媒体文件失败");
            break;
        }
        check(ret, "读取音频数据失败");
        if (packet->stream_index == stream->index && !decode(packet.get())) return;
        av_packet_unref(packet.get());
    }
    if (decode(nullptr)) {
        if (flacSamples && decodedEnd >= 0 && decodedEnd < flacSamples) {
            throw std::runtime_error("FLAC 音频不完整，请检查原文件");
        }
        output.finish();
    }
}
} // namespace scribe
