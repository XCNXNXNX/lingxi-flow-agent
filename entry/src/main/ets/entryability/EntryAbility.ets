import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { window } from '@kit.ArkUI'
import { configService } from '../services/ConfigService'
import { dbService } from '../engine/DatabaseService'
import { agentCore } from '../engine/AgentCore'
import { ragService } from '../engine/RagService'
import { taskScheduler } from '../engine/TaskScheduler'
import { distributedService } from '../services/DistributedService'
import { ThemeService, ThemeStyle } from '../utils/ThemeService'

const DOMAIN: number = 0x0000

export default class EntryAbility extends UIAbility {
  private ready: boolean = false
  private active: boolean = false
  async onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): Promise<void> {
    try {
      await configService.init(this.context)
      await dbService.init(this.context)
      await ThemeService.init()
      const filesDir: string = this.context.filesDir
      await ragService.init(this.context, filesDir)
      await distributedService.init(this.context)
      await agentCore.init(this.context, filesDir)
      this.ready = true
      AppStorage.setOrCreate<boolean>('lingxiReady', true)
      if (this.active) { taskScheduler.start() }
      hilog.info(DOMAIN, 'EntryAbility', 'Services initialized')
    } catch (e) {
      hilog.error(DOMAIN, 'EntryAbility', 'Init failed: %{public}s', JSON.stringify(e))
    }
  }

  onDestroy(): void {
    taskScheduler.stop()
    agentCore.stopAll()
    hilog.info(DOMAIN, 'EntryAbility', 'Ability onDestroy')
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // 导航条适配：窗口背景色跟随主题，与页面背景融合（避免底部导航条颜色突兀）
    try {
      const mainWindow: window.Window = windowStage.getMainWindowSync()
      const style: ThemeStyle = ThemeService.getStyle()
      const bgColor: string = style === 'lobster' ? '#11151C' : '#F5F6FA'
      mainWindow.setWindowBackgroundColor(bgColor)
    } catch (e) {
      hilog.error(DOMAIN, 'EntryAbility', 'setWindowBackgroundColor failed: %{public}s', JSON.stringify(e))
    }
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'EntryAbility', 'Failed: %{public}s', JSON.stringify(err))
        return
      }
      hilog.info(DOMAIN, 'EntryAbility', 'Succeeded loading main page.')
    })
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, 'EntryAbility', 'Ability onWindowStageDestroy')
  }

  onForeground(): void {
    this.active = true
    if (this.ready) { taskScheduler.start() }
    hilog.info(DOMAIN, 'EntryAbility', 'Ability onForeground')
  }

  onBackground(): void {
    this.active = false
    taskScheduler.stop()
    agentCore.stopAll()
    hilog.info(DOMAIN, 'EntryAbility', 'Ability onBackground')
  }
}
