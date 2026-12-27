import { randomBytes, randomInt, randomUUID } from 'node:crypto'
import { createServer } from 'node:https'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import { Client } from '../build/core/Client.js'
import { Demo } from '../build/core/Demo.js'

export class Upstream {
  async request(url, method, token, body) {
    const headers = { 'content-type': 'application/json' }
    if (token) headers.authorization = 'Bearer ' + token
    const response = await fetch(url, {
      method, headers, body: body || undefined, redirect: 'error', signal: AbortSignal.timeout(20000)
    })
    if (!response.ok) throw Error('上游请求失败 ' + response.status)
    return response.text()
  }
}

// A single operator, one watch, no generic API passthrough.
export function createBridge(client, now = Date.now) {
  const pin = String(randomInt(100000, 1000000))
  const deadline = now() + 120000
  let tries = 5
  let token = ''
  let expiry = 0
  let busy = false
  let pending = new Map()

  function card(board, kind, index) {
    const list = board[kind]
    const item = list[index]
    const result = { count: list.length, title: '', text: '', ref: '' }
    if (!item) return { ...result, count: 0 }
    result.title = item.title.slice(0, 48)
    result.text = item.text.length > 320 ? item.text.slice(0, 319) + '…' : item.text
    if (kind === 'questions') {
      const question = item.questions[0]
      const options = question.options
      const detail = [item.text, ...options.map((option, i) =>
        (i + 1) + '. ' + option.label + (option.description ? ' — ' + option.description : ''))].join('\n')
      if (item.questions.length === 1 && !question.multiple && options.length > 0 &&
          options.length <= 9 && item.title.length <= 48 && detail.length <= 320) {
        result.text = detail
        result.choices = options.map((_, i) => '选项 ' + (i + 1))
        result.ref = randomUUID()
        pending.set(result.ref, item)
      } else {
        result.title = '仅查看 · ' + result.title
      }
    }
    if (kind === 'approvals') {
      // Never authorize against truncated information or a client-supplied Matrix identifier.
      if (item.actionable && item.title.length <= 48 && item.text.length <= 320) {
        result.ref = randomUUID()
        pending.set(result.ref, item)
      } else {
        result.title = '仅查看 · ' + result.title
      }
    }
    return result
  }

  async function handle(input) {
    if (input.op === 'pair') {
      if (token || now() >= deadline || tries-- <= 0 || input.pin !== pin) return { error: '配对码无效或已过期' }
      token = randomBytes(24).toString('hex')
      expiry = now() + 3600000
      return { token }
    }
    if (!token || input.token !== token || now() >= expiry) return { error: '请重新配对', expired: true }
    if (busy) return { error: '请稍后刷新' }
    busy = true
    try {
      if (input.op === 'exit') {
        token = ''
        tries = 0
        pending.clear()
        return { expired: true }
      }
      if (input.op === 'answer') {
        const item = pending.get(input.ref)
        const option = item?.questions?.[0]?.options[input.index]
        if (!Number.isSafeInteger(input.index) || !option) return { error: '提问已变化，请刷新' }
        pending.clear()
        await client.answer(item, [{ selected: [option.id], custom: '' }], randomUUID())
        return { submitted: true }
      }
      if (input.op === 'decide') {
        const item = pending.get(input.ref)
        if (!item || item.questions?.length || typeof input.allow !== 'boolean') return { error: '审批已变化，请刷新' }
        pending.clear()
        await client.decide(item, input.allow, randomUUID())
        return { submitted: true }
      }
      if (!['approvals', 'questions', 'tasks', 'messages'].includes(input.op) ||
          !Number.isSafeInteger(input.index) || input.index < 0) return { error: '请求无效' }
      pending.clear()
      return card(await client.load(), input.op, input.index)
    } catch {
      return { error: '请刷新核对最新状态' }
    } finally {
      busy = false
    }
  }
  return { pin, handle }
}

export function listener(handle) {
  return async (req, res) => {
    res.setHeader('content-type', 'application/json')
    res.setHeader('cache-control', 'no-store')
    if (req.method !== 'POST' || req.url !== '/watch' ||
        req.headers['content-type']?.split(';')[0] !== 'application/json') {
      res.writeHead(400).end('{}')
      return
    }
    try {
      let body = ''
      req.setEncoding('utf8')
      for await (const chunk of req) {
        body += chunk
        if (body.length > 1024) throw Error()
      }
      const result = JSON.stringify(await handle(JSON.parse(body)))
      if (Buffer.byteLength(result) > 4096) throw Error()
      res.end(result)
    } catch {
      res.writeHead(400).end('{}')
    }
  }
}

async function main() {
  const env = process.env
  const tls = { cert: readFileSync(env.AT_CERT), key: readFileSync(env.AT_KEY) }
  const demo = process.argv.includes('--demo')
  const client = new Client(demo ? new Demo() : new Upstream())
  if (demo) await client.login('https://example.invalid', 'demo', 'demo')
  else {
    const password = env.AT_PASSWORD
    delete env.AT_PASSWORD
    await client.login(env.AT_SERVER || '', env.AT_USER || '', password)
  }
  const bridge = createBridge(client)
  const server = createServer(tls, listener(bridge.handle))
  let shutdown = false
  async function stop() {
    if (shutdown) return
    shutdown = true
    server.close()
    if (!await client.logout()) console.error('请在其他设备撤销此会话')
  }
  process.once('SIGINT', stop)
  process.once('SIGTERM', stop)
  server.once('error', async () => { console.error('无法监听端口'); await stop(); process.exitCode = 1 })
  server.listen(Number(env.AT_PORT || 8443), env.AT_BIND || '127.0.0.1', () => {
    console.log(demo ? '演示模式' : '已登录', '两分钟内在手表输入配对码', bridge.pin)
    setTimeout(stop, 62 * 60000).unref()
  })
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(() => { console.error('启动失败，请检查证书、账号和实例'); process.exitCode = 1 })
}
