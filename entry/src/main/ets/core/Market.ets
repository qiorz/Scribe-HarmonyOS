import { application, common } from '@kit.AbilityKit'
import { moduleInstallManager as store } from '@kit.AppGalleryKit'
import { deviceInfo } from '@kit.BasicServicesKit'

const MODEL = 'model.sjmodel'
const LISTEN_SECONDS = 30 * 60
type Install = (fd: number, offset: number, length: number) => Promise<void>
type Notify = (state: MarketState) => void
type Event = store.ModuleInstallSessionState

export class MarketState {
  kind: string = ''
  phase: string = 'idle'
  message: string = ''
  received: number = 0
  total: number = 0
  canPause: boolean = false
  canResume: boolean = false
  canCancel: boolean = false
  canConfirm: boolean = false
}

class Session {
  context: common.UIAbilityContext
  kind: string
  moduleName: string
  notify: Notify
  install: Install
  id: string = ''
  state: MarketState = new MarketState()
  listener?: (event: Event) => void
  timer: number = -1

  constructor(context: common.UIAbilityContext, kind: string, notify: Notify, install: Install) {
    this.context = context
    this.kind = kind
    this.moduleName = 'm_' + kind.replace(/-/g, '')
    this.notify = notify
    this.install = install
  }
}

function requestError(code: store.RequestErrorCode): string {
  switch (code) {
    case store.RequestErrorCode.NETWORK_ERROR: return '网络异常，请检查连接后重试'
    case store.RequestErrorCode.FOREGROUND_REQUIRED: return '请在应用前台重新发起下载'
    case store.RequestErrorCode.ACTIVE_SESSION_LIMIT_EXCEEDED: return '应用市场已有下载任务，请稍后重试'
    case store.RequestErrorCode.MODULE_UNAVAILABLE: return '应用市场暂无适配此设备和版本的模型模块'
    case store.RequestErrorCode.INVOKER_VERIFICATION_FAILED: return '应用市场校验失败，请从华为应用市场安装正式版本'
    default: return `应用市场请求失败（${code}），请确认应用来自华为应用市场`
  }
}

// AppGallery permits only one active download per application. Never remove other listeners.
export class Market {
  private active?: Session

  installed(kind: string): boolean {
    try {
      const name = 'm_' + kind.replace(/-/g, '')
      return store.getInstalledModule(name).installStatus === store.InstallStatus.INSTALLED
    } catch { return false }
  }

  async prepare(context: common.UIAbilityContext, kind: string, update: Notify, install: Install): Promise<void> {
    if (this.active) throw new Error('应用市场已有下载任务')
    const s = new Session(context, kind, update, install)
    this.active = s
    await this.request(s)
  }

  private async request(s: Session): Promise<void> {
    this.emit(s, 'checking', '正在检查模型模块')
    if (this.active !== s) {
      return
    }
    try {
      if (store.getInstalledModule(s.moduleName).installStatus === store.InstallStatus.INSTALLED) {
        await this.importModel(s)
        return
      }
      const provider = new store.ModuleInstallProvider()
      const req = provider.createModuleInstallRequest(s.context)
      if (req.addModule(s.moduleName) !== store.ReturnCode.SUCCESS) {
        this.finish(s, 'error', '无法添加模型模块，请检查应用版本')
        return
      }
      // Installation events may arrive before fetchModules resolves. Bind them to the returned task.
      const early: Event[] = []
      let pending = true
      this.listen(s, (event: Event) => {
        if (pending) {
          early.push(event)
        } else {
          this.receive(s, event)
        }
      })
      const result = await store.fetchModules(req)
      pending = false
      if (this.active !== s) {
        return
      }
      s.id = result.taskId || ''
      this.handle(s, result)
      for (const event of early) {
        this.receive(s, event)
      }
    } catch (e) {
      this.finish(s, 'error', `无法请求模型模块，请确认应用来自华为应用市场（${(e as Error).message}）`)
    }
  }

  private listen(s: Session, callback: (event: Event) => void): void {
    this.detach(s)
    const listener = (event: Event): void => {
      if (this.active === s && s.listener === listener) {
        callback(event)
      }
    }
    s.listener = listener
    store.on('moduleInstallStatus', listener, LISTEN_SECONDS)
    s.timer = setTimeout(() => {
      if (this.active === s && s.listener === listener) {
        try {
          this.listen(s, callback)
        } catch {
          this.finish(s, 'error', '应用市场进度监听已中断，请重试以检查安装状态')
        }
      }
    }, (LISTEN_SECONDS - 60) * 1000)
  }

  private detach(s: Session): void {
    clearTimeout(s.timer)
    const listener = s.listener
    s.listener = undefined
    if (listener) {
      try { store.off('moduleInstallStatus', listener) } catch { /* Already expired. */ }
    }
  }

  private receive(s: Session, event: Event): void {
    if (this.active !== s || !s.listener) {
      return
    }
    const modules = event.modules ?? []
    if (modules.length > 0 && modules.indexOf(s.moduleName) === -1) {
      return
    }
    if (s.id && s.id !== '0' && event.taskId && event.taskId !== '0' ? s.id !== event.taskId : modules.length === 0) {
      return
    }
    if (event.taskId && event.taskId !== '0') {
      s.id = event.taskId
    }
    this.handle(s, event)
  }

  private handle(s: Session, event: Event): void {
    const status = event.taskStatus
    if (event.code === store.RequestErrorCode.MODULE_ALREADY_EXISTS ||
      status === store.TaskStatus.HIGHER_VERSION_INSTALLED) {
      this.importModel(s)
    } else if (event.code < 0) {
      this.finish(s, 'error', requestError(event.code))
    } else if (event.code === store.RequestErrorCode.DOWNLOAD_WAIT_WIFI ||
      status === store.TaskStatus.DOWNLOAD_WAIT_WIFI) {
      this.emit(s, 'wifi', '等待 WLAN；使用移动数据需在系统弹窗中确认', event)
    } else {
      switch (status) {
        case store.TaskStatus.INSTALL_SUCCESSFUL:
          this.importModel(s)
          break
        case store.TaskStatus.DOWNLOAD_SUCCESSFUL:
        case store.TaskStatus.INSTALL_WAITING:
        case store.TaskStatus.INSTALLING:
          this.emit(s, 'installing', '应用市场正在安装模型模块', event)
          break
        case store.TaskStatus.DOWNLOADING:
          this.emit(s, 'downloading', '正在从华为应用市场下载', event)
          break
        case store.TaskStatus.DOWNLOAD_PAUSING:
          this.emit(s, 'paused', '下载已暂停', event)
          break
        case store.TaskStatus.TASK_ALREADY_EXISTS:
        case store.TaskStatus.TASK_CREATED:
        case store.TaskStatus.DOWNLOAD_WAITING:
          this.emit(s, 'waiting', '等待应用市场下载', event)
          break
        case store.TaskStatus.DOWNLOAD_FAILED:
          this.finish(s, 'error', '下载失败，请检查网络和剩余空间后重试')
          break
        case store.TaskStatus.INSTALL_FAILED:
          this.finish(s, 'error', '模型模块安装失败，请检查剩余空间及应用版本')
          break
        default:
          this.finish(s, 'error', `应用市场下载任务异常（${status}），请重试`)
      }
    }
  }

  private async importModel(s: Session): Promise<void> {
    this.detach(s)
    this.emit(s, 'importing', '正在校验并导入模型')
    try {
      const context = await application.createModuleContext(s.context, s.moduleName)
      const resources = context.resourceManager
      const raw = await resources.getRawFd(MODEL)
      try {
        if (this.active === s) {
          await s.install(raw.fd, raw.offset, raw.length)
        }
      } finally {
        await resources.closeRawFd(MODEL)
      }
      this.finish(s, 'done', '模型已就绪')
    } catch (e) {
      this.finish(s, 'error', `模型导入失败：${(e as Error).message}`)
    }
  }

  private emit(s: Session, phase: string, message: string, event?: Event): void {
    const next = new MarketState()
    next.kind = s.kind
    next.phase = phase
    next.message = message
    next.received = event?.downloadedSize ?? s.state.received
    next.total = event?.totalSize || s.state.total
    next.canPause = !!s.id && phase === 'downloading' && deviceInfo.apiAvailable('26.0.0')
    next.canResume = phase === 'paused'
    next.canConfirm = !!s.id && phase === 'wifi'
    next.canCancel = !!s.id && (phase === 'waiting' || phase === 'downloading' || next.canResume || next.canConfirm)
    s.state = next
    s.notify(next)
  }

  private finish(s: Session, phase: string, message: string): void {
    if (this.active === s) {
      this.dispose()
      this.emit(s, phase, message)
    }
  }

  cancel(): void {
    const s = this.active
    if (!s || !s.state.canCancel) {
      return
    }
    try {
      if (store.cancelTask(s.id) === store.ReturnCode.SUCCESS) {
        this.finish(s, 'cancelled', '已取消下载')
        return
      }
    } catch { /* Keep tracking the active task. */ }
    this.emit(s, s.state.phase, '取消失败，请稍后重试')
  }

  pause(): void {
    const s = this.active
    if (!s || !s.state.canPause) {
      return
    }
    try {
      if (deviceInfo.apiAvailable('26.0.0') && store.pauseTask(s.id) === store.ReturnCode.SUCCESS) {
        this.emit(s, 'paused', '下载已暂停')
        return
      }
    } catch { /* Keep tracking the active task. */ }
    this.emit(s, s.state.phase, '暂停失败，请稍后重试')
  }

  async resume(): Promise<void> {
    const s = this.active
    if (s && s.state.canResume) {
      this.detach(s)
      await this.request(s)
    }
  }

  confirmCellular(): void {
    const s = this.active
    if (!s || !s.state.canConfirm) {
      return
    }
    try {
      if (store.showCellularDataConfirmation(s.context, s.id) === store.ReturnCode.SUCCESS) {
        return
      }
    } catch { /* Never switch to mobile data ourselves. */ }
    this.emit(s, 'wifi', '无法打开系统流量确认，请连接 WLAN 或稍后重试')
  }

  dispose(): void {
    const s = this.active
    this.active = undefined
    if (s) {
      this.detach(s)
    }
  }
}
