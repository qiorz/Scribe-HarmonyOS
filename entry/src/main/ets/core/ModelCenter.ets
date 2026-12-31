import { fileIo as fs } from '@kit.CoreFileKit'
import native from 'libscribe.so'
import { Library } from './Library'
import { modelName, Task } from './Transcript'
import { formatBytes } from './Storage'

// Built-ins first; optional models are downloaded by the user from GitHub Releases and imported locally.
export const modelOrder: string[] = ['sensevoice', 'parakeet-v2', 'base', 'small', 'parakeet-ultra', 'firered-ctc', 'qwen3-06', 'x90-v2']
const sizes: number[] = [237431441, 661329245, 161253144, 375485327, 671648194, 775940592, 987015347, 2450424392]
const features: string[] = ['内置 · 中文优先', '内置 · 纯英语', '可选 · 多语言', '可选 · 多语言',
  '可选 · 英语另一版本', '可选 · 中文增强', '可选 · 中英混合', '仅 X90A · 另需加速包']

export function titleOf(kind: string): string { return kind === 'x90-v2' ? 'V2 · NPU 加速包' : modelName(kind) }
export function sizeOf(kind: string): number {
  const i = modelOrder.indexOf(kind)
  if (i < 0) throw new Error('未知模型')
  return sizes[i]
}
export function modelHint(kind: string): string {
  return features[modelOrder.indexOf(kind)] + '  ·  ' + formatBytes(sizeOf(kind))
}
export function builtIn(kind: string): boolean {
  return kind === 'sensevoice' || kind === 'parakeet-v2'
}
export function modelSourceHint(): string {
  return '其他模型请从 GitHub Releases 下载 ZIP，解压后点上方按钮选择 .sjmodel 导入。应用不直接联网下载模型。'
}
export function deletionBlock(lib: Library, kind: string): string {
  if (!modelOrder.includes(kind) || builtIn(kind) || !lib.installed.includes(kind)) return '不可删除该模型'
  if (kind === 'parakeet-v2' && lib.installed.includes('x90-v2')) return '请先移除 V2 加速包'
  if (lib.items.some((t: Task) => t.state !== 'done' && (t.actual === kind || t.model === kind ||
    (kind === 'parakeet-v2' && t.actual === 'bilingual-v2')))) {
    return '仍有未完成的任务指定该模型，请先完成或更换模型'
  }
  return ''
}

// Only remove a complete, app-owned installation. Never follow a link or a picker path.
function modelFile(kind: string, name: string, nested: boolean): boolean {
  if (nested) return kind === 'qwen3-06' && ['vocab.json', 'tokenizer_config.json', 'merges.txt'].includes(name)
  if (name === 'ready') return true
  if (kind === 'x90-v2') return name === 'pre.ms' || name === 'norms.bin' || /^(attn|conv|ffn1|ffn2)_(0[0-9]|1[0-9]|2[0-3])[.]ms$/.test(name)
  return ['decoder.int8.onnx', 'encoder.int8.onnx', 'model.int8.onnx', 'tokens.txt', 'joiner.int8.onnx',
    'encoder.int8.weights', 'ort.config', 'conv_frontend.onnx'].includes(name)
}
async function verifyTree(dir: string, kind: string, nested: boolean): Promise<void> {
  const parent = await fs.lstat(dir)
  if (!parent.isDirectory() || parent.isSymbolicLink()) throw new Error('模型目录异常')
  for (const name of await fs.listFile(dir)) {
    if (!/^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$/.test(name)) throw new Error('模型文件名异常')
    const path = dir + '/' + name
    const file = await fs.lstat(path)
    if (file.isSymbolicLink()) throw new Error('拒绝删除链接')
    if (!nested && name === 'tokenizer' && file.isDirectory()) await verifyTree(path, kind, true)
    else if (!file.isFile() || !modelFile(kind, name, nested)) throw new Error('模型目录内容异常')
  }
}
export async function removeModel(lib: Library, kind: string): Promise<void> {
  if (lib.working || lib.importing || !lib.root.endsWith('/files/models')) throw new Error('当前无法删除模型')
  const reason = deletionBlock(lib, kind)
  if (reason) throw new Error(reason)
  lib.importing = true
  try {
    lib.onChange()
    await native.release()
    const root = await fs.lstat(lib.root)
    if (!root.isDirectory() || root.isSymbolicLink()) throw new Error('模型根目录异常')
    const dir = lib.root + '/' + kind
    await verifyTree(dir, kind, false)
    await fs.rmdir(dir)
    lib.info = '已移除 ' + titleOf(kind) + ' 的本地副本'
  } finally {
    lib.importing = false
    lib.installed = native.models(lib.root)
    if (!lib.canUseX90()) lib.useX90 = false
    lib.onChange()
  }
}
