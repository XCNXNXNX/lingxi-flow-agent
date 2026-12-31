import { ToolRisk, riskLabel } from '../engine/RunControl'
import { ThemeStyle, ThemeColors, getThemeColors } from '../utils/ThemeService'

@Component
export struct ToolApprovalCard {
  @StorageLink('themeStyle') currentTheme: ThemeStyle = 'lingxi'
  @Prop toolName: string = ''
  @Prop input: string = ''
  @Prop description: string = ''
  @Prop risk: ToolRisk = 'external'
  onDecision: (allowed: boolean) => void = (_allowed: boolean): void => {}
  col(): ThemeColors { return getThemeColors(this.currentTheme) }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('◈  需要你的确认')
          .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.col().textPrimary)
          .layoutWeight(1)
        Text('仅此一次')
          .fontSize(11).fontColor(this.col().accent)
      }.width('100%')
      Text(this.toolName)
        .fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.col().accent)
        .width('100%')
      Text(riskLabel(this.risk))
        .fontSize(12).fontColor(this.col().textSecondary).width('100%')
      Text(this.description)
        .fontSize(11).fontColor(this.col().textSecondary).width('100%')
      Scroll() {
        Text(this.input)
          .fontSize(12).fontFamily('monospace').fontColor(this.col().textPrimary)
          .width('100%').textAlign(TextAlign.Start)
      }
      .width('100%').height(116).padding(10)
      .backgroundColor(this.col().bg).borderRadius(10)
      Text('请核对完整参数；拒绝不会执行此操作。')
        .fontSize(11).fontColor(this.col().textTertiary).width('100%')
      Row({ space: 10 }) {
        Button('拒绝').layoutWeight(1).height(40)
          .backgroundColor(this.col().surfaceVariant).fontColor(this.col().textPrimary)
          .onClick(() => { this.onDecision(false) })
        Button('允许一次').layoutWeight(1).height(40)
          .backgroundColor(this.col().accent).fontColor('#FFFFFF')
          .onClick(() => { this.onDecision(true) })
      }.width('100%')
    }
    .width('100%').padding(14).borderRadius(16)
    .backgroundColor(this.col().surface)
    .border({ width: 1, color: this.col().accent })
  }
}
