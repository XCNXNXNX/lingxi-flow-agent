// Lingxi 2.0 workspace — native ArkUI, session-first instead of a decorative splash page.
import { router } from '@kit.ArkUI'
import { ThemeStyle, ThemeColors, getThemeColors } from '../utils/ThemeService'
import { configService } from '../services/ConfigService'
import { dbService } from '../engine/DatabaseService'
import { agentCore } from '../engine/AgentCore'
import { ApiProfile, ChatConversation, WorkflowRun } from '../model/Types'

@Entry
@Component
struct Index {
  @StorageLink('themeStyle') currentTheme: ThemeStyle = 'lingxi'
  @StorageLink('lingxiReady') @Watch('onReadyChanged') ready: boolean = false
  @State chats: ChatConversation[] = []
  @State latestRun: WorkflowRun | null = null
  @State profileName: string = '未连接模型'
  @State modelName: string = '配置服务商后开始'
  @State connected: boolean = false
  @State toolCount: number = 0
  @State filter: string = ''

  col(): ThemeColors { return getThemeColors(this.currentTheme) }

  async aboutToAppear(): Promise<void> {
    await this.refresh()
    const preset: string | undefined = AppStorage.get<string>('intentPresetText')
    if (preset && preset.length > 0) { this.openChat('') }
  }

  async onPageShow(): Promise<void> { await this.refresh() }
  onReadyChanged(): void { if (this.ready) { this.refresh() } }

  async refresh(): Promise<void> {
    try {
      const profile: ApiProfile | null = await configService.getActiveProfile()
      this.connected = profile !== null && profile.apiKey.length > 0
      this.profileName = profile ? profile.name : '未连接模型'
      this.modelName = profile ? profile.model : '配置服务商后开始'
      const all: ChatConversation[] = await dbService.getAllChats()
      this.chats = all.filter((chat: ChatConversation): boolean => !chat.id.startsWith('task_'))
      this.latestRun = await dbService.getLatestWorkflowRun()
      this.toolCount = agentCore.getToolRegistry().getEnabledToolCount()
    } catch (_e) { /* app services may still be initializing */ }
  }

  openChat(id: string): void {
    AppStorage.setOrCreate<string>('lingxiOpenChat', id)
    AppStorage.setOrCreate<boolean>('lingxiNewChat', id.length === 0)
    router.pushUrl({ url: 'pages/ChatPage' })
  }

  filteredChats(): ChatConversation[] {
    const query: string = this.filter.trim().toLowerCase()
    return this.chats.filter((chat: ChatConversation): boolean =>
      query.length === 0 || chat.name.toLowerCase().includes(query) ||
      chat.lastMessagePreview.toLowerCase().includes(query))
  }

  runLabel(run: WorkflowRun): string {
    switch (run.status) {
      case 'done': return '已完成'
      case 'running': return '待核对'
      case 'stopped': return '已停止'
      default: return '未全部完成'
    }
  }

  build() {
    Column() {
      Row({ space: 12 }) {
        Image($r('app.media.icon_app')).width(40).height(40).borderRadius(12)
        Column({ space: 2 }) {
          Text('灵犀流序').fontSize(21).fontWeight(FontWeight.Bold).fontColor(this.col().textPrimary)
          Text('LINGXI FLOW  /  WORKSPACE').fontSize(10).letterSpacing(1).fontColor(this.col().textTertiary)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button('设置').fontSize(12).height(36).backgroundColor(this.col().surfaceVariant)
          .fontColor(this.col().textPrimary).onClick(() => { router.pushUrl({ url: 'pages/SettingsPage' }) })
      }.width('100%').padding({ left: 18, right: 18, top: 18, bottom: 14 })

      Scroll() {
        Column({ space: 16 }) {
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Circle().width(8).height(8).fill(this.connected ? '#059669' : '#D97706')
              Text(this.connected ? '模型已配置' : '等待配置').fontSize(12).fontColor(this.col().textSecondary)
              Blank()
              Text('2.0').fontSize(11).fontColor(this.col().accent)
            }.width('100%')
            Text('你的随身工作台').fontSize(28).fontWeight(FontWeight.Bold).fontColor(this.col().textPrimary)
              .width('100%')
            Text('在一个会话中提问、调用工具、追踪任务。每一次敏感操作都由你决定。')
              .fontSize(13).fontColor(this.col().textSecondary).width('100%')
            Row({ space: 8 }) {
              Button('＋ 新建会话').layoutWeight(1).height(46).fontSize(15)
                .backgroundColor(this.col().accent).fontColor('#FFFFFF').borderRadius(12)
                .enabled(this.ready).onClick(() => { this.openChat('') })
              Button('模型通道').height(46).fontSize(13).fontColor(this.col().textPrimary)
                .backgroundColor(this.col().surfaceVariant).borderRadius(12)
                .onClick(() => { router.pushUrl({ url: 'pages/ApiSettingsPage' }) })
            }.width('100%')
            Text(this.profileName + '  /  ' + this.modelName)
              .fontSize(12).fontColor(this.col().textSecondary).width('100%')
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').padding(18).borderRadius(20).backgroundColor(this.col().surface)
            .border({ width: 1, color: this.col().divider })

          Row({ space: 10 }) {
            this.quickCard('◈', '任务', '执行记录', 'pages/ResultPage')
            this.quickCard('▤', '文件', '本地沙盒', 'pages/FileBrowserPage')
          }.width('100%')
          Row({ space: 10 }) {
            this.quickCard('◇', '知识库', '资料索引', 'pages/KnowledgePage')
            this.quickCard('⌘', '能力', this.toolCount + ' 个已启用', 'pages/SettingsPage')
          }.width('100%')
          if (this.latestRun) {
            Column({ space: 7 }) {
              Row() {
                Text('最近任务').fontSize(12).fontColor(this.col().textSecondary).layoutWeight(1)
                Text(this.runLabel(this.latestRun)).fontSize(12).fontColor(this.col().accent)
              }.width('100%')
              Text(this.latestRun.goal).fontSize(15).fontWeight(FontWeight.Medium)
                .fontColor(this.col().textPrimary).width('100%').maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text('查看执行结果与历史记录  ›').fontSize(11).fontColor(this.col().textTertiary).width('100%')
            }.width('100%').padding(15).backgroundColor(this.col().surface).borderRadius(14)
              .border({ width: 1, color: this.col().divider })
              .onClick(() => { router.pushUrl({ url: 'pages/ResultPage' }) })
          }
          Row() {
            Text('最近会话').fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.col().textPrimary)
              .layoutWeight(1)
            Text(this.chats.length + ' 个').fontSize(12).fontColor(this.col().textTertiary)
          }.width('100%')
          TextInput({ text: this.filter, placeholder: '搜索会话名称或摘要' })
            .height(42).width('100%').fontSize(13).fontColor(this.col().textPrimary)
            .backgroundColor(this.col().surfaceVariant).borderRadius(12)
            .onChange((value: string): void => { this.filter = value })
          if (this.filteredChats().length === 0) {
            Text(this.filter ? '没有匹配的会话' : '还没有会话，试试新建一个。')
              .fontSize(13).fontColor(this.col().textTertiary).padding(18).width('100%')
          }
          ForEach(this.filteredChats(), (chat: ChatConversation) => {
            Row({ space: 10 }) {
              Text('▣').fontSize(19).fontColor(this.col().accent)
                .width(34).height(34).textAlign(TextAlign.Center)
                .backgroundColor(this.col().badgeBg).borderRadius(9)
              Column({ space: 4 }) {
                Text(chat.name || '新对话').fontSize(14).fontWeight(FontWeight.Medium)
                  .fontColor(this.col().textPrimary).width('100%').maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(chat.lastMessagePreview || '暂无消息').fontSize(11).fontColor(this.col().textSecondary)
                  .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Text('›').fontSize(20).fontColor(this.col().textTertiary)
            }.width('100%').padding(12).backgroundColor(this.col().surface).borderRadius(12)
              .border({ width: 1, color: this.col().divider }).onClick(() => { this.openChat(chat.id) })
          }, (chat: ChatConversation): string => chat.id)
        }.width('100%').padding({ left: 16, right: 16, bottom: 24 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      Row() {
        this.nav('◉', '工作台', 'pages/Index')
        this.nav('▣', '对话', 'pages/ChatPage')
        this.nav('◇', '任务', 'pages/ResultPage')
        this.nav('⚙', '设置', 'pages/SettingsPage')
      }.width('100%').padding({ top: 10, bottom: 12 })
        .backgroundColor(this.col().surface).border({ width: { top: 1 }, color: this.col().divider })
    }.width('100%').height('100%').backgroundColor(this.col().bg)
  }

  @Builder quickCard(icon: string, title: string, subtitle: string, url: string) {
    Row({ space: 10 }) {
      Text(icon).fontSize(22).fontColor(this.col().accent)
        .width(36).height(36).textAlign(TextAlign.Center)
        .borderRadius(10).backgroundColor(this.col().badgeBg)
      Column({ space: 4 }) {
        Text(title).fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.col().textPrimary)
        Text(subtitle).fontSize(11).fontColor(this.col().textSecondary)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.layoutWeight(1).padding(12).backgroundColor(this.col().surface).borderRadius(14)
      .border({ width: 1, color: this.col().divider }).onClick(() => { router.pushUrl({ url: url }) })
  }

  @Builder nav(icon: string, label: string, url: string) {
    Column({ space: 4 }) {
      Text(icon).fontSize(20).fontColor(url === 'pages/Index' ? this.col().accent : this.col().textSecondary)
      Text(label).fontSize(11).fontColor(url === 'pages/Index' ? this.col().accent : this.col().textSecondary)
    }.layoutWeight(1).onClick(() => { if (url !== 'pages/Index') { router.pushUrl({ url: url }) } })
  }
}
