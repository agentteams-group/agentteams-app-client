const test = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { runInNewContext } = require('node:vm')

function setup(permission) {
  const events = []
  const mic = {
    on(_, read) { this.read = read },
    off() {}, async start() {}, async stop() {},
    async release() { this.released = true }
  }
  const ctx = { resourceManager: { getRawFdSync() {}, closeRawFdSync() {} } }
  const mods = {
    '@kit.AbilityKit': { abilityAccessCtrl: { createAtManager: () => ({
      requestPermissionsFromUser: () => permission
    }) } },
    '@kit.AudioKit': { audio: new Proxy({ createAudioCapturer: async () => mic },
      { get: (obj, key) => obj[key] || {} }) },
    'sherpa_onnx': {
      OnlineRecognizerConfig: class { modelConfig = { transducer: {} } },
      OnlineRecognizer: class {
        createStream() { return { acceptWaveform() {}, inputFinished() {} } }
        isReady() { return false }
        getResult() { return { text: ' 查看进度 ' } }
      }
    }
  }
  const exports = {}
  const clock = {}
  runInNewContext(readFileSync('build/tests/Voice.js', 'utf8'), {
    exports, require: key => mods[key], clearTimeout() {},
    setTimeout(fn, ms) { clock.fire = fn; clock.ms = ms; return 1 }
  })
  const voice = new exports.Voice()
  return { mic, events, voice, clock, start: () => voice.start(ctx, (...args) => events.push(args)) }
}

test('denied or cancelled request never opens the microphone', async () => {
  const denied = setup({ authResults: [-1] })
  await denied.start()
  assert.equal(denied.events[0][0], '错误')
  assert.equal(denied.mic.read, undefined)
  const pending = setup(Promise.resolve({ authResults: [0] }))
  const start = pending.start()
  pending.voice.cancel()
  await start
  assert.equal(pending.mic.read, undefined)
  assert.deepEqual(pending.events, [])
})

test('cancel releases capture and stale callbacks cannot affect a new draft', async () => {
  const t = setup({ authResults: [0] })
  await t.start()
  const oldTimer = t.clock.fire
  const oldRead = t.mic.read
  t.voice.cancel()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(t.mic.released, true)
  await t.start()
  oldRead(null)
  oldTimer()
  assert.deepEqual(t.events.map(e => e[0]), ['听写中', '听写中'])
  assert.equal(t.clock.ms, 20000)
  t.clock.fire()
  t.voice.finish()
  assert.deepEqual(t.events.slice(2), [['完成', '查看进度']])
})
