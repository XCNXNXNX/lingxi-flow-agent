// ApiClient - OpenAI-compatible HTTP client for LLM API
// Fixed: uses object literals instead of 'new InterfaceName()' which is illegal in ArkTS
import { http } from '@kit.NetworkKit'
import { util } from '@kit.ArkTS'
import { normalizeModelEndpoint } from './EndpointPolicy'
import { Logger } from '../utils/Logger'
import { ApiConfig, ApiMessage, ApiResponse, ApiChoice, ApiUsage, ToolDefinition, ToolCall, ToolCallFunction } from '../model/Types'

interface ApiRequestBody {
  model: string
  messages: ApiRequestMessage[]
  tools?: ApiRequestTool[]
  max_tokens: number
  temperature: number
  stream: boolean
  thinking?: ThinkingControl
}

interface ThinkingControl {
  type: string
}

interface ApiRequestMessage {
  role: string
  content?: string | null
  tool_calls?: ApiRequestToolCall[]
  tool_call_id?: string
}

interface ApiRequestToolCall {
  id: string
  type: string
  function: ApiRequestFunction
}

interface ApiRequestFunction {
  name: string
  arguments: string
}

interface ApiRequestTool {
  type: string
  function: ApiRequestToolFunction
}

interface ApiRequestToolFunction {
  name: string
  description: string
  parameters: Record<string, Object>
}

interface ApiResponseBody {
  id: string
  choices: ApiResponseChoice[]
  usage: ApiResponseUsage
  error?: ApiResponseError
}

interface ApiResponseChoice {
  index: number
  message: ApiResponseMessage
  finish_reason: string
}

interface ApiResponseMessage {
  role: string
  content: string | null
  reasoning_content?: string | null
  tool_calls?: ApiResponseToolCall[]
}

interface ApiResponseToolCall {
  id: string
  type: string
  function: ApiResponseFunction
}

interface ApiResponseFunction {
  name: string
  arguments: string
}

interface ApiResponseUsage {
  prompt_tokens: number
  completion_tokens: number
  total_tokens: number
}

interface ApiResponseError {
  message: string
  type: string
}

// --- SSE streaming types ---

interface ApiStreamChunk {
  choices?: ApiStreamChoice[]
  usage?: ApiStreamUsage
}

interface ApiStreamUsage {
  prompt_cache_hit_tokens?: number
  prompt_cache_miss_tokens?: number
}

interface ApiStreamChoice {
  index: number
  delta?: ApiStreamDelta
  message?: ApiStreamMessage
  finish_reason?: string | null
}

interface ApiStreamMessage {
  content?: string | null
}

interface ApiStreamDelta {
  content?: string | null
  reasoning_content?: string | null
  tool_calls?: ApiStreamToolCallDelta[]
}

interface ApiStreamToolCallDelta {
  index: number
  id?: string
  type?: string
  function?: ApiStreamFunctionDelta
}

interface ApiStreamFunctionDelta {
  name?: string
  arguments?: string
}

interface ModelsResponseData {
  data: ModelsItem[]
}

interface ModelsItem {
  id: string
}

async function sleepMs(ms: number): Promise<void> {
  const p: Promise<void> = new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms)
  })
  return p
}

export class ApiClient {
  private config: ApiConfig
  private cancelled: boolean = false
  private abortRequest: (() => void) | null = null

  cancel(): void {
    this.cancelled = true
    if (this.abortRequest) { this.abortRequest() }
  }
  // Adaptive: if a request times out (possibly because the provider/gateway chokes
  // on the thinking param), we retry WITHOUT it before giving up.
  private thinkingOptOut: boolean = false

  constructor(config: ApiConfig) {
    this.config = config
  }

  optOutThinking(): void {
    this.thinkingOptOut = true
  }

  updateConfig(config: ApiConfig): void {
    this.config = config
  }

  async sendMessage(messages: ApiMessage[], tools?: ToolDefinition[]): Promise<ApiResponse> {
    if (this.cancelled) { throw new Error('请求已停止') }
    const url: string = normalizeModelEndpoint(this.config.baseUrl) + '/chat/completions'
    const apiMessages: ApiRequestMessage[] = this.buildRequestMessages(messages)
    const body: ApiRequestBody = this.buildRequestBody(apiMessages, tools, false)
    // Retry only a rate limit, never an ambiguous network failure or a malformed response.
    for (let attempt: number = 0; attempt <= 2; attempt++) {
      if (this.cancelled) { throw new Error('请求已停止') }
      const request: http.HttpRequest = http.createHttp()
      const response: http.HttpResponse = await new Promise<http.HttpResponse>(
        (resolve: (value: http.HttpResponse) => void, reject: (error: Error) => void): void => {
          let settled: boolean = false
          const finish = (): boolean => {
            if (settled) { return false }
            settled = true
            this.abortRequest = null
            request.destroy()
            return true
          }
          this.abortRequest = (): void => {
            if (finish()) { reject(new Error('请求已停止')) }
          }
          request.request(url, {
            method: http.RequestMethod.POST,
            header: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Bearer ' + this.config.apiKey
            },
            extraData: JSON.stringify(body),
            connectTimeout: 60000,
            readTimeout: 180000
          }).then((value: http.HttpResponse): void => {
            if (finish()) { resolve(value) }
          }).catch((error: Error): void => {
            if (finish()) { reject(error) }
          })
        })
      if (response.responseCode === 429 && attempt < 2) {
        await sleepMs((attempt + 1) * 1000)
        continue
      }
      if (response.responseCode !== 200) {
        throw new Error('模型服务 HTTP ' + response.responseCode + '，请检查通道配置或余额')
      }
      const result: ApiResponseBody = JSON.parse(response.result as string) as ApiResponseBody
      if (result.error || !result.choices || result.choices.length === 0) {
        throw new Error('模型没有返回有效结果')
      }
      return this.parseResponse(result)
    }
    throw new Error('模型请求失败')
  }

  private buildRequestMessages(messages: ApiMessage[]): ApiRequestMessage[] {
    const apiMessages: ApiRequestMessage[] = []
    for (let i: number = 0; i < messages.length; i++) {
      const m: ApiMessage = messages[i]
      const msg: ApiRequestMessage = { role: m.role }
      if (m.content !== undefined && m.content !== null) {
        msg.content = m.content
      }
      if (m.toolCalls && m.toolCalls.length > 0) {
        const tcList: ApiRequestToolCall[] = []
        for (let j: number = 0; j < m.toolCalls.length; j++) {
          const tc: ToolCall = m.toolCalls[j]
          const fn: ApiRequestFunction = {
            name: tc.function.name,
            arguments: tc.function.arguments
          }
          const reqTc: ApiRequestToolCall = {
            id: tc.id,
            type: tc.type,
            function: fn
          }
          tcList.push(reqTc)
        }
        msg.tool_calls = tcList
      }
      if (m.toolCallId) {
        msg.tool_call_id = m.toolCallId
      }
      apiMessages.push(msg)
    }
    return apiMessages
  }

  private buildRequestBody(apiMessages: ApiRequestMessage[], tools: ToolDefinition[] | undefined, stream: boolean): ApiRequestBody {
    const body: ApiRequestBody = {
      model: this.config.model,
      messages: apiMessages,
      max_tokens: this.config.maxTokens,
      temperature: this.config.temperature,
      stream: stream
    }
    // DeepSeek API defaults to thinking mode (enabled) - each request spends minutes
    // on hidden reasoning before answering. Disable it for non-reasoner models so
    // simple questions get instant replies. Also covers third-party hosts serving
    // DeepSeek models (e.g. SiliconFlow deepseek-ai/DeepSeek-V3).
    const baseLower: string = this.config.baseUrl.toLowerCase()
    const modelLower: string = this.config.model.toLowerCase()
    const isDeepSeek: boolean = baseLower.indexOf('deepseek') >= 0 || modelLower.indexOf('deepseek') >= 0
    const isReasoner: boolean = modelLower.indexOf('reasoner') >= 0 || modelLower.indexOf('r1') >= 0
    if (isDeepSeek && !isReasoner && !this.thinkingOptOut) {
      const thinkingCtl: ThinkingControl = { type: 'disabled' }
      body.thinking = thinkingCtl
    }
    if (tools && tools.length > 0) {
      const toolList: ApiRequestTool[] = []
      for (let i: number = 0; i < tools.length; i++) {
        const t: ToolDefinition = tools[i]
        const fn: ApiRequestToolFunction = {
          name: t.function.name,
          description: t.function.description,
          parameters: t.function.parameters as Record<string, Object>
        }
        const reqTool: ApiRequestTool = {
          type: t.type,
          function: fn
        }
        toolList.push(reqTool)
      }
      body.tools = toolList
    }
    return body
  }

  /**
   * Streaming (SSE) chat completion.
   * onDelta(text, finishReason, reasoningText) is called on every delta with accumulated text.
   * Tool calls are accumulated as data; no effects occur until a complete response returns.
   * Resolves with the full ApiResponse once the stream ends ([DONE] or dataEnd).
   */
  async sendMessageStream(
    messages: ApiMessage[],
    tools: ToolDefinition[] | undefined,
    onDelta: (text: string, finishReason: string, reasoningText: string) => void
  ): Promise<ApiResponse> {
    if (this.cancelled) { throw new Error('请求已停止') }
    const url: string = normalizeModelEndpoint(this.config.baseUrl) + '/chat/completions'
    const apiMessages: ApiRequestMessage[] = this.buildRequestMessages(messages)
    const body: ApiRequestBody = this.buildRequestBody(apiMessages, tools, true)
    const httpRequest: http.HttpRequest = http.createHttp()
    const decoder: util.TextDecoder = new util.TextDecoder('utf-8')
    const toolCallMap: Map<number, ToolCall> = new Map()

    // Latency telemetry: pin down WHERE the time goes (queue vs prefill vs stream)
    const reqStartAt: number = Date.now()
    let firstByteAt: number = 0
    let firstByteLogged: boolean = false

    let buffer: string = ''
    let accText: string = ''
    let accReasoning: string = ''
    let finishReason: string = ''
    let resolved: boolean = false
    let receivedDone: boolean = false
    let dataEnded: boolean = false
    let lastDataAt: number = Date.now()


    return new Promise<ApiResponse>((resolve: (resp: ApiResponse) => void, reject: (err: Error) => void): void => {
      // Watchdog: providers may queue requests during peak hours - first token can take
      // 1-3 minutes. 90s was too aggressive: killing the stream then retrying
      // non-streaming meant QUEUEING TWICE (double the wait). Now 180s, and queue
      // timeouts fail fast instead of falling back (see AgentCore).
      const watchdog: number = setInterval((): void => {
        if (resolved) {
          clearInterval(watchdog)
          return
        }
        // FIRST-BYTE STALL: 30s without any data while streaming - on emulator/network
        // stacks that buffer SSE this means 'never'. Fail fast with a special error so
        // AgentCore retries as NON-STREAM (bypasses the buffering path) instead of
        // waiting 300s for a response that will never arrive.
        if (firstByteAt === 0 && Date.now() - reqStartAt > 30000) {
          resolved = true
          clearInterval(watchdog)
          this.abortRequest = null
          httpRequest.destroy()
          Logger.warn('ApiClient', 'STREAM first-byte stall after 30s, auto fallback to non-stream')
          reject(new Error('首字节等待超时（30 秒未收到数据），自动切换非流式重试'))
          return
        }
        if (Date.now() - lastDataAt > 300000) {
          resolved = true
          clearInterval(watchdog)
          this.abortRequest = null
          httpRequest.destroy()
          const waitedSec: number = Math.round((Date.now() - reqStartAt) / 1000)
          const byteInfo: string = firstByteAt > 0
            ? '已收到数据（首字节 ' + Math.round((firstByteAt - reqStartAt) / 1000) + 's 后到达），但后续中断'
            : '从未收到任何数据（网络层无响应）'
          Logger.warn('ApiClient', 'STREAM timeout after ' + waitedSec + 's, ' + byteInfo)
          reject(new Error('AI 响应超时：等待 ' + waitedSec + ' 秒，' + byteInfo +
            '。请依次排查：1) 用电脑 curl 同地址同 Key 测速（见帮助）；2) 换真机测试（模拟器网络可能有兼容问题）；3) 换 API Key 或服务商'))
        }
      }, 5000)

      this.abortRequest = (): void => {
        if (resolved) { return }
        resolved = true
        clearInterval(watchdog)
        this.abortRequest = null
        httpRequest.destroy()
        reject(new Error('请求已停止'))
      }
      const finalize = (): void => {
        if (resolved) {
          return
        }
        resolved = true
        clearInterval(watchdog)
        this.abortRequest = null
        httpRequest.destroy()
        const totalMs: number = Date.now() - reqStartAt
        Logger.info('ApiClient', 'STREAM done in ' + (totalMs / 1000).toFixed(1) + 's' +
          ' firstByte=' + (firstByteAt > 0 ? ((firstByteAt - reqStartAt) / 1000).toFixed(1) + 's' : 'NEVER') +
          ' text=' + accText.length + ' reasoning=' + accReasoning.length)
        const toolCalls: ToolCall[] = []
        toolCallMap.forEach((tc: ToolCall): void => {
          toolCalls.push(tc)
        })
        const apiMessage: ApiMessage = {
          role: 'assistant',
          content: accText,
          reasoning: accReasoning.length > 0 ? accReasoning : undefined,
          toolCalls: toolCalls.length > 0 ? toolCalls : undefined
        }
        const apiChoice: ApiChoice = {
          index: 0,
          message: apiMessage,
          finishReason: finishReason
        }
        const apiUsage: ApiUsage = {
          promptTokens: 0,
          completionTokens: 0,
          totalTokens: 0
        }
        const apiResponse: ApiResponse = {
          id: 'stream',
          choices: [apiChoice],
          usage: apiUsage
        }
        resolve(apiResponse)
      }

      httpRequest.on('dataReceive', (data: ArrayBuffer): void => {
        if (resolved) { return }
        lastDataAt = Date.now()
        if (!firstByteLogged) {
          firstByteLogged = true
          firstByteAt = lastDataAt
          Logger.info('ApiClient', 'STREAM first byte after ' + ((firstByteAt - reqStartAt) / 1000).toFixed(1) + 's')
        }
        buffer += decoder.decodeWithStream(new Uint8Array(data))
        let idx: number = buffer.indexOf('\n')
        while (idx >= 0) {
          const line: string = buffer.substring(0, idx).trim()
          buffer = buffer.substring(idx + 1)
          if (line.startsWith('data:')) {
            const payload: string = line.substring(5).trim()
            if (payload === '[DONE]') {
              receivedDone = true
              return
            }
            try {
              const chunk: ApiStreamChunk = JSON.parse(payload) as ApiStreamChunk
              // DeepSeek context-cache telemetry (last chunk carries usage)
              if (chunk.usage) {
                Logger.info('ApiClient', 'cache hit=' + (chunk.usage.prompt_cache_hit_tokens || 0) +
                  ' miss=' + (chunk.usage.prompt_cache_miss_tokens || 0))
              }
              if (!chunk.choices || chunk.choices.length === 0) {
                idx = buffer.indexOf('\n')
                continue
              }
              const choice: ApiStreamChoice = chunk.choices[0]
              if (choice.finish_reason && choice.finish_reason.length > 0) {
                finishReason = choice.finish_reason
              }
              const delta: ApiStreamDelta | undefined = choice.delta
              if (delta) {
                if (delta.reasoning_content && delta.reasoning_content.length > 0) {
                  accReasoning += delta.reasoning_content
                }
                if (delta.content && delta.content.length > 0) {
                  accText += delta.content
                  onDelta(accText, finishReason, accReasoning)
                }
                if (delta.tool_calls && delta.tool_calls.length > 0) {
                  this.accumulateToolCall(toolCallMap, delta.tool_calls)
                }
              } else if (choice.message && choice.message.content && choice.message.content.length > 0) {
                // Non-standard provider: full message in one chunk instead of deltas
                accText = choice.message.content
                onDelta(accText, finishReason, accReasoning)
              }
            } catch (_e) {
              // ignore malformed frames (keep-alive etc.)
            }
          }
          idx = buffer.indexOf('\n')
        }
      })

      httpRequest.on('dataEnd', (): void => {
        dataEnded = true
      })

      httpRequest.requestInStream(url, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Accept': 'text/event-stream',
          'Authorization': 'Bearer ' + this.config.apiKey
        },
        extraData: JSON.stringify(body),
        connectTimeout: 60000,
        readTimeout: 180000
      }).then((responseCode: number): void => {
        if (responseCode !== 200) {
          if (resolved) {
            return
          }
          resolved = true
          clearInterval(watchdog)
          this.abortRequest = null
          httpRequest.destroy()
          reject(new Error('模型服务 HTTP ' + responseCode))
          return
        }
        if (!resolved && (receivedDone || dataEnded) && finishReason.length > 0) {
          finalize()
        } else if (!resolved) {
          resolved = true
          clearInterval(watchdog)
          this.abortRequest = null
          httpRequest.destroy()
          reject(new Error('流式回复未完整结束，已阻止工具执行'))
        }
      }).catch((e: Error): void => {
        if (resolved) {
          return
        }
        resolved = true
        clearInterval(watchdog)
        this.abortRequest = null
        httpRequest.destroy()
        reject(e as Error)
      })
    })
  }

  // Accumulate streaming tool_call deltas (fragments arrive across chunks)
  private accumulateToolCall(map: Map<number, ToolCall>, deltas: ApiStreamToolCallDelta[]): void {
    for (let i: number = 0; i < deltas.length; i++) {
      const d: ApiStreamToolCallDelta = deltas[i]
      let tc: ToolCall | undefined = map.get(d.index)
      if (!tc) {
        tc = {
          id: d.id || '',
          type: 'function',
          function: { name: '', arguments: '' }
        }
        map.set(d.index, tc)
      }
      if (d.id && d.id.length > 0) {
        tc.id = d.id
      }
      if (d.function) {
        if (d.function.name && d.function.name.length > 0) {
          tc.function.name += d.function.name
        }
        if (d.function.arguments && d.function.arguments.length > 0) {
          tc.function.arguments += d.function.arguments
        }
      }

    }
  }

  private parseResponse(body: ApiResponseBody): ApiResponse {
    const choice: ApiResponseChoice = body.choices[0]
    const message: ApiResponseMessage = choice.message

    let toolCalls: ToolCall[] | undefined = undefined
    if (message.tool_calls && message.tool_calls.length > 0) {
      toolCalls = []
      for (let i: number = 0; i < message.tool_calls.length; i++) {
        const tc: ApiResponseToolCall = message.tool_calls[i]
        const fn: ToolCallFunction = {
          name: tc.function.name,
          arguments: tc.function.arguments
        }
        const toolCall: ToolCall = {
          id: tc.id,
          type: 'function',
          function: fn
        }
        toolCalls.push(toolCall)
      }
    }

    const apiMessage: ApiMessage = {
      role: message.role as ('system' | 'user' | 'assistant' | 'tool'),
      content: message.content,
      reasoning: message.reasoning_content && message.reasoning_content.length > 0 ? message.reasoning_content : undefined,
      toolCalls: toolCalls
    }

    const apiChoice: ApiChoice = {
      index: choice.index,
      message: apiMessage,
      finishReason: choice.finish_reason
    }

    const apiUsage: ApiUsage = {
      promptTokens: body.usage ? body.usage.prompt_tokens : 0,
      completionTokens: body.usage ? body.usage.completion_tokens : 0,
      totalTokens: body.usage ? body.usage.total_tokens : 0
    }

    const apiResponse: ApiResponse = {
      id: body.id,
      choices: [apiChoice],
      usage: apiUsage
    }

    return apiResponse
  }

  async fetchModels(modelsUrl: string): Promise<string[]> {
    const base: string = normalizeModelEndpoint(this.config.baseUrl)
    const expected: string = base + '/models'
    // The configured provider is the only recipient of its key.
    if (modelsUrl !== expected) { throw new Error('模型目录地址与模型通道不一致') }
    const request: http.HttpRequest = http.createHttp()
    try {
      const response: http.HttpResponse = await request.request(expected, {
        method: http.RequestMethod.GET,
        header: { 'Authorization': 'Bearer ' + this.config.apiKey },
        connectTimeout: 10000, readTimeout: 10000
      })
      if (response.responseCode !== 200) { throw new Error('模型目录 HTTP ' + response.responseCode) }
      const data: ModelsResponseData = JSON.parse(response.result as string) as ModelsResponseData
      const names: string[] = []
      for (let i: number = 0; i < data.data.length && i < 100; i++) {
        if (data.data[i].id) { names.push(data.data[i].id) }
      }
      return names
    } finally { request.destroy() }
  }
}
