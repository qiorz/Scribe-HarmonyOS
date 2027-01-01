import { UIAbility } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { startPage } from '../core/Privacy'

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent(startPage)
  }
}
