export interface Transport {
  request(url: string, method: string, token: string, body: string): Promise<string>
}

export class Route {
  constructor(public room: string, public agent: string, public name: string) {}
}

export class Choice {
  constructor(public id: string, public label: string, public description: string = '') {}
}

export class Question {
  constructor(public id: string, public text: string, public multiple: boolean, public options: Choice[]) {}
}

export class ResponseDraft {
  constructor(public selected: string[] = [], public custom: string = '') {}
}

export class Item {
  questions: Question[] = []
  confirmation = ''
  revision = ''
  constructor(public title: string, public text: string, public route?: Route,
    public event = '', public approval = '', public actionable = false, public time = 0) {}
}

export class Board {
  routes: Route[] = []
  approvals: Item[] = []
  questions: Item[] = []
  messages: Item[] = []
  tasks: Item[] = []
}

const originPattern = /^https:\/\/[A-Za-z0-9.-]+(:[0-9]{1,5})?$/
const matrix = '/_matrix/client/v3'
const api = '/api/v1'
const key = 'org.agentteams.approval'
const answer = 'com.agentteams.answer'
const filter = JSON.stringify({ room: { timeline: { limit: 50 },
  state: { types: ['m.room.member', 'm.room.encryption', 'm.room.power_levels'] } },
  presence: { types: [] } })

type Data = Record<string, any>
const valid = (s: unknown): s is string => typeof s === 'string' && !!s.trim()
const id = (s: unknown) => valid(s) && /^[A-Za-z0-9_.:-]+$/.test(s) && s !== '.' && s !== '..'

function permitted(a: Data): boolean {
  if (a.version !== 1 || !id(a.request_id) || !valid(a.tool_name)) return false
  if (a.parameters !== undefined && (typeof a.parameters !== 'string' || a.parameters.length > 240)) return false
  if (a.severity !== 'low' && !(a.runtime === 'task' && a.severity == null)) return false
  if (a.risk_details) return false
  if (a.runtime === 'task') {
    return a.reply_format === 'task_review' && a.request_id.startsWith('task-review-v1:') &&
      id(a.task_id) && !a.task_id.includes(':') && id(a.context_id) && !a.context_id.includes(':')
  }
  if (!valid(a.runtime) || a.request_id.startsWith('task-review-v1:') || !valid(a.parameters) ||
      !['read', 'read_file', 'list_files'].includes(a.tool_name.toLowerCase())) return false
  if (a.reply_format === answer) return id(a.context_id)
  return !a.reply_format && ['openclaw', 'qwenpaw'].includes(a.runtime)
}

function canPost(events: Data[], user: string, agent: string): boolean {
  const members = new Set<string>()
  let levels: Data = {}
  for (const e of events) {
    if (e.type === 'm.room.encryption') return false
    if (e.type === 'm.room.member') {
      if (e.content?.membership === 'join') members.add(e.state_key)
      else members.delete(e.state_key)
    }
    if (e.type === 'm.room.power_levels' && e.state_key === '') levels = e.content
  }
  const power = levels.users?.[user] ?? levels.users_default ?? 0
  const required = levels.events?.['m.room.message'] ?? levels.events_default ?? 0
  return members.size === 2 && members.has(agent) && members.has(user) &&
    Number.isInteger(power) && Number.isInteger(required) && power >= required
}

function approvalRef(a: Data): string {
  return JSON.stringify([a.runtime, a.context_id, a.request_id])
}

function answered(m: Data, user: string, agent: string, event: string, a: Data): boolean {
  const reply = m.content?.[answer]
  if (m.type !== 'm.room.message' || m.sender !== user || !reply || reply.confirmation_id !== a.request_id) return false
  if (a.reply_format !== answer) return true
  const relation = m.content['m.relates_to']
  const source = relation?.['m.in_reply_to']?.event_id ??
    (relation?.rel_type === 'm.reference' ? relation.event_id : undefined)
  return source === event && (reply.actor === undefined || reply.actor === user) &&
    reply.kind === 'tool_approval' && reply.agent_id === agent && reply.context_id === a.context_id &&
    (reply.answer === 'approved' || reply.answer === 'rejected')
}

function confirmations(content: Data): Data[] {
  const run = content?.['org.agentteams.run']
  if (run?.version !== '1' || !Array.isArray(run.blocks)) return []
  return run.blocks.filter((b: Data) => b?.type === 'confirmation').map((b: Data) => b.payload ?? b)
}

function questionItem(e: Data, block: Data, route: Route, user: string): Item | undefined {
  if (!valid(block.confirmation_id) || (block.status != null && block.status !== 'pending') ||
      block.reply_format !== answer || (block.requested_of && block.requested_of !== user)) return
  // requested_of identifies the respondent. Matrix mentions only route notifications.
  const deadline = block.expires_at > 0 ? block.expires_at : e.origin_server_ts + 1800000
  if (!Number.isFinite(deadline) || deadline <= Date.now()) return
  const source = block.questions ?? [block]
  if (!Array.isArray(source) || !source.length) return
  const item = new Item(route.name + ' · 提问', '', route, e.event_id, '', false, e.origin_server_ts)
  item.confirmation = block.confirmation_id
  item.revision = JSON.stringify([block, deadline])
  for (const q of source) {
    const key = q?.id ?? String(item.questions.length)
    if (!valid(q?.question) || !valid(key) || item.questions.some(v => v.id === key) ||
        !Array.isArray(q.options ?? [])) return
    const options: Choice[] = []
    for (const option of q.options ?? []) {
      if (!valid(option?.id) || !valid(option.label) || options.some(v => v.id === option.id)) return
      options.push(new Choice(option.id, option.label, valid(option.description) ? option.description : ''))
    }
    item.questions.push(new Question(key, q.question, q.multi_select === true, options))
  }
  item.text = item.questions.map(q => q.text).join('\n')
  return item
}

function questionKey(item: Item): string {
  return JSON.stringify([item.route?.room, item.event, item.confirmation])
}

function collect(board: Board, route: Route, room: Data, user: string): void {
  const events: Data[] = [...(room.state?.events ?? []), ...(room.timeline?.events ?? [])]
  if (!canPost(events, user, route.agent)) return
  board.routes.push(route)
  // Suppress changed sources until the user can inspect the edit on a full client.
  const changed = new Set<string>()
  for (const e of events) {
    if (e.type === 'm.room.redaction') changed.add(e.redacts ?? e.content?.redacts)
    const relation = e.content?.['m.relates_to']
    if (relation?.rel_type === 'm.replace') changed.add(relation.event_id)
  }
  const closed = new Set<string>()
  const seen = new Set<string>()
  // A terminal receipt can precede its source in a replayed timeline.
  for (const e of events) {
    if (e.type === 'm.room.message' && e.sender === route.agent && valid(e.event_id) &&
        !changed.has(e.event_id) && e.content?.['m.relates_to']?.rel_type !== 'm.replace') {
      for (const b of confirmations(e.content)) {
        if (['answered', 'cancelled', 'expired'].includes(b.status)) closed.add(b.confirmation_id)
      }
    }
    const a = e.content?.[key]
    if (e.type === 'm.room.message' && e.sender === route.agent && valid(e.event_id) &&
        !changed.has(e.event_id) && e.content?.['m.relates_to']?.rel_type !== 'm.replace' &&
        a && ['approved', 'rejected', 'cancelled', 'expired'].includes(a.status)) seen.add(approvalRef(a))
  }
  for (const e of events.reverse()) {
    const c = e.content
    if (e.type !== 'm.room.message' || !valid(e.event_id) || !c || changed.has(e.event_id) ||
        c['m.relates_to']?.rel_type === 'm.replace' || c[answer]) continue
    const a = c[key]
    if (!a) {
      const blocks = confirmations(c)
      if (e.sender === route.agent && blocks.some(b => b.reply_format === answer ||
          closed.has(b.confirmation_id))) {
        for (const block of blocks) {
          if (closed.has(block.confirmation_id)) continue
          const item = questionItem(e, block, route, user)
          if (!item) continue
          closed.add(item.confirmation)
          const sent = events.some(m => {
            const reply = m.content?.[answer]
            const link = m.content?.['m.relates_to']
            const source = link?.['m.in_reply_to']?.event_id ??
              (link?.rel_type === 'm.reference' ? link.event_id : undefined)
            return m.type === 'm.room.message' && m.sender === user && source === item.event &&
              reply?.kind === 'ask_user' && reply.agent_id === route.agent &&
              reply.confirmation_id === item.confirmation && (reply.actor == null || reply.actor === user)
          })
          if (!sent) board.questions.push(item)
        }
        continue
      }
      if (valid(c.body) && (e.sender === route.agent || e.sender === user)) {
        board.messages.push(new Item(e.sender === user ? '我 · ' + route.name : route.name,
          c.body, route, e.event_id, '', false, e.origin_server_ts))
      }
      continue
    }
    if (e.sender !== route.agent) continue
    const ref = approvalRef(a)
    if (seen.has(ref)) continue
    seen.add(ref)
    if (a.status !== 'pending' || a.version !== 1 || !valid(a.tool_name)) continue
    const recipients = c['m.mentions']?.user_ids ?? []
    if (!Array.isArray(recipients) || (recipients.length || a.runtime === 'task') && !recipients.includes(user)) continue
    if (a.expires_at != null && (!Number.isFinite(a.expires_at) || a.expires_at <= Date.now())) continue
    if (events.some(m => answered(m, user, route.agent, e.event_id, a))) continue
    const summary = [c.body, a.parameters, a.risk_details].filter(valid).join('\n')
    const detail = a.runtime === 'task' ? summary + '\n任务 ' + a.task_id + '\n提交 ' + a.context_id : summary
    board.approvals.push(new Item(route.name + ' · ' + a.tool_name, detail, route, e.event_id,
      JSON.stringify(a), permitted(a) && valid(summary), e.origin_server_ts))
  }
}

export class Client {
  private token = ''
  private user = ''
  private origin = ''
  private submitted = new Set<string>()
  constructor(private transport: Transport) {}

  session(): string {
    if (!this.token) throw new Error('请重新登录')
    return JSON.stringify([this.origin, this.user, this.token])
  }

  restore(value: string): string {
    const [origin, user, token] = JSON.parse(value)
    if (this.token || !valid(origin) || !originPattern.test(origin) || !valid(user) || !valid(token)) {
      throw new Error('登录信息无效')
    }
    this.origin = origin
    this.user = user
    this.token = token
    return user
  }

  private async call(path: string, method = 'GET', body?: Data): Promise<Data> {
    const raw = await this.transport.request(this.origin + path, method, this.token,
      body ? JSON.stringify(body) : '')
    return JSON.parse(raw)
  }

  async login(server: string, name: string, password: string): Promise<Board> {
    const origin = server.trim().replace(/\/+$/, '')
    if (!originPattern.test(origin) || !name.trim() || !password || this.token) {
      throw new Error('请填写 HTTPS 实例地址、账号和密码')
    }
    this.origin = origin
    const login = await this.call(matrix + '/login', 'POST', {
      type: 'm.login.password', identifier: { type: 'm.id.user', user: name.trim() },
      password, initial_device_display_name: 'AgentTeams HarmonyOS Watch'
    })
    if (!valid(login.access_token) || !valid(login.user_id)) throw new Error('登录响应无效')
    this.token = login.access_token
    this.user = login.user_id
    try {
      return await this.load()
    } catch (err) {
      await this.logout()
      throw err
    }
  }

  async logout(): Promise<boolean> {
    try {
      if (this.token) await this.call(matrix + '/logout', 'POST', {})
      return true
    } catch {
      return false
    } finally {
      this.user = ''
      this.token = ''
      this.submitted.clear()
    }
  }

  async load(): Promise<Board> {
    if (!this.token) throw new Error('请重新登录')
    const profile = await this.call(api + '/me')
    const [directory, teams, archived, tasks, sync] = await Promise.all([
      profile.permissionLevel === 1 ? this.call(api + '/managers') : Promise.resolve({ managers: [] }),
      this.call(api + '/teams'), this.call(api + '/task-rooms/archived'), this.call(api + '/tasks'),
      this.call(matrix + '/sync?timeout=0&filter=' + encodeURIComponent(filter))
    ])
    const board = new Board()
    const blocked = new Set(archived.rooms.map((r: Data) => r.room_id))
    const teamList: Data[] = teams.teams ?? []
    const managers: Data[] = directory.managers ?? []
    const add = (room: string, agent: string, label: string) => {
      const joined = sync.rooms?.join?.[room]
      if (joined && valid(agent) && agent !== this.user && !blocked.has(room) &&
          !board.routes.some(r => r.room === room)) collect(board, new Route(room, agent, label), joined, this.user)
    }
    for (const m of managers) {
      for (const room of [m.roomID, m.leaderDMRoomID]) {
        if (!teamList.some(t => t.leaderName === m.name || t.leaderDMRoomID === room)) {
          add(room, m.matrixUserID, m.name === 'default' ? 'Manager' : m.name)
        }
      }
    }
    for (const t of teamList) {
      const admin = t.admin
      if (!admin || (admin.matrixUserId ? admin.matrixUserId !== this.user : !profile.name || admin.name !== profile.name)) continue
      const leader = [...(t.workerMembers ?? []), ...managers].find(
        m => m.name === t.leaderName && (!m.team || m.team === t.name))
      if (leader) add(t.leaderDMRoomID, leader.matrixUserID, t.teamName || t.name)
    }
    board.messages.sort((a,b) => b.time - a.time)
    board.messages = board.messages.slice(0, 20)
    board.questions = board.questions.filter(q => !this.submitted.has(questionKey(q))).sort((a,b) => b.time - a.time)
    board.approvals = board.approvals.filter(a => !this.submitted.has(a.event)).sort((a,b) => b.time - a.time)
    const labels: Record<string,string> = { planned: '待开始', assigned: '已派发', in_progress: '进行中',
      running: '执行中', submitted: '待验收', blocked: '阻塞', completed: '已完成', failed: '失败',
      paused: '已暂停', cancelled: '已取消' }
    for (const task of (tasks.tasks ?? []).slice(0,40)) {
      if (task.task_kind !== 'execution' && valid(task.title)) {
        let label = labels[task.status] || task.status || '任务'
        let detail = task.title
        const watch = task.persist
        if (task.status === 'paused' && watch?.state === 'expired') {
          label = '已暂停 · 已到截止时间'
          const cutoff = Date.parse(watch.deadline)
          if (Number.isFinite(cutoff)) detail += '\n截止时间（本地）' + new Date(cutoff).toLocaleString()
          detail += '\n请在任务详情或任务房间延长截止时间。'
        } else if (task.status === 'paused' && watch?.state === 'budget_reached') {
          label = '已暂停 · Token 预算已用完'
          if (Number.isSafeInteger(watch.tokensUsed) && Number.isSafeInteger(watch.maxTokens)) {
            detail += '\n已上报 ' + watch.tokensUsed + ' / ' + watch.maxTokens + ' Token'
          }
          detail += '\n请在任务详情或任务房间提高总预算。'
        } else if (watch?.state === 'usage_unavailable' && ['assigned', 'in_progress', 'submitted'].includes(task.status)) {
          detail += '\n等待用量上报，暂缓巡检。'
        }
        board.tasks.push(new Item(label, detail))
      }
    }
    return board
  }

  private async post(route: Route, text: string, transaction: string, extra: Data): Promise<void> {
    if (!id(transaction)) throw new Error('缺少发送标识')
    const result = await this.call(matrix + '/rooms/' + encodeURIComponent(route.room) +
      '/send/m.room.message/' + encodeURIComponent(transaction), 'PUT', {
      msgtype: 'm.text', body: route.agent.split(':')[0] + ' ' + text,
      'm.mentions': { user_ids: [route.agent] }, ...extra
    })
    if (!valid(result.event_id)) throw new Error('请刷新核对发送结果')
  }

  async send(route: Route, text: string, transaction: string): Promise<void> {
    if (!text.trim()) throw new Error('请输入消息')
    const board = await this.load()
    if (!board.routes.some(r => r.room === route.room && r.agent === route.agent)) throw new Error('会话已变化')
    await this.post(route, text.trim(), transaction, {})
  }

  async answer(item: Item, drafts: ResponseDraft[], transaction: string): Promise<void> {
    const board = await this.load()
    const current = board.questions.find(q => questionKey(q) === questionKey(item) &&
      q.route?.agent === item.route?.agent && q.revision === item.revision)
    if (!current?.route || drafts.length !== current.questions.length) throw new Error('提问已变化，请刷新')
    const lines: string[] = []
    const responses = current.questions.map((q, index) => {
      const selected = drafts[index].selected
      const custom = drafts[index].custom.trim()
      const choices = q.options.filter(o => selected.includes(o.id))
      if (choices.length !== selected.length || (!q.multiple && choices.length > 1) ||
          Boolean(choices.length) === Boolean(custom) || custom.length > 500) throw new Error('请逐题作答')
      lines.push(custom || choices.map(o => o.label).join('；'))
      return { id: q.id, selected: choices.map(o => o.id), custom }
    })
    const text = '【干预答复】\n' + lines.join('\n')
    await this.post(current.route, text, transaction, {
      'm.relates_to': { 'm.in_reply_to': { event_id: current.event } },
      [answer]: { kind: 'ask_user', actor: this.user, agent_id: current.route.agent,
        confirmation_id: current.confirmation, answer: text, responses }
    })
    this.submitted.add(questionKey(current))
  }

  async decide(item: Item, allow: boolean, transaction: string): Promise<void> {
    const board = await this.load()
    const current = board.approvals.find(a => a.event === item.event && a.approval === item.approval &&
      a.route?.room === item.route?.room && a.route?.agent === item.route?.agent && a.text === item.text)
    if (!current?.actionable || !current.route) throw new Error('审批已变化，请刷新')
    const a = JSON.parse(current.approval)
    const decision = allow ? 'approved' : 'rejected'
    if (a.runtime === 'task') {
      const result = await this.call(api + '/tasks/' + encodeURIComponent(a.task_id) + '/review-decision',
        'POST', { submissionId: a.context_id, requestId: a.request_id, eventId: current.event, decision })
      if (result.status !== 'submitted') throw new Error('请刷新核对审批结果')
    } else {
      const content: Data = { actor: this.user, confirmation_id: a.request_id, answer: decision, tool_name: a.tool_name }
      let text = '/approve ' + a.request_id + (allow ? ' allow-once' : ' deny')
      if (a.reply_format === answer) {
        text = (allow ? '批准请求 ' : '拒绝请求 ') + a.request_id
        Object.assign(content, { kind: 'tool_approval', agent_id: current.route.agent, context_id: a.context_id })
      } else if (a.runtime === 'qwenpaw') {
        text = '/approval ' + (allow ? 'approve ' : 'deny ') + a.request_id
      }
      await this.post(current.route, text, transaction, {
        'm.relates_to': { 'm.in_reply_to': { event_id: current.event } }, [answer]: content
      })
    }
    this.submitted.add(current.event)
  }
}
