#include "packs.h"
#include <CryptoArchitectureKit/crypto_digest.h>
#include <unistd.h>
#include <sys/stat.h>
#include <memory>
#include <stdexcept>
#include <vector>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <stdio.h>

namespace scribe {
namespace fs = std::filesystem;
namespace {
struct Part { const char* name; int64_t size; };
struct Pack { const char* kind; const char* checksum; std::vector<Part> parts; };
// A shared runtime component, not an importable or removable ASR model.
const Pack vadPack{"vad",
    "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6", {{"silero_vad.onnx",643854}}};
const Pack catalog[] = {
#include "packs.inc"
#ifdef SCRIBE_X90
#include "x90/pack.inc"
#endif
};
std::mutex installLock;
struct Digest {
    OH_CryptoDigest* ctx = nullptr;
    Digest() { if (OH_CryptoDigest_Create("SHA256", &ctx) != CRYPTO_SUCCESS) throw std::runtime_error("无法初始化校验"); }
    ~Digest() { OH_DigestCrypto_Destroy(ctx); }
    void feed(uint8_t* data, size_t len) {
        Crypto_DataBlob input{data, len};
        if (OH_CryptoDigest_Update(ctx,&input) != CRYPTO_SUCCESS) throw std::runtime_error("无法计算摘要");
    }
    std::string finish() {
        Crypto_DataBlob out{};
        if (OH_CryptoDigest_Final(ctx,&out) != CRYPTO_SUCCESS) throw std::runtime_error("校验失败");
        std::string hash; const char* hex="0123456789abcdef";
        for (size_t i=0; i<out.len; ++i) { hash+=hex[out.data[i]>>4]; hash+=hex[out.data[i]&15]; }
        OH_Crypto_FreeDataBlob(&out); return hash;
    }
};
void readBlock(int fd, uint8_t *p, size_t len, int64_t offset) {
    while (len) {
        auto n=pread(fd,p,len,offset);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) throw std::runtime_error("文件不完整或访问权限已失效");
        p+=n; offset+=n; len-=n;
    }
}
// The fast list is for UI discovery only. An explicit install also checks all bytes.
bool directory(const fs::path& path) {
    std::error_code ec;
    return fs::is_directory(fs::symlink_status(path,ec));
}
bool regular(const fs::path& path) {
    std::error_code ec;
    return fs::is_regular_file(fs::symlink_status(path,ec));
}
bool installed(const fs::path& root, const Pack& pack) {
    const auto dir=root/pack.kind;
    if(!directory(root) || !directory(dir) || !regular(dir/"ready")) return false;
    std::string digest;
    std::ifstream(dir/"ready") >> digest;
    if(digest!=pack.checksum) return false;
    for(const auto& item:pack.parts) {
        const auto file=dir/item.name;
        std::error_code ec;
        if(!directory(file.parent_path()) || !regular(file) ||
           fs::file_size(file,ec)!=static_cast<uintmax_t>(item.size) || ec) return false;
    }
    return true;
}

// Never reuse a stale output stream or discard unrecognized files on a retry.
bool ownedDirectory(const fs::path& dir, const Pack& pack) {
    if(fs::symlink_status(dir).type()==fs::file_type::not_found) return false;
    if(!directory(dir)) throw std::runtime_error("模型目录异常，已保留原文件");
    for(const auto& entry:fs::recursive_directory_iterator(dir)) {
        const auto relative=entry.path().lexically_relative(dir);
        const auto status=entry.symlink_status();
        if(relative=="tokenizer" && fs::is_directory(status)) continue;
        bool known=relative=="ready";
        for(const auto& part:pack.parts) if(relative==part.name) { known=true; break; }
        if(!known || !fs::is_regular_file(status))
            throw std::runtime_error("模型目录含未知内容，已保留原文件");
    }
    return true;
}

struct File {
    int fd;
    explicit File(const fs::path& path, int flags) : fd(open(path.c_str(),flags|O_CLOEXEC|O_NOFOLLOW,0600)) {
        if(fd<0) throw std::runtime_error("无法打开模型组件，请检查存储空间");
    }
    File(const File&)=delete;
    File& operator=(const File&)=delete;
    ~File() { if(fd>=0) close(fd); }
    void append(const uint8_t* data, size_t len) {
        while(len) {
            const auto n=write(fd,data,len);
            if(n<0 && errno==EINTR) continue;
            if(n<=0) throw std::runtime_error("无法写入模型，请检查存储空间");
            data+=n; len-=n;
        }
    }
    void finish() {
        while(fsync(fd)<0) {
            if(errno!=EINTR) throw std::runtime_error("模型写入未完成，请检查存储空间");
        }
        const int result=close(fd); fd=-1;
        if(result) throw std::runtime_error("模型写入不完整");
    }
};

bool matchesContent(const fs::path& dir, const Pack& pack, std::vector<uint8_t>& data) {
    Digest digest;
    for(const auto& part:pack.parts) {
        File file(dir/part.name,O_RDONLY);
        struct stat st{};
        if(fstat(file.fd,&st)) throw std::runtime_error("无法检查模型组件");
        if(!S_ISREG(st.st_mode) || st.st_size!=part.size) return false;
        for(int64_t pos=0;pos<part.size;) {
            const auto n=std::min<int64_t>(part.size-pos,data.size());
            readBlock(file.fd,data.data(),n,pos); digest.feed(data.data(),n);
            pos+=n;
        }
    }
    return digest.finish()==pack.checksum;
}
// Keep unexpected entries, including ones discovered while unwinding an error.
void discardStage(const fs::path& tmp, const Pack& pack) {
    if(!ownedDirectory(tmp,pack)) return;
    for(const auto& part:pack.parts) fs::remove(tmp/part.name);
    fs::remove(tmp/"ready");
    fs::remove(tmp/"tokenizer");
    fs::remove(tmp);
}
void tryDiscardStage(const fs::path& tmp, const Pack& pack) noexcept {
    try { discardStage(tmp,pack); } catch(...) { /* Leave it for a later retry. */ }
}
} // namespace
std::vector<std::string> models(const std::string &root) {
    std::vector<std::string> out;
    for (auto &p:catalog) if (installed(root,p)) out.push_back(p.kind);
    return out;
}
std::string fingerprint(int fd) {
    struct stat st{}; if(fstat(fd,&st) || st.st_size<=0) throw std::runtime_error("无法读取音视频");
    Digest d; int64_t n=std::min<int64_t>(65536,st.st_size); std::vector<uint8_t> data(n);
    for(int64_t pos: {int64_t(0),int64_t((st.st_size-n)/2),int64_t(st.st_size-n)}) {
        readBlock(fd,data.data(),n,pos); d.feed(data.data(),n);
    }
    return std::to_string(st.st_size)+":"+d.finish();
}
std::string install(const std::string &root, int fd, int64_t offset, int64_t length) {
    std::lock_guard<std::mutex> lock(installLock);
    struct stat st{}; if (fstat(fd,&st) || offset<0 || offset>st.st_size) throw std::runtime_error("模型不可读");
    // Only bundled resources supply an explicit length. Picker imports pass zero.
    const Pack *found=length==vadPack.parts.front().size ? &vadPack : nullptr;
    if(length==0) length=st.st_size-offset;
    for (auto &p:catalog) {
        int64_t sum=0; for(auto &part:p.parts) sum+=part.size;
        if(sum==length) { found=&p; break; }
    }
    if (!found || length>st.st_size-offset) throw std::runtime_error("不支持的模型包，请选择完整的 .sjmodel");
    const auto &pack=*found;
    const fs::path dir=fs::path(root)/pack.kind, tmp=fs::path(root)/(std::string(pack.kind)+".loading");
    // Only catalog-owned filenames are ever written, never input filenames.
    if(fs::symlink_status(root).type()==fs::file_type::not_found) fs::create_directories(root);
    if(!directory(root)) throw std::runtime_error("模型根目录异常");
    discardStage(tmp,pack);
    if(found==&vadPack && installed(root,pack)) {
        std::vector<uint8_t> buffer(65536);
        if(matchesContent(dir,pack,buffer)) return pack.kind;
    }
    if(!fs::create_directory(tmp)) throw std::runtime_error("无法创建模型暂存目录");
    try {
        fs::create_directory(tmp/"tokenizer");
        Digest d; std::vector<uint8_t> data(1<<20);
        for(const auto& part:pack.parts) {
            File out(tmp/part.name,O_WRONLY|O_CREAT|O_EXCL);
            for(int64_t left=part.size;left>0;) {
                const auto take=std::min<int64_t>(left,data.size());
                readBlock(fd,data.data(),take,offset); d.feed(data.data(),take);
                out.append(data.data(),take);
                left-=take; offset+=take;
            }
            out.finish();
        }
        if(d.finish()!=pack.checksum) throw std::runtime_error("模型 SHA-256 校验失败，未安装");
        if(!matchesContent(tmp,pack,data)) throw std::runtime_error("模型写入后校验失败，未安装");
        File ready(tmp/"ready",O_WRONLY|O_CREAT|O_EXCL);
        ready.append(reinterpret_cast<const uint8_t*>(pack.checksum),std::strlen(pack.checksum));
        ready.finish();
        std::string marker;
        if(!(std::ifstream(tmp/"ready") >> marker) || marker!=pack.checksum)
            throw std::runtime_error("模型标记写入失败");

        // Publish only a verified tree. If exchange is unsupported, keep the old copy.
        if(!ownedDirectory(dir,pack)) {
            if(renameat2(AT_FDCWD,tmp.c_str(),AT_FDCWD,dir.c_str(),RENAME_NOREPLACE))
                throw std::runtime_error("无法提交新模型");
        } else if(!installed(root,pack) || !matchesContent(dir,pack,data)) {
            if(renameat2(AT_FDCWD,tmp.c_str(),AT_FDCWD,dir.c_str(),RENAME_EXCHANGE))
                throw std::runtime_error("无法安全替换模型，原文件已保留");
        }
    } catch(...) { tryDiscardStage(tmp,pack); throw; }
    // Either the verified duplicate or the replaced tree; never undo a successful commit.
    tryDiscardStage(tmp,pack);
    return pack.kind;
}
} // namespace scribe
