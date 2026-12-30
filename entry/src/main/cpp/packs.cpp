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

namespace scribe {
namespace fs = std::filesystem;
namespace {
struct Part { const char* name; int64_t size; };
struct Pack { const char* kind; const char* checksum; std::vector<Part> parts; };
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
bool installed(const fs::path &root, const Pack &pack) {
    fs::path dir=root/pack.kind; std::string digest;
    std::ifstream(dir/"ready") >> digest;
    if (digest!=pack.checksum) return false;
    for (const auto &item:pack.parts) {
        std::error_code ec;
        if(fs::file_size(dir/item.name,ec)!=static_cast<uintmax_t>(item.size) || ec) return false;
    }
    return true;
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
    if(length==0) length=st.st_size-offset;
    const Pack *found=nullptr;
    for (auto &p:catalog) {
        int64_t sum=0; for(auto &part:p.parts) sum+=part.size;
        if(sum==length) { found=&p; break; }
    }
    if (!found || length>st.st_size-offset) throw std::runtime_error("不支持的模型包，请选择完整的 .sjmodel");
    const auto &pack=*found;
    const fs::path dir=fs::path(root)/pack.kind, tmp=fs::path(root)/(std::string(pack.kind)+".loading");
    // Only catalog-owned filenames are ever written, never input filenames.
    fs::create_directories(tmp/"tokenizer");
    try {
        Digest d; std::vector<uint8_t> data(1<<20);
        for (auto &part:pack.parts) {
            std::ofstream out(tmp/part.name,std::ios::binary|std::ios::trunc);
            for(int64_t left=part.size;left>0;) {
                auto take=std::min<int64_t>(left,data.size());
                readBlock(fd,data.data(),take,offset); d.feed(data.data(),take);
                out.write(reinterpret_cast<char*>(data.data()),take);
                if(!out) throw std::runtime_error("无法写入模型，请检查存储空间");
                left-=take; offset+=take;
            }
            out.close(); if(!out) throw std::runtime_error("模型写入不完整");
        }
        if(d.finish()!=pack.checksum) throw std::runtime_error("模型 SHA-256 校验失败，未安装");
        std::ofstream ready(tmp/"ready"); ready<<pack.checksum; ready.close();
        if(!ready) throw std::runtime_error("无法提交模型");
        if(installed(root,pack)) fs::remove_all(tmp);
        else { fs::remove_all(dir); fs::rename(tmp,dir); }
    } catch(...) { std::error_code ec; fs::remove_all(tmp,ec); throw; }
    return pack.kind;
}
} // namespace scribe
