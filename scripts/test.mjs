import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import { createHash } from 'node:crypto'
import { strict as assert } from 'node:assert'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
import { transcript, balance, wrap, columns, rowsFor, wordCount, editRow, Task, clock, choose, commit, preferredTrack, selectTrack, documents } from './logic.mjs'
const { normalizeTaskLanguage, selectLanguage, selectModel, modelOption, langs, langNames } = transcript
const tracks = [{index:1, language:"zho",durationMs:1000},{index:4,language:"eng",durationMs:2000}]
assert.equal(preferredTrack(tracks),4)
assert.equal(preferredTrack([...tracks, {index:5,language:"en-US"}]),-1)
assert.equal(preferredTrack([{index:3,language:""}]),3)
assert.equal(choose("en",["base","parakeet-ultra","parakeet-v2"]),"parakeet-v2")
assert.equal(choose("zh",["base","parakeet-v2"]),"base")
assert.equal(choose("zh",["sensevoice","parakeet-v2"]),"sensevoice")
assert.equal(choose("auto",["parakeet-ultra","sensevoice"]),"sensevoice")
const firstInstall = ["sensevoice","parakeet-v2"]
assert.equal(choose("auto",firstInstall),"sensevoice")
assert.equal(choose("zh",firstInstall),"sensevoice")
assert.equal(choose("en",firstInstall),"parakeet-v2")
assert.equal(choose("auto",["base","sensevoice"]),"sensevoice")
assert.equal(choose("en",["qwen3-06","sensevoice"]),"qwen3-06")
assert.equal(choose("auto",["sensevoice"]),"sensevoice")
assert.equal(choose("auto",["base"]),"base")
assert.equal(choose("auto",["base","parakeet-v2"]),"base")
assert.equal(choose("en",[...firstInstall,"small"]),"parakeet-v2")
assert.deepEqual(langs,["zh","en"])
assert.deepEqual(langNames,["中文","英文"])
const choices = new Task()
assert.equal(choices.language,"zh")
for (const language of ["", "und", "fr", "zh-Hant", "en-US", "ENG", "english"]) {
  choices.tracks=[{index:1,language}]
  selectTrack(choices,1)
  assert.equal(choices.language, language.startsWith("en") || language === "ENG" ? "en" : "zh")
}
for (const kind of transcript.kinds) {
  const fixed = kind.startsWith("parakeet-") ? "en" : ["sensevoice","firered-ctc"].includes(kind) ? "zh" : ""
  const hint = fixed ? langNames[langs.indexOf(fixed)] : "中文、英文"
  assert.equal(modelOption(kind),transcript.modelName(kind)+`（${hint}）`)
  selectLanguage(choices,fixed === "en" ? "zh" : "en")
  choices.actual="base";choices.v2Retry=true;choices.fallback="stale"
  selectModel(choices,kind)
  assert.equal(choices.language,fixed || "en");assert.equal(choices.model,kind)
  assert.ok(!choices.actual && !choices.v2Retry && !choices.fallback)
  selectLanguage(choices,choices.language === "en" ? "zh" : "en")
  assert.equal(choices.model,fixed ? "auto" : kind)
}
const complete = Object.assign(new Task(),{state:"done",actual:"bilingual-base",language:"auto",cursor:500,cues:[{text:"早"}]})
const beforeMigration = JSON.stringify(complete)
normalizeTaskLanguage(complete)
assert.equal(JSON.stringify(complete),beforeMigration)
console.log("PASS explicit Chinese/English, track defaults, model language hints, selection sync and completed history")
const retrack = Object.assign(new Task(), { tracks:[{index:1,language:"eng"},{index:2,language:"zho"}],model:"parakeet-v2",actual:"parakeet-v2",fallback:"stale",v2Retry:true })
selectTrack(retrack,2)
assert.equal(retrack.language,"zh"); assert.equal(retrack.actual,"");assert(!retrack.v2Retry && !retrack.fallback)
assert.equal(retrack.model,"auto")
assert.equal(clock(3600000+59783,true),"01:00:59,783")
const t = Object.assign(new Task(), {name:'Course.1.mp4', tracks})
selectTrack(t,4)
assert.equal(t.language,"en"); assert.equal(t.duration,2000)
commit(t,{nextMs:1000,eof:false,cues:[{startMs:51,endMs:999,text:"Hi."}]},130)
assert.throws(()=>commit(t,{nextMs:1000,eof:false,cues:[]},0))
assert.throws(()=>selectTrack(t,1))
assert.equal(documents([t])[0].name,"Course.1.部分.txt")
const restored = JSON.parse(JSON.stringify(t))
commit(restored,{nextMs:2000,eof:true,cues:[{startMs:1300,endMs:2000,text:"你好。",coarse:true},{startMs:2000,endMs:2000,text:"无时间"}]},110)
const out = documents([restored,restored])
assert.equal(out.length,6); assert.equal(restored.elapsed,240)
assert.equal(out[3].name,"Course.1 (2).txt")
assert.ok(out[0].content.includes("无时间")); assert.ok(out[1].name.includes("需复核"))
assert.ok(out[1].content.includes("00:00:00,051 --> 00:00:00,999"))
assert.ok(out[1].content.includes("你好。")); assert.ok(!out[1].content.includes("无时间"))
assert.ok(out[2].content.includes("仅保留在 TXT"))
const collision = documents([restored, {...restored, name:'Course.1.复核清单.mp4'}, t, {...restored, name:'Course.1.部分.wav'}])
assert.equal(new Set(collision.map(d=>d.name)).size, collision.length)
for (const text of ["GRAM ROUGHLY ONE TENTY E八H OF AN OOUNCE", "中文前缀uninterruptibleEnglish完整词"]) {
  const cue = {startMs:0, endMs:5000, text, coarse:false}
  const srt = documents([{...restored, cues:[cue]}])[1].content
  assert.equal(srt.trim().split("\n").slice(2).join(" "), text)
}
const span = (text,startMs,endMs) => ({text,startMs,endMs,coarse:false})
assert.equal(columns("中文 ABC"), 8)
const legacy = [span("This sentence should not leave the very last word sitting alone on the",0,3200),span("screen.",3200,3800)]
const before = JSON.stringify(legacy)
const rebuilt = balance(legacy,true)
assert.equal(JSON.stringify(legacy),before)
assert.equal(rebuilt.map(c=>c.text).join(" "),legacy.map(c=>c.text).join(" "))
assert.ok(rebuilt.every(c => c.text.includes(" ") && columns(c.text)<=42))
assert.ok(rebuilt.some(c=>c.coarse))
assert.deepEqual(balance([span("Yes.",0,500),span("No.",1600,2300)],true).map(c=>c.text),["Yes.","No."])
const zh = balance([span("红砖灰瓦",0,1280),span("绿树掩映",1472,2624),span("村周围是阳光下一望无际的田野和果园",3040,7008),span("好一派田园风光",7356,9169)],true)
assert.deepEqual(zh.map(c=>c.text),["红砖灰瓦绿树掩映","村周围是阳光下一望无际的田野和果园","好一派田园风光"])
assert.ok(zh.every(c=>!c.coarse))
const mixed = "你好，欢迎在 HarmonyOS 7.0 中体验多语言字幕。Please don’t split 3.14 or New-York. 接下来我们来看一下示例。"
const visual = wrap(mixed)
assert.equal(visual.replace(/\s/g,""),mixed.replace(/\s/g,""))
for (const word of ["3.14","New-York","don’t","HarmonyOS"]) assert.ok(visual.includes(word))
assert.ok(visual.split("\n").every(l=>columns(l)<=42 && !/^[，。、！？]/.test(l)))
const live = new Task()
const partial = span("Welcome to the",100,1100)
partial.words = [span("Welcome",100,640),span(" to",640,800),span(" the",800,1100)]
commit(live,{cues:[partial],nextMs:1100,eof:false},0)
const continued = JSON.parse(JSON.stringify(live))
commit(continued,{cues:[span("show.",1100,1800)],nextMs:2000,eof:true},0)
assert.deepEqual(continued.cues,[span("Welcome to the show.",100,1800)])
const long = balance([{...span(mixed,500,13900),coarse:true}])
assert.ok(long.length>=3 && long.every((c,i)=>c.coarse && c.endMs>c.startMs && (!i||long[i-1].endMs===c.startMs)))
assert.equal(long[0].startMs,500); assert.equal(long.at(-1).endMs,13900)
console.log("PASS semantic layout, pause, old records, mixed words, estimated timing and window resume")

assert.equal(wordCount("let’s re-check 3.14, don't. Hello! 中文。"), 7)
assert.equal(wordCount('！？ — … ,.'), 0)
const seq = n => Array.from({length:n},(_,i)=>span(`word${i}`,i*500,(i+1)*500))
const book = Object.assign(new Task(), {name:"book.wav",wordTarget:80})
for (let i=0; i<4; i++) {
  commit(book,{nextMs:(i+1)*20000,eof:i===3,cues:seq(160).slice(40*i,40*(i+1))},0)
  assert.equal(rowsFor(book).map(c=>c.text).join(" "),seq(40*(i+1)).map(c=>c.text).join(" "))
}
const saved = JSON.stringify(book.cues)
const longest = rowsFor(book)
assert.equal(longest.length,2)
assert.ok(longest.every(c=>Math.abs(wordCount(c.text)-80)<6 && c.endMs-c.startMs>30000))
const [plain80,srt80] = documents([book])
assert.equal(plain80.content.trim().split("\n").length,2)
assert.equal(srt80.content.trim().split("\n\n").length,2)
assert.equal(srt80.content.split("\n")[2],longest[0].text)
const resumed = JSON.parse(JSON.stringify(book))
assert.deepEqual(rowsFor(resumed),longest)
resumed.wordTarget = 20
assert.ok(rowsFor(resumed).length>6)
resumed.wordTarget = 0
assert.equal(rowsFor(resumed).length,book.cues.length)
delete resumed.wordTarget
assert.equal(rowsFor(resumed).length,book.cues.length)
assert.equal(saved,JSON.stringify(resumed.cues))
assert.equal(editRow(book.cues,longest[0],longest[0].text),book.cues)
book.cues = editRow(book.cues,longest[0],longest[0].text.replace("word38 ","corrected "))
assert.deepEqual(book.cues.map(c=>[c.startMs,c.endMs]),JSON.parse(saved).map(c=>[c.startMs,c.endMs]))
for (const wordTarget of [0,20,80,120]) {
  const docs = documents([{...book,wordTarget}])
  assert.equal(docs[0].content.replace(/\s+/g," "),plain80.content.replace(/\s+/g," ").replace("word38 ","corrected "))
  assert.ok(docs[1].content.includes("corrected"))
}
const split = rowsFor({...book,cues:seq(162)})
assert.deepEqual(split.map(c=>wordCount(c.text)),[81,81])
const sentences = seq(160); sentences[74].text += "."
assert.equal(rowsFor({...book,cues:sentences})[0].limit,75)
const pause = [span("好",0,200),span("的。",300,500),span("Then",3500,4000),span("pause.",4100,5000)]
assert.deepEqual(rowsFor({...book,cues:pause}).map(c=>c.text),["好的。","Then pause."])
const bad = documents([{...book,cues:[...pause,span("no timing",5000,5000),{...span("review",5100,6000),coarse:true}]}])
assert.ok(bad[0].content.includes("no timing") && !bad[1].content.includes("no timing") && bad[2].content.includes("review"))
const overlap = documents([{...book,cues:[span("first",0,500),span("invalid",300,550),span("valid again",560,1000)]}])
assert.ok(overlap[1].content.includes("valid again") && !overlap[1].content.includes("invalid"))
const rewrite = editRow(seq(80), rowsFor({...book,cues:seq(80)})[0], "A short replacement.")
assert.equal(rewrite.map(c=>c.text).join(" "), "A short replacement.")
assert.equal(rewrite[0].startMs,0); assert.equal(rewrite.at(-1).endMs,40000)
const slow = seq(90).map((c,i)=>({...c,startMs:2000*i,endMs:2000*i+1800}))
assert.ok(rowsFor({...book,cues:slow}).every(c=>c.endMs-c.startMs<=120000))
console.log("PASS target words, live windows, persistence, editing, punctuation, pauses, time limits and exports")

const sample=resolve(root,".cache/bench/hour-parakeet-v2.srt")
if (existsSync(sample)) {
  const parse = time => time.split(/[:,]/).map(Number).reduce((v,x,i)=> v * (i===3 ? 1000 : 60)+x,0)
  const full=Object.assign(new Task(),{name:"LibriSpeech-en-V2.wav", state:"done"})
  for(const block of readFileSync(sample,"utf8").trim().split(/\r?\n\r?\n/)) {
    const [,timing,...lines]=block.split(/\r?\n/)
    const [startMs,endMs]=timing.split(" --> ").map(parse)
    full.cues.push({startMs,endMs,text:lines.join(" "),coarse:false})
  }
  const pair=documents([full])
  assert.equal(pair.length,2); assert.equal(full.cues.length,1020)
  assert.equal(pair[1].content.match(/ --> /g).length,1020)
  assert.equal(pair[0].content.trim().split("\n").length,1020)
  mkdirSync(resolve(root,"dist/example"),{recursive:true})
  for(const item of pair) writeFileSync(resolve(root,"dist/example",item.name), item.content)
  console.log("Verified both formats and 1020 cue hour-long example")
}
console.log("PASS track routing, languages, timestamps, resume, no-progress guard, duplicate names, review and TXT fallback")

// Run the production preview controller with deterministic audio and timers.
const source = readFileSync(resolve(root, "entry/src/main/ets/core/Library.ets"), "utf8")
const moduleBody = source.replace(/^import .*$/gm, "").replace(/^export /gm, "")
const formats = readFileSync(resolve(root, "entry/src/main/ets/core/MediaFormats.ets"), "utf8")
const factory = stripTypeScriptTypes([
  formats,
  "export function makeLibrary(normalizeTaskLanguage, audio, native, fs, setInterval, clearInterval, Task, selectTrack, preferredTrack, kinds, choose, commit, statfs, canIUse = () => true, picker, fileUri) {",
  moduleBody, "return new Library()", "}"
].join("\n"))
const { makeLibrary: createLibrary, mediaFilter, mediaHint, expectedContainer } = await import("data:text/javascript;base64," + Buffer.from(factory).toString("base64"))
const makeLibrary = createLibrary.bind(null, normalizeTaskLanguage)
let frames = 0, tick, releases = 0, closes = 0, state, write
const audio = {
  AudioSamplingRate:{}, AudioChannel:{}, AudioSampleFormat:{}, AudioEncodingType:{}, StreamUsage:{},
  async createAudioRenderer() {
    return {
      on(event, cb) { assert.equal(event, "writeData"); write = cb },
      async start() {}, async release() { releases++ },
      getAudioTimestampInfoSync() { return {framePos:frames} }
    }
  }
}
const pcm = new Uint8Array(32000).fill(49).buffer
const native = { async preview() { return pcm } }
const lib = makeLibrary(audio, native, { closeSync() { closes++ } },
  cb => { assert.equal(tick, undefined); tick = cb; return 7 },
  id => { assert.equal(id, 7); tick = undefined })
lib.open = async () => ({fd:10})
lib.onPlayback = s => { state = s }
const play = n => lib.listen({id:"demo"}, 1, 0, 10000, n)
for (const missing of ["Core", "Renderer"]) {
  const limited = makeLibrary(audio, native, {}, null, null, null, null, null, null, null, null, null,
    cap => cap !== `SystemCapability.Multimedia.Audio.${missing}`)
  await assert.rejects(limited.listen({id:"no-audio"}, 1, 0, 500), /不支持音频回听/)
}
console.log("PASS missing Audio.Core / Renderer rejected before opening media")
const first = play(0)
assert.equal(state.duration, 0)
await first
assert.equal(state.duration, 1000) // actual PCM, not the requested ten seconds
const target = new Uint8Array(32002)
write(target.buffer)
assert.deepEqual([...target.slice(-3)], [49,0,0])
frames = 8000; tick(); assert.equal(state.elapsed, 500)
frames = 0; tick(); assert.equal(state.elapsed, 500)
frames = 16000; tick(); assert.equal(state.taskId, ""); assert.equal(tick, undefined)
assert.equal(releases, 1)
await Promise.all([play(1), play(2)])
assert.equal(state.cue, 2); assert.equal(closes, 2)
const oldTick = tick
await lib.stop(); oldTick()
assert.equal(state.taskId, ""); assert.equal(tick, undefined); assert.equal(releases, 2)
const started = Promise.withResolvers(), pending = Promise.withResolvers()
native.preview = () => { started.resolve(); return pending.promise }
const late = play(3)
await started.promise
native.preview = async () => pcm
await play(4)
pending.resolve(pcm); await late
assert.equal(state.cue, 4); assert.equal(closes, 4)
await lib.stop()
native.preview = async () => new ArrayBuffer(0)
await assert.rejects(play(-1), /没有可试听/)
assert.equal(state.taskId, ""); assert.equal(tick, undefined); assert.equal(closes, 5)
console.log("PASS preview frames, PCM duration, EOF, cancellation, stale decode and empty audio")
native.preview = async (_fd, _track, from, to) => new ArrayBuffer((to-from)*32)
await lib.listen(book, 1, 200, 45200, 0)
assert.equal(state.duration,45000)
frames = 32000 * 16; tick(); assert.equal(state.elapsed,32000)
frames = 45000 * 16; tick(); assert.equal(state.taskId, "")
console.log("PASS long-row playback beyond thirty seconds")

// Every visible extension must map to its expected demuxer. Never offer an all-files fallback.
{
  const formats = {wav:"wav",mp3:"mp3",flac:"flac",m4a:"mov",aac:"aac",ogg:"ogg",opus:"ogg",mka:"matroska",
    mp4:"mov",mov:"mov",m4v:"mov",mkv:"matroska",webm:"matroska",ts:"mpegts"}
  const suffixes = Object.keys(formats)
  assert.deepEqual(mediaFilter.split("|")[1].split(",").sort(),suffixes.map(s=>"."+s).sort())
  assert.equal(mediaHint.split("\n").length,2)
  for (const [suffix,container] of Object.entries(formats)) {
    assert.equal(expectedContainer("music.live."+suffix.toUpperCase()),container)
    assert.ok(mediaHint.includes(suffix.toUpperCase()))
  }
  for (const name of [".wav","audio","a.wav.exe","bad.mp4 ","bad.mov."]) assert.throws(()=>expectedContainer(name),/不支持/)
  const limits=[]
  const picker={ DocumentSelectOptions:class {}, DocumentViewPicker:class {
    async select(o){assert.deepEqual(o.fileSuffixFilters,[mediaFilter]);limits.push(o.maxSelectNumber);return []}
  }}
  const q = makeLibrary({}, {}, {}, null,null,Task,selectTrack,preferredTrack,[],choose,commit,{},undefined,picker)
  q.ctx={}; await q.pick(); await q.pick(new Task())
  assert.deepEqual(limits,[100,1])
  console.log("PASS media filter, extension/container mapping, uppercase names and relink picker")
}
// Exercise the production import and relink paths without touching a real file.
const imports = makeLibrary({}, { async inspectFile() { return {tracks,container:"wav",fingerprint:"sample"} } },
  { OpenMode:{READ_ONLY:0}, async open() { return {fd:9} }, closeSync() {} },
  undefined, undefined, Task, selectTrack, preferredTrack)
let stored
imports.save = item => { stored = JSON.parse(JSON.stringify(item)) }
const added = await imports.add("/sample.wav")
assert.equal(added.wordTarget,10); assert.equal(stored.wordTarget,10)
added.wordTarget = 80
await imports.add("/relinked.wav", added)
assert.equal(stored.wordTarget,80)
delete added.wordTarget
await imports.add("/legacy.wav", added)
assert.equal(stored.wordTarget,undefined)
assert.equal((await imports.add("/next.wav")).wordTarget,10)
console.log("PASS new imports default to 10, relinks preserve explicit and legacy settings")

// Run the actual sandbox scanner and cleanup against an in-memory directory tree.
const diskSource = readFileSync(resolve(root, "entry/src/main/ets/core/Storage.ets"), "utf8")
const diskFactory = stripTypeScriptTypes([
  "export function diskModule(fs, kinds) {",
  diskSource.replace(/^import .*$/gm, "").replace(/^export /gm, ""),
  "return { DiskUsage, formatBytes }", "}"
].join("\n"))
const { diskModule } = await import("data:text/javascript;base64,"+Buffer.from(diskFactory).toString("base64"))
const tree = new Map()
let serial = 0
function put(path, size = -1) {
  tree.set(path, {size,ino:BigInt(++serial),mtime:1,mtimeNs:100n,
    isDirectory:()=>size===-1, isFile:()=>size>=0, isSymbolicLink:()=>size===-2})
}
const removed = []
const mockDisk = {
  async lstat(p) { if(!tree.has(p)) throw Error("missing"); return tree.get(p) },
  async listFile(p) {
    return [...tree.keys()].filter(k=>k.slice(0,k.lastIndexOf("/"))===p).map(k=>k.slice(p.length+1))
      .concat(["..", ".", "../tasks", "sub/file"])
  },
  async unlink(p) {
    if(p.endsWith("locked")) throw Error("busy")
    assert.ok(tree.delete(p)); removed.push(p)
  }
}
const { DiskUsage, formatBytes } = diskModule(mockDisk,["base","small"])
const ctx = {cacheDir:"/module/cache", filesDir:"/module/files", getApplicationContext:()=>({cacheDir:"/app/cache"})}
for(const name of ["/module/cache","/app/cache","/module/files/tasks","/module/files/replay","/module/files/models",
  "/module/files/models/base","/module/files/models/other.loading","/module/files/models/small.loading",
  "/module/files/models/small.loading/tokenizer","/module/cache/sub"]) put(name)
put("/module/files/tasks/01.json",120); put("/module/files/tasks/01.json.part",90)
put("/module/files/models/base/model",1024); put("/module/files/models/other.loading/model",512)
put("/module/files/models/small.loading/tokenizer/temp",13)
put("/module/cache/link",-2); put("/module/cache/link/secret",1024)
put("/module/cache/sub/icon",20); put("/app/cache/picture",10)
put("/module/files/replay/1.wav",64044); put("/app/cache/moduleinstall"); put("/app/cache/moduleinstall/debug.hap",4321)
const snap = await DiskUsage.scan(ctx)
assert.equal(snap.replay,64044)
assert.deepEqual([snap.models,snap.history,snap.cache,snap.count,snap.incomplete],[1536,210,43,3,false])
assert.equal(removed.length,0)
put("/module/cache/later",40)
const cleared = await snap.clear(ctx)
assert.deepEqual([cleared.bytes,cleared.removed,cleared.skipped],[43,3,0])
assert.deepEqual(removed.sort(), ["/app/cache/picture","/module/cache/sub/icon","/module/files/models/small.loading/tokenizer/temp"])
const next = await DiskUsage.scan(ctx)
assert.deepEqual([next.models,next.history,next.cache,next.count],[1536,210,40,1])
put("/module/cache/later",40) // same length, different inode
assert.equal((await next.clear(ctx)).skipped,1)
put("/module/cache/locked",8); put("/module/cache/sub/file",2); put("/module/cache/ok",3)
const stale = await DiskUsage.scan(ctx)
put("/module/cache/sub",-2); tree.get("/module/cache/later").mtimeNs++
const guarded = await stale.clear(ctx)
assert.deepEqual([guarded.skipped, guarded.removed, guarded.bytes],[3,1,3])
assert.equal(removed.at(-1),"/module/cache/ok")
assert.equal(formatBytes(0),"0 B"); assert.equal(formatBytes(1024**3),"1.00 GiB")
assert.ok((await DiskUsage.scan({...ctx,filesDir:"/missing"})).incomplete)
console.log("PASS sandbox storage, unchanged snapshots, linked paths, partial failures, models and history protection")

// VAD is validated independently and never offered as a selectable recognizer.
{
  const installed=[], opened=[], closed=[]
  let free=2**30,kind=""
  const api={models:()=>installed.slice(),async install(){if(kind!=="vad")installed.push(kind);return kind}}
  const ctx={filesDir:"/module/files",resourceManager:{
    async getRawFd(name){ opened.push(name);kind=name.split(".")[0];return {fd:3,offset:100,length:237431441} },
    async closeRawFd(name){closed.push(name)}
  }}
  const lib=makeLibrary({},api,{},null,null,Task,selectTrack,preferredTrack,[],choose,commit,{getFreeSize:async()=>free})
  const vad = readFileSync(resolve(root,"entry/src/main/resources/rawfile/vad.sjmodel"))
  assert.equal(vad.length,643854)
  assert.equal(createHash("sha256").update(vad).digest("hex"),"9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6")
  await lib.prepareModels(ctx,"/module/files/models")
  assert.deepEqual(opened,["vad.sjmodel","sensevoice.sjmodel","parakeet-v2.sjmodel"]);assert.deepEqual(closed,opened)
  assert.deepEqual(lib.installed,firstInstall)
  free=1024;await lib.prepareModels(ctx,"/module/files/models")
  assert.deepEqual(opened.slice(3),["vad.sjmodel"]);assert.deepEqual(closed,opened)
  installed.pop();lib.installed=installed.slice();free=1024
  await assert.rejects(lib.ensureBuiltin(ctx,"parakeet-v2"),/空间不足/);assert.deepEqual(opened,closed)
  assert.deepEqual(installed,["sensevoice"])
  console.log("PASS built-in installation, reuse and low-space raw FD cleanup")
}

// Exercise the actual queue, including an interrupted failure and persisted resume.
{
  const v2 = "parakeet-v2", fast = "x90-v2"
  const ready = () => Object.assign(new Task(), {model:"auto",language:"en",track:0, fingerprint:"demo",name:"demo.wav"})
  function queue(fail = () => false) {
    const calls = [], saved = []
    const mock = {
      async inspectFile() { return {fingerprint:"demo"} },
      async recognize(fd, track, cursor, root, route, language) {
        assert.ok(langs.includes(language));assert.equal(language,q.items.find(t=>t.state==="running").language)
        calls.push([route,cursor])
        const mode = fail(route, cursor, q)
        if (mode === "media") throw Object.assign(Error("音频解码失败"), {code:"SCRIBE_MEDIA"})
        if (mode === "stall") return {nextMs:cursor, eof:false, cues:[]}
        if (mode) throw Error("predict failed")
        return {nextMs:cursor+2000,eof:cursor>0,cues:[{text:cursor?"Second.":"First.",startMs:cursor,endMs:cursor+1000}]}
      },
      async release() { calls.push("released") }
    }
    const q = makeLibrary({}, mock, { closeSync() {} }, null, null, Task, selectTrack, preferredTrack, [v2,"base","sensevoice"], choose, commit)
    q.open = async () => ({fd:3})
    q.save = t => saved.push(JSON.parse(JSON.stringify(t)))
    q.initialized = true; q.installed = [v2,"base",fast,"sensevoice"]
    q.items = [ready()]
    return {q,calls,saved,t:q.items[0]}
  }
  for (const [lang,model,expected] of [["auto","auto","sensevoice"],["en","auto",v2],["zh","auto","sensevoice"],["auto",v2,v2],["auto","base","base"]]) {
    const a = queue(); a.t.language=lang; a.t.model=model; await a.q.run()
    assert.deepEqual(a.calls,[[expected,0],[expected,2000],"released"])
    assert.equal(a.t.language,expected===v2 ? "en" : "zh")
  }
  for (const [actual,track,route] of [["bilingual-base",1,"sensevoice"],["bilingual-v2",4,v2],["sensevoice",4,v2]]) {
    const old = queue(); old.q.installed = firstInstall
    Object.assign(old.t,{language:"auto",tracks,track,actual,cursor:2000,cues:[{text:"已完成",startMs:0,endMs:1000}]})
    await old.q.run()
    assert.deepEqual(old.calls,[[route,2000],"released"])
    assert.equal(old.t.cues[0].text,"已完成");assert.equal(old.t.state,"done")
  }
  const lost=queue(); Object.assign(lost.t,{language:"en",actual:v2,cursor:2000});lost.q.installed=["base","sensevoice"];await lost.q.run()
  assert.equal(lost.t.state,"error");assert.equal(lost.t.cursor,2000);assert.match(lost.t.error,/安装/)
  const back=queue(k=>k===v2);await back.q.run()
  assert.deepEqual(back.calls,[[v2,0],"released",["base",0],["base",2000],"released"])
  assert.equal(back.t.actual,"base")
  for (const [run,route] of [[queue,v2],[enabled,fast]]) {
    const failed = run((_,pos) => pos ? "media" : false); await failed.q.run()
    assert.deepEqual(failed.calls,[[route,0],[route,2000],"released"])
    assert.equal(failed.t.cursor,2000); assert.equal(failed.t.actual,v2)
    assert.equal(failed.t.error,"音频解码失败"); assert.equal(failed.t.state,"error")
    assert.ok(!failed.t.fallback && !failed.t.v2Retry)
  }
  const legacy=queue()
  Object.assign(legacy.t,{cursor:2000,actual:"base",fallback:"parakeet-v2 失败，当前片段改用 Whisper Base：Decode audio: Invalid data found when processing input"})
  await legacy.q.run(); assert.deepEqual(legacy.calls,[[v2,2000],"released"])
  assert.equal(legacy.t.fallback,""); assert.equal(legacy.t.state,"done")
  console.log("PASS media errors preserve progress without model fallback, including legacy retries")
  console.log("PASS language routing, explicit selection, existing tasks, missing models and same-window fallback")
  const plain = queue()
  assert.equal(plain.q.useX90,false)
  plain.q.selectX90(true); assert.equal(plain.q.useX90,false)
  plain.q.x90Device = true
  for (const missing of [v2,fast]) {
    plain.q.installed = [v2,fast].filter(k=>k!==missing)
    plain.q.selectX90(true); assert.equal(plain.q.useX90,false)
  }
  plain.q.installed = [v2,fast]; plain.q.importing = true
  plain.q.selectX90(true); assert.equal(plain.q.useX90,false)
  plain.q.importing = false
  await plain.q.run()
  assert.deepEqual(plain.calls,[[v2,0],[v2,2000],"released"])
  function enabled(fail) {
    const r = queue(fail); r.q.x90Device = true; r.q.selectX90(true); assert.equal(r.q.useX90,true); return r
  }
  const mixed = enabled((route,pos,q) => {
    if (route !== fast) return false
    q.selectX90(false); assert.equal(q.useX90,true)
    return pos > 0
  })
  mixed.q.items.push(ready()); await mixed.q.run()
  assert.deepEqual(mixed.calls,[[fast,0],[fast,2000],"released",[v2,2000],[v2,0],[v2,2000],"released"])
  assert.deepEqual(documents([mixed.t]),documents([plain.t]))
  assert.equal(mixed.t.actual,v2); assert.equal(mixed.t.cursor,4000)
  assert.ok(mixed.t.x90Used && mixed.t.cpuUsed && !mixed.q.useX90)
  assert.match(mixed.t.fallback,/X90A.*V2 CPU.*predict failed/)
  const other = enabled(); other.t.model = "sensevoice"; await other.q.run()
  assert.deepEqual(other.calls,[["sensevoice",0],["sensevoice",2000],"released"])
  const both = enabled(()=>true); await both.q.run()
  assert.deepEqual(both.calls,[[fast,0],"released",[v2,0],"released"])
  assert.equal(both.t.state,"error"); assert.equal(both.t.actual,v2)
  const paused = enabled((_,pos,q)=>{ if(pos){ q.paused=true; return true } })
  await paused.q.run(); const snapshot = paused.saved.at(-1)
  assert.equal(snapshot.state,"ready"); assert.equal(snapshot.cursor,2000)
  const resumed = enabled(()=>true); resumed.q.items=[snapshot]; await resumed.q.run()
  assert.deepEqual(resumed.calls,[[v2,2000],"released"]); assert.equal(snapshot.state,"error")
  const stall = enabled(()=>"stall"); await stall.q.run()
  assert.deepEqual(stall.calls,[[fast,0],"released"]); assert.equal(stall.t.state,"error")
  const good = enabled(); await good.q.run()
  assert.deepEqual(good.calls,[[fast,0],[fast,2000],"released"])
  assert.deepEqual(documents([good.t]),documents([plain.t]))
  assert.ok(good.t.x90Used && !good.t.cpuUsed)
  console.log("PASS X90 opt-in, gating, route isolation, same-window retry, double failure, resume, no duplicate commit or export")
}

// File picker access is revocable. Exercise the real Library against a private in-memory sandbox.
{
  const disk = new Map(), routes = [], cached = []
  let grant = true, free = 2**30, original = "original", broken = false
  const fs = { OpenMode:{READ_ONLY:0}, closeSync() {}, accessSync:p=>disk.has(p),
    statSync(p) { return {size:disk.get(p)} },
    unlinkSync(p) { assert.ok(p.startsWith("/module/files/replay/")); assert.ok(disk.delete(p)) },
    renameSync(p,d) { assert.ok(disk.has(p)); disk.set(d,disk.get(p)); disk.delete(p) },
    async open(p) {
      if (p.startsWith("/module/")) { if (!disk.has(p)) throw Error("missing"); return {fd:7} }
      if (!grant) throw Error("expired")
      return {fd:3}
    }
  }
  const driver = {
    async inspectFile(fd) { return fd === 7 ? {fingerprint:broken?"bad":"wav",tracks:[{index:0}]} : {fingerprint:original,tracks,container:"mov"} },
    async cacheAudio(fd,track,p) { assert.equal(fd,3); assert.match(p,/[.]part[.]wav$/); cached.push(track); disk.set(p,64044) },
    async recognize(fd,track,cursor) { routes.push([fd,track,cursor]); return {nextMs:2000,eof:true,cues:[]} }
  }
  const q = makeLibrary({},driver,fs,null,null,Task,selectTrack,preferredTrack,["base"],choose,commit,{getFreeSize:async()=>free})
  q.ctx = ctx; q.replayDir = ctx.filesDir+"/replay"; q.installed=["base"]; q.save=()=>{}
  await assert.rejects(q.add("/bad.exe"),/不支持/)
  await assert.rejects(q.add("/fake.wav"),/与后缀不符/)
  assert.equal(q.items.length,0)
  const keep = await q.add("/ok.MP4")
  await assert.rejects(q.add("/bad.exe",keep),/不支持/)
  await assert.rejects(q.add("/fake.wav",keep),/与后缀不符/)
  assert.equal(keep.uri,"/ok.MP4");assert.equal(q.items.length,1)
  assert.deepEqual(cached,[4]); assert.equal(keep.replayBytes,64044)
  assert.equal((await q.source(keep,true)).track,0)
  await q.process(keep); assert.deepEqual(routes.pop(),[3,4,0]); assert.equal(disk.size,1)
  q.clearReplay(keep); assert.equal(disk.size,0); assert.equal(keep.state,"done")
  q.audioMode="finish"; const resumed=await q.add("/audio.mp4"); resumed.cursor=1000; grant=false
  await q.process(resumed); assert.deepEqual(routes.pop(),[7,0,1000]); assert.equal(disk.size,0)
  grant=true; q.audioMode="temporary"; const temp=await q.add("/temp.mp4"); assert.equal(disk.size,0)
  grant=false; await assert.rejects(q.source(temp,true),/重新关联/)
  grant=true; original="different"; await assert.rejects(q.add("/other.mp4",temp),/不一致/)
  original="original"; q.audioMode="keep"; free=32; await q.add("/temp.mp4",temp)
  assert.match(q.error,/空间不足/); assert.equal(disk.size,0)
  free=2**30; await q.add("/temp.mp4",temp); assert.ok(q.hasReplay(temp))
  broken=true; grant=false; await assert.rejects(q.source(temp,false),/重新关联/)
  grant=true; broken=false; await q.switchTrack(temp,1); assert.equal(temp.replayTrack,1); assert.equal(cached.at(-1),1)
  q.importing=true; assert.throws(()=>q.clearReplay(temp),/暂停/); q.importing=false
  await assert.rejects(q.switchTrack(temp,99),/音轨无效/); assert.equal(disk.size,1)
  q.remove(temp); assert.equal(disk.size,0); assert.ok(!q.items.includes(temp))
  console.log("PASS picker expiry, original priority, private replay resume, relink, track change, low space and cleanup")
}
// Local pack import is the only way to add optional models.
{
  let selected=[], picks=0, installs=0, closed=0, free=2**31
  const installed=new Set(["sensevoice","parakeet-v2"])
  const picker={ DocumentSelectOptions:class {}, DocumentViewPicker:class {
    async select(o){picks++; assert.equal(o.fileSuffixFilters.length,1); assert.ok(o.fileSuffixFilters[0].endsWith(".sjmodel")); assert.equal(o.maxSelectNumber,8); return selected}
  }}
  const uris={FileUri:class {constructor(s){if(s==="bad-uri")throw Error("失效");this.name=s}}}
  const fs={OpenMode:{READ_ONLY:0},async open(s,mode){assert.equal(mode,0);return {fd:s}},statSync(){return {size:375485327}},closeSync(){closed++}}
  const native={models:()=>[...installed],async install(fd,off,len,root){
    assert.deepEqual([off,len,root],[0,0,"/test/files/models"]); installs++
    if(fd==="bad.sjmodel")throw Error("SHA-256 校验失败")
    const k=fd.split(".")[0];installed.add(k);return k
  }}
  const q=makeLibrary({},native,fs,null,null,Task,selectTrack,preferredTrack,[],choose,commit,{getFreeSize:async()=>free},undefined,picker,uris)
  q.ctx={filesDir:"/test/files"};q.root=q.ctx.filesDir+"/models"
  q.working=true;await q.importPacks();assert.equal(picks,0)
  q.working=false;q.importing=true;await q.importPacks();assert.equal(picks,0)
  q.importing=false;await q.importPacks();assert.equal(picks,1);assert.equal(q.importing,false)
  selected=["bad-uri","small.sjmodel","bad.sjmodel","parakeet-v2.sjmodel"]
  await q.importPacks();assert.equal(closed,3);assert.equal(installs,3);assert.match(q.info,/2\/4/);assert.match(q.error,/SHA-256/);assert.match(q.error,/失效/)
  assert.deepEqual(q.installed,["sensevoice","parakeet-v2","small"])
  selected=["qwen3-06.sjmodel"]; free=1;await q.importPacks();assert.match(q.error,/空间/);assert.equal(closed,4);assert.equal(installs,3)
  free=2**31;await q.importPacks();assert.ok(q.installed.includes("qwen3-06"));assert.equal(q.error,"");assert.equal(q.importing,false);assert.equal(closed,5)
  console.log("PASS local pack picker: busy, cancel, invalid URI, checksum, batch continuation, space, retry and FD cleanup")
}

// Model catalog: only SenseVoice + Parakeet V2 are bundled; the rest are optional.
{
  const source = readFileSync(resolve(root,'entry/src/main/ets/core/ModelCenter.ets'),'utf8')
    .replace(/^import .*$/gm,'').replace(/^export /gm,'')
  const factory = stripTypeScriptTypes(`export function make(Task, modelOption, formatBytes) {\n${source}\nreturn {modelOrder,modelFile,titleOf,builtIn,sizeOf,modelHint,modelSourceHint,deletionBlock}\n}`)
  const make = (await import('data:text/javascript;base64,' + Buffer.from(factory).toString('base64'))).make
  const m = make(null, modelOption, () => "x")
  for (const kind of transcript.kinds) assert.equal(m.titleOf(kind),modelOption(kind))
  assert.equal(m.modelFile("base","silero_vad.onnx",false),true)
  assert.equal(m.modelFile("small","silero_vad.onnx",false),false)
  assert.equal(m.builtIn('sensevoice'), true); assert.equal(m.builtIn('parakeet-v2'), true)
  for (const k of ['base','small','parakeet-ultra','firered-ctc','qwen3-06','x90-v2']) assert.equal(m.builtIn(k), false)
  assert.deepEqual(m.modelOrder.slice(0,2), ['sensevoice','parakeet-v2'])
  assert.equal(m.sizeOf('sensevoice'), 237431441); assert.equal(m.sizeOf('parakeet-v2'), 661329245)
  assert.match(m.modelSourceHint(), /GitHub/); assert.match(m.modelSourceHint(), /[.]sjmodel/)
  assert.match(m.deletionBlock({installed:['sensevoice'],items:[]}, 'sensevoice'), /不可删除/)
  assert.match(m.deletionBlock({installed:['parakeet-v2'],items:[]}, 'parakeet-v2'), /不可删除/)
  assert.match(m.deletionBlock({installed:['sensevoice','small'],items:[{state:'ready',actual:'small',model:'auto'}]}, 'small'), /未完成/)
  assert.equal(m.deletionBlock({installed:['sensevoice','small'],items:[]}, 'small'), '')
  console.log('PASS model catalog: built-in SenseVoice/Parakeet V2, optional imports and removal guards')
}

// Legal documents and privacy hosting modes.
{
  const raw = p => readFileSync(resolve(root, p), 'utf8')
  const local = raw('entry/src/main/ets/core/Privacy.ets')
  const hosted = raw('scripts/hosted/HostedPrivacy.ets')
  const build = raw('scripts/build.ps1')
  const gate = raw("scripts/hosted/PrivacyStart.ets")
  const ability = raw("entry/src/main/ets/entryability/EntryAbility.ets")
  assert.ok(ability.includes("stage.loadContent(startPage)"))
  assert.ok(local.includes("startPage: string = 'pages/Index'"))
  assert.ok(hosted.includes("startPage: string = 'pages/PrivacyStart'"))
  assert.match(gate, /usual[.]event[.]PRIVACY_STATE_CHANGED/)
  assert.match(gate, /commonEventManager[.]unsubscribe/)
  assert.doesNotMatch(gate + hosted, /requestAppPrivacyConsent|AlertDialog|CustomDialog|libscribe[.]so|library[.]init/)
  assert.ok(gate.indexOf("if (!hasPrivacyConsent())") >= 0 && gate.indexOf("if (!hasPrivacyConsent())") < gate.indexOf("replaceUrl"))
  assert.doesNotMatch(raw("entry/src/main/module.json5"), /appgallery_privacy_/)
  assert.ok(build.includes("if ($Mode -eq 'debug')") && build.includes("appgallery_privacy_hosted"))
  const gateBody = stripTypeScriptTypes([
    "export function check(privacyManager) {",
    hosted.replace(/^import .*$/gm, "").replace(/^export /gm, ""),
    "return hasPrivacyConsent() }"
  ].join("\n"))
  const {check} = await import("data:text/javascript;base64,"+Buffer.from(gateBody).toString("base64"))
  const manager = {AppPrivacyType:{PRIVACY_AGREEMENT:1},AppPrivacyResultType:{FULL_MODE_AGREED:1}}
  const policy = {type:1,result:1}, terms = {type:2,result:1}
  for (const rows of [[], [terms], [{type:1,result:0}], [{type:1,result:2}], [policy,{type:2,result:0}], [policy,{type:2,result:2}]]) {
    assert.equal(check({...manager,getAppPrivacyResult:()=>rows}), false)
  }
  assert.equal(check({...manager,getAppPrivacyResult(){throw Error("1006700003")}}),false)
  assert.equal(check({...manager,getAppPrivacyResult:()=>[policy,terms]}),true)
  assert.equal(check({...manager,getAppPrivacyResult:()=>[policy]}),true)
  const agreement = raw('entry/src/main/resources/rawfile/agreement.txt')
  const privacy = raw('entry/src/main/resources/rawfile/privacy.txt')
  assert.match(local, /agreement\.txt/)
  assert.doesNotMatch(local, /privacyManager/)
  assert.match(privacy, /隐私政策/)
  assert.match(privacy, /不将你的音视频、字幕或转写任务上传/)
  assert.match(agreement, /最终用户协议及服务政策/)
  assert.match(agreement, /系统展示标准化的隐私声明与用户协议弹窗/)
  assert.match(agreement, /GitHub Releases/)
  assert.match(agreement, /MIT License/)
  assert.match(hosted, /privacyManager\.getAppPrivacyMgmtInfo\(\)/)
  assert.match(hosted, /AppPrivacyMgmtType\.FULL_MODE/)
  assert.match(hosted, /PRIVACY_STATEMENT_LINK/)
  assert.match(hosted, /USER_AGREEMENT_LINK/)
  assert.match(hosted, /ctx\.openLink\(target\)/)
  assert.doesNotMatch(hosted, /getRawFileContent|privacy\.txt|agreement\.txt/)
  assert.match(build, /HostedPrivacy/)
  assert.match(build, /HostedPrivacy\.ets/)
  assert.match(build, /agreement\.txt/)
  assert.match(build, /privacy\.txt/)
  assert.ok(!existsSync(resolve(root, 'entry/src/main/resources/rawfile/usage.txt')))
  console.log('PASS legal documents: local EULA + privacy, hosted privacyManager links, dual build modes')
}
