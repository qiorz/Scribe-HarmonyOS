import type { Cue, TimedWord } from 'libscribe.so'

// Width in narrow columns, not UTF-8 bytes. A full-width glyph occupies two.
const maxWidth: number = 42
const target: number = 34
const wide = /[\u2e80-\ua4cf\uac00-\ud7af\uf900-\ufaff\ufe10-\ufe6f\uff01-\uff60]/
const closing = /^[,!?;:.%)\]，。！？；：、）》」』】”’…]/
const opening = /[([（《「『【“‘]$/
const terminal = /[.!?。！？…][”’"'）)」』]*$/
const clause = /[,;:，；：、]$/
const weakEnd = /^(i|we|you|they|he|she|it|may|might|must|a|an|the|this|that|these|those|its|my|our|your|their|his|her|of|to|for|with|as|from|at|in|on|by|and|but|or|if|because|than|into|without|is|are|was|were|has|have|had|not|will|would|could|can|should|shall|mr[.]|mrs[.]|dr[.])$/i
const link = /^(and|or|but|so|yet|when|while|if|although|because|before|after|until|which|where|who|then|however|though|since|unless|that|as|with|in|for|by|from|to)$/i
const chineseLink = /^(我们|他们|她们|你们|因为|所以|但是|如果|那么|虽然|而且|然后|不过|同时|然而|其实|于是|这里|这个|这些|这样|现在|接下来|可以|需要|就是|并且)/

export function columns(text: string): number {
  let n = 0
  for (let i = 0; i < text.length; i++) {
    const c = text.charAt(i)
    if (!/[\udc00-\udfff\u0300-\u036f\ufe00-\ufe0f\u200d]/.test(c)) {
      n += wide.test(c) || /[\ud800-\udbff]/.test(c) ? 2 : 1
    }
  }
  return n
}

class Unit {
  text: string
  width: number
  spaced: boolean
  start: number
  end: number
  coarse: boolean
  estimatedLeft: boolean = false
  estimatedRight: boolean = false
  constructor(raw: string, start: number, end: number, coarse: boolean) {
    this.text = raw.trim()
    this.width = columns(this.text)
    this.spaced = /^\s/.test(raw)
    this.start = start
    this.end = end
    this.coarse = coarse
  }
}

// Preserve spaces in the transcript. Only infer a separator between source cues.
function needsSpace(left: string, right: string): boolean {
  return !wide.test(left.slice(-1)) && !wide.test(right.charAt(0)) &&
    !closing.test(right) && !opening.test(left)
}

function breaks(units: Unit[], i: number): number {
  if (i === units.length) return 0
  const prev = units[i - 1]
  const next = units[i]
  const a = prev.text
  const b = next.text
  if (closing.test(b) || opening.test(a) || /^[\u0300-\u036f\ufe00-\ufe0f\u200d]/.test(b) || /\u200d$/.test(a)) return 1000
  if (weakEnd.test(a) || /^[A-Z][.]$/.test(a)) return 25
  if (terminal.test(a)) return -16
  if (clause.test(a)) return -10
  if (/^[的地得了着过吗呢吧们和与或而]/.test(b) || /[的地得把被在和与或更很也就都这那]$/.test(a)) return 17
  const ahead = b + (i + 1 < units.length ? units[i + 1].text : '') + (i + 2 < units.length ? units[i + 2].text : '')
  let score = link.test(b) || chineseLink.test(ahead) ? -5 : 2
  const gap = next.start - prev.end
  // Some ASR models give the next onset as the end time. A long syllable
  // may include a pause, but is not by itself a reason to force a cut.
  if (gap > 120) score -= Math.min(10, gap / 50)
  else if (wide.test(a) && prev.end - prev.start > 400) score -= 4
  if (!next.estimatedLeft && prev.estimatedLeft) score -= 4
  return score
}

// Minimize the cost of the whole passage, including its last line. Greedy
// cuts cannot move a few words back to rescue a one-word tail.
function arrange(units: Unit[], out: Cue[], timed: boolean, retainTail: boolean = false): void {
  const count = units.length
  if (!count) return
  const cost: number[] = new Array<number>(count + 1).fill(Number.POSITIVE_INFINITY)
  const next: number[] = new Array<number>(count)
  const cuts: number[] = units.map((_u: Unit, k: number) => breaks(units, k + 1))
  cost[count] = 0
  for (let i = count - 1; i >= 0; i--) {
    let width = 0
    let crossed = 0
    for (let j = i; j < count; j++) {
      const unit = units[j]
      width += unit.width + (j > i && unit.spaced ? 1 : 0)
      const duration = unit.end - units[i].start
      if (j > i && (width > maxWidth || (timed && duration > 6800))) break
      let penalty = 6 + (width - target) * (width - target) / 18
      if (width < 14) penalty += (14 - width) * 3
      if (j === i && width < 16 && !wide.test(unit.text) && !unit.text.includes(' ')) penalty += 75
      if (timed && duration < 850) penalty += (850 - duration) / 22
      if (timed && duration > 5000) penalty += (duration - 5000) / 100
      const score = penalty + cuts[j] + crossed + cost[j + 1]
      if (score < cost[i]) { cost[i] = score; next[i] = j + 1 }
      if (cuts[j] === -16) crossed += 31
      // Respect a pause between phrases even when the two sides would fit.
      if (timed && j + 1 < count && units[j + 1].start - unit.end >= 300) crossed += 28
    }
  }
  for (let i = 0; i < count; i = next[i]) {
    const last = next[i] - 1
    let text = units[i].text
    let coarse = units[i].coarse || units[i].estimatedLeft || units[last].estimatedRight
    for (let j = i + 1; j <= last; j++) {
      text += (units[j].spaced ? ' ' : '') + units[j].text
      coarse = coarse || units[j].coarse
    }
    const cue: Cue = { text: text, startMs: units[i].start, endMs: units[last].end, coarse: coarse }
    if (retainTail && !coarse && last === count - 1) {
      cue.words = units.slice(i).map((u: Unit): TimedWord => {
        const word: TimedWord = { text: (u.spaced ? ' ' : '') + u.text, startMs: u.start, endMs: u.end }
        return word
      })
    }
    out.push(cue)
  }
  units.length = 0
}

// Split only at a space or a full-width glyph. Keep Latin words, decimals,
// URLs and surrogate pairs intact. Internal times are estimates only when
// a chosen cut actually falls inside an untimed source interval.
function pieces(text: string, start: number, end: number, coarse: boolean): Unit[] {
  const units: Unit[] = []
  let begin = 0
  let total = 0
  for (let i = 1; i <= text.length; i++) {
    if (i < text.length && (text.charAt(i - 1) === ' ' || (text.charAt(i) !== ' ' &&
      !wide.test(text.charAt(i - 1)) && !wide.test(text.charAt(i))))) continue
    const part = new Unit(text.slice(begin, i), start, end, coarse)
    if (part.text.length) { units.push(part); total += part.width }
    begin = i
  }
  if (units.length > end - start || total === 0) return [new Unit(text, start, end, coarse)]
  let at = 0
  for (let i = 1; i < units.length; i++) {
    at += units[i - 1].width
    const cut = Math.max(units[i - 1].start + 1, Math.min(end - units.length + i,
      start + Math.round((end - start) * at / total)))
    units[i - 1].end = cut
    units[i - 1].estimatedRight = true
    units[i].start = cut
    units[i].estimatedLeft = true
  }
  return units
}

function sourceUnits(c: Cue, reflow: boolean): Unit[] {
  const text = c.text.replace(/\s+/g, ' ').trim()
  const words = c.words
  if (words && words.length && words.map((w: TimedWord) => w.text).join('').replace(/\s+/g, ' ').trim() === text) {
    const units: Unit[] = []
    let end = c.startMs
    let complete = true
    for (const w of words) {
      if (w.startMs < end || w.endMs <= w.startMs || w.endMs > c.endMs) { complete = false; break }
      const part = new Unit(w.text, w.startMs, w.endMs, c.coarse)
      const prev = units[units.length - 1]
      // A Unicode apostrophe or accented letter can span multiple BPE pieces.
      if (prev && !part.spaced && !wide.test(prev.text.slice(-1)) && !wide.test(part.text.charAt(0))) {
        prev.text += part.text
        prev.width += part.width
        prev.end = part.end
      } else {
        units.push(part)
      }
      end = w.endMs
    }
    if (complete) return units
  }
  // Without word times keep reasonable model segments intact and wrap visually.
  if (reflow || columns(text) > (c.coarse ? maxWidth : 2 * maxWidth) || c.endMs - c.startMs > 6800) {
    return pieces(text, c.startMs, c.endMs, c.coarse)
  }
  return [new Unit(text, c.startMs, c.endMs, c.coarse)]
}

export function balance(cues: Cue[], reflow: boolean = false, retainTail: boolean = false): Cue[] {
  const out: Cue[] = []
  const run: Unit[] = []
  for (const c of cues) {
    if (!c.text.trim()) continue
    if (c.endMs <= c.startMs) {
      arrange(run, out, true)
      out.push(c)
      continue
    }
    const parts = sourceUnits(c, reflow)
    for (let i = 0; i < parts.length; i++) {
      const u = parts[i]
      if (!u.text) continue
      if (run.length) {
        const last = run[run.length - 1]
        const gap = u.start - last.end
        if (gap >= 750 || gap < 0 || last.coarse !== u.coarse) {
          arrange(run, out, true)
        } else if (i === 0 && !u.spaced) {
          u.spaced = needsSpace(last.text, u.text)
        }
      }
      run.push(u)
    }
  }
  arrange(run, out, true, retainTail)
  return out
}

export function wrap(text: string): string {
  const line = text.replace(/\s+/g, ' ').trim()
  if (columns(line) <= maxWidth) return line
  const rows: Cue[] = []
  arrange(pieces(line, 0, line.length, false), rows, false)
  return rows.map((c: Cue) => c.text).join('\n')
}

// Each displayed row refers to a half-open range of saved cues. Never feed
// grouped text back into the next layout pass or the recognition cursor.
export interface Subtitle extends Cue { first: number; limit: number }

export function wordCount(text: string): number {
  const words = text.match(/[\u3400-\u9fff\uf900-\ufaff\u3041-\u3096\u30a1-\u30fa\uac00-\ud7a3]|[0-9]+(?:[.,][0-9]+)+|[a-zA-Z0-9À-ÖØ-öø-ʯ\u0370-\u052f]+(?:[’'‐‑-][a-zA-Z0-9À-ÖØ-öø-ʯ\u0370-\u052f]+)*/g)
  return words?.length ?? 0
}

function subtitle(source: Cue[], first: number, limit: number): Subtitle {
  const start = source[first]
  let text = start.text.trim()
  let coarse = start.coarse
  for (let k = first + 1; k < limit; k++) {
    const part = source[k].text.trim()
    text += (needsSpace(text, part) ? ' ' : '') + part
    coarse = coarse || source[k].coarse
  }
  return { first: first, limit: limit, text: text, coarse: coarse, startMs: start.startMs, endMs: source[limit - 1].endMs }
}

// Optimize over whole timed phrases. A normal sentence pause is a good
// candidate, not a mandatory split. Hard stops isolate invalid timestamps.
export function groupCues(source: Cue[], goal: number): Subtitle[] {
  if (!goal) return source.map((_c: Cue, i: number) => subtitle(source, i, i + 1))
  const count = source.length
  const words = source.map((c: Cue) => wordCount(c.text))
  // Mirror SRT validation, so one overlapping legacy interval cannot take
  // the following valid text out of the export when grouped.
  let last = 0
  const valid = source.map((c: Cue): boolean => {
    if (c.startMs < last || c.endMs <= c.startMs) return false
    last = c.endMs
    return true
  })
  const cuts: number[] = source.map((c: Cue, i: number): number => {
    const b = source[i + 1]
    if (!b || !valid[i] || !valid[i + 1]) return -1
    const pause = b.startMs - c.endMs
    if (pause >= 3000) return -1
    const text = c.text.trim()
    if (terminal.test(text) && !/(?:^| )(?:Mr|Ms|Mrs|Dr|Prof)[.]$/i.test(text)) return 0
    if (pause >= 700) return 0.012
    if (clause.test(text) || pause >= 300) return 0.035
    return weakEnd.test(text.slice(text.lastIndexOf(' ') + 1)) ? 0.14 : 0.08
  })
  const cost: number[] = new Array<number>(count + 1).fill(Number.POSITIVE_INFINITY)
  const next: number[] = new Array<number>(count)
  cost[count] = 0
  for (let i = count - 1; i >= 0; i--) {
    let length = 0
    for (let j = i; j < count; j++) {
      length += words[j]
      // The native preview buffer also caps playback at two minutes.
      if (j > i && (length > goal * 1.6 || source[j].endMs - source[i].startMs > 120000)) break
      const delta = (length - goal) / goal
      const score = delta * delta + Math.max(0, cuts[j]) + cost[j + 1]
      if (score < cost[i]) { cost[i] = score; next[i] = j + 1 }
      if (cuts[j] < 0) break
    }
  }
  const out: Subtitle[] = []
  for (let i = 0; i < count; i = next[i]) out.push(subtitle(source, i, next[i]))
  return out
}

// Keep every untouched phrase and its timing, including when a single typo
// is corrected in a long row. Only re-time the rewritten span if necessary.
export function editRow(source: Cue[], row: Subtitle, draft: string): Cue[] {
  const text = draft.replace(/\s+/g, ' ').trim()
  if (!text || text === row.text) return source
  let first = row.first
  let limit = row.limit
  let from = 0
  let to = row.text.length
  while (first + 1 < limit) {
    const end = from + source[first].text.trim().length
    const cut = row.text.charAt(end) === ' ' ? end + 1 : end
    if (cut >= text.length || !text.startsWith(row.text.slice(0, cut))) break
    from = cut
    first++
  }
  while (first + 1 < limit) {
    const start = to - source[limit - 1].text.trim().length
    const cut = row.text.charAt(start - 1) === ' ' ? start - 1 : start
    if (text.length - (row.text.length - cut) <= from || !text.endsWith(row.text.slice(cut))) break
    to = cut
    limit--
  }
  const part: Cue = { startMs: source[first].startMs, endMs: source[limit - 1].endMs,
    text: text.slice(from, text.length - (row.text.length - to)),
    coarse: source.slice(first, limit).some((c: Cue) => c.coarse) }
  const changed = limit === first + 1 ? [part] : balance([part], true)
  return source.slice(0, first).concat(changed, source.slice(limit))
}
