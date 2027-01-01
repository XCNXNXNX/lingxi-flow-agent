// ThemeService - Theme management with AppStorage
import { configService } from '../services/ConfigService'

export type ThemeStyle = 'lobster' | 'lingxi'

const THEME_KEY: string = 'theme_style'

export class ThemeColors {
  bg: string = '#11151C'
  bgElevated: string = '#1B2029'
  bgHover: string = '#252D39'
  surface: string = '#1B2029'
  surfaceVariant: string = '#252D39'
  textPrimary: string = '#f0f0f2'
  textSecondary: string = '#8b8fa3'
  textTertiary: string = '#7d82a8'
  textOnPrimary: string = '#FFFFFF'
  accent: string = '#C75B47'
  accentLight: string = '#E88470'
  divider: string = '#2a2d3a'
  glassNav: string = 'rgba(17,21,28,0.96)'
  glassCard: string = 'rgba(255,255,255,0.06)'
  glassInput: string = 'rgba(255,255,255,0.08)'
  glassOverlay: string = 'rgba(22,25,32,0.88)'
  gradientStart: string = '#C75B47'
  gradientEnd: string = '#d1432e'
  badgeBg: string = 'rgba(199,91,71,0.12)'
  tabBlock: string = 'rgba(255,255,255,0.04)'
}

class LingxiColors extends ThemeColors {
  bg: string = '#F5F6FA'
  bgElevated: string = '#FFFFFF'
  bgHover: string = '#E9EDF5'
  surface: string = '#FFFFFF'
  surfaceVariant: string = '#E9EDF5'
  textPrimary: string = '#1E293B'
  textSecondary: string = '#475569'
  textTertiary: string = '#64748B'
  textOnPrimary: string = '#FFFFFF'
  accent: string = '#5369D4'
  accentLight: string = '#8395EF'
  divider: string = '#E2E8F0'
  glassNav: string = 'rgba(245,246,250,0.96)'
  glassCard: string = 'rgba(255,255,255,0.65)'
  glassInput: string = 'rgba(255,255,255,0.75)'
  glassOverlay: string = 'rgba(255,255,255,0.92)'
  gradientStart: string = '#5369D4'
  gradientEnd: string = '#8195E8'
  badgeBg: string = 'rgba(83,105,212,0.11)'
  tabBlock: string = 'rgba(255,255,255,0.5)'
}

export function getThemeColors(style: ThemeStyle | undefined): ThemeColors {
  if (style === 'lingxi') {
    return new LingxiColors()
  }
  return new ThemeColors()
}

export class ThemeService {
  private static currentStyle: ThemeStyle = 'lingxi'

  static async init(): Promise<void> {
    const saved: string | null = await configService.getKV('theme_style')
    if (saved === 'lingxi' || saved === 'lobster') {
      ThemeService.currentStyle = saved
    }
    AppStorage.setOrCreate<string>('themeStyle', ThemeService.currentStyle)
  }

  static getStyle(): ThemeStyle {
    return ThemeService.currentStyle
  }

  static async setStyle(style: ThemeStyle): Promise<void> {
    ThemeService.currentStyle = style
    AppStorage.set<string>('themeStyle', style)
    await configService.setKV('theme_style', style)
  }

  static getColors(): ThemeColors {
    return getThemeColors(ThemeService.currentStyle)
  }
}
