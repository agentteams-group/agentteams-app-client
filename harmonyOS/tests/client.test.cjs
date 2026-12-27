const { test } = require('node:test')
const assert = require('node:assert/strict')
const { Client } = require('../build/tests/Client.js')
const { Demo } = require('../build/tests/Demo.js')

test('offline demo uses real client logic and never contacts a server', async () => {
  const client = new Client(new Demo())
  const board = await client.login('https://example.invalid', 'demo', 'demo')
  assert.equal(board.tasks.length, 2)
  await client.send(board.routes[0], '本周进展', 'tx')
  assert.equal((await client.load()).messages[0].text, '@manager 本周进展')
  await client.decide(board.approvals[0], false, 'tx2')
  assert.deepEqual((await client.load()).approvals, [])
  assert.equal(await client.logout(), true)
})

const host = 'https://teams.test'
const user = '@me:demo'
const agent = '@manager:demo'
const room = '!dm:demo'
const approval = 'org.agentteams.approval'
const member = state_key => ({ type: 'm.room.member', state_key, content: { membership: 'join' } })
const message = (event_id, content, sender = agent) => ({ type: 'm.room.message', sender, event_id, content })

class Server {
  writes = []
  state = [member(user), member(agent)]
  requestData = { version: 1, runtime: 'openclaw', request_id: 'r', tool_name: 'read_file',
    severity: 'low', parameters: 'test.md', status: 'pending' }
  content = { body: '查看文件', [approval]: this.requestData }
  events = [message('$a', this.content), message('$b', { body: 'hello' })]
  archived = []
  level = 1
  teams = []
  async request(url, method, token, body) {
    assert.equal(new URL(url).origin, host)
    const path = new URL(url).pathname
    if (path === '/_matrix/client/v3/login') {
      assert.equal(token, '')
      assert.equal(method, 'POST')
      assert.equal(JSON.parse(body).identifier.user, 'me')
      return JSON.stringify({ access_token: 'fixture', user_id: user })
    }
    assert.equal(token, 'fixture')
    if (method !== 'GET') {
      this.writes.push({ path, method, body: JSON.parse(body) })
      return JSON.stringify({ status: 'submitted', event_id: '$sent' })
    }
    switch (path) {
      case '/api/v1/me': return JSON.stringify({ permissionLevel: this.level, name: 'me' })
      case '/api/v1/managers':
        assert.equal(this.level, 1)
        return JSON.stringify({ managers: [{ name: 'default', roomID: room, matrixUserID: agent }] })
      case '/api/v1/teams': return JSON.stringify({ teams: this.teams })
      case '/api/v1/task-rooms/archived': return JSON.stringify({ rooms: this.archived })
      case '/api/v1/tasks': return JSON.stringify({ tasks: [{ title: '构建', status: 'in_progress' }] })
      case '/_matrix/client/v3/sync':
        assert.equal(JSON.parse(new URL(url).searchParams.get('filter')).room.timeline.limit, 50)
        return JSON.stringify({ rooms: { join: { [room]: {
          state: { events: this.state }, timeline: { events: this.events }
        } } } })
      default: throw Error(path)
    }
  }
}
async function start(server = new Server()) {
  const client = new Client(server)
  const board = await client.login(host, 'me', 'not-saved')
  return { client, board, server }
}

test('HTTPS origin only, session restoration, logout and account isolation', async () => {
  const { client, server } = await start()
  assert.ok(!client.session().includes('not-saved'))
  const restored = new Client(server)
  for (const bad of ['http://teams.test', 'https://other@teams.test', host + '/path']) {
    await assert.rejects(restored.login(bad, 'me', 'pw'))
  }
  assert.equal(restored.restore(client.session()), user)
  await assert.rejects(restored.login('https://other.test', 'me', 'pw'))
  assert.equal((await restored.load()).messages[0].text, 'hello')
  assert.equal(await restored.logout(), true)
  assert.equal(server.writes[0].path, '/_matrix/client/v3/logout')
  await assert.rejects(restored.load())
  assert.throws(() => restored.session())
})

test('task status, direct message, mentions and transaction', async () => {
  const { client, server, board } = await start()
  assert.equal(board.tasks[0].title, '进行中')
  await client.send(board.routes[0], ' 查询进度 ', 'tx')
  assert.deepEqual(server.writes[0], {
    method: 'PUT', path: '/_matrix/client/v3/rooms/!dm%3Ademo/send/m.room.message/tx',
    body: { body: '@manager 查询进度', msgtype: 'm.text', 'm.mentions': { user_ids: [agent] } }
  })
})

test('low risk tool approval links to source and cannot be submitted twice', async () => {
  const { client, server, board } = await start()
  await client.decide(board.approvals[0], true, 'tx')
  const { body } = server.writes[0]
  assert.equal(body.body, '@manager /approve r allow-once')
  assert.equal(body['m.relates_to']['m.in_reply_to'].event_id, '$a')
  assert.equal(body['com.agentteams.answer'].actor, user)
  await assert.rejects(client.decide(board.approvals[0], false, 'tx2'))
  assert.equal(server.writes.length, 1)
})

test('structured rejection binds agent, context and actor', async () => {
  const server = new Server()
  Object.assign(server.requestData, { runtime: 'codex', context_id: 'x', reply_format: 'com.agentteams.answer' })
  const { client, board } = await start(server)
  await client.decide(board.approvals[0], false, 'tx')
  assert.deepEqual(server.writes[0].body['com.agentteams.answer'], {
    agent_id: agent, actor: user, kind: 'tool_approval', context_id: 'x',
    answer: 'rejected', tool_name: 'read_file', confirmation_id: 'r'
  })
})

test('task review goes to Controller only for the addressed user', async () => {
  const server = new Server()
  Object.assign(server.requestData, { runtime: 'task', task_id: 'build', request_id: 'task-review-v1:r',
    context_id: 's', reply_format: 'task_review', tool_name: 'review' })
  const { client, board } = await start(server)
  assert.equal(board.approvals.length, 0)
  server.content['m.mentions'] = { user_ids: [user] }
  await client.decide((await client.load()).approvals[0], false, 'tx')
  assert.deepEqual(server.writes, [{ method: 'POST', path: '/api/v1/tasks/build/review-decision',
    body: { requestId: 'task-review-v1:r', submissionId: 's', eventId: '$a', decision: 'rejected' } }])
})

test('non-owner can reach only their own team leader', async () => {
  const server = new Server()
  server.level = 2
  server.teams = [{ name: 'dev', leaderName: 'lead', leaderDMRoomID: room, admin: { matrixUserId: user },
    workerMembers: [{ name: 'lead', matrixUserID: agent }] }]
  const { client, board } = await start(server)
  assert.equal(board.routes[0].name, 'dev')
  server.teams[0].admin.matrixUserId = '@other:demo'
  await assert.rejects(client.send(board.routes[0], 'hello', 'tx'))
  assert.equal(server.writes.length, 0)
})

for (const [reason, change] of Object.entries({
  archived: s => s.archived.push({ room_id: room }),
  group: s => s.state.push(member('@third:demo')),
  encrypted: s => s.state.push({ type: 'm.room.encryption' }),
  left: s => s.events.push({ ...member(agent), content: { membership: 'leave' } }),
  restricted: s => s.state.push({ type: 'm.room.power_levels', state_key: '', content: { events_default: 50 } }),
  expired: s => { s.requestData.expires_at = 1 },
  edited: s => s.events.push(message('$edit', { 'm.relates_to': { rel_type: 'm.replace', event_id: '$a' } })),
  redacted: s => s.events.push({ type: 'm.room.redaction', redacts: '$a' }),
  answered: s => s.events.push(message('$c', { 'com.agentteams.answer': { confirmation_id: 'r' } }, user)),
  cancelled: s => s.events.push(message('$d', { [approval]: { ...s.requestData, status: 'cancelled' } })),
  recipient: s => { s.content['m.mentions'] = { user_ids: ['@other:demo'] } },
  parameters: s => { s.requestData.parameters = 'other.md' }
})) {
  test('revalidate before decision: ' + reason, async () => {
    const { client, server, board } = await start()
    change(server)
    await assert.rejects(client.decide(board.approvals[0], true, 'tx'), /审批已变化/)
    assert.equal(server.writes.length, 0)
  })
}

test('unknown and risky tools remain read-only', async () => {
  for (const change of [{ severity: 'high' }, { tool_name: 'shell' }, { parameters: 'x'.repeat(241) },
    { request_id: 'r injected' }, { risk_details: 'sensitive' }]) {
    const server = new Server()
    Object.assign(server.requestData, change)
    const { board, client } = await start(server)
    assert.equal(board.approvals[0].actionable, false)
    await assert.rejects(client.decide(board.approvals[0], true, 'tx'))
    assert.equal(server.writes.length, 0)
  }
})

test('structured decisions match the exact source, agent and context', async () => {
  const server = new Server()
  Object.assign(server.requestData, { runtime: 'antigravity', context_id: 'x', reply_format: 'com.agentteams.answer' })
  const { client } = await start(server)
  const data = { kind: 'tool_approval', actor: user, agent_id: agent, context_id: 'x',
    confirmation_id: 'r', answer: 'approved' }
  const link = { rel_type: 'm.reference', event_id: '$a' }
  const reply = message('$reply', {}, user)
  server.events.push(reply)
  for (const [patch, relation] of [
    [{ context_id: 'other' }, link], [{ actor: agent }, link], [{ agent_id: user }, link],
    [{ answer: 'unknown' }, link], [{ kind: 'other' }, link], [{}, {}], [{}, { ...link, event_id: '$other' }]
  ]) {
    reply.content = { 'com.agentteams.answer': { ...data, ...patch }, 'm.relates_to': relation }
    assert.equal((await client.load()).approvals.length, 1)
  }
  for (const relation of [link, { 'm.in_reply_to': { event_id: '$a' } }]) {
    reply.content = { 'com.agentteams.answer': data, 'm.relates_to': relation }
    assert.equal((await client.load()).approvals.length, 0)
  }
})

test('terminal receipts supersede pending cards in either sync order', async () => {
  const server = new Server()
  Object.assign(server.requestData, { runtime: 'antigravity', context_id: 'x', reply_format: 'com.agentteams.answer' })
  const { client, board } = await start(server)
  for (const status of ['approved', 'rejected', 'expired', 'cancelled']) {
    const receipt = message('$receipt', { [approval]: { ...server.requestData, status, context_id: 'other' } })
    server.events.unshift(receipt)
    assert.equal((await client.load()).approvals.length, 1)
    receipt.content[approval].context_id = 'x'
    assert.equal((await client.load()).approvals.length, 0)
    await assert.rejects(client.decide(board.approvals[0], true, 'tx'), /审批已变化/)
    server.events.push(server.events.shift())
    assert.equal((await client.load()).approvals.length, 0)
    server.events.pop()
  }
  assert.equal(server.writes.length, 0)
})
