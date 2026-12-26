import { Transport } from './Client'

// No network fallback. The sample exercises the same parsing and submission paths as a live account.
export class Demo implements Transport {
  private body = ''
  private answered = false

  async request(url: string, method: string, token: string, raw: string): Promise<string> {
    const path = url.split('?')[0].split('/').pop()
    const user = '@demo:example.invalid'
    const agent = '@manager:example.invalid'
    const room = '!demo:example.invalid'
    if (path === 'login') return JSON.stringify({ access_token: 'demo', user_id: user })
    if (token !== 'demo') throw new Error('仅供演示')
    if (path === 'logout') return '{}'
    if (path === 'me') return JSON.stringify({ name: 'demo', permissionLevel: 1 })
    if (path === 'managers') return JSON.stringify({ managers: [{ name: 'default', roomID: room, matrixUserID: agent }] })
    if (path === 'teams') return '{"teams":[]}'
    if (path === 'archived') return '{"rooms":[]}'
    if (path === 'tasks') return JSON.stringify({ tasks: [
      { status: 'in_progress', title: '汇总本周发布进展' },
      { status: 'completed', title: '整理测试结果' }
    ] })
    if (method === 'PUT') {
      const data = JSON.parse(raw)
      if (data['com.agentteams.answer']) this.answered = true
      else this.body = data.body
      return '{"event_id":"$submitted"}'
    }
    if (path !== 'sync') throw new Error('未知演示操作')
    const members = [user, agent].map(state_key => ({
      type: 'm.room.member', state_key, content: { membership: 'join' }
    }))
    const events: object[] = [{ type: 'm.room.message', sender: agent, event_id: '$hello',
      origin_server_ts: 1, content: { body: '测试已完成，正在整理本周发布进展。' } }]
    if (!this.answered) events.push({ type: 'm.room.message', sender: agent, event_id: '$read',
      origin_server_ts: 2, content: { body: '读取测试报告以整理周报', 'org.agentteams.approval': {
        version: 1, status: 'pending', tool_name: 'read_file', runtime: 'openclaw',
        severity: 'low', parameters: 'reports/tests.md', request_id: 'demo-1'
      } } })
    if (this.body) events.push({ type: 'm.room.message', sender: user, event_id: '$submitted',
      origin_server_ts: 3, content: { body: this.body } })
    return JSON.stringify({ rooms: { join: { [room]: { state: { events: members }, timeline: { events } } } } })
  }
}
