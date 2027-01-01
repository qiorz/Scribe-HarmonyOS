import { util } from '@kit.ArkTS'
import { privacyLabel, usageLabel, viewDocument } from '../core/Privacy'
import { modelOrder, titleOf, modelHint, modelSourceHint, builtIn, deletionBlock, removeModel } from '../core/ModelCenter'
import { githubModelsUrl } from '../core/Links'
import { common } from '@kit.AbilityKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { AudioTrack } from 'libscribe.so'
import { Library, Playback, explain } from '../core/Library'
import { DiskUsage, formatBytes } from '../core/Storage'
import { balance, wrap, editRow, Subtitle } from '../core/Layout'
import { requested, validate } from '../core/Validation'
import { Task, kinds, modelName, modelOption, selectLanguage, selectModel, langs, langNames, clock, choose, rowsFor, wordTargets } from '../core/Transcript'
import { mediaHint } from '../core/MediaFormats'

const ink: string = '#17353D'
const muted: string = '#56717A'
const green: string = '#006E62'
const pale: string = '#E3F4EF'
const canvas: string = '#F2F6F6'
const white: string = '#FFFFFF'
const warning: string = '#A94A14'
const splitWidth: number = 860

class View {
  audioMode: string = 'keep'
  installed: string[] = []
  x90Device: boolean = false
  x90: boolean = false
  x90Ready: boolean = false
  jobs: Task[] = []
  current: Task = new Task()
  available: string[] = []
  ready: boolean = false
  working: boolean = false
  importing: boolean = false
  paused: boolean = false
  debug: boolean = false
  info: string = ''
  error: string = ''
  device: string = ''
  constructor(store: Library, id: string) {
    this.audioMode = store.audioMode
    this.installed = store.installed.slice()
    this.x90Device = store.x90Device
    this.x90 = store.useX90
    this.x90Ready = store.canUseX90()
    this.jobs = store.items.slice()
    this.current = this.jobs.find((t: Task) => t.id === id) ?? this.jobs[0] ?? new Task()
    this.available = store.installed.filter((kind: string) => kinds.includes(kind))
    this.ready = store.initialized
    this.working = store.working
    this.paused = store.paused
    this.importing = store.importing
    this.debug = store.debug
    this.info = store.info
    this.error = store.error
    this.device = store.device
  }
}

function stateLabel(t: Task): string {
  if (t.state === 'track') return '待选音轨'
  if (t.state === 'error') return '待处理'
  if (t.state === 'running') return '转写中'
  if (t.state === 'done') return t.cues.length ? '已完成' : '未检出人声'
  return t.cursor ? '可续转' : '准备就绪'
}

function trackName(a: AudioTrack): string {
  return `音轨 ${a.index}  ·  ${a.language || '未知'}  ·  ${a.codec.toUpperCase()}  ${a.title}`
}

function previewTime(ms: number): string {
  return clock(ms, true).slice(3, 10).replace(',', '.')
}

const library: Library = new Library()

@Extend(Button) function actionStyle(primary: boolean, enabled: boolean) {
  .fontSize(14).fontWeight(FontWeight.Medium)
  .fontColor(primary ? white : green).backgroundColor(primary ? green : pale)
  .height(38).padding({ left: 16, right: 16 }).borderRadius(12).enabled(enabled).opacity(enabled ? 1 : 0.45)
}

@Entry
@Component
struct Index {
  @State private view: View = new View(library, '')
  @State private subtitles: Subtitle[] = []
  @State private playback: Playback = new Playback()
  @State private activeCue: number = -1
  @State private tab: string = '工作台'
  @State private marked: string[] = []
  @State private editing: number = -1
  @State private draft: string = ''
  @State private result: string = ''
  @State private testing: boolean = false
  @State private viewport: number = 1200
  @State private windowHeight: number = 800
  @State private exporting: boolean = false
  @State private detail: boolean = false
  @State private storageSummary: string = '正在统计…'
  @State private storageBusy: boolean = false
  @State private storageNote: string = ''
  @State private cacheCount: number = 0
  private usage?: DiskUsage
  private selectedId: string = ''
  @State private licenseOpen: boolean = false
  @State private licenses: string[] = []
  @State private documentBusy: boolean = false
  @State private showingPolicy: boolean = true
  @State private documentText: string = ''
  @State private documentFailed: boolean = false
  private async toggleDocument(policy: boolean): Promise<void> {
    if (this.documentBusy) return
    const collapse = this.showingPolicy === policy && !!this.documentText
    this.documentText = ''
    this.documentFailed = false
    if (collapse) return
    this.showingPolicy = policy
    this.documentBusy = true
    try {
      this.documentText = await viewDocument(this.getUIContext().getHostContext() as common.UIAbilityContext, policy)
    } catch {
      this.documentFailed = true
    } finally {
      this.documentBusy = false
    }
  }
  private loadNotices(): void {
    this.licenseOpen = !this.licenseOpen
    if (!this.licenseOpen || this.licenses.length) return
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
    ctx.resourceManager.getRawFileContent('notices.txt').then((data: Uint8Array) => {
      const text = util.TextDecoder.create('utf-8').decodeToString(data)
      const pages: string[] = []
      let page = ''
      for (const line of text.split('\n')) {
        page += line + '\n'
        if (page.length >= 4000) { pages.push(page); page = '' }
      }
      if (page) pages.push(page)
      this.licenses = pages
    }).catch(() => { this.licenses = ['暂时无法读取许可文本'] })
  }
  private async importLocalModels(): Promise<void> {
    if (!this.view.ready || this.testing || library.working || library.importing) return
    await library.importPacks()
  }
  private openModels(): void {
    if (this.testing || library.working || library.importing) return
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
    ctx.openLink(githubModelsUrl).catch((e: Error) => this.fail(e))
  }
  private confirmRemove(kind: string): void {
    const reason = deletionBlock(library, kind)
    if (reason) { this.fail(new Error(reason)); return }
    this.getUIContext().showAlertDialog({
      title: '移除 ' + titleOf(kind) + '？',
      message: '仅删除本地模型副本，保留字幕、回听和原件。需要时可从 GitHub 重新下载并导入。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '移除', fontColor: warning, action: () => {
        if (!this.testing) removeModel(library, kind).catch((e: Error) => this.fail(e))
      } }
    })
  }
  private confirmReplay(t: Task): void {
    this.getUIContext().showAlertDialog({
      title: '移除本地回听音频？',
      message: '仅清理此任务的音频副本，保留字幕和原文件。授权失效后，回听和续转需要重新关联原文件。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '移除', fontColor: warning, action: () => {
        try { this.stopAudio(); library.clearReplay(t) } catch (err) { this.fail(err) }
      } }
    })
  }

  private refresh(): void {
    const wasBusy = !this.view.ready || this.view.working || this.view.importing
    this.view = new View(library, this.selectedId)
    if (wasBusy && this.tab === '模型与设备') this.updateStorage()
    // ArkUI V1 does not observe pushes to the nested, mutable Task.cues array.
    const rows = rowsFor(this.view.current)
    const active = this.activeCue
    if (active >= 0 && (rows[active]?.startMs !== this.subtitles[active]?.startMs ||
      rows[active]?.endMs !== this.subtitles[active]?.endMs)) this.stopAudio()
    this.subtitles = rows
  }
  private stopAudio(): void {
    library.stop().catch((e: Error) => this.fail(e))
  }
  private leaveDetail(): void {
    this.stopAudio()
    this.detail = false
  }
  private listen(t: Task, cue: number, begin: number, end: number): void {
    if (this.playback.taskId === t.id && this.playback.cue === cue) {
      this.stopAudio()
      return
    }
    library.listen(t, t.track, begin, end, cue).catch((e: Error) => this.fail(e))
  }
  private fail(err: Object): void {
    library.error = explain(err)
    this.refresh()
  }
  aboutToAppear(): void {
    library.onChange = () => this.refresh()
    library.onPlayback = (current: Playback) => {
      this.playback = current
      this.activeCue = current.cue
    }
    if (library.initialized) { this.refresh(); return }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
    library.init(ctx).then(() => {
      if (ctx.applicationInfo.debug && requested(library)) this.runSuite()
    }).catch((err: Error) => this.fail(err))
  }
  private runSuite(): void {
    if (this.testing) return
    this.tab = '模型与设备'
    this.testing = true
    validate(library, (s: string) => { this.result = s }).then((s: string) => { this.result = s })
      .catch((e: Error) => { this.result = explain(e) }).finally(() => { this.testing = false })
  }
  aboutToDisappear(): void {
    library.onChange = () => {}
    library.stop().catch(() => {})
    library.onPlayback = () => {}
  }
  private focus(id: string): void {
    if (this.editing >= 0) { this.fail(new Error('请先保存或取消当前编辑')); return }
    this.selectedId = id
    this.editing = -1
    this.detail = true
    this.tab = '工作台'
    library.stop().catch(() => {})
    this.refresh()
  }
  private persist(t: Task): void {
    try { library.save(t) } catch (err) { this.fail(err) }
  }
  private pick(replace?: Task): void {
    library.error = ''
    library.pick(replace).then((id: string) => {
      if (id) this.focus(id)
      else this.refresh()
    }).catch((err: Error) => this.fail(err))
  }
  private startQueue(): void {
    if (this.editing >= 0) { this.fail(new Error('请先保存或取消当前编辑')); return }
    if (library.working) { library.paused = true; this.refresh(); return }
    library.run().catch((err: Error) => this.fail(err))
  }
  private toggle(id: string): void {
    if (this.marked.includes(id)) this.marked = this.marked.filter((s: string) => s !== id)
    else this.marked = this.marked.concat([id])
  }
  private setTarget(t: Task, goal: number): void {
    const old = t.wordTarget ?? 0
    if (this.editing >= 0 || old === goal || !wordTargets.includes(goal)) return
    this.stopAudio()
    t.wordTarget = goal
    try { library.save(t) } catch (e) { t.wordTarget = old; this.fail(e) }
  }
  private saveRow(t: Task, row: Subtitle): void {
    const old = t.cues
    this.stopAudio()
    try {
      t.cues = editRow(old, row, this.draft)
      if (t.cues !== old) library.save(t)
      this.editing = -1
    } catch (e) { t.cues = old; this.fail(e) }
  }
  private applyLayout(t: Task): void {
    this.stopAudio()
    const previous = t.cues
    const backup = t.originalCues
    try {
      t.cues = backup ?? balance(previous, true)
      t.originalCues = backup ? undefined : previous
      library.save(t)
    } catch (e) {
      t.cues = previous
      t.originalCues = backup
      this.fail(e)
    }
  }
  private reflow(t: Task): void {
    const restore = t.originalCues !== undefined
    this.getUIContext().showAlertDialog({
      title: restore ? '还原原始断句？' : '均衡断句？',
      message: restore ? '将恢复重排前的字幕和时间，重排后所做的文字编辑也会撤销。' :
        '无需重新识别。旧任务没有逐词时间，新切分处会估算时间并标记需复核。可随时还原。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: restore ? '还原' : '均衡断句', action: () => {
        this.applyLayout(t)
      } }
    })
  }
  private remove(t: Task): void {
    this.getUIContext().showAlertDialog({
      title: '删除这条任务？', message: '将移除应用内的字幕、进度和回听副本，不会删除原音视频或已导出的文件。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除任务', fontColor: warning, action: () => {
        try {
          if (this.playback.taskId === t.id) this.stopAudio()
          library.remove(t)
          this.marked = this.marked.filter((s: string) => s !== t.id)
          this.selectedId = ''; this.editing = -1; this.detail = false; this.refresh()
        } catch (err) { this.fail(err) }
      } }
    })
  }
  private updateStorage(confirmed?: DiskUsage): void {
    if (this.storageBusy || !library.initialized || library.working || library.importing || this.testing) return
    this.storageBusy = true
    this.storageNote = ''
    this.measureStorage(confirmed).catch(() => {
      this.storageSummary = '无法统计，请刷新重试'
      this.cacheCount = 0
      this.usage = undefined
    }).finally(() => { this.storageBusy = false })
  }
  private async measureStorage(confirmed?: DiskUsage): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
    if (confirmed) {
      // Exclude all model installs, validation runs and transcription starts
      // while .loading files are being removed. Always release the guard.
      library.importing = true
      try {
        library.onChange()
        const result = await confirmed.clear(ctx)
        this.storageNote = `已清理 ${result.removed} 个文件，合计 ${formatBytes(result.bytes)}` +
          (result.skipped ? `；${result.skipped} 个文件已变化或无法清理` : '')
      } finally { library.importing = false; library.onChange() }
    }
    const current = await DiskUsage.scan(ctx)
    this.usage = current
    this.cacheCount = current.count
    this.storageSummary = `可清理 ${formatBytes(current.cache)}  ·  ${current.count} 个文件` +
      `\n离线模型 ${formatBytes(current.models)}  ·  回听音频 ${formatBytes(current.replay)}  ·  转写记录 ${formatBytes(current.history)}` +
      (current.incomplete ? '\n部分目录无法读取，仅统计可访问的文件' : '')
  }
  private confirmCleanup(): void {
    const current = this.usage
    if (!current || !current.count || this.storageBusy || library.working || library.importing || this.testing) return
    this.getUIContext().showAlertDialog({
      title: '清理缓存？',
      message: `将清理 ${current.count} 个缓存文件，合计 ${formatBytes(current.cache)}。仅清理应用缓存和中断的模型解包文件。保留已安装模型、转写记录、原音视频和导出文件。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '清理', action: () => {
        if (current === this.usage) this.updateStorage(current)
      } }
    })
  }
  private test(): void {
    this.testing = true
    this.result = '正在验证 NNRt 矩阵运算…'
    library.testAccel().then((value: string) => {
      this.result = value
      hilog.info(0x1717, 'Scribe', 'Accelerator: %{public}s', value)
    }).catch((err: Error) => { this.result = explain(err) }).finally(() => { this.testing = false })
  }
  private canUseFiles(): boolean {
    return this.view.ready && !this.view.importing && !this.view.working && !this.testing &&
      !this.exporting && this.editing < 0
  }
  private export(currentOnly: boolean = false): void {
    if (this.editing >= 0 || this.exporting) return
    const tasks = !currentOnly && this.marked.length ?
      this.view.jobs.filter((t: Task) => this.marked.includes(t.id)) : [this.view.current]
    this.exporting = true
    library.exportBatch(tasks).catch((err: Error) => this.fail(err)).finally(() => { this.exporting = false })
  }
  private fileShortcut(open: boolean): void {
    if (this.tab !== '工作台' || !this.canUseFiles() || this.storageBusy || library.importing || library.working) return
    if (open) this.pick()
    else if (this.marked.length || ((this.viewport >= splitWidth || this.detail) && this.subtitles.length)) this.export()
  }

  @Builder
  header() {
    Row({ space: this.viewport < 540 ? 8 : 14 }) {
      if (this.viewport >= 440) {
        Image($r('app.media.icon')).width(38).height(38)
        Text($r('app.string.app_name')).fontSize(this.viewport < 540 ? 16 : 21).maxLines(1).fontWeight(FontWeight.Bold).fontColor(ink).margin({ right: 12 })
      }
      ForEach(['工作台', '模型与设备'], (title: string) => {
        Text(title).focusable(true).fontSize(15).fontColor(this.tab === title ? green : muted)
          .fontWeight(this.tab === title ? FontWeight.Bold : FontWeight.Regular)
          .padding({ top: 12, bottom: 12 }).onClick(() => {
            if (this.tab !== title) this.stopAudio()
            this.tab = title
          })
      })
      Blank()
      if (this.viewport > 950) {
        Text(this.view.info).fontSize(12).fontColor(muted).maxLines(1).constraintSize({ maxWidth: 260 })
      }
      Button('＋ 导入', { type: ButtonType.Normal }).actionStyle(true, this.canUseFiles())
        .onClick(() => this.pick())
        .keyboardShortcut('o', [ModifierKey.CTRL], () => this.fileShortcut(true))
    }.width('100%').padding({ left: this.viewport < 540 ? 12 : 24, right: this.viewport < 540 ? 12 : 24 }).height(this.windowHeight < 650 ? 54 : 74).backgroundColor(white)
      .keyboardShortcut('e', [ModifierKey.CTRL], () => this.fileShortcut(false))
  }
  @Builder
  tile(t: Task) {
    Column({ space: 9 }) {
      Row({ space: 8 }) {
        Text(t.name).fontColor(ink).fontSize(15).fontWeight(FontWeight.Medium).layoutWeight(1).maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
        if (t.cues.length) {
          Checkbox().select(this.marked.includes(t.id)).selectedColor(green).width(19).height(19)
            .onChange((b: boolean) => { if (b !== this.marked.includes(t.id)) this.toggle(t.id) })
        }
      }
      Row() {
        Text(stateLabel(t)).fontSize(12).fontColor(t.error || t.state === 'track' ? warning : green)
        if (t.track >= 0 && t.state !== 'done') {
          Text('  ·  ' + langNames[langs.indexOf(t.language)]).fontSize(12).fontColor(muted)
        }
        Blank()
        Text((t.cursor && t.state !== 'done' ? clock(t.cursor) + ' / ' : '') + (t.duration ? clock(t.duration) : '—')).fontColor(muted).fontSize(12)
      }
      if (t.state === 'running' && t.duration > 0) {
        Progress({ value: t.cursor, total: t.duration, type: ProgressType.Linear }).color(green)
      }
    }.padding(16).width('100%').borderRadius(14).backgroundColor(t.id === this.view.current.id ? pale : white)
      .border({ width: 1, color: t.id === this.view.current.id ? '#8CCFC1' : '#E5EDED' }).onClick(() => this.focus(t.id))
  }
  @Builder
  queue() {
    Column({ space: 14 }) {
      Row() {
        Text(`任务  ${this.view.jobs.length}`).fontSize(18).fontWeight(FontWeight.Bold).fontColor(ink)
        Blank()
        Text('支持格式').focusable(true).fontSize(13).fontColor(green).padding(8)
          .onClick(() => this.getUIContext().showAlertDialog({
            title: '支持的音视频格式', message: mediaHint + '\n请选择含可解码音轨的文件，修改扩展名不能转换格式。',
            confirm: { value: '知道了', action: () => {} }
          }))
        Blank()
        Button(this.view.working ? (this.view.paused ? '暂停中' : '暂停') : '开始队列', { type: ButtonType.Normal })
          .actionStyle(true, this.view.working ? !this.view.paused : this.view.ready && !this.view.importing && !this.testing && this.view.jobs.some((t: Task) => t.state === 'ready'))
          .onClick(() => this.startQueue())
      }.width('100%')
      List({space: 8}) {
        ForEach(this.view.jobs, (t: Task) => {
          ListItem() { this.tile(t) }
        }, (t: Task) => `${t.id}-${t.track}-${t.language}-${t.state}-${t.cursor}-${t.id === this.view.current.id}-${this.marked.includes(t.id)}`)
      }.layoutWeight(1).width('100%')
      if (this.view.jobs.length > 0) {
        Row({ space: 8 }) {
          Text(this.marked.length ? '取消选择' : '全选结果').fontColor(green).fontSize(14).padding(8)
            .onClick(() => {
              this.marked = this.marked.length ? [] : this.view.jobs.filter((t: Task) => t.cues.length > 0).map((t: Task) => t.id)
            })
          Blank()
          Button(`导出所选 (${this.marked.length})`, { type: ButtonType.Normal }).actionStyle(false, this.marked.length > 0 && this.editing < 0 && !this.exporting)
            .onClick(() => this.export())
        }.width('100%')
      }
    }.width(this.viewport < splitWidth ? '100%' : Math.min(380, Math.max(312, this.viewport * 0.28))).height('100%').padding({ left: 18, right: 12, top: 12, bottom: 12 })
  }
  @Builder
  choices() {
    Row({ space: 9 }) {
      Text('模型').fontSize(13).fontColor(muted)
      Select((['auto'].concat(this.view.available)).map((k: string): SelectOption => { const o: SelectOption = { value: modelOption(k) }; return o }))
        .id('recognition-model').selected(['auto'].concat(this.view.available).indexOf(this.view.current.model))
        .value(modelOption(this.view.current.model)).font({ size: 14 }).layoutWeight(1).onSelect((i: number) => {
          selectModel(this.view.current, ['auto'].concat(this.view.available)[i])
          this.persist(this.view.current)
        })
      if (this.viewport >= 540) { Text('语言').fontSize(13).fontColor(muted) }
      Select(langNames.map((s: string): SelectOption => { const o: SelectOption = { value: s }; return o }))
        .id('recognition-language').selected(langs.indexOf(this.view.current.language))
        .value(langNames[langs.indexOf(this.view.current.language)]).font({ size: 14 }).onSelect((i: number) => {
          selectLanguage(this.view.current, langs[i])
          this.persist(this.view.current)
        })
    }.width('100%')
  }
  private backend(t: Task): string {
    if (t.x90Used) return t.cpuUsed || t.v2Retry ? 'X90A + V2 CPU' : 'X90A 混合'
    if (t.v2Retry) return 'V2 CPU 重试'
    const kind = t.actual || (t.model === 'auto' ? choose(t.language, this.view.available) : t.model)
    if (this.view.x90 && kind === 'parakeet-v2' && t.state !== 'done') return 'X90A 待验证'
    return 'CPU INT8'
  }
  @Builder
  config() {
    Column({ space: this.windowHeight < 560 ? 6 : 12 }) {
      Row({space: 10}) {
        if (this.viewport < splitWidth) {
          Button('返回', { type: ButtonType.Normal }).actionStyle(false, true)
            .onClick(() => { this.leaveDetail() })
        }
        Text(this.view.current.name).fontSize(18).fontColor(ink).fontWeight(FontWeight.Bold).maxLines(1).layoutWeight(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitles.length) {
          Button('导出本项', { type: ButtonType.Normal }).actionStyle(false, this.editing < 0 && !this.exporting)
            .onClick(() => this.export(true))
        }
      }
      if (this.view.current.state !== 'running' && this.view.current.state !== 'done' && !this.view.current.cursor) {
        this.choices()
        if (this.view.current.model === 'auto') {
          Text('请核对录音语言。没有语言标记时默认中文，英文录音请选英文。')
            .fontSize(13).fontColor(muted).width('100%')
        }
        if (this.view.current.tracks.length > 1) {
          Row({ space: 8 }) {
            Text('音轨').fontColor(muted).fontSize(13)
            Select(this.view.current.tracks.map((a: AudioTrack): SelectOption => { const o: SelectOption = {value: trackName(a)}; return o }))
              .value(this.view.current.track < 0 ? '请选择音轨' : trackName(this.view.current.tracks.find((a: AudioTrack) => a.index === this.view.current.track) as AudioTrack))
              .font({ size: 14 }).layoutWeight(1).enabled(!this.view.working && !this.view.importing).onSelect((i: number) => {
                this.stopAudio()
                library.switchTrack(this.view.current, this.view.current.tracks[i].index).catch((e: Error) => this.fail(e))
              })
            Button(this.playback.taskId === this.view.current.id && this.playback.cue === -1 ? '停止' : '试听', { type: ButtonType.Normal }).actionStyle(false, this.view.current.track >= 0)
              .onClick(() => this.listen(this.view.current, -1, 0, 10000))
          }.width('100%')
        }
      }
      Row({ space: 10 }) {
        Text('参考每句词数').fontColor(ink).fontSize(14)
        Select(wordTargets.map((n: number): SelectOption => {
          const opt: SelectOption = { value: n ? `${n} 词` : '原断句' }
          return opt
        }))
          .id('word-target').selected(wordTargets.indexOf(this.view.current.wordTarget ?? 0))
          .value(this.view.current.wordTarget ? `${this.view.current.wordTarget} 词` : '原断句')
          .font({ size: 14 }).enabled(this.editing < 0)
          .onSelect((i: number) => this.setTarget(this.view.current, wordTargets[i]))
        if (this.viewport >= 540) {
          Text('英文按词，中文按字').fontColor(muted).fontSize(12).layoutWeight(1)
        }
      }.width('100%')
      Row() {
        Text((this.view.current.actual ? modelName(this.view.current.actual) : modelName(this.view.current.model === 'auto' ? choose(this.view.current.language, this.view.available) : this.view.current.model)) + '  ·  ' + this.backend(this.view.current) + '  ·  ' + stateLabel(this.view.current))
          .fontSize(13).fontColor(green).layoutWeight(1)
        Text(`耗时 ${clock(this.view.current.elapsed)}  ·  ${this.subtitles.length} 条`).fontColor(muted).fontSize(12)
      }.width('100%')
      if (this.view.current.state === 'running' || this.view.current.cursor > 0 && this.view.current.state !== 'done') {
        Progress({value: this.view.current.cursor, total: Math.max(this.view.current.duration, this.view.current.cursor, 1)}).color(green)
      }
      if (this.view.current.error || this.view.current.fallback) {
        Text([this.view.current.error, this.view.current.fallback].filter((s: string) => !!s).join('\n')).fontColor(warning).fontSize(13).width('100%')
      }
    }.padding(this.viewport < 540 || this.windowHeight < 560 ? 10 : 18).width('100%').borderRadius(16).backgroundColor(white)
  }
  @Builder
  cueRow(t: Task, c: Subtitle, i: number) {
    Row({space: 16}) {
      Column({ space: 7 }) {
        Text((this.activeCue === i ? '■  ' : '▶  ') + clock(c.startMs)).fontSize(13).fontColor(green).fontWeight(FontWeight.Medium)
          .id(`cue-time-${i}`)
        Text(c.coarse ? '需复核' : clock(c.endMs)).fontSize(11).fontColor(c.coarse ? warning : muted)
      }.width(90).padding({ top: 8, bottom: 8 }).onClick(() => {
        this.listen(t, i, c.startMs, c.endMs)
      })
      Text(t.wordTarget ? c.text : wrap(c.text)).id(`cue-text-${i}`).fontSize(16).lineHeight(25).fontColor(ink).layoutWeight(1).onClick(() => {
        this.listen(t, i, c.startMs, c.endMs)
      })
      Text('编辑').focusable(true).padding(8).fontSize(13).fontColor(green).enabled(this.editing < 0 && (t.state === 'done' || !this.view.working))
        .onClick(() => { this.detail = true; this.draft = c.text; this.editing = i })
    }.padding({ left: 12, right: 12, top: 10, bottom: 10 }).width('100%')
      .alignItems(VerticalAlign.Top).backgroundColor(this.activeCue === i || this.editing === i ? pale : white)
  }
  private saveDraft(): void {
    const cue = this.subtitles[this.editing]
    if (cue && this.draft.trim().length) this.saveRow(this.view.current, cue)
  }
  private editShortcut(save: boolean): void {
    if (this.tab !== '工作台' || this.editing < 0 || library.importing || library.working ||
      this.testing || this.storageBusy || this.exporting) return
    if (save) this.saveDraft()
    else this.editing = -1
  }
  @Builder
  draftPanel() {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text(`编辑第 ${this.editing + 1} 条`).fontSize(15).fontColor(ink).layoutWeight(1)
        Button('取消', { type: ButtonType.Normal }).actionStyle(false, true)
          .onClick(() => { this.editing = -1 })
          .keyboardShortcut(FunctionKey.ESC, [], () => this.editShortcut(false))
        Button('保存', { type: ButtonType.Normal }).actionStyle(true, this.draft.trim().length > 0)
          .onClick(() => this.saveDraft())
          .keyboardShortcut('s', [ModifierKey.CTRL], () => this.editShortcut(true))
      }.width('100%')
      TextArea({ text: this.draft }).fontSize(16).width('100%').height(Math.max(64, Math.min(180, this.windowHeight * 0.20)))
        .onChange((value: string) => { this.draft = value })
    }.padding(10).width('100%').borderRadius(16).backgroundColor(white)
  }
  @Builder
  playbackPanel() {
    Row({ space: 12 }) {
      Column({ space: 7 }) {
        Row({ space: 6 }) {
          Text(!this.playback.duration ? '正在准备试听…' : this.playback.cue < 0 ? `试听音轨 ${this.playback.track}` : `正在回听第 ${this.playback.cue + 1} 条`)
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor(green).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.playback.duration > 0) {
            Text(`${previewTime(this.playback.elapsed)} / ${previewTime(this.playback.duration)}`).fontSize(12).fontColor(muted)
          }
        }.width('100%')
        Progress({ value: this.playback.elapsed * 100 / Math.max(1, this.playback.duration), total: 100, type: ProgressType.Linear })
          .color(green).backgroundColor('#BFDFD8').width('100%').id('preview-progress')
      }.layoutWeight(1)
      Button('停止试听', { type: ButtonType.Normal }).actionStyle(false, true)
        .onClick(() => this.stopAudio())
    }.padding(12).width('100%').borderRadius(12).backgroundColor(pale)
  }
  @Builder
  editor() {
    Column({ space: this.windowHeight < 650 ? 6 : 12 }) {
      if (this.editing >= 0) {
        this.draftPanel()
      } else {
        Scroll() { this.config() }
          .width('100%').constraintSize({ maxHeight: Math.max(76, this.windowHeight * (this.subtitles.length || this.windowHeight < 420 || this.view.error ? 0.30 : 0.40)) })
          .borderRadius(16)
      }
      if (this.subtitles.length) {
        List() {
          ForEach(this.subtitles, (c: Subtitle, i: number) => {
            ListItem() { this.cueRow(this.view.current, c, i) }
          }, (c: Subtitle, i: number) => `${this.view.current.id}:${!!this.view.current.originalCues}:${i}:${c.startMs}:${c.endMs}:${c.coarse}:${this.view.current.wordTarget}:${c.first}:${c.limit}:${c.text}`)
        }.id('subtitle-list').divider({ strokeWidth: 1, color: '#E6EEEE', startMargin: 14, endMargin: 14 }).borderRadius(16)
          .backgroundColor(white).layoutWeight(1).width('100%')
      } else {
        Scroll() {
          Column({space: 16}) {
            Text(this.view.current.state === 'running' ? '正在识别人声…' : this.view.current.track === -1 ? '请先选择需要转写的音轨' : '字幕会显示在这里')
              .fontSize(18).fontColor(ink)
            if (this.view.current.state === 'ready') {
              Button(this.view.current.cursor ? '继续转写' : '开始队列', { type: ButtonType.Normal }).actionStyle(true, !this.view.working && !this.view.importing && !this.testing)
                .onClick(() => this.startQueue())
            }
          }.width('100%')
        }.layoutWeight(1).width('100%')
      }
      if (this.playback.taskId === this.view.current.id && this.playback.taskId.length > 0) { this.playbackPanel() }
      if (this.editing < 0) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End, alignItems: ItemAlign.Center }) {
          if (this.view.current.state === 'error') {
            Button('重试', { type: ButtonType.Normal }).actionStyle(true, !this.view.importing && !this.view.working)
              .onClick(() => { this.view.current.state = 'ready'; this.persist(this.view.current); if (!this.view.working) this.startQueue() })
          }
          if (this.view.current.state === 'done' && !this.view.current.wordTarget && !this.view.current.balanced && this.subtitles.length) {
            Button(this.view.current.originalCues ? '还原断句' : '均衡断句', { type: ButtonType.Normal })
              .actionStyle(false, this.editing < 0).onClick(() => this.reflow(this.view.current))
          }
          if (this.view.current.state !== 'running' && !this.view.importing) {
            if (!this.view.working && library.hasReplay(this.view.current)) {
              Text(this.viewport < 480 ? '移除回听' : '移除回听 ' + formatBytes(this.view.current.replayBytes ?? 0)).fontSize(13).padding(6).fontColor(muted)
                .onClick(() => this.confirmReplay(this.view.current))
            }
            Text('重新关联').enabled(!this.view.working).padding(8).fontSize(14).fontColor(muted).onClick(() => this.pick(this.view.current))
            Text('删除').padding(8).fontSize(14).fontColor(warning).onClick(() => this.remove(this.view.current))
          } else if (this.viewport < splitWidth && this.view.working) {
            Button('暂停', { type: ButtonType.Normal }).actionStyle(false, !this.view.paused)
              .onClick(() => this.startQueue())
          }
        }.width('100%')
      }
    }.height('100%').layoutWeight(1).padding({ left: this.viewport < 540 ? 8 : this.viewport < splitWidth ? 18 : 6, top: 8, bottom: 8, right: this.viewport < 540 ? 8 : 18 })
  }
  @Builder
  storagePanel() {
    Column({ space: 8 }) {
      Row({ space: 12 }) {
        Text('存储空间').fontColor(ink).fontWeight(FontWeight.Bold).fontSize(18).layoutWeight(1)
        Text('刷新').fontColor(green).fontSize(14).padding(8)
          .enabled(!this.storageBusy && this.view.ready && !this.view.working && !this.view.importing && !this.testing)
          .onClick(() => this.updateStorage())
        Button('清理缓存', { type: ButtonType.Normal }).id('clear-cache')
          .actionStyle(false, this.cacheCount > 0 && !this.storageBusy && this.view.ready &&
            !this.view.working && !this.view.importing && !this.testing)
          .onClick(() => this.confirmCleanup())
      }.width('100%')
      Text(this.storageBusy ? '正在处理…' : !this.view.ready || this.view.working || this.view.importing || this.testing ?
        '任务结束后可刷新和清理缓存' : this.storageSummary).id('cache-size').fontSize(14).fontColor(ink).lineHeight(22)
      Text('只清理缓存和未完成的模型解包文件，不删除回听音频、模型、转写记录、原文件或导出文件。')
        .fontSize(13).lineHeight(20).fontColor(muted)
      if (this.storageNote) { Text(this.storageNote).fontSize(13).fontColor(green) }
    }.width('100%').padding(16).borderRadius(14).backgroundColor(white).alignItems(HorizontalAlign.Start)
      .onAppear(() => this.updateStorage())
  }
  @Builder
  audioPanel() {
    Column({ space: 8 }) {
      Row() {
        Text('导入音频').fontSize(18).fontColor(ink).fontWeight(FontWeight.Bold).layoutWeight(1)
        Select([{ value: '保留回听' }, { value: '转写后删除' }, { value: '仅临时访问' }])
          .selected(['keep', 'finish', 'temporary'].indexOf(this.view.audioMode))
          .value(this.view.audioMode === 'keep' ? '保留回听' : this.view.audioMode === 'finish' ? '转写后删除' : '仅临时访问')
          .enabled(this.view.ready && !this.view.importing && !this.view.working)
          .onSelect((i: number) => {
            try { library.setAudioMode(['keep', 'finish', 'temporary'][i]) } catch (err) { this.fail(err) }
          })
      }.width('100%')
      Text(this.view.audioMode === 'temporary' ? '不另存音频。授权失效后，回听和续转需要重新关联原文件。' :
        '只保存所选音轨，约 110 MiB/小时。' + (this.view.audioMode === 'finish' ? '转写完成后自动删除副本。' : '可在任务中单独移除。'))
        .fontSize(14).fontColor(ink).lineHeight(21)
      Text('用于后续导入和无副本时的重新关联。原件不修改，音视频和字幕不上传。').fontColor(muted).fontSize(13)
    }.width('100%').padding(16).backgroundColor(white).borderRadius(14).alignItems(HorizontalAlign.Start)
  }
  @Builder
  modelRow(kind: string) {
    Row({ space: 12 }) {
      Column({ space: 6 }) {
        Text(titleOf(kind)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink)
        Text(modelHint(kind)).fontSize(13).fontColor(muted)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (builtIn(kind)) {
        Text(this.view.installed.includes(kind) ? '已内置' : '未就绪').fontSize(14)
          .fontColor(this.view.installed.includes(kind) ? green : muted)
      } else if (this.view.installed.includes(kind)) {
        Text('已安装').fontSize(14).fontColor(green)
        Text('移除').fontSize(14).fontColor(warning).padding(8).enabled(!this.view.working && !this.view.importing && !this.testing)
          .onClick(() => this.confirmRemove(kind))
      } else if (kind === 'x90-v2' && !this.view.installed.includes('parakeet-v2')) {
        Text('需安装 V2').fontSize(14).fontColor(muted)
      } else {
        Text(kind === 'x90-v2' ? '仅本地导入' : '未安装').fontSize(14).fontColor(muted)
      }
    }.width('100%').padding(16).borderRadius(14).backgroundColor(white)
  }
  @Builder
  setup() {
    Scroll() {
      Column({space: 14}) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceEvenly }) {
          Button(this.showingPolicy && this.documentBusy ? '正在打开…' :
            (this.showingPolicy && this.documentText ? '收起隐私政策' : privacyLabel), { type: ButtonType.Normal })
            .id('view-policy').actionStyle(false, !this.documentBusy).margin(4)
            .onClick(() => { this.toggleDocument(true) })
          Button(!this.showingPolicy && this.documentBusy ? '正在打开…' :
            (!this.showingPolicy && this.documentText ? '收起' + usageLabel : usageLabel), { type: ButtonType.Normal })
            .id('view-agreement').actionStyle(false, !this.documentBusy).margin(4)
            .onClick(() => { this.toggleDocument(false) })
        }.width('100%')
        if (this.documentFailed) {
          Text('暂时无法打开' + (this.showingPolicy ? privacyLabel : usageLabel) + '。请重试，或通过下方邮箱联系开发者。')
            .fontSize(14).fontColor(warning).width('100%')
        } else if (this.documentText) {
          Text(this.documentText).fontSize(15).lineHeight(24).fontColor(ink).width('100%')
            .padding(16).borderRadius(14).backgroundColor(white).copyOption(CopyOptions.LocalDevice)
        }
        Text('客服与隐私联系：2038148424@qq.com\n公开问题反馈：https://github.com/qiorz/Scribe-HarmonyOS/issues\n请勿在公开工单中提交录音、字幕或个人信息。')
          .fontSize(14).fontColor(muted).lineHeight(21).width('100%').copyOption(CopyOptions.LocalDevice)
        Text('工作台快捷键：Ctrl+O 导入，Ctrl+E 导出（优先勾选项）。编辑时 Ctrl+S 保存，Esc 取消。')
          .fontSize(14).fontColor(muted).lineHeight(21).width('100%')
        this.storagePanel()
        this.audioPanel()
        Text('模型中心').fontColor(ink).fontSize(22).fontWeight(FontWeight.Bold).width('100%')
        Button('从本地导入离线模型包', { type: ButtonType.Normal })
          .id('import-local-models').actionStyle(true, this.view.ready && !this.testing && !this.view.importing && !this.view.working)
          .onClick(() => { this.importLocalModels().catch((e: Error) => this.fail(e)) })
        Button('打开 GitHub 下载更多模型', { type: ButtonType.Normal })
          .id('open-github-releases').actionStyle(false, this.view.ready && !this.testing && !this.view.importing && !this.view.working)
          .onClick(() => this.openModels())
        Text(modelSourceHint()).fontColor(muted).fontSize(14).lineHeight(21).width('100%')
        Text('模型页：' + githubModelsUrl).fontColor(muted).fontSize(13).lineHeight(20).width('100%').copyOption(CopyOptions.LocalDevice)
        Text('内置 SenseVoiceSmall 和 Parakeet V2。其他模型（Whisper Base / Small、Parakeet Ultra、FireRedASR2 CTC、Qwen3-ASR）请从 GitHub Releases 下载，解压后导入。')
          .fontColor(muted).fontSize(14).width('100%')
        Text(this.view.x90Device ? '纯英文长录音建议选“英语”，可直接用 Parakeet V2 和 X90A 实验加速。' :
          '已知语种可直接选中文或英语，减少重复计算。纯英文推荐 Parakeet V2。')
          .fontColor(green).fontSize(14).width('100%')
        ForEach(modelOrder.filter((k: string) => k !== 'x90-v2' || this.view.x90Device), (kind: string) => {
          this.modelRow(kind)
        }, (kind: string) => kind + this.view.installed.includes(kind))
        if (this.view.x90Device) {
          Column({space: 8}) {
            Row({space: 12}) {
              Text('Parakeet V2 · X90A NPU 实验').fontSize(16).fontWeight(FontWeight.Medium).fontColor(ink).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.view.x90 })
                .id('x90-v2-switch').selectedColor(green).accessibilityText('Parakeet V2 X90A NPU 实验')
                .enabled(this.view.x90Ready && !this.view.working && !this.view.importing && !this.testing)
                .onChange((on: boolean) => library.selectX90(on))
            }.width('100%')
            Text(!this.view.x90Ready ?
              '需要麒麟 X90A、Parakeet V2 和配套加速包，当前使用 CPU。' :
              '仅本次打开有效。首次加载约 25 秒，适合长录音。出错时关闭开关并用 V2 CPU 重试原窗口。')
              .fontSize(14).lineHeight(21).fontColor(muted).width('100%')
          }.width('100%').padding(16).borderRadius(14).backgroundColor(white)
        }
        Text(this.licenseOpen ? '收起第三方许可' : '模型来源与第三方许可').fontColor(green).fontSize(15).padding(8)
          .onClick(() => this.loadNotices())
        if (this.licenseOpen) {
          List() {
            ForEach(this.licenses, (text: string) => {
              ListItem() {
                Text(text).fontSize(13).lineHeight(20).fontColor(ink).width('100%').copyOption(CopyOptions.LocalDevice)
              }
            }, (_text: string, i: number) => i.toString())
          }.height(320).width('100%').padding(12).backgroundColor(white).borderRadius(14)
        }
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
          Text('推理设备').fontSize(19).fontWeight(FontWeight.Bold).fontColor(ink)
          if (this.view.ready && this.view.debug && library.validationDir) {
            Button('运行公开样本验收', { type: ButtonType.Normal }).actionStyle(false, !this.testing && !this.view.working && !this.view.importing)
              .onClick(() => this.runSuite())
          }
          if (this.view.debug) {
            Button('测试 NNRt 算子', { type: ButtonType.Normal }).actionStyle(false, !this.testing && !this.view.working)
              .onClick(() => this.test())
          }
        }.width('100%')
        Text(this.view.device + '\n' + (this.result || '未运行算子测试') +
          (this.view.x90 ? '\n仅 Parakeet V2 使用 X90A 实验模式，其余模型走 CPU。' : '\n当前识别使用 CPU。算子通过不代表语音模型已用上 NPU。'))
          .fontSize(14).lineHeight(23).fontColor(muted).width('100%').copyOption(CopyOptions.LocalDevice)
      }.padding(this.viewport < 540 ? 12 : 24).constraintSize({maxWidth: 880}).width('100%')
    }.layoutWeight(1).width('100%')
  }
  @Builder
  empty() {
    Scroll() {
      Column({space: this.windowHeight < 650 ? 12 : 18}) {
        Image($r('app.media.icon')).width(86).height(86)
        Text('把录音变成可校对的字幕').fontSize(27).fontColor(ink).fontWeight(FontWeight.Bold)
        Text(mediaHint).fontSize(15).lineHeight(23).textAlign(TextAlign.Center).fontColor(muted)
        Button('选择音频或视频', { type: ButtonType.Normal }).actionStyle(true, this.canUseFiles())
          .onClick(() => this.pick())
        Text(this.view.ready && !this.view.importing ? '可多选 · 逐个转写 · 导出 SRT 和 TXT' : this.view.info).fontSize(13).fontColor(muted)
        Text(this.view.audioMode === 'temporary' ? '仅临时访问原文件 · 更改设置' :
          (this.view.audioMode === 'keep' ? '本机保留回听' : '转写后删除回听') + ' · 每小时约 110 MiB · 更改设置')
          .fontColor(green).fontSize(14).padding(8).onClick(() => { this.tab = '模型与设备' })
      }.width('100%').padding(16)
    }.layoutWeight(1).width('100%')
  }
  build() {
    Column() {
      this.header()
      if (this.view.error) {
        Row({space: 8}) {
          Scroll() {
            Text(this.view.error).fontColor(warning).fontSize(14).width('100%').copyOption(CopyOptions.LocalDevice)
          }.layoutWeight(1).constraintSize({ maxHeight: 54 })
          if (!this.view.ready) {
            Button('重试', { type: ButtonType.Normal }).actionStyle(false, true)
              .onClick(() => {library.error = ''; this.aboutToAppear()})
          }
          Text('关闭').fontColor(warning).onClick(() => {library.error = '';this.refresh()})
        }.width('100%').padding(12).backgroundColor('#FFF0E3')
      }
      if (this.tab === '模型与设备') {
        this.setup()
      } else if (!this.view.jobs.length) {
        this.empty()
      } else {
        Row() {
          if (this.viewport >= splitWidth || !this.detail) { this.queue() }
          if (this.viewport >= splitWidth || this.detail) { this.editor() }
        }.layoutWeight(1).width('100%')
      }
    }.width('100%').height('100%').backgroundColor(canvas)
      .onAreaChange((_old: Area, now: Area) => {
        this.viewport = Number(now.width)
        this.windowHeight = Number(now.height)
      })
  }
}
