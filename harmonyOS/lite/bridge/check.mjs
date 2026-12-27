import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer, request } from 'node:https'
import { execFileSync } from 'node:child_process'
import { readFileSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { once } from 'node:events'
import { runInNewContext } from 'node:vm'
import { Client } from '../build/core/Client.js'
import { Demo } from '../build/core/Demo.js'
import { createBridge, listener } from './bridge.mjs'

test('one-use pairing, limited attempts and session lifetime', async () => {
  let clock = 0
  const make = () => createBridge({}, () => clock)
  const locked = make()
  for (let i = 0; i < 5; i++) await locked.handle({ op: 'pair', pin: '000000' })
  assert.ok((await locked.handle({ op: 'pair', pin: locked.pin })).error)
  const late = make()
  clock += 120001
  assert.ok((await late.handle({ op: 'pair', pin: late.pin })).error)
  const { pin, handle } = make()
  const { token } = await handle({ op: 'pair', pin })
  assert.ok(token)
  assert.ok((await handle({ op: 'pair', pin })).error)
  assert.ok((await handle({ op: 'tasks', token: 'invalid' })).expired)
  clock += 3600001
  assert.ok((await handle({ op: 'messages', token })).expired)
})

test('long approvals, stale references, duplicate submissions and arbitrary writes blocked', async () => {
  const item = { title: 'Manager', text: '长'.repeat(10000), actionable: true }
  let writes = 0
  const { pin, handle } = createBridge({
    load: async () => ({ approvals: [item] }),
    decide: async (source, allow) => {
      assert.equal(source, item)
      assert.equal(allow, false)
      writes++
    }
  })
  const { token } = await handle({ op: 'pair', pin })
  const read = () => handle({ op: 'approvals', index: 0, token })
  const reject = ref => handle({ op: 'decide', ref, allow: false, token })
  const large = await read()
  assert.equal(large.ref, '')
  assert.ok(Buffer.byteLength(JSON.stringify(large)) < 4096)
  assert.ok((await reject('')).error)
  item.text = 'read'
  const first = await read()
  const second = await read()
  assert.ok((await reject(first.ref)).error)
  assert.ok((await handle({ op: 'send', token })).error)
  assert.ok((await reject(second.ref)).submitted)
  assert.ok((await reject(second.ref)).error)
  assert.equal(writes, 1)
  await handle({ op: 'exit', token })
  assert.ok((await read()).expired)
})

test('watch JS through HTTPS to the shared client and demo Matrix service', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'at-watch-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const keyFile = join(dir, 'key.pem')
  const certFile = join(dir, 'cert.pem')
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
    '-subj', '/CN=127.0.0.1', '-addext', 'subjectAltName=IP:127.0.0.1',
    '-config', '-', '-keyout', keyFile, '-out', certFile], {
    input: '[req]\ndistinguished_name=dn\n[dn]\nCN=localhost\n',
    stdio: ['pipe', 'ignore', 'pipe']
  })
  const cert = readFileSync(certFile)
  const client = new Client(new Demo())
  await client.login('https://example.invalid', 'demo', 'demo')
  const { pin, handle } = createBridge(client)
  const server = createServer({ cert, key: readFileSync(keyFile) }, listener(handle))
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  t.after(() => server.close())
  const endpoint = 'https://127.0.0.1:' + server.address().port + '/watch'
  let pending
  const fetch = { fetch(options) {
    pending = new Promise((resolve, reject) => {
      const req = request(options.url, { method: options.method, headers: options.header, ca: cert }, res => {
        let data = ''
        res.setEncoding('utf8')
        res.on('data', chunk => { data += chunk })
        res.on('end', () => {
          try {
            assert.ok(!data.includes('access_token'))
            assert.ok(Buffer.byteLength(data) <= 4096)
            options.success({ code: res.statusCode, data })
            resolve()
          } catch (err) { reject(err) }
        })
      })
      req.on('error', reject)
      req.end(options.data)
    })
  } }
  const path = '../entry/src/main/js/MainAbility/pages/index/index'
  const src = readFileSync(new URL(path + '.js', import.meta.url), 'utf8')
  const page = runInNewContext(src.replace(/^import .*$/gm, '').replace('export default', 'const page =') +
    '\npage', { endpoint, fetch, setTimeout, clearTimeout })
  Object.assign(page, page.data)
  const hml = readFileSync(new URL(path + '.hml', import.meta.url), 'utf8')
  // Lite list-item visibility needs a boolean, even when the underlying string is nonempty.
  const visible = marker => {
    const row = hml.split('</list-item>').find(part => part.includes(marker))
    const expression = row?.match(/if="{{(.*?)}}"/)?.[1]
    assert.ok(expression, marker)
    const value = runInNewContext(expression, { ...page })
    assert.equal(typeof value, 'boolean', marker)
    return value
  }
  for (const [, handler] of hml.matchAll(/onclick="(\w+)/g)) assert.equal(typeof page[handler], 'function', handler)
  for (const digit of pin) page.digit(digit)
  await pending
  assert.equal(page.mode, 'home')
  page.open('questions', 0)
  await pending
  assert.equal(page.canDecide, false)
  assert.match(page.detail, /2\. 全文/)
  page.choose('批准')
  assert.equal(page.choice, '')
  page.choose(page.choices[0])
  assert.equal(visible('onclick="submit"'), true)
  page.choose('')
  assert.equal(visible('onclick="submit"'), false)
  page.choose(page.choices[1])
  page.submit()
  page.submit()
  await pending
  assert.match(page.notice, /已提交/)
  page.open('questions', 0)
  await pending
  assert.equal(page.count, 0)
  page.open('tasks', 0)
  await pending
  assert.equal(page.count, 2)
  assert.equal(visible('onclick="previous"'), false)
  assert.equal(visible('onclick="next"'), true)
  page.next()
  await pending
  assert.equal(visible('onclick="previous"'), true)
  assert.equal(visible('onclick="next"'), false)
  assert.equal(page.title, '已完成')
  page.open('messages', 0)
  await pending
  assert.match(page.detail, /测试已完成/)
  page.open('approvals', 0)
  await pending
  assert.equal(page.canDecide, true)
  assert.equal(page.lines.join(''), (page.title + page.detail).replace(/\n/g, ''))
  assert.ok(page.lines.every(line => line.length <= 15))
  assert.equal(visible('onclick="submit"'), false)
  page.choose('批准')
  assert.equal(visible('onclick="submit"'), true)
  assert.equal(visible("choose('')"), true)
  page.choose('')
  assert.equal(visible('onclick="submit"'), false)
  page.submit()
  assert.equal(page.busy, false)
  assert.equal(page.canDecide, true)
  page.choose('批准')
  page.onHide()
  assert.equal(page.choice, '')
  page.open('approvals', 0)
  await pending
  page.choose('拒绝')
  page.submit()
  await pending
  assert.match(page.notice, /已提交/)
  page.open('approvals', 0)
  await pending
  assert.equal(page.count, 0)
  page.home()
  page.exit()
  assert.equal(page.mode, 'disconnect')
  assert.equal(visible('{{notice}}'), true)
  assert.equal(visible('onclick="disconnect"'), true)
  page.home()
  assert.equal(visible('onclick="disconnect"'), false)
  page.disconnect()
  assert.equal(page.mode, 'home')
  assert.equal(page.busy, false)
  page.exit()
  page.disconnect()
  await pending
  assert.equal(page.mode, 'pin')
})

test('single-choice answers bind to the displayed option and never to an approval', async () => {
  const options = [{ id: 'internal', label: '北京', description: '北区' }]
  const question = { options, multiple: false }
  const item = { title: '提问', text: '城市？', questions: [question] }
  const writes = []
  const { pin, handle } = createBridge({
    load: async () => ({ questions: [item] }),
    answer: async (_, drafts) => writes.push(drafts),
    decide: async () => writes.push('approval')
  })
  const { token } = await handle({ op: 'pair', pin })
  const read = () => handle({ op: 'questions', token, index: 0 })
  const card = await read()
  assert.match(card.text, /1\. 北京 — 北区/)
  assert.deepEqual(card.choices, ['选项 1'])
  assert.ok(!JSON.stringify(card).includes('internal'))
  const request = { token, ref: card.ref, op: 'answer', index: 0 }
  assert.ok((await handle({ ...request, op: 'decide', allow: true })).error)
  assert.ok((await handle({ ...request, index: 1 })).error)
  assert.ok((await handle(request)).submitted)
  assert.ok((await handle(request)).error)
  assert.deepEqual(writes, [[{ selected: ['internal'], custom: '' }]])
  question.multiple = true
  assert.equal((await read()).ref, '')
  question.multiple = false
  options[0].description = 'x'.repeat(320)
  assert.equal((await read()).ref, '')
})
