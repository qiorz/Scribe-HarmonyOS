import native, { AudioTrack, Cue, FileInfo, Chunk } from 'libscribe.so'
import { fileIo as fs, statfs, fileUri, picker } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'
import { audio } from '@kit.AudioKit'
import { util } from '@kit.ArkTS'
import { onlineNpu, projection } from './Projection'
import { Task, choose, selectTrack, preferredTrack, commit, documents, kinds, normalizeTaskLanguage } from './Transcript'
import { expectedContainer, mediaFilter } from './MediaFormats'

interface NativeError extends Error { code?: string }

export function explain(cause: Object): string {
  return (cause as Error).message || '操作未完成，请重试'
}

export function writeFile(path: string, data: string, create: boolean): void {
  const file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | (create ? fs.OpenMode.CREATE | fs.OpenMode.TRUNC : 0))
  try {
    if (!create && fs.statSync(file.fd).size > 0) throw new Error('拒绝覆盖已有内容')
    const bytes = new util.TextEncoder().encodeInto(data)
    if (bytes.byteLength !== fs.writeSync(file.fd, bytes.buffer as ArrayBuffer)) {
      throw new Error('空间不足或写入中断')
    }
    fs.fsyncSync(file.fd)
  } finally { fs.closeSync(file) }
}

class AudioSource {
  file: fs.File
  track: number
  replay: boolean
  constructor(file: fs.File, track: number, replay: boolean) {
    this.file = file; this.track = track; this.replay = replay
  }
}

export class Playback {
  taskId: string = ''
  cue: number = -1
  track: number = -1
  elapsed: number = 0
  duration: number = 0

  constructor(id: string = '', cue: number = -1, track: number = -1, elapsed: number = 0, duration: number = 0) {
    this.taskId = id
    this.cue = cue
    this.track = track
    this.elapsed = elapsed
    this.duration = duration
  }
}

export class Library {
  items: Task[] = []
  installed: string[] = []
  root: string = ''
  validationDir: string = ''
  info: string = ''
  device: string = ''
  error: string = ''
  working: boolean = false
  paused: boolean = false
  importing: boolean = false
  initialized: boolean = false
  debug: boolean = false
  threads: number = 4
  // Opt in for this process only. A driver failure also disarms later queue entries.
  useX90: boolean = false
  x90Device: boolean = false
  canUseX90(): boolean {
    return this.x90Device && this.installed.includes('parakeet-v2') && this.installed.includes('x90-v2')
  }
  selectX90(enabled: boolean): void {
    if (this.working || this.importing) return
    this.useX90 = enabled && this.canUseX90()
    this.info = this.useX90 ? 'Parakeet V2 已启用 X90A 实验模式' : '当前使用 CPU'
    this.onChange()
  }
  private replayDir: string = ''
  audioMode: string = 'keep'
  private settingsPath(): string { return this.context.filesDir + '/audio-mode' }
  setAudioMode(mode: string): void {
    if (this.working || this.importing || !['keep', 'finish', 'temporary'].includes(mode)) return
    const p = this.settingsPath()
    writeFile(p + '.part', mode, true)
    fs.renameSync(p + '.part', p)
    this.audioMode = mode
    this.onChange()
  }
  private replayPath(t: Task): string {
    if (!this.replayDir || !/^[0-9-]+$/.test(t.id)) throw new Error('回听目录无效')
    return this.replayDir + '/' + t.id + '.wav'
  }
  hasReplay(t: Task): boolean {
    return !!t.replayFingerprint && t.replayTrack === t.track && t.track >= 0
  }
  private discardReplay(t: Task): void {
    if (this.replayDir) {
      const path = this.replayPath(t)
      if (fs.accessSync(path)) fs.unlinkSync(path)
    }
    t.replayFingerprint = undefined; t.replayTrack = undefined; t.replayBytes = undefined
  }
  clearReplay(t: Task): void {
    if (this.working || this.importing || !this.items.includes(t)) throw new Error('请先暂停任务')
    this.discardReplay(t)
    t.audioMode = 'temporary'
    this.save(t)
  }
  private async prepareReplay(t: Task): Promise<void> {
    if (!this.replayDir || t.track < 0 || t.audioMode === 'temporary' || this.hasReplay(t) ||
      (t.state === 'done' && t.audioMode === 'finish')) return
    const path = this.replayPath(t)
    const tmp = path + '.part.wav'
    const track = t.track
    try {
      this.info = '正在保存本地回听音频 · ' + t.name
      this.onChange()
      const free = await statfs.getFreeSize(this.replayDir)
      if (free < Math.max(t.duration, 0) * 32 + 64 * 1024 * 1024) throw new Error('剩余空间不足')
      const input = await this.open(t)
      try {
        if ((await native.inspectFile(input.fd)).fingerprint !== t.fingerprint) throw new Error('原文件已更改')
        await native.cacheAudio(input.fd, track, tmp)
      } finally { fs.closeSync(input) }
      const file = await fs.open(tmp, fs.OpenMode.READ_ONLY)
      let meta: FileInfo
      try { meta = await native.inspectFile(file.fd) } finally { fs.closeSync(file) }
      if (meta.tracks.length !== 1 || meta.tracks[0].index !== 0 || t.track !== track) throw new Error('音轨校验失败')
      const size = fs.statSync(tmp).size
      fs.renameSync(tmp, path)
      t.replayFingerprint = meta.fingerprint; t.replayTrack = track; t.replayBytes = size
      this.info = '回听音频已保存在本机'
    } catch (err) {
      this.info = '当前仅临时访问原件'
      this.error = '未能保存回听音频：' + explain(err) + '。仍可临时使用，重新打开时请关联原文件。'
    } finally {
      try { if (fs.accessSync(tmp)) fs.unlinkSync(tmp) } catch {}
    }
  }
  async switchTrack(t: Task, index: number): Promise<void> {
    if (this.importing || this.working || t.cursor > 0 || !this.items.includes(t)) throw new Error('当前不能更换音轨')
    if (index === t.track) return
    if (!t.tracks.some((a: AudioTrack) => a.index === index)) throw new Error('所选音轨无效')
    this.importing = true
    try {
      this.onChange()
      await this.stop()
      const file = await this.open(t)
      try {
        if ((await native.inspectFile(file.fd)).fingerprint !== t.fingerprint) throw new Error('请重新关联原文件')
      } finally { fs.closeSync(file) }
      this.discardReplay(t)
      selectTrack(t, index)
      this.save(t)
      await this.prepareReplay(t)
      this.save(t)
    } finally { this.importing = false; this.onChange() }
  }
  private async replayFile(t: Task): Promise<fs.File> {
    const file = await fs.open(this.replayPath(t), fs.OpenMode.READ_ONLY)
    try {
      const src = await native.inspectFile(file.fd)
      if (src.fingerprint !== t.replayFingerprint) throw new Error('回听音频已损坏，请重新关联原文件')
      return file
    } catch (e) { fs.closeSync(file); throw e as Error }
  }
  private ctx?: common.UIAbilityContext
  private player?: audio.AudioRenderer
  private playId: number = 0
  private playTimer: number = -1
  onPlayback: (state: Playback) => void = () => {}
  private nextId: number = 0
  onChange: () => void = () => {}

  private async ensureBuiltin(context: common.UIAbilityContext, kind: string): Promise<void> {
    if (this.installed.includes(kind)) return
    const name = kind + '.sjmodel'
    const raw = await context.resourceManager.getRawFd(name)
    try {
      // VAD may only need a checksum read. Do not lock out existing tasks on low storage.
      if (kind !== 'vad' && await statfs.getFreeSize(context.filesDir) < raw.length + 64 * 1024 * 1024) {
        throw new Error('可用空间不足，请清理存储后重启应用')
      }
      const installed = await native.install(raw.fd, raw.offset, raw.length, this.root)
      if (installed !== kind) throw new Error('内置模型与清单不符')
    } finally { await context.resourceManager.closeRawFd(name) }
    // VAD is verified on each launch and deliberately absent from the user model list.
    if (kind === 'vad') return
    this.installed = native.models(this.root)
    if (!this.installed.includes(kind)) throw new Error('内置模型未能通过校验')
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.ctx = context
    this.debug = context.applicationInfo.debug
    if (context.applicationInfo.debug) {
      this.validationDir = context.getApplicationContext().filesDir + '/validation'
      if (!fs.accessSync(this.validationDir)) fs.mkdirSync(this.validationDir, true)
    }
    this.info = '正在校验内置模型…'
    this.device = native.probe()
    try {
      const accelerator = onlineNpu().deviceName()
      this.device += ' · MindSpore Lite：' + accelerator
      this.x90Device = accelerator === 'NPU_ohos.boot.hardware.KirinX90A_v2_0'
    } catch {}
    this.replayDir = context.filesDir + '/replay'
    if (!fs.accessSync(this.replayDir)) fs.mkdirSync(this.replayDir, true)
    const folderInfo = await fs.lstat(this.replayDir)
    if (!folderInfo.isDirectory() || folderInfo.isSymbolicLink()) throw new Error('无效的回听目录')
    if (fs.accessSync(this.settingsPath())) {
      const mode = fs.readTextSync(this.settingsPath())
      if (['keep', 'finish', 'temporary'].includes(mode)) this.audioMode = mode
    }
    const folder = context.filesDir + '/tasks'
    if (!fs.accessSync(folder)) fs.mkdirSync(folder, true)
    const loaded: Task[] = []
    for (const name of fs.listFileSync(folder).sort()) {
      if (!/^[0-9-]+[.]json$/.test(name)) continue
      try {
        const t = JSON.parse(fs.readTextSync(folder + '/' + name)) as Task
        if (t.id + '.json' !== name || typeof t.uri !== 'string' || typeof t.name !== 'string' ||
          !Array.isArray(t.cues) || !Array.isArray(t.tracks) || !Number.isSafeInteger(t.cursor) || t.cursor < 0 ||
          !t.cues.every((c: Cue) => typeof c.text === 'string' && Number.isFinite(c.startMs) && Number.isFinite(c.endMs)) ||
          (t.track >= 0 && !t.tracks.some((a: AudioTrack) => a.index === t.track))) throw new Error('不完整')
        if (t.state === 'running') t.state = 'ready'
        normalizeTaskLanguage(t)
        if (!t.audioMode) t.audioMode = 'temporary'
        if (t.replayFingerprint && !fs.accessSync(this.replayPath(t))) {
          t.replayFingerprint = undefined; t.replayBytes = undefined; t.replayTrack = undefined
        }
        loaded.push(t)
      } catch { this.error = '部分记录无法加载，已保留原始记录' }
    }
    // Only app-generated filenames; never touch unknown records or a pending transcript save.
    for (const name of fs.listFileSync(this.replayDir)) {
      const match = /^([0-9]+-[0-9]+)[.]wav([.]part[.]wav)?$/.exec(name)
      if (!match) continue
      const record = folder + '/' + match[1] + '.json'
      try {
        if (match[2] || (!fs.accessSync(record) && !fs.accessSync(record + '.part'))) {
          fs.unlinkSync(this.replayDir + '/' + name)
        }
      } catch { this.error = '有未完成的回听副本无法清理' }
    }
    for (const item of loaded) {
      if (item.state === 'done' && item.audioMode === 'finish' && this.hasReplay(item)) {
        try { this.discardReplay(item) } catch { this.error = '自动清理回听音频失败，请手动移除' }
      }
    }
    this.items = loaded
    this.onChange()
    await this.prepareModels(context, context.filesDir + '/models')
    this.initialized = true
    this.info = '本地处理 · 文件不上传'
    this.onChange()
  }

  async prepareModels(context: common.UIAbilityContext, root: string): Promise<void> {
    this.root = root
    this.installed = native.models(this.root)
    await this.ensureBuiltin(context, 'vad')
    await this.ensureBuiltin(context, 'sensevoice')
    try { await this.ensureBuiltin(context, 'parakeet-v2') } catch (err) {
      // A failed upgrade must not prevent access to existing tasks or SenseVoice.
      this.error = (this.error ? this.error + '\n' : '') + '内置 Parakeet V2 未就绪，英语识别可能不可用：' + explain(err)
    }
  }

  get context(): common.UIAbilityContext {
    if (!this.ctx) throw new Error('应用尚未就绪')
    return this.ctx
  }

  private path(t: Task): string {
    return this.context.filesDir + '/tasks/' + t.id + '.json'
  }

  save(t: Task): void {
    const path = this.path(t)
    writeFile(path + '.part', JSON.stringify(t), true)
    fs.renameSync(path + '.part', path)
    this.onChange()
  }

  remove(t: Task): void {
    if (t.state === 'running' || this.importing) throw new Error('请先暂停任务')
    this.discardReplay(t)
    if (fs.accessSync(this.path(t))) fs.unlinkSync(this.path(t))
    this.items = this.items.filter((a: Task) => a.id !== t.id)
    this.onChange()
  }

  async open(t: Task): Promise<fs.File> {
    try { return await fs.open(t.uri, fs.OpenMode.READ_ONLY) }
    catch { throw new Error('临时访问已失效，请点「重新关联」选择原文件') }
  }
  private async source(t: Task, preferReplay: boolean): Promise<AudioSource> {
    if (preferReplay && this.hasReplay(t)) {
      try { return new AudioSource(await this.replayFile(t), 0, true) } catch {}
    }
    try { return new AudioSource(await this.open(t), t.track, false) } catch (err) {
      if (!preferReplay && this.hasReplay(t)) {
        try { return new AudioSource(await this.replayFile(t), 0, true) } catch {}
      }
      throw err as Error
    }
  }

  async add(uri: string, replace?: Task): Promise<Task> {
    const name = uri.startsWith('file://') ? new fileUri.FileUri(uri).name : uri.slice(uri.lastIndexOf('/') + 1)
    const expected = expectedContainer(name)
    const file = await fs.open(uri, fs.OpenMode.READ_ONLY)
    let source: FileInfo
    try { source = await native.inspectFile(file.fd) } finally { fs.closeSync(file) }
    if (source.container !== expected) throw new Error('文件内容与后缀不符，请选择原文件或转换格式后重试')
    if (!source.tracks.length) throw new Error('没有可解码的音轨，请检查文件或转为 PCM WAV 后重试')
    if (replace && replace.fingerprint !== source.fingerprint) {
      throw new Error('文件内容与原任务不一致，请重新选择')
    }
    const t = replace ?? new Task()
    if (!replace) {
      t.wordTarget = 10
      do {
        t.id = `${Date.now()}-${(this.nextId++).toString().padStart(4, '0')}`
      } while (this.replayDir && (fs.accessSync(this.path(t)) || fs.accessSync(this.path(t) + '.part') || fs.accessSync(this.replayPath(t))))
      t.name = name
      t.fingerprint = source.fingerprint
      t.tracks = source.tracks
      selectTrack(t, preferredTrack(t.tracks))
    } else if (t.state === 'error') {
      t.state = 'ready'
      t.error = ''
    }
    if (replace && this.hasReplay(t)) {
      try { fs.closeSync(await this.replayFile(t)) } catch { this.discardReplay(t) }
    }
    t.uri = uri
    if (!replace || !this.hasReplay(t)) t.audioMode = this.audioMode
    if (this.replayDir) await this.prepareReplay(t)
    try { this.save(t) } catch (err) {
      if (!replace && this.hasReplay(t)) this.discardReplay(t)
      throw err as Error
    }
    if (!replace) this.items.push(t)
    this.onChange()
    return t
  }

  async pick(replace?: Task): Promise<string> {
    if (this.working || this.importing) throw new Error('请先暂停队列或等待导入结束')
    this.importing = true
    this.onChange()
    try { return await this.pickFiles(replace) }
    finally { this.importing = false; this.onChange() }
  }
  private async pickFiles(replace?: Task): Promise<string> {
    const options = new picker.DocumentSelectOptions()
    options.maxSelectNumber = replace ? 1 : 100
    options.fileSuffixFilters = [mediaFilter]
    const list = await new picker.DocumentViewPicker(this.context).select(options)
    if (list.length) this.error = ''
    let last = ''
    const failed: string[] = []
    for (let i = 0; i < list.length; i++) {
      try { last = (await this.add(list[i], replace)).id }
      catch (e) { failed.push(`第 ${i + 1} 个文件：` + explain(e)) }
    }
    if (failed.length) this.error = failed.join('；')
    return last
  }

  async importPacks(): Promise<void> {
    if (this.importing || this.working) return
    this.importing = true
    this.onChange()
    try {
      const opt = new picker.DocumentSelectOptions()
      opt.fileSuffixFilters = ['声笺离线模型|.sjmodel']
      opt.maxSelectNumber = 8
      const list = await new picker.DocumentViewPicker(this.context).select(opt)
      if (!list.length) return
      this.error = ''
      const failures: string[] = []
      let completed = 0
      for (const file of list) {
        let name = `第 ${completed + failures.length + 1} 个模型包`
        try {
          name = new fileUri.FileUri(file).name || name
          if (!name.toLowerCase().endsWith('.sjmodel')) throw new Error('请选择 .sjmodel 离线模型包')
          this.info = '校验并安装 ' + name
          this.onChange()
          await this.loadPack(file)
          completed++
        } catch (e) {
          failures.push(name + '：' + explain(e))
        }
      }
      this.info = `本地模型包：${completed}/${list.length} 已通过校验`
      this.error = failures.join('；')
    } finally { this.importing = false; this.onChange() }
  }

  async testAccel(): Promise<string> {
    return projection(await this.context.resourceManager.getRawFileContent('projection.ms'))
  }

  async loadPack(uri: string): Promise<void> {
    const src = await fs.open(uri, fs.OpenMode.READ_ONLY)
    try {
      const bytes = fs.statSync(src.fd).size
      if (bytes > 0 && await statfs.getFreeSize(this.root) < bytes + 64 * 1024 * 1024) throw new Error('没有足够的模型安装空间')
      await native.install(src.fd, 0, 0, this.root)
    }
    finally { fs.closeSync(src); this.installed = native.models(this.root) }
  }

  async process(t: Task): Promise<void> {
    normalizeTaskLanguage(t)
    t.state = 'running'
    t.error = ''
    if (!t.actual) {
      t.actual = t.model === 'auto' ? choose(t.language, this.installed) : t.model
    }
    if (!kinds.includes(t.actual) || !this.installed.includes(t.actual)) {
      throw new Error('请先在模型中心安装所选模型')
    }
    this.save(t)
    const input = await this.source(t, false)
    const file = input.file
    try {
      const src = await native.inspectFile(file.fd)
      if (src.fingerprint !== (input.replay ? t.replayFingerprint : t.fingerprint)) throw new Error('原文件内容已改变，请重新关联')
      const retryV2 = t.actual === 'parakeet-v2' && t.v2Retry === true
      const experimental = !retryV2 && this.useX90 && this.canUseX90() && t.actual === 'parakeet-v2'
      if (experimental) {
        this.info = 'X90A · 首窗加载约 25 秒，短音频建议使用 CPU'
      } else {
        this.info = retryV2 ? t.fallback : '本地处理 · CPU'
      }
      this.onChange()
      while (!this.paused) {
        const begin = Date.now()
        const accelerated = experimental && this.useX90
        const route = accelerated ? 'x90-v2' : t.actual
        let block: Chunk
        try {
          block = await native.recognize(file.fd, input.track, t.cursor, this.root, route, t.language, this.threads)
        } catch (e) {
          // Changing recognizers cannot repair a failed media read or decode.
          if ((e as NativeError).code === 'SCRIBE_MEDIA') throw e as Error
          if (accelerated) {
            // No cursor advance on a native error. Release before allocating the V2 CPU encoder.
            this.useX90 = false
            t.v2Retry = true
            t.elapsed += Date.now() - begin
            t.fallback = 'X90A 未完成，原窗口改用 Parakeet V2 CPU：' + explain(e)
            this.info = t.fallback
            this.save(t)
            await native.release()
            continue
          }
          if (experimental || retryV2 || t.x90Used || t.actual === 'base' || t.actual === 'sensevoice' || !this.installed.includes('base')) throw e as Error
          t.fallback = t.actual + ' 失败，当前片段改用 Whisper Base：' + explain(e)
          t.actual = 'base'
          this.save(t)
          await native.release()
          continue
        }
        // Storage or layout errors must not trigger a second decode of the window.
        commit(t, block, Date.now() - begin)
        if (accelerated) {
          t.x90Used = true
          this.info = 'Parakeet V2 · X90A NPU 实验'
        } else {
          t.cpuUsed = true
        }
        this.save(t)
        if (t.state === 'done') {
          if (t.audioMode === 'finish' && this.hasReplay(t)) {
            try { this.discardReplay(t); this.save(t) }
            catch { this.error = '字幕已保存，自动清理回听音频失败，请手动清理' }
          }
          return
        }
      }
      t.state = 'ready'
      this.save(t)
    } finally { fs.closeSync(file) }
  }

  async run(): Promise<void> {
    if (this.working || this.importing || !this.initialized) return
    this.working = true
    this.paused = false
    this.error = ''
    this.onChange()
    try {
      while (!this.paused) {
        const t = this.items.find((v: Task) => v.state === 'ready')
        if (!t) break
        try { await this.process(t) } catch (e) {
          t.error = explain(e); t.state = 'error'
          try { this.save(t) } catch { throw new Error('无法保存进度，队列已停止。请先导出已有文字并检查空间。') }
        }
      }
    } finally {
      this.working = false
      this.onChange()
      await native.release()
    }
  }

  async exportBatch(selection: Task[]): Promise<void> {
    const docs = documents(selection)
    if (!docs.length) throw new Error('没有可导出的文字')
    const opt = new picker.DocumentSaveOptions()
    opt.newFileNames = docs.map((d) => d.name)
    const urls = await new picker.DocumentViewPicker(this.context).save(opt)
    if (!urls.length) return
    if (urls.length !== docs.length) throw new Error('保存数量不一致，未写入；请分批导出')
    if (urls.some((url: string, i: number) => !new fileUri.FileUri(url).name.toLowerCase().endsWith(docs[i].name.slice(-4)))) {
      throw new Error('保存文件的格式或顺序与请求不符，未写入')
    }
    const failed: string[] = []
    for (let i = 0; i < docs.length; i++) {
      try { writeFile(urls[i], docs[i].content, false) }
      catch { failed.push(docs[i].name) }
    }
    if (failed.length) throw new Error('以下文件未写入：' + failed.join('、'))
    this.info = `已导出 ${docs.length} 个文件`
    this.onChange()
  }

  private async releasePlayer(): Promise<void> {
    if (this.playTimer !== -1) {
      clearInterval(this.playTimer)
      this.playTimer = -1
    }
    const old = this.player
    this.player = undefined
    if (old) await old.release()
  }

  async stop(): Promise<void> {
    this.playId++
    this.onPlayback(new Playback())
    await this.releasePlayer()
  }

  // Check capabilities before opening the file; allocate the renderer only after decoding.
  private rendererFactory(): () => Promise<audio.AudioRenderer> {
    if (canIUse('SystemCapability.Multimedia.Audio.Core') && canIUse('SystemCapability.Multimedia.Audio.Renderer')) {
      return () => audio.createAudioRenderer({
        streamInfo: { samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000, channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE, encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW },
        rendererInfo: { usage: audio.StreamUsage.STREAM_USAGE_AUDIOBOOK, rendererFlags: 0 }
      })
    }
    throw new Error('当前设备不支持音频回听，仍可转写、校对和导出字幕')
  }

  async listen(t: Task, index: number, from: number, to: number, cue: number = -1): Promise<void> {
    const createRenderer = this.rendererFactory()
    // Claim the request before any await: rapid taps must not share a generation.
    const serial = ++this.playId
    this.onPlayback(new Playback(t.id, cue, index))
    try {
      await this.releasePlayer()
      if (serial !== this.playId) return
      const source = await this.source(t, true)
      let data: ArrayBuffer
      try {
        if (serial !== this.playId) return
        data = await native.preview(source.file.fd, source.replay ? 0 : index, from, to)
      } finally { fs.closeSync(source.file) }
      if (serial !== this.playId) return
      if (!data.byteLength) throw new Error('该区间没有可试听的音频')
      const player = await createRenderer()
      if (serial !== this.playId) { await player.release(); return }
      this.player = player
      const bytes = new Uint8Array(data)
      const duration = Math.ceil(bytes.length / 32)
      let offset = 0
      player.on('writeData', (target: ArrayBuffer) => {
        const output = new Uint8Array(target)
        output.fill(0)
        if (serial !== this.playId || offset >= bytes.length) return
        output.set(bytes.subarray(offset, offset + output.length))
        offset += output.length
      })
      await player.start()
      if (serial !== this.playId) return
      const started = Date.now()
      let position = 0
      this.onPlayback(new Playback(t.id, cue, index, 0, duration))
      this.playTimer = setInterval(() => {
        if (serial !== this.playId) return
        const wall = Date.now() - started
        // framePos counts rendered frames, not frames queued in writeData.
        let ms = wall
        try { ms = Math.floor(player.getAudioTimestampInfoSync().framePos / 16) } catch {}
        position = Math.min(duration, Math.max(position, ms))
        if (position >= duration || wall > duration + 1500) {
          this.stop().catch(() => {})
          return
        }
        this.onPlayback(new Playback(t.id, cue, index, position, duration))
      }, 80)
    } catch (e) {
      if (serial !== this.playId) return
      await this.stop().catch(() => {})
      throw e as Error
    }
  }
}
