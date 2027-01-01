import { fileIo as fs } from '@kit.CoreFileKit'
import { batteryInfo } from '@kit.BasicServicesKit'
import { hidebug, hilog } from '@kit.PerformanceAnalysisKit'
import native, { Cue } from 'libscribe.so'
import { Library, explain, writeFile } from './Library'
import { checkEncoder, EncoderRun } from './EncoderCheck'
import { Task, choose, commit, documents, preferredTrack, kinds } from './Transcript'
import { expectedContainer, mediaFilter } from './MediaFormats'

class Run {
  sample: string = ''
  model: string = ''
  error: string = ''
  elapsedMs: number = 0
  windows: number = 0
  cursorMs: number = 0
  cues: number = 0
  coarse: number = 0
  sampledMaxRssKB: number = -1
  files: string[] = []
}

class Report {
  device: string = native.probe()
  accelerator: string = ''
  energy: string = '未测'
  pluggedType: number = -1
  startBatteryTempTenthsC: number = -1
  endBatteryTempTenthsC: number = -1
  threads: number = 4
  checks: string[] = []
  errors: string[] = []
  runs: Run[] = []
  encoder: EncoderRun[] = []
  finished: boolean = false
}

async function checkMedia(path: string, name: string): Promise<string> {
  const file = await fs.open(path, fs.OpenMode.READ_ONLY)
  try {
    const data = await native.inspectFile(file.fd)
    if (name === 'no_audio.mp4') {
      if (data.tracks.length) throw new Error('误识别为有音轨')
      return name + ': no audio'
    }
    const track = preferredTrack(data.tracks)
    if (track < 0 || (name === 'dual.mkv' && track !== 2) || (name === 'dual.mp4' && track !== 1)) {
      throw new Error('未正确选择音轨')
    }
    const audio = await native.preview(file.fd, track, 2300, 3300)
    if (Math.abs(audio.byteLength - 32000) > 320) throw new Error('定位后的试听时长不符')
    return `${name}: track ${track}, preview ${audio.byteLength} bytes`
  } finally { fs.closeSync(file) }
}

async function measure(lib: Library, dir: string, run: Run, progress: (s: string) => void): Promise<void> {
  const t = new Task()
  const name = run.sample.includes('.') ? run.sample : run.sample + '.wav'
  t.name = run.sample + '-' + run.model + '.wav'
  const file = await fs.open(dir + '/' + name, fs.OpenMode.READ_ONLY)
  try {
    const source = await native.inspectFile(file.fd)
    if (source.container !== expectedContainer(name)) throw new Error('容器不符：' + source.container)
    const track = preferredTrack(source.tracks)
    if (track < 0) throw new Error('无音轨')
    const lang = name.startsWith('chinese.') ? 'zh' : 'en'
    const begin = Date.now()
    while (t.state !== 'done') {
      progress(`${run.sample} · ${run.model} · ${Math.round(t.cursor / 1000)} 秒`)
      const block = await native.recognize(file.fd, track, t.cursor, lib.root, run.model, lang, lib.threads)
      commit(t, block, 0)
      run.windows++
      try { run.sampledMaxRssKB = Math.max(run.sampledMaxRssKB, Number(hidebug.getRssInfo().rss)) } catch {}
    }
    run.elapsedMs = Date.now() - begin
    run.cursorMs = t.cursor
    run.cues = t.cues.length
    run.coarse = t.cues.filter((c: Cue) => c.coarse).length
    for (const doc of documents([t])) {
      writeFile(dir + '/out/' + doc.name, doc.content, true)
      run.files.push(doc.name)
    }
    if (run.sample === 'silence') {
      if (run.cues !== 0) throw new Error('静音产生了字幕')
    } else if (run.files.length < 2) throw new Error('未生成双格式输出')
    if (run.sample === 'hour' && t.cursor !== 3600000) throw new Error('小时样本游标不正确')
  } finally { fs.closeSync(file); await native.release() }
}

// Both files must be provisioned in the private debug sandbox by HDC.
export function requested(lib: Library): boolean {
  if (!lib.validationDir || lib.working || lib.importing || lib.items.length) return false
  const marker = lib.validationDir + '/autorun.txt'
  const request = lib.validationDir + '/request.txt'
  if (!fs.accessSync(marker) || !fs.accessSync(request)) return false
  const plan = fs.readTextSync(request).trim()
  const batch = plan.split(',')[0]
  return /^[0-9]{14}$/.test(batch) && fs.readTextSync(marker).trim() === plan &&
    !fs.accessSync(lib.validationDir + '/' + batch + '/out')
}

// A private debug-only request selects fixed fixtures, never a path or external Want.
export async function validate(lib: Library, progress: (s: string) => void): Promise<string> {
  if (!lib.initialized || !lib.validationDir || lib.working || lib.importing) throw new Error('验收不可用')
  const request = lib.validationDir + '/request.txt'
  if (!fs.accessSync(request)) throw new Error('请先在电脑上使用 device.ps1 准备公开样本')
  const fields = fs.readTextSync(request).trim().split(',')
  if (!/^[0-9]{14}$/.test(fields[0])) throw new Error('无效的验收编号')
  const dir = lib.validationDir + '/' + fields[0]
  if (fs.accessSync(dir + '/out')) throw new Error('该批次已运行，请使用新编号')
  fs.mkdirSync(dir + '/out')
  lib.importing = true
  lib.onChange()
  try {
    const report = new Report()
    report.threads = lib.threads
    try {
      report.pluggedType = batteryInfo.pluggedType
      report.startBatteryTempTenthsC = batteryInfo.batteryTemperature
    } catch {}
    const log = dir + '/out/report.json'
    report.accelerator = '常规识别批次不启动加速测试'
    writeFile(log, JSON.stringify(report), true)
    if (fields.includes('fresh-media')) {
      // Exercise the same first-install path without reusing or deleting personal models.
      const fresh = new Library()
      try {
        await fresh.prepareModels(lib.context, dir + '/out/models')
        if (fresh.installed.length !== 2 || !fresh.installed.includes('sensevoice') || !fresh.installed.includes('parakeet-v2')) {
          throw new Error('内置模型不完整或混入可选模型')
        }
        const samples = mediaFilter.split('|')[1].split(',').map((suffix: string) => 'english' + suffix)
        for (const sample of samples.concat(['chinese.wav', 'chinese.flac'])) {
          const run = new Run()
          run.sample = sample
          run.model = choose(sample.startsWith('chinese.') ? 'zh' : 'en', fresh.installed)
          report.runs.push(run)
          try { await measure(fresh, dir, run, progress) } catch (e) { run.error = explain(e) }
          writeFile(log, JSON.stringify(report), true)
        }
      } catch (e) { report.errors.push('fresh-media: ' + explain(e)) }
    }
    if (fields.includes('encoder')) {
      progress('验证 NNRt 算子…')
      try { report.accelerator = await lib.testAccel() }
      catch (e) { report.errors.push('projection: ' + explain(e)) }
      writeFile(log, JSON.stringify(report), true)
      try {
        await checkEncoder(dir, progress, (item: EncoderRun) => {
          report.encoder.push(item)
          writeFile(log, JSON.stringify(report), true)
        })
      }
      catch (e) { report.errors.push('encoder: ' + explain(e)) }
      writeFile(log, JSON.stringify(report), true)
    }
    for (const name of ['dual.mp4', 'dual.mkv', 'english.webm', 'chinese.opus', 'english.mp3', 'english.m4a', 'english.flac', 'english.ogg', 'no_audio.mp4']) {
      try { report.checks.push(await checkMedia(dir + '/' + name, name)) }
      catch (e) { report.errors.push(name + ': ' + explain(e)) }
    }
    for (const kind of kinds) {
      if (!fields.includes(kind)) continue
      if (!lib.installed.includes(kind)) {
        progress('安装校验 ' + kind)
        try { await lib.loadPack(dir + '/' + kind + '.sjmodel') }
        catch (e) { report.errors.push(kind + ': ' + explain(e)); continue }
      }
      if (!lib.installed.includes(kind)) { report.errors.push(kind + ': 包不匹配'); continue }
      const samples: string[] = ['english']
      if (!kind.startsWith('parakeet-')) samples.push('chinese')
      if (kind === 'base') samples.push('silence')
      if (fields.includes('hour')) samples.push('hour')
      for (const sample of samples) {
        const run = new Run()
        run.model = kind
        run.sample = sample
        report.runs.push(run)
        try { await measure(lib, dir, run, progress) } catch (e) { run.error = explain(e) }
        writeFile(log, JSON.stringify(report), true)
      }
    }
    try { report.endBatteryTempTenthsC = batteryInfo.batteryTemperature } catch {}
    report.finished = true
    writeFile(log, JSON.stringify(report, null, 2), true)
    hilog.info(0x1717, 'Scribe', 'Validation complete %{public}s', fields[0])
    const failed = report.errors.length + report.runs.filter((r: Run) => r.error.length > 0).length +
      report.encoder.filter((r: EncoderRun) => r.error.length > 0).length
    return `验收 ${fields[0]} · ${report.runs.length} 组转写 · ${failed} 项错误。请在电脑回收报告。\n${report.accelerator}`
  } finally { lib.importing = false; lib.onChange() }
}
