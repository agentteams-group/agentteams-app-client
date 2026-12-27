import { util } from '@kit.ArkTS'
import { common } from '@kit.AbilityKit'
import { Voice } from '../Voice'
import { Board, Client, Item, Route, Choice, Question, ResponseDraft } from '../Client'
import { Network } from '../Network'
import { Demo } from '../Demo'
import { readSession, saveSession, clearSession } from '../Session'

const accent = '#86EDBD'
const muted = '#B1BAC9'
const panel = '#1D222C'

@Entry
@Component
struct Index {
  private voice: Voice = new Voice()
  @State listening: string = ''
  @State transcript: string = ''
  private client: Client = new Client(new Network())
  private scroll: Scroller = new Scroller()
  private transaction: string = ''
  private origin: string = '首页'
  private composeOrigin: string = '首页'
  private listOffset: number = 0
  private restoreOffset: number = 0
  private timer: number = -1
  @State page: string = '登录'
  @State board: Board = new Board()
  @State server: string = ''
  @State user: string = ''
  @State password: string = ''
  @State busy: boolean = false
  @State demo: boolean = false
  @State notice: string = ''
  @State route: Route = new Route('', '', '')
  @State draft: string = ''
  @State selected: Item = new Item('', '')
  @State decision: string = ''
  @State answers: ResponseDraft[] = []

  aboutToAppear(): void {
    this.resumeSession()
  }

  private async resumeSession(): Promise<void> {
    this.busy = true
    try {
      const saved = await readSession()
      if (!saved) return
      this.user = this.client.restore(saved)
      this.go('首页')
      this.busy = false
      await this.refresh()
    } catch {
      this.notice = '会话不可用，请解锁后重试'
    } finally {
      this.busy = false
    }
  }

  onPageShow(): void {
    this.onPageHide()
    this.timer = setInterval(() => {
      if (this.page === '首页' && !this.busy) this.refresh()
    }, 45000)
  }

  onPageHide(): void {
    this.cancelVoice()
    clearInterval(this.timer)
    this.password = ''
    this.decision = ''
  }

  onBackPress(): boolean {
    if (this.listening) {
      this.cancelVoice()
      return true
    }
    if (this.busy) return true
    if (this.page === '首页' || this.page === '登录') return false
    this.back()
    return true
  }

  private go(page: string, notice: string = ''): void {
    this.restoreOffset = 0
    this.page = page
    this.notice = notice
    this.decision = ''
    this.scroll.scrollTo({ xOffset: 0, yOffset: 0 })
  }

  private back(): void {
    if (this.decision) {
      this.decision = ''
      this.notice = ''
    } else if (this.page === '详情' || this.page === '审批详情' || this.page === '答复提问') {
      this.go(this.origin)
      this.restoreOffset = this.listOffset
    } else if (this.page === '写消息') {
      this.go(this.composeOrigin)
    } else {
      this.go('首页')
    }
  }

  private compose(route: Route): void {
    this.composeOrigin = this.page
    if (this.route.room !== route.room || this.route.agent !== route.agent) {
      this.draft = ''
      this.transaction = ''
    }
    this.route = route
    this.go('写消息')
  }

  private voiceTarget(): Route {
    return this.board.routes.find((r: Route) => r.room === this.route.room && r.agent === this.route.agent)
      ?? this.board.routes[0]
  }

  private cancelVoice(): void {
    this.voice.cancel()
    this.listening = ''
    this.transcript = ''
  }

  private dictate(): void {
    if (this.busy || this.listening) return
    this.scroll.scrollTo({ xOffset: 0, yOffset: 0 })
    this.notice = ''
    this.listening = '正在准备'
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.voice.start(ctx, (state: string, value: string) => {
      if (state === '听写中') {
        this.listening = state
        this.transcript = value
        return
      }
      this.listening = ''
      this.transcript = ''
      if (state === '错误') {
        this.notice = value
        return
      }
      const next = this.draft ? this.draft + ' ' + value : value
      if (next.length > 500) {
        this.notice = '超过 500 字，已保留原草稿'
        return
      }
      this.draft = next
      this.transaction = util.generateRandomUUID()
    })
  }

  private async login(): Promise<void> {
    if (this.busy) return
    this.scroll.scrollTo({ xOffset: 0, yOffset: 0 })
    if (!this.server.trim().startsWith('https://') || !this.user.trim() || !this.password) {
      this.notice = !this.server.trim().startsWith('https://') ? '请填写 HTTPS 实例地址' :
        (!this.user.trim() ? '请填写账号' : '请填写密码')
      return
    }
    this.busy = true
    const password = this.password
    this.password = ''
    try {
      this.board = await this.client.login(this.server, this.user, password)
      this.go('首页')
      try {
        await saveSession(this.client.session())
      } catch {
        this.notice = '无法保存会话，本次仅在内存中使用'
      }
    } catch {
      this.notice = '登录失败，请检查 HTTPS 地址、账号和服务权限'
    } finally {
      this.busy = false
    }
  }

  private async preview(): Promise<void> {
    if (this.busy) return
    this.busy = true
    this.password = ''
    try {
      const local = new Client(new Demo())
      this.board = await local.login('https://example.invalid', 'demo', 'demo')
      this.client = local
      this.demo = true
      this.go('首页')
    } catch {
      this.notice = '示例加载失败'
    } finally {
      this.busy = false
    }
  }

  private async refresh(message: string = ''): Promise<void> {
    if (this.busy) return
    this.busy = true
    try {
      this.board = await this.client.load()
      this.notice = message
    } catch {
      this.notice = message + ' 同步失败，请检查网络或退出后重新登录'
    } finally {
      this.busy = false
    }
  }

  private async submit(): Promise<void> {
    if (this.busy) return
    const answering = this.page === '答复提问'
    const sending = this.page === '写消息'
    if (!sending && (!this.decision || (!answering && this.page !== '审批详情'))) return
    if (sending && !this.draft.trim()) {
      this.notice = '请输入消息'
      return
    }
    this.busy = true
    try {
      if (sending) {
        await this.client.send(this.route, this.draft, this.transaction)
        this.draft = ''
      } else {
        if (answering) {
          await this.client.answer(this.selected, this.answers, this.transaction)
        } else {
          await this.client.decide(this.selected, this.decision === '批准', this.transaction)
        }
      }
      this.go(sending ? '最近消息' : '首页')
      if (answering) this.answers = []
    } catch {
      this.decision = ''
      if (sending) {
        this.notice = '未确认发送结果，请检查最近消息'
        this.scroll.scrollTo({ xOffset: 0, yOffset: 0 })
      } else {
        this.go('首页')
      }
      this.busy = false
      if (!sending) await this.refresh(answering ? '未确认答复结果，请核对' : '未确认审批结果，请核对')
      return
    }
    this.busy = false
    await this.refresh(sending ? '消息已发送' : answering ? '答复已提交' : '决定已提交')
  }

  private async logout(): Promise<void> {
    this.busy = true
    try {
      if (!this.demo) await clearSession()
    } catch {
      this.notice = '未能清除凭证，请解锁后重试'
      this.busy = false
      return
    }
    const revoked = await this.client.logout()
    this.client = new Client(new Network())
    this.demo = false
    this.board = new Board()
    this.route = new Route('', '', '')
    this.selected = new Item('', '')
    this.answers = []
    this.draft = ''
    this.go('登录', revoked ? '' : '本机已退出，请在其他设备撤销会话')
    this.busy = false
  }

  @Builder
  action(label: string, color: string, run: () => void) {
    Button(label).width('100%').height(40).fontSize(15).fontColor(color)
      .backgroundColor(panel).enabled(!this.busy).onClick(run)
  }

  @Builder
  signIn() {
    TextInput({ placeholder: 'https://实例地址', text: this.server })
      .height(34)
      .fontSize(14).fontColor(Color.White).backgroundColor(panel)
      .onChange((text: string) => { this.server = text })
    TextInput({ placeholder: '账号', text: this.user })
      .height(34)
      .fontSize(14).fontColor(Color.White).backgroundColor(panel)
      .onChange((text: string) => { this.user = text })
    TextInput({ placeholder: '密码', text: this.password }).type(InputType.Password)
      .height(34)
      .fontSize(14).fontColor(Color.White).backgroundColor(panel)
      .onChange((text: string) => { this.password = text })
    this.action('登录', accent, () => { this.login() })
    Text('仅保存会话，不保存密码').fontSize(12).fontColor(muted)
    this.action('离线体验', muted, () => { this.preview() })
  }

  @Builder
  microphone(label: string, run: () => void) {
    Button() {
      Row({ space: 4 }) {
        Image($r('app.media.mic')).width(20).height(20)
        if (label) {
          Text(label).fontSize(14).fontColor(accent).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
    }.height(42).width(label ? '100%' : 44).backgroundColor('#0B3022')
      .accessibilityText(label || '语音输入').onClick(run)
  }

  @Builder
  home() {
    if (this.board.routes.length > 0) {
      this.microphone('说给 ' + this.voiceTarget().name, () => {
        this.compose(this.voiceTarget())
        this.dictate()
      })
    }
    if (this.board.questions.length > 0) {
      this.action('待答复  ' + this.board.questions.length, accent, () => { this.go('待答复') })
    }
    if (this.board.approvals.length > 0) {
      Button('待审批  ' + this.board.approvals.length).width('100%').height(40)
        .fontSize(16).fontColor('#FFD380').backgroundColor('#382910')
        .onClick(() => { this.go('待审批') })
    }
    this.action('写消息', accent, () => {
      if (this.board.routes.length === 1) this.compose(this.board.routes[0])
      else this.go('选择助手')
    })
    this.action('最近消息', '#FFFFFF', () => { this.go('最近消息') })
    this.action('任务进度', '#FFFFFF', () => { this.go('任务进度') })
    this.action('刷新', muted, () => { this.refresh() })
    this.action(this.demo ? '退出演示' : '退出登录', '#FF9D97', () => { this.go('退出登录') })
  }

  @Builder
  items(list: Item[]) {
    if (list.length === 0) {
      Text(this.page === '待答复' ? '暂无待答复提问' : this.page === '待审批' ? '暂无待审批事项' : this.page === '最近消息' ? '暂无消息' : '暂无任务')
        .fontColor(muted).fontSize(15)
    }
    ForEach(list, (item: Item) => {
      Column({ space: 4 }) {
        Text(item.title).fontSize(13).fontColor(accent)
        Text(item.text).fontSize(15).fontColor(Color.White).maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.padding(12).width('100%').borderRadius(18).backgroundColor(panel)
      .onClick(() => {
        this.origin = this.page
        this.listOffset = this.scroll.currentOffset().yOffset
        this.selected = item
        this.answers = item.questions.map(() => new ResponseDraft())
        this.go(item.questions.length > 0 ? '答复提问' : item.approval ? '审批详情' : '详情')
      })
    })
  }

  private pick(index: number, option: Choice): void {
    const ids = this.answers[index].selected
    const next = ids.includes(option.id) ? ids.filter((id: string) => id !== option.id) :
      this.selected.questions[index].multiple ? ids.concat(option.id) : [option.id]
    this.answers[index] = new ResponseDraft(next)
  }

  private reviewAnswers(): void {
    if (this.answers.some((a: ResponseDraft) => !a.selected.length && !a.custom.trim())) {
      this.notice = '请回答每个问题'
    } else {
      this.notice = ''
      this.decision = '答复'
      this.transaction = util.generateRandomUUID()
    }
    this.scroll.scrollTo({ xOffset: 0, yOffset: 0 })
  }

  @Builder
  questionForm() {
    Text(this.selected.title).fontSize(14).fontColor(accent)
    ForEach(this.selected.questions, (q: Question, index: number) => {
      Text(q.text).fontSize(16).fontColor(Color.White).wordBreak(WordBreak.BREAK_ALL)
      if (this.decision) {
        Text(this.answers[index].custom.trim() || q.options.filter((o: Choice) =>
          this.answers[index].selected.includes(o.id)).map((o: Choice) => o.label).join('；'))
          .fontSize(15).fontColor(accent).wordBreak(WordBreak.BREAK_ALL)
      } else {
        if (q.options.length) {
          Text(q.multiple ? '可多选或填写文字' : '单选或填写文字').fontColor(muted).fontSize(13)
          ForEach(q.options, (option: Choice) => {
            Text((this.answers[index].selected.includes(option.id) ? '✓ ' : '') + option.label +
              (option.description ? '\n' + option.description : '')).fontSize(15).fontColor(accent)
              .wordBreak(WordBreak.BREAK_ALL).padding(12).width('100%').backgroundColor(panel).borderRadius(16)
              .onClick(() => { this.pick(index, option) })
          })
        }
        TextArea({ placeholder: '文字答复', text: this.answers[index].custom })
          .backgroundColor(panel).fontColor(Color.White).fontSize(15).height(60).maxLength(500)
          .onChange((value: string) => {
            if (value !== this.answers[index].custom) this.answers[index] = new ResponseDraft([], value)
          })
      }
    })
    if (this.decision) {
      this.action('修改', muted, () => { this.back() })
      this.action('确认答复', accent, () => { this.submit() })
    } else {
      this.action('核对答复', accent, () => { this.reviewAnswers() })
    }
  }

  @Builder
  detail() {
    Text(this.selected.title).fontSize(14).fontColor(accent).textAlign(TextAlign.Center)
    Text(this.selected.text).fontSize(16).fontColor(Color.White).wordBreak(WordBreak.BREAK_ALL)
      .textAlign(TextAlign.Center)
    if (this.selected.actionable) {
      if (this.decision) {
        this.action('取消', muted, () => { this.back() })
        this.action('确认' + this.decision, this.decision === '批准' ? '#86EDBD' : '#FF9D97',
          () => { this.submit() })
      } else {
        Row({ space: 6 }) {
          Button('拒绝').layoutWeight(1).height(42).fontSize(15).fontColor('#FF9D97').backgroundColor('#351A20')
            .onClick(() => { this.decision = '拒绝'; this.transaction = util.generateRandomUUID() })
          Button('批准').layoutWeight(1).height(42).fontSize(15).fontColor('#86EDBD').backgroundColor('#0B3022')
            .onClick(() => { this.decision = '批准'; this.transaction = util.generateRandomUUID() })
        }.width('100%')
      }
    } else if (this.selected.approval) {
      Text('请在完整客户端核实并处理').fontColor('#FFD380').fontSize(14)
    } else if (this.selected.route) {
      this.action('写给 ' + this.selected.route.name, accent, () => {
        const recipient = this.selected.route
        if (recipient) this.compose(recipient)
      })
    }
  }

  build() {
    Scroll(this.scroll) {
      Column({ space: 6 }) {
        if (this.page === '首页' || this.page === '登录') {
          Row({ space: 5 }) {
            Image($r('app.media.app_icon')).width(19).height(19).borderRadius(5)
            Text('AgentTeams').fontSize(16).fontWeight(FontWeight.Medium).fontColor(Color.White)
          }
        } else {
          Text(this.page === '退出登录' && this.demo ? '退出演示' : this.page)
            .fontSize(16).fontWeight(FontWeight.Medium).fontColor(Color.White)
        }
        if (this.demo && this.page !== '退出登录') {
          Text('离线演示').fontSize(11).fontColor('#FFD380')
        }
        if (this.busy) {
          LoadingProgress().width(22).height(22).color(accent)
        } else if (this.notice) {
          Text(this.notice).fontSize(14).fontColor(this.notice.endsWith('已发送') || this.notice === '决定已提交' ?
            accent : '#FFD380').textAlign(TextAlign.Center)
        }
        if (this.page === '登录') {
          this.signIn()
        } else if (this.page === '首页') {
          this.home()
        } else if (this.page === '选择助手') {
          if (this.board.routes.length === 0) {
            Text('暂无可用的助手私聊').fontColor(muted).fontSize(14)
          }
          ForEach(this.board.routes, (route: Route) => {
            this.action(route.name, accent, () => {
              this.compose(route)
            })
          })
        } else if (this.page === '写消息') {
          Text('发给 ' + this.route.name).fontColor(accent).fontSize(14).textAlign(TextAlign.Center)
          if (this.listening) {
            Text(this.transcript || (this.listening === '听写中' ? '请说话…' : '正在准备…'))
              .fontColor(Color.White).fontSize(15).textAlign(TextAlign.Center).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 6 }) {
              Button('取消').height(42).layoutWeight(1).backgroundColor(panel).fontSize(14)
                .onClick(() => { this.cancelVoice() })
              Button('说完了').height(42).layoutWeight(1).backgroundColor('#0B3022').fontColor(accent)
                .fontSize(14).enabled(this.listening === '听写中').onClick(() => { this.voice.finish() })
            }.width('100%')
          } else {
            TextArea({ placeholder: '输入指令', text: this.draft }).fontColor(Color.White)
              .backgroundColor(panel).fontSize(15).height(60).maxLength(500)
              .onChange((value: string) => {
                this.draft = value
                this.transaction = util.generateRandomUUID()
              })
            Row({ space: 6 }) {
              this.microphone('', () => { this.dictate() })
              Button('发送').layoutWeight(1).height(42).fontSize(15).fontColor(accent)
                .backgroundColor('#0B3022').enabled(!this.busy && this.draft.trim().length > 0)
                .onClick(() => { this.submit() })
            }.width('100%')
          }
        } else if (this.page === '待答复') {
          this.items(this.board.questions)
        } else if (this.page === '答复提问') {
          this.questionForm()
        } else if (this.page === '待审批') {
          this.items(this.board.approvals)
        } else if (this.page === '最近消息') {
          this.items(this.board.messages)
        } else if (this.page === '任务进度') {
          this.items(this.board.tasks)
        } else if (this.page === '退出登录') {
          Text(this.demo ? '结束本次离线体验？' : this.user).fontColor(muted).fontSize(15)
          this.action('取消', muted, () => { this.back() })
          this.action('确认退出', '#FF9D97', () => { this.logout() })
        } else {
          this.detail()
        }
        if (!this.listening && this.page !== '首页' && this.page !== '登录' && this.page !== '退出登录' && !this.decision) {
          this.action('返回', muted, () => { this.back() })
        }
      }.width('78%').padding({ top: 22, bottom: 40 }).enabled(!this.busy)
      .onAreaChange(() => {
        if (this.restoreOffset > 0) {
          this.scroll.scrollTo({ xOffset: 0, yOffset: this.restoreOffset })
          this.restoreOffset = 0
        }
      })
    }.width('100%').height('100%').backgroundColor(Color.Black).scrollBar(BarState.Off)
  }
}
