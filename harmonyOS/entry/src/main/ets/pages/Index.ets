import { util } from '@kit.ArkTS'
import { Board, Client, Item, Route } from '../Client'
import { Network } from '../Network'
import { Demo } from '../Demo'
import { readSession, saveSession, clearSession } from '../Session'

const accent = '#9AD8FF'
const muted = '#B1BAC9'
const panel = '#1D222C'

@Entry
@Component
struct Index {
  private client: Client = new Client(new Network())
  private scroll: Scroller = new Scroller()
  private transaction: string = ''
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
    clearInterval(this.timer)
    this.password = ''
    this.decision = ''
  }

  onBackPress(): boolean {
    if (this.busy) return true
    if (this.page === '首页' || this.page === '登录') return false
    this.back()
    return true
  }

  private go(page: string, notice: string = ''): void {
    this.page = page
    this.notice = notice
    this.decision = ''
    this.scroll.scrollTo({ xOffset: 0, yOffset: 0 })
  }

  private back(): void {
    if (this.decision) {
      this.decision = ''
      this.notice = ''
    } else {
      this.go(this.page === '审批详情' ? '待审批' : '首页')
    }
  }

  private async login(): Promise<void> {
    if (this.busy) return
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
    const sending = this.page === '写消息'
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
        await this.client.decide(this.selected, this.decision === '批准', this.transaction)
      }
      this.go('首页')
    } catch {
      this.decision = ''
      if (sending) {
        this.notice = '未确认发送结果，请检查最近消息'
      } else {
        this.go('首页')
      }
      this.busy = false
      if (!sending) await this.refresh('未确认审批结果，请核对')
      return
    }
    this.busy = false
    await this.refresh(sending ? '消息已发送' : '决定已提交')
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
      .fontSize(14).fontColor(Color.White).backgroundColor(panel)
      .onChange((text: string) => { this.server = text })
    TextInput({ placeholder: '账号', text: this.user })
      .fontSize(14).fontColor(Color.White).backgroundColor(panel)
      .onChange((text: string) => { this.user = text })
    TextInput({ placeholder: '密码', text: this.password }).type(InputType.Password)
      .fontSize(14).fontColor(Color.White).backgroundColor(panel)
      .onChange((text: string) => { this.password = text })
    this.action('登录', accent, () => { this.login() })
    Text('仅保存会话，不保存密码').fontSize(12).fontColor(muted)
    this.action('离线体验', muted, () => { this.preview() })
  }

  @Builder
  home() {
    this.action('待审批  ' + this.board.approvals.length, '#FFD380', () => { this.go('待审批') })
    this.action('写消息', accent, () => { this.go('选择助手') })
    this.action('最近消息', '#FFFFFF', () => { this.go('最近消息') })
    this.action('任务进度', '#FFFFFF', () => { this.go('任务进度') })
    this.action('刷新', muted, () => { this.refresh() })
    this.action('退出登录', '#FF9D97', () => { this.go('退出登录') })
  }

  @Builder
  items(list: Item[]) {
    if (list.length === 0) {
      Text('暂无记录').fontColor(muted).fontSize(15)
    }
    ForEach(list, (item: Item) => {
      Column({ space: 4 }) {
        Text(item.title).fontSize(13).fontColor(accent)
        Text(item.text).fontSize(15).fontColor(Color.White).maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.padding(12).width('100%').borderRadius(18).backgroundColor(panel)
      .onClick(() => {
        this.selected = item
        this.go(item.approval ? '审批详情' : '详情')
      })
    })
  }

  @Builder
  detail() {
    Text(this.selected.title).fontSize(14).fontColor(accent)
    Text(this.selected.text).fontSize(16).fontColor(Color.White).wordBreak(WordBreak.BREAK_ALL)
    if (this.selected.actionable) {
      if (this.decision) {
        this.action('确认' + this.decision, this.decision === '批准' ? '#86EDBD' : '#FF9D97',
          () => { this.submit() })
      } else {
        Row({ space: 6 }) {
          Button('拒绝').layoutWeight(1).fontSize(15).fontColor('#FF9D97').backgroundColor(panel)
            .onClick(() => { this.decision = '拒绝'; this.transaction = util.generateRandomUUID() })
          Button('批准').layoutWeight(1).fontSize(15).fontColor('#86EDBD').backgroundColor(panel)
            .onClick(() => { this.decision = '批准'; this.transaction = util.generateRandomUUID() })
        }.width('100%')
      }
    } else if (this.selected.approval) {
      Text('请在完整客户端核实并处理').fontColor('#FFD380').fontSize(14)
    }
  }

  build() {
    Scroll(this.scroll) {
      Column({ space: 8 }) {
        Image($r('app.media.app_icon')).width(26).height(26).borderRadius(7)
        if (this.demo) {
          Text('离线演示').fontSize(12).fontColor('#FFD380')
        }
        Text(this.page === '首页' || this.page === '登录' ? 'AgentTeams' : this.page)
          .fontSize(18).fontWeight(FontWeight.Medium).fontColor(Color.White)
        if (this.busy) {
          LoadingProgress().width(22).height(22).color(accent)
        } else if (this.notice) {
          Text(this.notice).fontSize(14).fontColor('#FFD380').textAlign(TextAlign.Center)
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
              this.route = route
              this.draft = ''
              this.go('写消息')
            })
          })
        } else if (this.page === '写消息') {
          Text(this.route.name).fontColor(accent).fontSize(15)
          TextArea({ placeholder: '输入指令', text: this.draft }).fontColor(Color.White)
            .backgroundColor(panel).fontSize(15).height(82).maxLength(500)
            .onChange((value: string) => {
              this.draft = value
              this.transaction = util.generateRandomUUID()
            })
          this.action('发送', accent, () => { this.submit() })
        } else if (this.page === '待审批') {
          this.items(this.board.approvals)
        } else if (this.page === '最近消息') {
          this.items(this.board.messages)
        } else if (this.page === '任务进度') {
          this.items(this.board.tasks)
        } else if (this.page === '退出登录') {
          Text(this.demo ? '离线演示' : this.user).fontColor(muted).fontSize(15)
          this.action('确认退出', '#FF9D97', () => { this.logout() })
        } else {
          this.detail()
        }
        if (this.page !== '首页' && this.page !== '登录') {
          this.action(this.decision ? '取消' : '返回', muted, () => { this.back() })
        }
      }.width('78%').padding({ top: 28, bottom: 48 }).enabled(!this.busy)
    }.width('100%').height('100%').backgroundColor(Color.Black).scrollBar(BarState.Off)
  }
}
