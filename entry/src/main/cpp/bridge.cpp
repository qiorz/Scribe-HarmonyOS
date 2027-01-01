#include <napi/native_api.h>
#include "pipeline.h"
#include "packs.h"
#include "media/audio.h"
#ifdef SCRIBE_ACCEL
#include "accel/test.h"
#endif
#include <unistd.h>
#include <algorithm>
#include <cstring>
#include <memory>
#include <stdexcept>
#include <functional>
#include <string>
std::string probe();
static napi_value text(napi_env env, const std::string &s) {
    napi_value v; napi_create_string_utf8(env, s.data(), s.size(), &v); return v;
}
static napi_value Probe(napi_env env, napi_callback_info) {return text(env, probe());}
namespace {
using namespace scribe;
napi_value object(napi_env e) { napi_value v; napi_create_object(e,&v);return v; }
napi_value array(napi_env e) { napi_value v; napi_create_array(e,&v);return v; }
void put(napi_env e,napi_value v,const char* key,napi_value x){napi_set_named_property(e,v,key,x);}
void number(napi_env e,napi_value v,const char* key,int64_t n){napi_value x;napi_create_int64(e,n,&x);put(e,v,key,x);}
void boolean(napi_env e,napi_value v,const char* key,bool b){napi_value x;napi_get_boolean(e,b,&x);put(e,v,key,x);}
struct Args {
    napi_env env; napi_value p[7]{}; size_t count=7;
    Args(napi_env e,napi_callback_info info):env(e) {napi_get_cb_info(e,info,&count,p,nullptr,nullptr);}
    int64_t num(size_t i) { int64_t n; if(i>=count || napi_get_value_int64(env,p[i],&n)!=napi_ok) throw std::runtime_error("参数无效");return n; }
    std::string str(size_t i) {
        char s[4096]; size_t len;
        if(i>=count || napi_get_value_string_utf8(env,p[i],s,sizeof(s),&len)!=napi_ok || len>=sizeof(s)-1) throw std::runtime_error("参数无效");
        return {s,len};
    }
};
enum class Op { Track, Install, Block, Listen, Cache, Release, Accel };
struct Job {
    napi_async_work work{}; napi_deferred deferred{}; Op op;
    bool mediaError = false;
    int fd=-1,track=0,threads=4; int64_t pos=0,length=0;
    std::string root,kind,lang,message,error,container; std::vector<Track> info; Chunk block{}; std::vector<int16_t> pcm;
    ~Job(){ if(fd>=0) close(fd); }
    void run() {
        switch(op) {
            case Op::Track: info=tracks(fd,&container); message=fingerprint(fd); break;
            case Op::Install: message=install(root,fd,pos,length);break;
            case Op::Block: block=recognize(fd,track,pos,root,kind,lang,threads);break;
            case Op::Listen: pcm=preview(fd,track,pos,length);break;
            case Op::Cache: cacheAudio(fd,track,root);break;
            case Op::Release: releaseEngine(); break;
            case Op::Accel:
#ifdef SCRIBE_ACCEL
                message=testAccel();
#else
                message="未编入算子测试";
#endif
                break;
        }
    }
    napi_value result(napi_env e) {
        if(op==Op::Cache){ napi_value value; napi_get_undefined(e,&value); return value; }
        if(op==Op::Listen){
            void *ptr; napi_value buf;size_t size=pcm.size()*sizeof(int16_t);
            if(napi_create_arraybuffer(e,size,&ptr,&buf)!=napi_ok) throw std::bad_alloc();
            std::memcpy(ptr,pcm.data(),size); return buf;
        }
        if(op!=Op::Track && op!=Op::Block) return text(e,message);
        auto v=object(e),list=array(e); uint32_t i=0;
        if(op==Op::Track) {
            for(auto &t:info){
                auto row=object(e); number(e,row,"index",t.index); number(e,row,"durationMs",t.durationMs);
                put(e,row,"language",text(e,t.language));put(e,row,"title",text(e,t.title));put(e,row,"codec",text(e,t.codec));
                napi_set_element(e,list,i++,row);
            }
            put(e,v,"tracks",list); put(e,v,"fingerprint",text(e,message));
            put(e,v,"container",text(e,container));
        } else {
            for(auto &c:block.cues){
                auto row=object(e); number(e,row,"startMs",c.startMs); number(e,row,"endMs",c.endMs);
                put(e,row,"text",text(e,c.text)); boolean(e,row,"coarse",c.coarse);
                if (!c.words.empty()) {
                    auto words = array(e); uint32_t j = 0;
                    for (const auto &word : c.words) {
                        auto item = object(e);
                        number(e,item,"startMs",word.startMs); number(e,item,"endMs",word.endMs);
                        put(e,item,"text",text(e,word.text)); napi_set_element(e,words,j++,item);
                    }
                    put(e,row,"words",words);
                }
                napi_set_element(e,list,i++,row);
            }
            put(e,v,"cues",list);number(e,v,"nextMs",block.nextMs);boolean(e,v,"eof",block.eof);
        }
        return v;
    }
};
void execute(napi_env,void* raw) {
    auto j=static_cast<Job*>(raw);
    try {j->run();}
    catch(const MediaError &ex) {j->mediaError=true; j->error=ex.what();}
    catch(const std::exception &ex) {j->error=ex.what();}
    catch(...) {j->error="推理引擎异常";}
}
void complete(napi_env e,napi_status status,void* raw) {
    std::unique_ptr<Job> j(static_cast<Job*>(raw)); napi_delete_async_work(e,j->work);
    try {
        if(status!=napi_ok) throw std::runtime_error("任务已中止");
        if(!j->error.empty()) throw std::runtime_error(j->error);
        napi_resolve_deferred(e,j->deferred,j->result(e));
    } catch(const std::exception &ex) {
        napi_value err;
        napi_create_error(e,j->mediaError ? text(e,"SCRIBE_MEDIA") : nullptr,text(e,ex.what()),&err);
        napi_reject_deferred(e,j->deferred,err);
    }
}
template<Op op> napi_value start(napi_env env,napi_callback_info info) {
    try {
        auto j=std::make_unique<Job>(); j->op=op; Args a(env,info);
        if(op!=Op::Release && op!=Op::Accel) {
            j->fd=dup(static_cast<int>(a.num(0))); if(j->fd<0) throw std::runtime_error("文件已关闭");
        }
        if(op==Op::Install) {j->pos=a.num(1);j->length=a.num(2);j->root=a.str(3);}
        if(op==Op::Block || op==Op::Listen) {j->track=a.num(1);j->pos=a.num(2);}
        if(op==Op::Block) { j->root=a.str(3);j->kind=a.str(4);j->lang=a.str(5);j->threads=std::clamp<int>(a.num(6),1,6); }
        if(op==Op::Listen) j->length=a.num(3);
        if(op==Op::Cache) {
            auto index=a.num(1);
            if(index < -1 || index > INT32_MAX) throw std::runtime_error("音轨无效");
            j->track=static_cast<int>(index); j->root=a.str(2);
        }
        napi_value promise;
        if(napi_create_promise(env,&j->deferred,&promise)!=napi_ok ||
           napi_create_async_work(env,nullptr,text(env,"Scribe"),execute,complete,j.get(),&j->work)!=napi_ok) throw std::runtime_error("无法分配任务");
        if(napi_queue_async_work(env,j->work)!=napi_ok){ napi_delete_async_work(env,j->work); throw std::runtime_error("无法启动任务"); }
        j.release(); return promise;
    }catch(const std::exception &ex){napi_throw_error(env,nullptr,ex.what());return nullptr;}
}
napi_value Models(napi_env env,napi_callback_info info){
    try {auto out=array(env);uint32_t i=0;for(auto &s:models(Args(env,info).str(0))) napi_set_element(env,out,i++,text(env,s));return out;}
    catch(const std::exception &ex){napi_throw_error(env,nullptr,ex.what());return nullptr;}
}
} // namespace
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor api[] = {
        {"probe", nullptr, Probe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"models", nullptr, Models, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inspectFile", nullptr, start<Op::Track>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cacheAudio", nullptr, start<Op::Cache>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"install", nullptr, start<Op::Install>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"recognize", nullptr, start<Op::Block>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"preview", nullptr, start<Op::Listen>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"release", nullptr, start<Op::Release>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"testAccel", nullptr, start<Op::Accel>, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(api)/sizeof(*api), api); return exports;
}
static napi_module mod = {1, 0, nullptr, Init, "scribe", nullptr, {0}};
extern "C" __attribute__((constructor)) void RegisterScribe() { napi_module_register(&mod); }
