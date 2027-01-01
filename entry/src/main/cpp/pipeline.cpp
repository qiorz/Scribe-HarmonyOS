#include "pipeline.h"
#ifdef SCRIBE_X90
#include "x90/Hybrid.h"
#endif
#include "media/audio.h"
#include <sherpa-onnx/c-api/c-api.h>
#include <algorithm>
#include <cmath>
#include <mutex>
#include <memory>
#include <stdexcept>

namespace scribe {
namespace {
constexpr int rate = 16000;
struct Audio {
    std::vector<float> samples;
    int64_t start;
    bool eof = true;
};
// Bounded memory, including with sparse/discontinuous video timestamps.
Audio readWindow(int fd, int track, int64_t start, int limitMs) try {
    Audio result{{}, start};
    auto &v=result.samples; const int limit=16*limitMs; v.reserve(limit);
    decodeAudio(fd,track,start,[&](const float *src,int n,int64_t ms){
        if(v.empty()) result.start=std::max(start,ms);
        int64_t delta=16*(ms-result.start)-int64_t(v.size());
        if(delta>32 || delta< -32) { result.eof=false; return false; }
        int take=std::min(n,limit-int(v.size()));
        v.insert(v.end(),src,src+take);
        if(int(v.size())==limit) {result.eof=false; return false;}
        return true;
    });
    return result;
} catch (const std::runtime_error& e) {
    throw MediaError(e.what());
}

using Vad=std::unique_ptr<const SherpaOnnxVoiceActivityDetector, decltype(&SherpaOnnxDestroyVoiceActivityDetector)>;
struct Session {
    Engine engine;
#ifdef SCRIBE_X90
    std::unique_ptr<x90::Hybrid> hybrid;
#endif
    Vad vad{nullptr,SherpaOnnxDestroyVoiceActivityDetector};
    std::string key;
};
std::mutex mutex;
std::unique_ptr<Session> active;
Session& session(const std::string &root,const std::string &kind,const std::string &lang,int threads) {
    const std::string key=root+"/"+kind+":"+lang+":"+std::to_string(threads);
    if(active && active->key==key) return *active;
    active.reset();
    auto s=std::make_unique<Session>();
    auto file=root+"/vad/silero_vad.onnx";
    SherpaOnnxVadModelConfig cfg{};
    cfg.sample_rate=rate; cfg.num_threads=1; cfg.provider="cpu";
    cfg.silero_vad={file.c_str(),0.44f,0.42f,0.14f,512,26.0f};
    s->vad.reset(SherpaOnnxCreateVoiceActivityDetector(&cfg,40.0f));
    if(!s->vad) throw std::runtime_error("内置语音检测组件初始化失败，请重启应用以重新校验组件");
#ifdef SCRIBE_X90
    if(kind=="x90-v2") s->hybrid=std::make_unique<x90::Hybrid>(root);
    else
#endif
        s->engine.load(root+"/"+kind,kind,lang,threads);
    s->key=key;
    active=std::move(s); return *active;
}

struct Span { int first,last; };
std::vector<Span> speech(const std::vector<float>& v, const Vad& owned) {
    auto vad=owned.get(); SherpaOnnxVoiceActivityDetectorReset(vad);
    for(size_t i=0;i<v.size();i+=512) {
        float frame[512]{};
        std::copy_n(v.data()+i,std::min<size_t>(512,v.size()-i),frame);
        SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad,frame,512);
    }
    SherpaOnnxVoiceActivityDetectorFlush(vad);
    std::vector<Span> spans;
    while(!SherpaOnnxVoiceActivityDetectorEmpty(vad)) {
        auto part=SherpaOnnxVoiceActivityDetectorFront(vad);
        if(!part) throw std::runtime_error("VAD 未能返回语音区间");
        int a=std::max(0,int(part->start)-3200);
        int b=std::min(int(v.size()),int(part->start+part->n)+3200);
        SherpaOnnxDestroySpeechSegment(part); SherpaOnnxVoiceActivityDetectorPop(vad);
        if(a>=b) continue;
        if(!spans.empty() && a<=spans.back().last) spans.back().last=b;
        else spans.push_back({a,b});
    }
    return spans;
}
// Prefer a real pause. For continuous speech pick a quiet 30 ms valley
// well inside the buffer. The next call re-reads uncommitted audio.
int split(const Audio& audio, const std::vector<Span>& spans) {
    int limit=audio.samples.size();
    if(audio.eof || limit<12*rate || spans.empty()) return limit;
    auto last=spans.back();
    if(last.last < limit-rate/4) return limit-1600;
    if(last.first>8*rate) return last.first;
    float best=1e30f; int cut=limit;
    for(int i=limit-3*rate;i<limit-rate/2;i+=160) {
        float energy=0;
        for(int j=i-240;j<i+240;++j) energy+=audio.samples[j]*audio.samples[j];
        if(energy<best) {cut=i;best=energy;}
    }
    return cut;
}

} // namespace

void releaseEngine() { std::lock_guard<std::mutex> lock(mutex); active.reset(); }
Chunk recognize(int fd,int track,int64_t fromMs,const std::string &root,const std::string &kind,
                const std::string &lang,int threads) {
    std::lock_guard<std::mutex> lock(mutex);
    auto audio=readWindow(fd,track,fromMs,kind=="qwen3-06"?12000:23500);
    if(audio.samples.empty()) return {fromMs,true,{}};
    std::vector<Span> spans;
    std::vector<std::vector<Cue>> decoded;
    int stop;
    {
        auto &s=session(root,kind,lang,threads);
        spans=speech(audio.samples,s.vad);
        stop=split(audio,spans);
        while (!spans.empty() && spans.back().first>=stop) spans.pop_back();
        if (!spans.empty()) spans.back().last=std::min(stop,spans.back().last);
#ifdef SCRIBE_X90
        if (s.hybrid) {
            std::vector<x90cpu::Segment> parts;
            for (auto part:spans) {
                parts.push_back({audio.samples.data()+part.first,static_cast<size_t>(part.last-part.first)});
            }
            decoded=s.hybrid->decode(parts);
        } else
#endif
        {
            for (auto part:spans) {
                decoded.push_back(s.engine.decode(audio.samples.data()+part.first,part.last-part.first));
            }
        }
    }
    Chunk block{audio.start+(stop+15)/16, audio.eof,{}};
    for (size_t i=0;i<spans.size();++i) {
        const auto region=spans[i];
        for(auto &cue:decoded.at(i)) {
            cue.startMs+=audio.start+region.first/16; cue.endMs+=audio.start+region.first/16;
            cue.endMs=std::min(cue.endMs,block.nextMs);
            for (auto &word : cue.words) {
                word.startMs += audio.start + region.first / 16;
                word.endMs = std::min(cue.endMs, word.endMs + audio.start + region.first / 16);
            }
            block.cues.push_back(std::move(cue));
        }
    }
    return block;
}

std::vector<int16_t> preview(int fd,int track,int64_t start,int64_t end) {
    if(end<=start || start<0) throw std::runtime_error("试听范围无效");
    auto audio=readWindow(fd,track,start,std::min<int64_t>(120000,end-start));
    std::vector<int16_t> pcm; pcm.reserve(audio.samples.size());
    for(float sample:audio.samples) pcm.push_back(int16_t(std::clamp(sample,-1.f,1.f)*32767));
    if(pcm.empty()) throw std::runtime_error("该区间没有音频");
    return pcm;
}
} // namespace scribe
