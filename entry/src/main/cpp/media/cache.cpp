#include "audio.h"

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <fcntl.h>
#include <stdexcept>
#include <sys/stat.h>
#include <unistd.h>

namespace scribe {
namespace {
struct Destination {
    int dir = -1, file = -1;
    std::string name;
    struct stat created{};
    bool committed = false;

    ~Destination() {
        if (file >= 0) close(file);
        struct stat current{};
        if (!committed && created.st_ino &&
            fstatat(dir, name.c_str(), &current, AT_SYMLINK_NOFOLLOW) == 0 &&
            current.st_dev == created.st_dev && current.st_ino == created.st_ino) {
            unlinkat(dir, name.c_str(), 0);
        }
        if (dir >= 0) close(dir);
    }

    void create(const std::string& path) {
        if (path.empty() || path.front() != '/' || path.find('\0') != std::string::npos)
            throw std::runtime_error("缓存路径无效");
#ifdef __OHOS__
        // Both application and module filesDir live under the private base directory.
        const std::string prefix = "/data/storage/el";
        if (path.compare(0, prefix.size(), prefix) != 0 || path.size() <= prefix.size() ||
            path[prefix.size()] < '1' || path[prefix.size()] > '5' ||
            path.compare(prefix.size() + 1, 6, "/base/") != 0)
            throw std::runtime_error("缓存必须保存在应用沙箱内");
#endif
        // Resolve each component without following links. Keep the parent pinned for cleanup.
#ifdef O_PATH
        constexpr int flags = O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW | O_PATH;
#else
        constexpr int flags = O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW | O_RDONLY;
#endif
        dir = open("/", flags);
        if (dir < 0) throw std::runtime_error("无法访问缓存目录");
        for (size_t pos = 1;;) {
            size_t slash = path.find('/', pos);
            name = path.substr(pos, slash - pos);
            if (name.empty() || name == "." || name == "..") throw std::runtime_error("缓存路径无效");
            if (slash == std::string::npos) break;
            int next = openat(dir, name.c_str(), flags);
            if (next < 0) throw std::runtime_error("无法访问缓存目录");
            close(dir);
            dir = next;
            pos = slash + 1;
        }
        file = openat(dir, name.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (file < 0) throw std::runtime_error("无法新建音频缓存");
        if (fstat(file, &created) < 0) {
            unlinkat(dir, name.c_str(), 0);
            throw std::runtime_error("无法检查音频缓存");
        }
    }

    void append(const uint8_t* data, size_t bytes) {
        while (bytes) {
            ssize_t n = write(file, data, bytes);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) throw std::runtime_error("音频缓存写入失败，请检查剩余空间");
            bytes -= n;
            data += n;
        }
    }
};

void littleEndian(uint8_t* dst, uint32_t value) {
    for (int i = 0; i < 4; ++i) dst[i] = static_cast<uint8_t>(value >> (8 * i));
}
} // namespace

void cacheAudio(int fd, int trackIndex, const std::string& path) {
    Destination out;
    out.create(path);
    uint8_t header[44] = {
        'R','I','F','F', 0,0,0,0, 'W','A','V','E', 'f','m','t',' ',
        16,0,0,0, 1,0, 1,0, 0,0,0,0, 0,0,0,0, 2,0, 16,0, 'd','a','t','a', 0,0,0,0
    };
    littleEndian(header + 24, 16000);
    littleEndian(header + 28, 32000);
    out.append(header, sizeof(header));
    constexpr int64_t maxSamples = (UINT32_MAX - 36) / 2;
    int64_t cursor = 0;
    detail::decodeSamples(fd, trackIndex, 0, [&](const float* src, int count, int64_t start) {
        if (start < 0 || start > maxSamples - count) throw std::runtime_error("音频超出 WAV 缓存长度限制");
        // Holes read as PCM silence. Preserve delayed tracks and timestamp jumps without
        // allocating or writing a buffer proportional to the gap. Never duplicate overlaps.
        if (start > cursor && lseek(out.file, (start - cursor) * 2, SEEK_CUR) < 0)
            throw std::runtime_error("缓存定位失败");
        int skip = static_cast<int>(std::clamp<int64_t>(cursor - start, 0, count));
        uint8_t buffer[8192];
        while (skip < count) {
            int n = std::min<int>(count - skip, sizeof(buffer) / 2);
            for (int i = 0; i < n; ++i) {
                float x = src[skip + i];
                float value = std::isfinite(x) ? std::clamp(x, -1.f, 1.f) : 0.f;
                uint16_t pcm = static_cast<uint16_t>(std::min<long>(32767, std::lround(value * 32768)));
                buffer[i * 2] = static_cast<uint8_t>(pcm);
                buffer[i * 2 + 1] = static_cast<uint8_t>(pcm >> 8);
            }
            out.append(buffer, n * 2);
            skip += n;
        }
        cursor = std::max(cursor, start + count);
        return true;
    });
    if (!cursor) throw std::runtime_error("所选音轨没有音频");
    littleEndian(header + 4, 36 + cursor * 2);
    littleEndian(header + 40, cursor * 2);
    if (lseek(out.file, 0, SEEK_SET) < 0) throw std::runtime_error("缓存定位失败");
    out.append(header, sizeof(header));
    if (fsync(out.file) < 0) throw std::runtime_error("音频缓存保存失败");
    int result = close(out.file);
    out.file = -1;
    if (result < 0) throw std::runtime_error("音频缓存关闭失败");
    out.committed = true;
}
} // namespace scribe
