import { fileIo as fs, statfs } from '@kit.CoreFileKit'
import native from 'libscribe.so'
import { Library } from './Library'
import { modelName, Task } from './Transcript'
import { formatBytes } from './Storage'
import { marketKinds } from './MarketCatalog'

export const modelOrder: string[] = ['base', 'sensevoice', 'parakeet-v2', 'small', 'firered-ctc', 'qwen3-06', 'parakeet-ultra', 'x90-v2']
const sizes: number[] = [161253144, 237431441, 661329245, 375485327, 775940592, 987015347, 671648194, 2450424392]
const features: string[] = ['内置 · 多语言', '推荐中文 · 中英粤日韩', '推荐英语 · 仅英语', '多语言 · 进阶',
  '中文增强 · 支持英语', '中英混合 · 粗对齐', '仅英语 · 另一版本', '仅 X90A · 需要 Parakeet V2']

export function titleOf(kind: string): string { return kind === 'x90-v2' ? 'V2 · NPU 加速包' : modelName(kind) }
export function sizeOf(kind: string): number {
  const i = modelOrder.indexOf(kind)
  if (i < 0) throw new Error('未知模型')
  return sizes[i]
}
export function modelHint(kind: string): string {
  return features[modelOrder.indexOf(kind)] + '  ·  ' + formatBytes(sizeOf(kind))
}
export function offered(kind: string): boolean {
  return kind !== 'base' && modelOrder.includes(kind) && marketKinds.includes(kind)
}
export function deletionBlock(lib: Library, kind: string): string {
  if (!modelOrder.includes(kind) || kind === 'base' || !lib.installed.includes(kind)) return '不可删除该模型'
  if (kind === 'parakeet-v2' && lib.installed.includes('x90-v2')) return '请先移除 V2 加速包'
  if (lib.items.some((t: Task) => t.state !== 'done' && (t.actual === kind || t.model === kind))) {
    return '仍有未完成的任务指定该模型，请先完成或更换模型'
  }
  return ''
}

export async function checkSpace(root: string, bytes: number, copies: number): Promise<void> {
  const need = bytes * copies + 64 * 1024 * 1024
  if (await statfs.getFreeSize(root) < need) throw new Error('空间不足，请至少预留 ' + formatBytes(need))
}

export async function installModule(lib: Library, kind: string, fd: number, offset: number, length: number): Promise<void> {
  if (!offered(kind) || length !== sizeOf(kind)) throw new Error('应用市场模型包大小或类型不匹配')
  if (lib.working || lib.importing) throw new Error('模块已获取，请在任务结束后再点安装')
  lib.importing = true
  try {
    lib.onChange()
    await checkSpace(lib.root, length, 1)
    const actual = await native.install(fd, offset, length, lib.root)
    if (actual !== kind) throw new Error('安装的模型类型不匹配')
  } finally {
    lib.importing = false
    lib.installed = native.models(lib.root)
    lib.onChange()
  }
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
