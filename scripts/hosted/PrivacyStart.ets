import { commonEventManager } from '@kit.BasicServicesKit'
import { hasPrivacyConsent } from '../core/Privacy'

// AppGallery owns the dialog. Do not import the workspace or its native modules here.
@Entry
@Component
struct PrivacyStart {
  @State private retryVisible: boolean = false
  private subscriber?: commonEventManager.CommonEventSubscriber
  private active: boolean = false
  private opening: boolean = false
  private timer: number = -1
  private attempts: number = 0

  aboutToAppear(): void {
    this.active = true
    this.listen()
    this.check()
  }

  onPageShow(): void {
    this.check()
  }

  aboutToDisappear(): void {
    this.active = false
    clearTimeout(this.timer)
    if (this.subscriber) {
      try { commonEventManager.unsubscribe(this.subscriber) } catch {}
      this.subscriber = undefined
    }
  }

  private async listen(): Promise<void> {
    try {
      const sub = await commonEventManager.createSubscriber({
        events: ['usual.event.PRIVACY_STATE_CHANGED']
      })
      if (!this.active || this.opening) return
      this.subscriber = sub
      commonEventManager.subscribe(sub, (err) => {
        // Never authorize from an event payload. Query the state of this app again.
        if (!err) this.retry()
      })
      this.check()
    } catch {
      // The initial query, bounded retries and foreground check still work.
    }
  }

  private retry(): void {
    this.attempts = 0
    this.retryVisible = false
    this.check()
  }

  private check(): void {
    if (!this.active || this.opening) return
    clearTimeout(this.timer)
    if (!hasPrivacyConsent()) {
      // HDC installations can receive their hosted configuration asynchronously.
      if (this.attempts++ < 5) {
        this.timer = setTimeout(() => this.check(), 500 * this.attempts)
      } else {
        this.retryVisible = true
      }
      return
    }
    this.opening = true
    this.getUIContext().getRouter().replaceUrl({ url: 'pages/Index' }).catch(() => {
      this.opening = false
      this.retryVisible = true
    })
  }

  build() {
    Column({ space: 16 }) {
      Image($r('app.media.icon')).width(80).height(80)
      Text(this.retryVisible ? '尚未确认系统隐私签署状态，请检查应用市场和网络后重试。' : '正在确认系统隐私签署状态…')
        .fontSize(16).fontColor('#17353D').textAlign(TextAlign.Center)
      if (this.retryVisible) {
        Button('重新查询').onClick(() => this.retry())
      }
    }.padding(32).justifyContent(FlexAlign.Center).width('100%').height('100%').backgroundColor('#F2F6F6')
  }
}
