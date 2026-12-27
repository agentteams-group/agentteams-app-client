import fetch from '@system.fetch'
import endpoint from '../../endpoint'

let session = ''
let sequence = 0
let ref = ''

// Lite list items need an explicit height. Split long paths as well as prose before rendering.
function displayLines(value) {
  const rows = []
  let line = ''
  let width = 0
  let split = 0
  let splitWidth = 0
  for (let i = 0; i < value.length; i++) {
    let ch = value.charAt(i)
    const code = value.charCodeAt(i)
    if (code >= 0xD800 && code <= 0xDBFF && i + 1 < value.length) ch += value.charAt(++i)
    const size = 'abcdefghijklmnopqrstuvwxyz0123456789 ._/:-'.indexOf(ch) >= 0 ? 2 : 3
    if (ch === '\n') {
      rows.push(line)
      line = ''
      width = split = splitWidth = 0
      continue
    }
    // Keep words and path segments together. Avoid a final row of one character.
    const twoLeft = i + 2 === value.length || value.charAt(i + 2) === '\n'
    if (width + size > 30 || (twoLeft && width + size > 28)) {
      rows.push(split ? line.slice(0, split) : line)
      line = split ? line.slice(split) : ''
      width = split ? width - splitWidth : 0
      split = splitWidth = 0
    }
    line += ch
    width += size
    if (width >= 12 && (ch === ' ' || ch === '/')) {
      split = line.length
      splitWidth = width
    }
  }
  if (line) rows.push(line)
  return rows
}

export default {
  data: {
    mode: 'pin', pin: '', notice: '', busy: false, section: '', index: 0, count: 0,
    title: '', detail: '', lines: [], choices: [], canDecide: false, choice: '', position: ''
  },

  onDestroy() {
    sequence++
    session = ''
    ref = ''
  },

  onHide() {
    this.choice = ''
    this.pin = ''
    if (!this.busy) this.home()
  },

  digit(n) {
    if (this.busy || this.pin.length >= 6) return
    this.notice = ''
    this.pin += n
    if (this.pin.length === 6) {
      const pin = this.pin
      this.pin = ''
      this.call({ op: 'pair', pin: pin })
    }
  },

  resetPin() {
    this.pin = ''
  },

  erase() {
    this.pin = this.pin.slice(0, -1)
  },

  home() {
    if (this.busy) return
    ref = ''
    this.choice = ''
    this.choices = []
    this.canDecide = false
    this.detail = ''
    this.lines = []
    this.title = ''
    this.notice = ''
    this.mode = session ? 'home' : 'pin'
  },

  open(kind, offset) {
    if (this.busy) return
    this.section = kind
    this.index = offset
    this.choice = ''
    this.choices = []
    this.canDecide = false
    ref = ''
    this.call({ op: kind, index: offset })
  },

  previous() {
    if (this.index > 0) this.open(this.section, this.index - 1)
  },

  next() {
    if (this.index + 1 < this.count) this.open(this.section, this.index + 1)
  },

  choose(value) {
    if (!this.busy && (this.canDecide || !value || this.choices.indexOf(value) >= 0)) this.choice = value
  },

  submit() {
    if (this.busy || !this.choice || !ref) return
    const index = this.choices.indexOf(this.choice)
    if (!this.canDecide && index < 0) return
    const payload = this.canDecide ? { op: 'decide', ref: ref, allow: this.choice === '批准' }
      : { op: 'answer', ref: ref, index: index }
    ref = ''
    this.choice = ''
    this.choices = []
    this.canDecide = false
    this.call(payload)
  },

  exit() {
    if (this.busy || this.mode !== 'home') return
    this.notice = '断开后需重新配对'
    this.mode = 'disconnect'
  },

  disconnect() {
    if (!this.busy && this.mode === 'disconnect') this.call({ op: 'exit' })
  },

  call(payload) {
    if (this.busy) return
    if (endpoint.indexOf('https://') !== 0 || endpoint === 'https://example.invalid/watch') {
      this.notice = '请先配置中转地址'
      return
    }
    this.busy = true
    this.notice = '连接中'
    const current = ++sequence
    let timer
    const finish = (result) => {
      if (timer) clearTimeout(timer)
      if (sequence !== current) return
      sequence++
      this.busy = false
      this.notice = ''
      if (payload.op === 'exit' || result.expired) {
        session = ''
        this.home()
        this.notice = result.error || ''
      } else if (result.error) {
        this.home()
        this.notice = result.error
      } else if (payload.op === 'pair' && result.token) {
        session = result.token
        this.home()
      } else if (result.submitted) {
        this.home()
        this.notice = '已提交，请刷新'
      } else if (typeof result.count === 'number') {
        this.count = result.count
        this.title = result.title || '暂无记录'
        this.detail = result.text
        this.lines = displayLines(this.title + '\n' + this.detail)
        this.position = this.count ? (this.index + 1) + ' / ' + this.count : ''
        ref = result.ref
        this.canDecide = !!ref && this.section === 'approvals'
        this.choices = ref && this.section === 'questions' ? result.choices || [] : []
        this.mode = 'card'
      } else {
        this.home()
        this.notice = '请刷新核对'
      }
    }
    const fail = () => finish({ error: '连接失败，请刷新核对' })
    timer = setTimeout(fail, 45000)
    if (session) payload.token = session
    try {
      fetch.fetch({
        url: endpoint, method: 'POST',
        header: { 'Content-Type': 'application/json' },
        data: JSON.stringify(payload),
        success: (response) => {
          try {
            if (response.code !== 200 || !response.data) return fail()
            finish(typeof response.data === 'string' ? JSON.parse(response.data) : response.data)
          } catch (error) { fail() }
        },
        fail: fail
      })
    } catch (error) { fail() }
  }
}
