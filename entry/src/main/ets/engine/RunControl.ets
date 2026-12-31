// Platform-independent execution gate. The engine, not an LLM prompt, enforces policy.
import { ToolCall, ToolDefinition, ToolResult } from '../model/Types'

export type RunPhase = 'thinking' | 'approval' | 'executing' | 'stopping'
export type RunOutcome = 'complete' | 'partial' | 'stopped'
export type ToolRisk = 'local' | 'private' | 'network' | 'write' | 'external'

export interface ToolApprovalRequest {
  name: string
  input: string
  description: string
  risk: ToolRisk
}

export type ToolApproval = (request: ToolApprovalRequest) => Promise<boolean>
export type DispatchTool = (name: string, input: string, id: string) => Promise<ToolResult>
export type BeforeTool = (call: ToolCall) => Promise<void>

export interface RunOptions {
  allowTools: boolean
  approve?: ToolApproval
  useKnowledge?: boolean
  useVectorKnowledge?: boolean
}

export function toolRisk(name: string): ToolRisk {
  if (['get_current_time', 'get_current_date', 'get_weekday'].includes(name)) { return 'local' }
  if (['read_file', 'list_files', 'search_files', 'memory_read', 'memory_list',
    'calendar_query', 'list_reminders', 'task_list'].includes(name)) { return 'private' }
  if (['get_weather', 'web_search', 'web_fetch'].includes(name)) { return 'network' }
  if (['mkdir', 'write_file', 'delete_file', 'copy_file', 'paste_file', 'memory_write',
    'calendar_create', 'create_reminder', 'cancel_reminder', 'task_create', 'task_cancel'].includes(name)) {
    return 'write'
  }
  // Unknown and remote MCP capabilities fail closed.
  return 'external'
}

export function riskLabel(risk: ToolRisk): string {
  switch (risk) {
    case 'local': return '本地计算'
    case 'private': return '读取私人数据 · 结果将发送至模型'
    case 'network': return '联网请求 · 参数将发送至外部服务'
    case 'write': return '修改本机数据或系统状态'
    default: return '外部工具 · 可能读取数据或产生副作用'
  }
}

function fail(id: string, message: string): ToolResult {
  return { toolCallId: id, content: message, isError: true }
}

export class RunControl {
  private stopped: boolean = false
  private calls: number = 0
  private completedSignatures: Set<string> = new Set()
  private ids: Set<string> = new Set()
  private stopListener: (() => void) | null = null
  private abortApproval: (() => void) | null = null

  stop(): void {
    this.stopped = true
    if (this.stopListener) { this.stopListener() }
    if (this.abortApproval) { this.abortApproval() }
  }
  onStop(listener: () => void): void {
    this.stopListener = listener
    if (this.stopped) { listener() }
  }
  isStopped(): boolean { return this.stopped }

  async dispatch(call: ToolCall, tools: ToolDefinition[], options: RunOptions,
    execute: DispatchTool, before: BeforeTool): Promise<ToolResult> {
    if (this.stopped) { return fail(call.id, '已停止：此工具未执行') }
    if (++this.calls > 40) { return fail(call.id, '已达到本轮工具调用上限，未执行') }
    const fnName: string = call.function.name
    const definition: ToolDefinition | undefined = tools.find((def: ToolDefinition): boolean =>
      def.function.name === fnName)
    if (!options.allowTools || !definition) {
      return fail(call.id, '工具不可用或当前为纯对话模式，未执行')
    }
    if (call.id.length === 0 || this.ids.has(call.id)) {
      return fail(call.id, '重复或无效的工具调用 ID，未执行')
    }
    this.ids.add(call.id)
    const raw: string = call.function.arguments
    if (raw.length > 32000) { return fail(call.id, '工具参数超过 32000 字符，未执行') }
    let normalized: string = ''
    try {
      const args: Object = JSON.parse(raw) as Object
      if (args === null || typeof args !== 'object' || Array.isArray(args)) {
        return fail(call.id, '工具参数必须为 JSON 对象，未执行')
      }
      normalized = JSON.stringify(args)
    } catch (_e) {
      return fail(call.id, '工具参数不是完整 JSON，未执行')
    }
    const risk: ToolRisk = toolRisk(fnName)
    const signature: string = fnName + '\n' + normalized
    if ((risk === 'write' || risk === 'external') && this.completedSignatures.has(signature)) {
      return fail(call.id, '本轮已尝试相同的敏感操作，不会自动重复执行')
    }
    if (risk !== 'local') {
      let approved: boolean = false
      if (options.approve) {
        try {
          const request: ToolApprovalRequest = { name: fnName, input: raw,
            description: definition.function.description, risk: risk }
          const approve: ToolApproval = options.approve
          approved = await new Promise<boolean>((resolve: (allowed: boolean) => void): void => {
            let settled: boolean = false
            const finish = (allowed: boolean): void => {
              if (settled) { return }
              settled = true
              this.abortApproval = null
              resolve(allowed)
            }
            this.abortApproval = (): void => { finish(false) }
            if (this.stopped) { finish(false); return }
            approve(request).then((allowed: boolean): void => { finish(allowed) })
              .catch((_e: Error): void => { finish(false) })
          })
        } catch (_e) {
          approved = false
        }
      }
      if (this.stopped) { return fail(call.id, '已停止：此工具未执行') }
      if (!approved) { return fail(call.id, '用户未授权此工具调用，未执行。不要自行绕过。') }
    }
    // Persist an intent checkpoint before any side effect. Failure means no execution.
    await before(call)
    if (this.stopped) { return fail(call.id, '已停止：此工具未执行') }
    if (risk === 'write' || risk === 'external') { this.completedSignatures.add(signature) }
    return await execute(fnName, raw, call.id)
  }
}
