import { UIAbility } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { hilog } from '@kit.PerformanceAnalysisKit'
import native from 'libscribe.so'

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    hilog.info(0x1717, 'Scribe', 'Device: %{public}s', native.probe())
    stage.loadContent('pages/Index')
  }
}
