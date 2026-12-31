import { router, promptAction } from '@kit.ArkUI'
import { dbService } from '../engine/DatabaseService'
import { agentCore } from '../engine/AgentCore'
import { ScheduledTask, WorkflowRun, TaskRunLog } from '../model/Types'
import { ThemeStyle, ThemeColors, getThemeColors } from '../utils/ThemeService'

interface HistoryStep {
  id: string
  name: string
  status: string
  result: string
}

@Entry
@Component
struct TaskHistoryPage {
  @StorageLink('themeStyle') currentTheme: ThemeStyle = 'lingxi'
  @State selectedTab: number = 0
  @State runs: WorkflowRun[] = []
  @State tasks: ScheduledTask[] = []
  @State selectedRun: WorkflowRun | null = null
  @State steps: HistoryStep[] = []
  @State selectedTask: string = ''
  @State logs: TaskRunLog[] = []
  @State loadError: string = ''

  col(): ThemeColors { return getThemeColors(this.currentTheme) }
  async aboutToAppear(): Promise<void> { await this.refresh() }
  async onPageShow(): Promise<void> { await this.refresh() }

  async refresh(): Promise<void> {
    try {
      this.runs = await dbService.getWorkflowRuns()
      this.tasks = await dbService.getAllTasks()
      if (this.selectedTask) { this.logs = await dbService.getTaskLogs(this.selectedTask) }
      this.loadError = ''
    } catch (_e) { this.loadError = '无法读取本地任务记录，请稍后刷新。' }
  }

  showRun(run: WorkflowRun): void {
    this.selectedRun = run
    try { this.steps = JSON.parse(run.stepsJson) as HistoryStep[] } catch (_e) { this.steps = [] }
  }
  async showTask(task: ScheduledTask): Promise<void> {
    this.selectedTask = task.id
    this.logs = await dbService.getTaskLogs(task.id)
  }

  async toggleTask(task: ScheduledTask): Promise<void> {
    if (task.status === 'active') {
      await dbService.updateTaskStatus(task.id, 'paused')
      agentCore.stop(task.chatId)
    } else if (task.status === 'paused') {
      const choice = await promptAction.showDialog({ title: '恢复计划任务',
        message: '应用运行时会在下一次轮询执行；模型可能产生费用。敏感工具不会在后台自动执行。',
        buttons: [{ text: '取消', color: this.col().textSecondary },
          { text: '恢复', color: this.col().accent }] })
      if (choice.index === 1) { await dbService.resumeTask(task.id) }
    }
    await this.refresh()
  }

  async cancelTask(task: ScheduledTask): Promise<void> {
    const choice = await promptAction.showDialog({ title: '取消计划任务', message: task.prompt,
      buttons: [{ text: '保留', color: this.col().textSecondary }, { text: '取消任务', color: '#B45309' }] })
    if (choice.index === 1) {
      await dbService.updateTaskStatus(task.id, 'cancelled')
      agentCore.stop(task.chatId)
      await this.refresh()
    }
  }

  runStatus(status: string): string {
    if (status === 'done') { return '执行结束' }
    if (status === 'running') { return '未确认结束' }
    if (status === 'stopped') { return '已停止' }
    return '未全部完成'
  }
  taskStatus(status: string): string {
    if (status === 'active') { return '运行计划' }
    if (status === 'paused') { return '暂停' }
    if (status === 'cancelled') { return '已取消' }
    return '已结束'
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Button('‹').fontSize(22).width(40).height(40).fontColor(this.col().textPrimary)
          .backgroundColor(this.col().surfaceVariant).onClick(() => { router.back() })
        Text('任务记录').fontSize(21).fontWeight(FontWeight.Bold).fontColor(this.col().textPrimary).layoutWeight(1)
        Button('刷新').fontSize(12).height(36).fontColor(this.col().accent)
          .backgroundColor(this.col().surfaceVariant).onClick(() => { this.refresh() })
      }.width('100%')
      Row({ space: 8 }) {
        Button('执行历史 ' + this.runs.length).layoutWeight(1).height(40)
          .fontColor(this.selectedTab === 0 ? '#FFFFFF' : this.col().textPrimary)
          .backgroundColor(this.selectedTab === 0 ? this.col().accent : this.col().surfaceVariant)
          .onClick(() => { this.selectedTab = 0 })
        Button('计划任务 ' + this.tasks.length).layoutWeight(1).height(40)
          .fontColor(this.selectedTab === 1 ? '#FFFFFF' : this.col().textPrimary)
          .backgroundColor(this.selectedTab === 1 ? this.col().accent : this.col().surfaceVariant)
          .onClick(() => { this.selectedTab = 1 })
      }.width('100%')
      if (this.loadError) { Text(this.loadError).fontSize(12).fontColor('#B45309').width('100%') }
      Scroll() {
        Column({ space: 12 }) {
          if (this.selectedTab === 0) {
            if (this.runs.length === 0) {
              Text('暂无任务记录。先在工作台创建一个任务。').fontSize(13).fontColor(this.col().textSecondary).padding(12)
            }
            ForEach(this.runs, (run: WorkflowRun) => {
              Column({ space: 8 }) {
                Row() {
                  Text(this.runStatus(run.status)).fontSize(12).fontColor(this.col().accent).layoutWeight(1)
                  Text(run.updatedAt.replace('T', ' ').substring(0, 16)).fontSize(11).fontColor(this.col().textTertiary)
                }.width('100%')
                Text(run.goal).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.col().textPrimary).width('100%')
                if (this.selectedRun && this.selectedRun.id === run.id) {
                  Text(run.result || '没有最终结果，请核对步骤及系统状态。')
                    .fontSize(13).fontColor(this.col().textSecondary).width('100%')
                  ForEach(this.steps, (step: HistoryStep) => {
                    Column({ space: 3 }) {
                      Text(step.status + ' · ' + step.name).fontSize(12).fontColor(this.col().accent).width('100%')
                      Text(step.result).fontSize(12).fontColor(this.col().textSecondary).width('100%')
                    }.width('100%').padding(8).backgroundColor(this.col().surfaceVariant).borderRadius(8)
                  })
                  Button('查看完整会话与工具记录').fontSize(12).height(38).width('100%')
                    .fontColor(this.col().accent).backgroundColor(this.col().badgeBg)
                    .onClick(() => {
                      AppStorage.setOrCreate<string>('lingxiOpenChat', run.chatId)
                      router.pushUrl({ url: 'pages/ChatPage' })
                    })
                }
                Button(this.selectedRun && this.selectedRun.id === run.id ? '收起' : '查看详情')
                  .height(36).fontSize(12).fontColor(this.col().textPrimary).backgroundColor(this.col().surfaceVariant)
                  .onClick(() => {
                    if (this.selectedRun && this.selectedRun.id === run.id) { this.selectedRun = null }
                    else { this.showRun(run) }
                  })
              }.width('100%').padding(14).backgroundColor(this.col().surface).borderRadius(14)
                .border({ width: 1, color: this.col().divider })
            }, (run: WorkflowRun): string => run.id)
          } else {
            Text('计划任务仅在应用运行时轮询。失败会暂停；系统提醒是独立能力。')
              .fontSize(12).fontColor(this.col().textSecondary).width('100%')
            if (this.tasks.length === 0) { Text('暂无计划任务').fontSize(13).fontColor(this.col().textTertiary).padding(12) }
            ForEach(this.tasks, (task: ScheduledTask) => {
              Column({ space: 8 }) {
                Text(task.prompt).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.col().textPrimary).width('100%')
                Text(this.taskStatus(task.status) + ' · ' + (task.scheduleType === 'interval' ?
                  '每 ' + task.scheduleValue + ' 分钟' : '一次性')).fontSize(12).fontColor(this.col().accent).width('100%')
                Text(task.lastResult || '尚未执行').fontSize(12).fontColor(this.col().textSecondary).width('100%')
                Row({ space: 8 }) {
                  if (task.status === 'active' || task.status === 'paused') {
                    Button(task.status === 'active' ? '暂停' : '恢复').fontSize(12).height(34)
                      .backgroundColor(this.col().badgeBg).fontColor(this.col().accent)
                      .onClick(() => { this.toggleTask(task) })
                    Button('取消').fontSize(12).height(34)
                      .backgroundColor(this.col().surfaceVariant).fontColor(this.col().textPrimary)
                      .onClick(() => { this.cancelTask(task) })
                  }
                  Button('日志').fontSize(12).height(34).backgroundColor(this.col().surfaceVariant)
                    .fontColor(this.col().textPrimary).onClick(() => { this.showTask(task) })
                }.width('100%')
                if (this.selectedTask === task.id) {
                  if (this.logs.length === 0) { Text('没有执行日志').fontSize(12).fontColor(this.col().textTertiary) }
                  ForEach(this.logs, (log: TaskRunLog) => {
                    Column({ space: 4 }) {
                      Text(log.runAt.replace('T', ' ').substring(0, 16) + ' · ' + log.status)
                        .fontSize(11).fontColor(this.col().accent).width('100%')
                      Text(log.error || log.result || '无返回内容')
                        .fontSize(12).fontColor(this.col().textSecondary).width('100%')
                    }.width('100%').padding(8).backgroundColor(this.col().surfaceVariant).borderRadius(8)
                  })
                }
              }.width('100%').padding(14).backgroundColor(this.col().surface).borderRadius(14)
                .border({ width: 1, color: this.col().divider })
            }, (task: ScheduledTask): string => task.id)
          }
        }.width('100%')
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').padding(16).backgroundColor(this.col().bg)
  }
}
