// Exercise the actual ArkTS controllers with deterministic SDK adapters. No signing, network or device.
import { strict as assert } from "node:assert"
import { readFileSync } from "node:fs"
import { stripTypeScriptTypes } from "node:module"

async function controller(name, params, exported) {
  const text = readFileSync(new URL(`../../entry/src/main/ets/core/${name}.ets`,import.meta.url),"utf8")
  const code = text.replace(/^import .*$/gm, "").replace(/^export /gm, "")
  const factory = stripTypeScriptTypes(`export function make(${params}) {
${code}
return {${exported}}
}`)
  return (await import("data:text/javascript;base64," + Buffer.from(factory).toString("base64"))).make
}

const models = await controller("ModelCenter","fs,native,statfs,modelName,formatBytes,marketKinds",
  "offered,sizeOf,installModule,deletionBlock,removeModel")
const folder = "/module/files/models"
let free = 2**31, present = ["base"], deleted = "", files = ["ready","tokens.txt"], installs = 0
const sandbox = {
  async lstat(p) { return {isSymbolicLink:()=>p.endsWith("/link"),isDirectory:()=>!p.includes("."),isFile:()=>true} },
  async listFile() { return files },
  async rmdir(p) { deleted=p; present=["base"] }
}
const backend = { async release() {}, models:()=>present.slice(),
  async install(fd,offset,length,root) {
    assert.deepEqual([fd,offset,length,root],[42,900,375485327,folder]); installs++
    present=["base","small"]; return "small"
  }
}
const marketKinds = ["small","sensevoice","parakeet-v2"]
const c = models(sandbox,backend,{getFreeSize:async()=>free},String,String,marketKinds)
const library = { root:folder,working:false,importing:false,items:[],installed:present,useX90:true,canUseX90:()=>false,onChange(){} }
const pack = (length=c.sizeOf("small")) => c.installModule(library,"small",42,900,length)
assert.equal(c.offered("x90-v2"),false); assert.equal(c.offered("base"),false); assert.ok(c.offered("small"))
await assert.rejects(pack(123),/不匹配/); free=1024; await assert.rejects(pack(),/空间不足/); free=2**31
library.working=true; await assert.rejects(pack(),/任务结束/); library.working=false
assert.equal(installs,0); await pack(); assert.equal(installs,1); assert.ok(library.installed.includes("small"))
library.installed.push("x90-v2","parakeet-v2")
for (const k of ["base","../tasks","parakeet-v2"]) await assert.rejects(c.removeModel(library,k))
library.items=[{state:"ready",actual:"small"}]; await assert.rejects(c.removeModel(library,"small"),/未完成/)
library.items[0].state="done"; files.push("link"); await assert.rejects(c.removeModel(library,"small"),/链接/)
files.pop(); files.push("user.txt"); await assert.rejects(c.removeModel(library,"small"),/异常/)
assert.equal(deleted,""); files.pop(); await c.removeModel(library,"small")
assert.equal(deleted,folder+"/small"); assert.equal(library.useX90,false); assert.equal(library.importing,false)
console.log("PASS model catalog, size and space gates, dependencies, link and unknown file protection")

const market = await controller("Market","application,store,deviceInfo","Market")
let listener, cell=0, closed=0, installed=false, launches=0, api26=true, already=false
const statuses = ["TASK_CREATED","DOWNLOADING","DOWNLOAD_WAIT_WIFI","INSTALL_SUCCESSFUL","INSTALL_FAILED","DOWNLOAD_PAUSING"]
const event = (taskStatus,taskId="task")=>({taskStatus,taskId,code:0,modules:["m_small"],downloadedSize:20,totalSize:100})
const sdk = {
  InstallStatus:{INSTALLED:1},ReturnCode:{SUCCESS:0},RequestErrorCode:{DOWNLOAD_WAIT_WIFI:1, MODULE_ALREADY_EXISTS:3},
  TaskStatus:Object.fromEntries(statuses.map(s=>[s,s])),
  getInstalledModule() { return {installStatus:+installed} },
  ModuleInstallProvider:class { createModuleInstallRequest(){return {addModule:n=>n==="m_small"?0:-1}} },
  on(_,cb) { listener=cb }, off(_,cb) { assert.equal(listener,cb); listener=undefined },
  async fetchModules() { launches++; listener(event("DOWNLOADING")); return event("TASK_CREATED") },
  pauseTask:()=>0, cancelTask:()=>0, showCellularDataConfirmation(){cell++;return 0}
}
const resourceManager = {async getRawFd(n){assert.equal(n,"model.sjmodel");return {fd:42,offset:900,length:375485327}},
  async closeRawFd(){closed++}}
const app = {async createModuleContext(_,n){assert.equal(n,"m_small");return {resourceManager}}}
const {Market} = market(app,sdk,{apiAvailable:()=>api26}); const m = new Market()
let state; const open = (install=async()=>{})=>m.prepare({},"small",s=>{state=s},install)
await open(pack); assert.equal(state.phase,"downloading"); assert.equal(state.received,20); assert.ok(state.canPause)
const old=listener; await assert.rejects(open(),/已有下载任务/); assert.equal(launches,1); listener(event("INSTALL_FAILED","other")); assert.equal(state.phase,"downloading")
m.pause(); assert.ok(state.canResume); await m.resume(); assert.equal(launches,2); old(event("INSTALL_FAILED"))
assert.equal(state.phase,"downloading"); listener(event("DOWNLOAD_WAIT_WIFI")); assert.ok(state.canConfirm); assert.equal(cell,0)
m.confirmCellular(); assert.equal(cell,1); m.cancel(); assert.equal(state.phase,"cancelled"); assert.equal(listener,undefined)
api26=false; await open(async(...args)=>{assert.deepEqual(args,[42,900,375485327]); already=true})
assert.ok(!state.canPause); listener(event("INSTALL_SUCCESSFUL")); await new Promise(resolve=>setImmediate(resolve))
assert.ok(already); assert.equal(state.phase,"done"); assert.equal(closed,1); assert.equal(listener,undefined)
installed=true; await open(async()=>{throw Error("digest mismatch")}); assert.equal(closed,2); assert.equal(state.phase,"error")
assert.match(state.message,/digest mismatch/); assert.equal(launches,3)
installed=false; await open(); const last=listener; m.dispose(); last(event("INSTALL_SUCCESSFUL")); assert.equal(listener,undefined)
assert.equal(closed,2); console.log("PASS market status, early events, pause/resume, explicit cellular, cancel, stale callback and fd cleanup")
