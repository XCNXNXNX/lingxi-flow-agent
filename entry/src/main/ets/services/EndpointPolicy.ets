// Don't send bearer keys to unencrypted remote endpoints or ambiguous URLs.
export function normalizeModelEndpoint(raw: string): string {
  const value: string = raw.trim().replace(/\/+$/, '')
  if (!value || /[\s?#@\\]/.test(value)) {
    throw new Error('API 地址必须是完整 Base URL，不能包含用户名、查询或片段')
  }
  const secure: boolean = /^https:\/\/[^/]+(?:\/.*)?$/i.test(value)
  const loopback: boolean = /^http:\/\/(?:127\.0\.0\.1|localhost|\[::1\])(?::\d+)?(?:\/.*)?$/i.test(value)
  if (!secure && !loopback) { throw new Error('远程模型通道需要 HTTPS；HTTP 仅允许本机回环地址') }
  return value.replace(/\/chat\/completions$/i, '').replace(/\/models$/i, '')
}
