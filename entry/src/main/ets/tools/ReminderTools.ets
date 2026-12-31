// ReminderTools - scheduled reminders via ReminderAgentKit (system-level, fires on time)
// ReminderAgentKit reminders fire at the scheduled time even if the app is backgrounded/killed.
// Fallback: in-app setTimeout + NotificationKit when ReminderAgent is unavailable.
import reminderAgentManager from '@ohos.reminderAgentManager'
import { notificationManager } from '@kit.NotificationKit'
import { ToolRegistry } from '../engine/ToolRegistry'
import { dbService } from '../engine/DatabaseService'
import { Logger } from '../utils/Logger'

// Parse an absolute time string to epoch ms. Supports "HH:mm" (today, or tomorrow
// if already passed) and "YYYY-MM-DD HH:mm". Returns -1 when unparseable.
function parseDateTimeToMs(datetime: string): number {
  const s: string = datetime.trim()
  const now: Date = new Date()
  const hm: RegExpMatchArray | null = s.match(/^(\d{1,2}):(\d{2})$/)
  if (hm) {
    const hour: number = parseInt(hm[1])
    const minute: number = parseInt(hm[2])
    if (hour > 23 || minute > 59) {
      return -1
    }
    const target: Date = new Date(now.getFullYear(), now.getMonth(), now.getDate(), hour, minute, 0, 0)
    if (target.getTime() <= now.getTime()) {
      target.setDate(target.getDate() + 1)
    }
    return target.getTime()
  }
  const dt: RegExpMatchArray | null = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2})$/)
  if (dt) {
    const hour: number = parseInt(dt[4])
    const minute: number = parseInt(dt[5])
    if (hour > 23 || minute > 59) {
      return -1
    }
    return new Date(parseInt(dt[1]), parseInt(dt[2]) - 1, parseInt(dt[3]), hour, minute, 0, 0).getTime()
  }
  return -1
}

interface ReminderItem {
  id: number
  title: string
  startTime: number
  description: string
  fired: boolean
  fallbackTimerId: number
}

const REMINDER_KV_KEY: string = 'lingxi_reminders'

let gReminders: ReminderItem[] = []

export async function initReminderTools(): Promise<void> {
  gReminders = []
  try {
    const raw: string | null = await dbService.getKV(REMINDER_KV_KEY)
    if (raw && raw.length > 0) {
      const loaded: ReminderItem[] = JSON.parse(raw) as ReminderItem[]
      for (let i: number = 0; i < loaded.length; i++) {
        const item: ReminderItem = loaded[i]
        // In-app fallback timers do not survive restarts - mark them as fired
        if (!item.fired && item.fallbackTimerId >= 0) {
          item.fired = true
        }
        item.fallbackTimerId = -1
        gReminders.push(item)
      }
    }
  } catch (_e) {
    gReminders = []
  }
  Logger.info('ReminderTools', 'loaded ' + gReminders.length + ' persisted reminders')
}

async function saveReminders(): Promise<void> {
  try {
    await dbService.setKV(REMINDER_KV_KEY, JSON.stringify(gReminders))
  } catch (_e) {
    // persistence failure must not break reminder creation
  }
}

export function getReminders(): ReminderItem[] {
  return gReminders.slice(0)
}

const SCHEMA_CREATE_REMINDER: Record<string, Object> = JSON.parse('{"type":"object","properties":{"title":{"type":"string","description":"Reminder title, e.g. 睡觉"},"description":{"type":"string","description":"Reminder description"},"datetime":{"type":"string","description":"ABSOLUTE fire time. Formats: HH:mm like 20:50 (today; tomorrow if already passed) or 2026-08-08 20:50. ALWAYS use this when the user names a specific time like 8点50 or 下午3点. Do NOT compute minutes yourself - the tool converts it to the correct delay internally."},"minutes":{"type":"number","description":"Delay in minutes. ONLY for relative requests like remind me in X minutes."}},"required":["title"]}') as Record<string, Object>

const SCHEMA_LIST_REMINDERS: Record<string, Object> = JSON.parse('{"type":"object","properties":{},"required":[]}') as Record<string, Object>

const SCHEMA_CANCEL_REMINDER: Record<string, Object> = JSON.parse('{"type":"object","properties":{"title":{"type":"string","description":"Title of reminder to cancel"}},"required":["title"]}') as Record<string, Object>

async function trySendNotification(title: string, description: string): Promise<void> {
  try {
    const enabled: boolean = await notificationManager.isNotificationEnabled()
    if (!enabled) {
      await notificationManager.requestEnableNotification()
      const recheck: boolean = await notificationManager.isNotificationEnabled()
      if (!recheck) {
        Logger.info('ReminderTools', 'User declined notification permission')
        return
      }
    }

    const notificationRequest: notificationManager.NotificationRequest = {
      id: Date.now(),
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: title,
          text: description
        }
      }
    }
    await notificationManager.publish(notificationRequest)
    Logger.info('ReminderTools', 'Notification sent: ' + title)
  } catch (e) {
    Logger.warn('ReminderTools', 'Notification failed: ' + (e as Error).message)
  }
}

// Publish a system-level countdown reminder via ReminderAgentKit.
// Returns the reminderId. Throws if ReminderAgent is unavailable.
export async function publishSystemReminder(title: string, desc: string, minutes: number): Promise<number> {
  const agent: reminderAgentManager.WantAgent = {
    pkgName: 'com.lingxiflow.app',
    abilityName: 'EntryAbility'
  }

  const seconds: number = Math.max(1, Math.round(minutes * 60))
  const timer: reminderAgentManager.ReminderRequestTimer = {
    reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
    triggerTimeInSeconds: seconds,
    title: title,
    content: desc.length > 0 ? desc : title,
    expiredContent: '提醒已过期',
    snoozeTimes: 0,
    wantAgent: agent
  }

  const reminderId: number = await reminderAgentManager.publishReminder(timer)
  return reminderId
}

export function registerReminderTools(registry: ToolRegistry): void {
  registry.registerTool(
    'create_reminder',
    'Create a scheduled reminder. The system will show a notification at the scheduled time (countdown of minutes).',
    SCHEMA_CREATE_REMINDER,
    async (input: Record<string, Object>): Promise<string> => {
      const title: string = (input['title'] as string) || '灵犀提醒'
      const desc: string = (input['description'] as string) || ''
      const rawMinutes: string = String(input['minutes'] === undefined ? '' : input['minutes'])
      const datetime: string = ((input['datetime'] as string) || '').trim()
      let minutes: number = 0
      if (datetime.length > 0) {
        // Absolute time: convert to delay AT EXECUTION TIME, so a slow model round-trip
        // can never make the reminder fire late (the old minutes-diff approach did)
        const parsedMs: number = parseDateTimeToMs(datetime)
        if (parsedMs < 0) {
          throw new Error('错误: 无法解析时间 "' + datetime + '"。请用 20:50 或 2026-08-08 20:50 格式重试。')
        }
        if (parsedMs <= Date.now()) { throw new Error('提醒时间必须在未来') }
        minutes = Math.max(1, Math.ceil((parsedMs - Date.now()) / 60000))
      } else {
        minutes = Number(rawMinutes)
        if (!Number.isFinite(minutes) || minutes < 1 || minutes > 43200) { throw new Error('请明确指定 1 至 43200 分钟的提醒时间') }
      }
      const fireAt: number = Date.now() + minutes * 60000

      // 1) System-level reminder (fires on time, works in background)
      try {
        const reminderId: number = await publishSystemReminder(title, desc, minutes)
        gReminders.push({ id: reminderId, title: title, startTime: fireAt, description: desc, fired: false, fallbackTimerId: -1 })
        await saveReminders()
        Logger.info('ReminderTools', 'scheduled via ReminderAgent: ' + title + ' in ' + minutes + 'min')
        return '已创建提醒: ' + title + '（' + minutes + ' 分钟后提醒你）'
      } catch (e) {
        Logger.warn('ReminderTools', 'ReminderAgent failed, use in-app fallback: ' + (e as Error).message)
      }

      // 2) Fallback: in-app timer (app must stay alive)
      const item: ReminderItem = { id: Date.now(), title: title, startTime: fireAt, description: desc, fired: false, fallbackTimerId: -1 }
      const timerId: number = setTimeout((): void => {
        trySendNotification(title, desc.length > 0 ? desc : title)
        const filtered: ReminderItem[] = []
        for (let i: number = 0; i < gReminders.length; i++) {
          if (gReminders[i].id !== item.id) {
            filtered.push(gReminders[i])
          } else {
            const fired: ReminderItem = gReminders[i]
            fired.fired = true
            filtered.push(fired)
          }
        }
        gReminders = filtered
        saveReminders()
      }, minutes * 60000)
      item.fallbackTimerId = timerId
      gReminders.push(item)
      await saveReminders()
      return '已创建应用内提醒: ' + title + '（' + minutes + ' 分钟后；需保持应用运行，关闭应用后不保证触发）'
    },
    '提醒服务'
  )

  registry.registerTool(
    'list_reminders',
    'List all active reminders with their scheduled fire times',
    SCHEMA_LIST_REMINDERS,
    async (_input: Record<string, Object>): Promise<string> => {
      const active: ReminderItem[] = []
      for (let i: number = 0; i < gReminders.length; i++) {
        if (!gReminders[i].fired) {
          active.push(gReminders[i])
        }
      }
      // Merge with system-level valid reminders (they survive app restarts)
      let systemCount: number = 0
      try {
        const valid: reminderAgentManager.ReminderRequest[] = await reminderAgentManager.getValidReminders()
        systemCount = valid.length
      } catch (_e) {
        systemCount = 0
      }
      if (active.length === 0 && systemCount === 0) {
        return '没有提醒'
      }
      let out: string = '共 ' + active.length + ' 个提醒'
      if (systemCount > 0) {
        out += '（系统层另有 ' + systemCount + ' 个生效提醒）'
      }
      out += ':\n'
      for (let i: number = 0; i < active.length; i++) {
        const r: ReminderItem = active[i]
        const d: Date = new Date(r.startTime)
        out += '  ' + (i + 1) + '. ' + r.title + '（' +
          d.getHours().toString().padStart(2, '0') + ':' +
          d.getMinutes().toString().padStart(2, '0') + ' 触发）\n'
      }
      return out
    },
    '提醒服务'
  )

  registry.registerTool(
    'cancel_reminder',
    'Cancel a reminder by title',
    SCHEMA_CANCEL_REMINDER,
    async (input: Record<string, Object>): Promise<string> => {
      const title: string = (input['title'] as string) || ''
      if (!title.trim()) { throw new Error('提醒标题不能为空') }
      const matches: ReminderItem[] = gReminders.filter((item: ReminderItem): boolean => item.title === title && !item.fired)
      if (matches.length !== 1) { throw new Error('没有唯一匹配的活跃提醒，请核对标题') }
      let removed: boolean = false
      for (let i: number = 0; i < gReminders.length; i++) {
        if (gReminders[i].id === matches[0].id) {
          const target: ReminderItem = gReminders[i]
          if (target.fallbackTimerId < 0) { await reminderAgentManager.cancelReminder(target.id) }
          // Cancel the in-app fallback timer as well (it would still fire otherwise)
          if (target.fallbackTimerId >= 0) {
            clearTimeout(target.fallbackTimerId)
          }
          removed = true
        }
      }
      const filtered: ReminderItem[] = []
      for (let j: number = 0; j < gReminders.length; j++) {
        if (gReminders[j].id !== matches[0].id) {
          filtered.push(gReminders[j])
        }
      }
      gReminders = filtered
      await saveReminders()
      if (!removed) {
        throw new Error('未找到提醒: ' + title)
      }
      return '已取消提醒: ' + title
    },
    '提醒服务'
  )

  Logger.info('ReminderTools', 'Registered 3 reminder tools')
}
