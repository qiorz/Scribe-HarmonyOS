import { fileIo as fs } from '@kit.CoreFileKit'
import type { common } from '@kit.AbilityKit'
import { kinds } from './Transcript'

export function formatBytes(bytes: number): string {
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB']
  let i = 0
  while (bytes >= 1024 && i < units.length - 1) { bytes /= 1024; i++ }
  return `${bytes.toFixed(i === 0 ? 0 : 2)} ${units[i]}`
}

interface Candidate {
  root: string
  relative: string
  ino: bigint
  size: number
  modified: number
  modifiedNs?: bigint
}

function component(name: string): boolean {
  return name !== '' && name !== '.' && name !== '..' && !name.includes('/') && !name.includes('\\')
}

// These roots come from the ability, never from a picker URI or a task.
function caches(ctx: common.UIAbilityContext): string[] {
  const roots: string[] = []
  for (const path of [ctx.cacheDir, ctx.getApplicationContext().cacheDir]) {
    if (path.endsWith('/cache') && !roots.includes(path)) roots.push(path)
  }
  return roots
}

function staging(name: string): boolean {
  return name === 'x90-v2.loading' || kinds.some((kind: string) => name === kind + '.loading')
}

export class Removal {
  bytes: number = 0
  removed: number = 0
  skipped: number = 0
}

export class DiskUsage {
  models: number = 0
  history: number = 0
  replay: number = 0
  cache: number = 0
  incomplete: boolean = false
  private files: Candidate[] = []

  get count(): number { return this.files.length }

  static async scan(ctx: common.UIAbilityContext): Promise<DiskUsage> {
    const out = new DiskUsage()
    for (const root of caches(ctx)) await out.walk(root, '', 'cache')
    await out.walk(ctx.filesDir + '/models', '', 'models')
    await out.walk(ctx.filesDir + '/tasks', '', 'history')
    await out.walk(ctx.filesDir + '/replay', '', 'replay')
    return out
  }

  // Only inspect metadata. Task JSON and partial saves can be the only copy
  // of a transcript, so even interrupted saves are always counted as history.
  private async walk(root: string, relative: string, category: string): Promise<void> {
    const path = relative ? root + '/' + relative : root
    try {
      const stat = await fs.lstat(path)
      if (stat.isSymbolicLink()) return
      if (stat.isDirectory()) {
        for (const name of await fs.listFile(path)) {
          if (!component(name) || (!relative && category === 'cache' && name === 'moduleinstall')) continue
          const next = !relative && category === 'models' && staging(name) ? 'cache' : category
          await this.walk(root, relative ? relative + '/' + name : name, next)
        }
      } else if (relative && stat.isFile()) {
        if (category === 'models') this.models += stat.size
        else if (category === 'replay') this.replay += stat.size
        else if (category === 'history') this.history += stat.size
        else if (category === 'cache' && (relative.includes('/') || root.endsWith('/cache'))) {
          this.cache += stat.size
          this.files.push({ root: root, relative: relative, size: stat.size, ino: stat.ino,
            modified: stat.mtime, modifiedNs: stat.mtimeNs })
        }
      }
    } catch { this.incomplete = true }
  }

  // Delete just the confirmed files. Never recursively remove a directory:
  // new files, replaced files and linked paths must survive a stale dialog.
  async clear(ctx: common.UIAbilityContext): Promise<Removal> {
    const result = new Removal()
    const roots = caches(ctx)
    for (const file of this.files) {
      try {
        const parts = file.relative.split('/')
        if (!parts.every((s: string) => component(s)) || (!roots.includes(file.root) &&
          !(file.root === ctx.filesDir + '/models' && parts.length > 1 && staging(parts[0])))) {
          result.skipped++; continue
        }
        let path = file.root
        for (const name of parts) {
          const parent = await fs.lstat(path)
          if (parent.isSymbolicLink() || !parent.isDirectory()) throw new Error('目录已变更')
          path += '/' + name
        }
        const stat = await fs.lstat(path)
        if (!stat.isFile() || stat.isSymbolicLink() || stat.ino !== file.ino || stat.size !== file.size ||
          stat.mtime !== file.modified || stat.mtimeNs !== file.modifiedNs) {
          result.skipped++; continue
        }
        await fs.unlink(path)
        result.bytes += file.size
        result.removed++
      } catch { result.skipped++ }
    }
    return result
  }
}
