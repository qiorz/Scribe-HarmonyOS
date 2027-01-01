import type { AudioTrack, Cue, Chunk } from 'libscribe.so'
import { balance, wrap, groupCues } from './Layout'
import type { Subtitle } from './Layout'

export const kinds: string[] = ['base', 'sensevoice', 'parakeet-ultra', 'parakeet-v2', 'firered-ctc', 'qwen3-06', 'small']
export const labels: string[] = ['Whisper Base', 'SenseVoice Small', 'Parakeet Ultra', 'Parakeet V2', 'FireRedASR2 CTC', 'Qwen3-ASR 0.6B', 'Whisper Small']
export const langs: string[] = ['zh', 'en']
export const langNames: string[] = ['中文', '英文']

export function modelName(kind: string): string {
  // Keep completed jobs from older releases readable. Never select these routes for new work.
  if (kind === 'bilingual-base') return '中英分段 · SenseVoice + Base'
  if (kind === 'bilingual-v2') return '中英分段 · SenseVoice + V2'
  return kind === 'auto' ? '智能选择' : labels[kinds.indexOf(kind)] || kind
}

// Language policy for this app, not a list of every language the upstream model supports.
function fixedLanguage(kind: string): string {
  if (kind === 'parakeet-v2' || kind === 'parakeet-ultra') return 'en'
  if (kind === 'sensevoice' || kind === 'firered-ctc') return 'zh'
  return ''
}

export function modelOption(kind: string): string {
  if (kind === 'auto') return '智能选择（按所选语言）'
  const language = fixedLanguage(kind)
  const hint = language ? langNames[langs.indexOf(language)] : '中文、英文'
  return modelName(kind) + '（' + hint + '）'
}

export function preferredTrack(tracks: AudioTrack[]): number {
  if (tracks.length === 1) return tracks[0].index
  const english = tracks.filter((t: AudioTrack) => trackLanguage(t) === 'en')
  return english.length === 1 ? english[0].index : -1
}

export function trackLanguage(t: AudioTrack): string {
  if (/^(eng|en|english)([-_ ]|$)/i.test(t.language)) return 'en'
  return 'zh'
}

export function choose(language: string, installed: string[]): string {
  const candidates: string[] = language === 'en' ? ['parakeet-v2', 'parakeet-ultra', 'small', 'base', 'qwen3-06'] :
    ['sensevoice', 'firered-ctc', 'qwen3-06', 'small', 'base']
  return candidates.find((s: string) => installed.includes(s)) ?? 'base'
}

export class Task {
  id: string = ''
  name: string = ''
  uri: string = ''
  fingerprint: string = ''
  tracks: AudioTrack[] = []
  track: number = -1
  language: string = 'zh'
  model: string = 'auto'
  actual: string = ''
  state: string = 'ready'
  error: string = ''
  fallback: string = ''
  // Optional fields keep pre-0.1.6 task records readable.
  // Only the selected audio track is cached. Never persist an arbitrary cache path.
  audioMode?: string
  replayTrack?: number
  replayFingerprint?: string
  replayBytes?: number
  x90Used?: boolean
  cpuUsed?: boolean
  v2Retry?: boolean
  cursor: number = 0
  duration: number = 0
  elapsed: number = 0
  cues: Cue[] = []
  balanced: boolean = true
  wordTarget: number = 0
  originalCues?: Cue[]
}

export const wordTargets: number[] = [0, 10, 20, 40, 60, 80, 100, 120]
export function rowsFor(t: Task): Subtitle[] {
  return groupCues(t.cues, t.wordTarget ?? 0)
}

// Legacy records may contain an implicit language or the retired two-pass engine.
// Keep the cursor and subtitles; only change how the next window will be decoded.
export function normalizeTaskLanguage(t: Task): void {
  if (t.state === 'done') return
  if (!langs.includes(t.language)) {
    const track = t.tracks.find((a: AudioTrack) => a.index === t.track)
    t.language = track ? trackLanguage(track) : 'zh'
  }
  t.language = fixedLanguage(t.model) || t.language
  const actualLanguage = fixedLanguage(t.actual)
  // Earlier versions persisted a model fallback even when decoding failed before inference.
  const decodeFallback = /：(Decode audio|Send audio packet|Read media packet|Read media input): /.test(t.fallback)
  if (decodeFallback || t.actual === 'bilingual-v2' || t.actual === 'bilingual-base' ||
    (actualLanguage && actualLanguage !== t.language)) {
    resetRoute(t)
  }
}

function resetRoute(t: Task): void {
  t.actual = ''
  t.fallback = ''
  t.v2Retry = false
}

export function selectModel(t: Task, kind: string): void {
  t.model = kind
  t.language = fixedLanguage(kind) || t.language
  resetRoute(t)
}

export function selectLanguage(t: Task, language: string): void {
  t.language = language
  const fixed = fixedLanguage(t.model)
  if (fixed && fixed !== language) t.model = 'auto'
  resetRoute(t)
}

export function selectTrack(t: Task, index: number): void {
  if (t.cursor > 0) throw new Error('切换音轨需新建任务')
  t.track = index
  const current = t.tracks.find((a: AudioTrack) => a.index === index)
  t.duration = current?.durationMs ?? 0
  t.state = current ? 'ready' : 'track'
  selectLanguage(t, current ? trackLanguage(current) : 'zh')
}

export function commit(t: Task, block: Chunk, elapsed: number): void {
  if (!block.eof && block.nextMs <= t.cursor) throw new Error('解码位置没有前进，已暂停')
  let end = t.cues.length ? t.cues[t.cues.length - 1].endMs : 0
  const incoming: Cue[] = []
  for (const c of block.cues) {
    c.text = c.text.replace(/\s+/g, ' ').trim()
    if (!c.text) continue
    if (c.startMs < end) { c.startMs = end; c.coarse = true }
    c.endMs = Math.min(c.endMs, block.nextMs)
    if (c.endMs <= c.startMs) { c.coarse = true }
    incoming.push(c)
    end = Math.max(c.endMs, end)
  }
  // Reconsider only the previous trailing line, never the entire recording.
  const tail = t.cues[t.cues.length - 1]
  if (tail && tail.words && incoming.length && incoming[0].startMs - tail.endMs < 750) {
    incoming.unshift(tail)
    t.cues.pop()
  } else if (tail && tail.words && (incoming.length || block.eof)) {
    tail.words = undefined
  }
  for (const row of balance(incoming, false, !block.eof)) t.cues.push(row)
  t.cursor = block.nextMs
  t.elapsed += elapsed
  if (block.eof) {
    t.state = 'done'
    t.duration = t.cursor
    if (!t.cues.length) t.error = '未检测到可识别的人声，建议检查音轨'
  }
}

export function clock(ms: number, precise: boolean = false): string {
  const v = Math.max(0, Math.floor(ms))
  const hh = Math.floor(v / 3600000).toString().padStart(2, '0')
  const mm = (Math.floor(v / 60000) % 60).toString().padStart(2, '0')
  const ss = (Math.floor(v / 1000) % 60).toString().padStart(2, '0')
  return `${hh}:${mm}:${ss}` + (precise ? ',' + (v % 1000).toString().padStart(3, '0') : '')
}

export interface Output { name: string; content: string }
export function documents(tasks: Task[]): Output[] {
  const out: Output[] = []
  const used: string[] = []
  for (const t of tasks) {
    if (!t.cues.length) continue
    const base = t.name.replace(/\.[^.]+$/, '').replace(/[\\/:*?"<>|]/g, '_').slice(0, 65) || '转写'
    const partial = t.state === 'done' ? '' : '.部分'
    const lines: string[] = []
    const review: string[] = []
    const plain: string[] = []
    let last = 0
    for (const cue of rowsFor(t)) {
      const line = cue.text.replace(/\s+/g, ' ').trim()
      if (!line) continue
      plain.push(line)
      if (cue.endMs <= cue.startMs || cue.startMs < last) {
        review.push(`${clock(cue.startMs)} 缺少可靠区间，仅保留在 TXT：${line}`)
        continue
      }
      if (cue.coarse) review.push(`${clock(cue.startMs)} 粗对齐或估算时间：${line}`)
      last = cue.endMs
      lines.push(`${lines.length + 1}\n${clock(cue.startMs, true)} --> ${clock(cue.endMs, true)}\n${t.wordTarget ? line : wrap(line)}\n\n`)
    }
    const suffix = review.length ? '.需复核.srt' : '.srt'
    const endings: string[] = ['.txt', suffix, '.复核清单.txt']
    let name = base + partial
    let k = 2
    while (endings.some((ext: string) => used.includes(name.toLowerCase() + ext))) {
      name = `${base} (${k++})${partial}`
    }
    for (const ext of endings) used.push(name.toLowerCase() + ext)
    out.push({ name: name + '.txt', content: plain.join('\n') + '\n' })
    if (lines.length) out.push({ name: name + suffix, content: lines.join('') })
    if (review.length) out.push({ name: name + '.复核清单.txt', content: review.join('\n') })
  }
  return out
}
