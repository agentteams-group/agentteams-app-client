import { abilityAccessCtrl, common } from '@kit.AbilityKit'
import { audio } from '@kit.AudioKit'
import { OnlineRecognizer, OnlineRecognizerConfig, OnlineStream } from 'sherpa_onnx'

// "Online" is sherpa's streaming decoder. The model and PCM stay on the watch.
export class Voice {
  private recognizer?: OnlineRecognizer
  private stream?: OnlineStream
  private mic?: audio.AudioCapturer
  private timer: number = -1
  private generation: number = 0
  private update?: (state: string, value: string) => void

  private load(context: common.UIAbilityContext): OnlineRecognizer {
    if (this.recognizer) return this.recognizer
    const config = new OnlineRecognizerConfig()
    config.modelConfig.transducer.encoder = 'voice/encoder-epoch-99-avg-1.int8.onnx'
    config.modelConfig.transducer.decoder = 'voice/decoder-epoch-99-avg-1.int8.onnx'
    config.modelConfig.transducer.joiner = 'voice/joiner-epoch-99-avg-1.int8.onnx'
    config.modelConfig.tokens = 'voice/tokens.txt'
    config.modelConfig.modelType = 'zipformer'
    config.enableEndpoint = true
    config.rule1MinTrailingSilence = 6
    config.rule2MinTrailingSilence = 1.4
    // Verify bundled resources before calling the native model loader.
    const model = config.modelConfig.transducer
    for (const path of [model.encoder, model.decoder, model.joiner, config.modelConfig.tokens]) {
      context.resourceManager.getRawFdSync(path)
      context.resourceManager.closeRawFdSync(path)
    }
    this.recognizer = new OnlineRecognizer(config, context.resourceManager)
    return this.recognizer
  }

  async start(context: common.UIAbilityContext, update: (state: string, value: string) => void): Promise<void> {
    this.cancel()
    const id = this.generation
    this.update = update
    try {
      const access = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context,
        ['ohos.permission.MICROPHONE'])
      if (id !== this.generation) return
      if (access.authResults[0] !== 0) {
        this.fail('请在设置中允许麦克风，或直接打字')
        return
      }
      this.stream = this.load(context).createStream()
      const mic = await audio.createAudioCapturer({
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo: { source: audio.SourceType.SOURCE_TYPE_MIC, capturerFlags: 0 }
      })
      if (id !== this.generation) {
        await mic.release()
        return
      }
      this.mic = mic
      mic.on('readData', (data: ArrayBuffer) => {
        if (id !== this.generation) return
        try {
          this.accept(data)
        } catch {
          this.fail('识别失败，请重试或打字')
        }
      })
      await mic.start()
      if (id !== this.generation) return
      update('听写中', '')
      this.timer = setTimeout(() => {
        if (id === this.generation) this.finish()
      }, 20000)
    } catch {
      if (id === this.generation) this.fail('语音暂不可用，请重试或打字')
    }
  }

  private accept(data: ArrayBuffer): void {
    const engine = this.recognizer
    const stream = this.stream
    if (!engine || !stream) return
    const pcm = new Int16Array(data)
    const samples = new Float32Array(pcm.length)
    for (let i = 0; i < pcm.length; i++) samples[i] = pcm[i] / 32768
    stream.acceptWaveform({ samples, sampleRate: 16000 })
    if (!engine.isReady(stream)) return
    while (engine.isReady(stream)) engine.decode(stream)
    if (engine.isEndpoint(stream)) this.finish()
    else this.update?.('听写中', engine.getResult(stream).text.trim())
  }

  finish(): void {
    const engine = this.recognizer
    const stream = this.stream
    const update = this.update
    this.cancel()
    if (!engine || !stream || !update) return
    try {
      stream.acceptWaveform({ samples: new Float32Array(9600), sampleRate: 16000 })
      stream.inputFinished()
      while (engine.isReady(stream)) engine.decode(stream)
      const text = engine.getResult(stream).text.trim()
      if (text) update('完成', text)
      else update('错误', '没听清，请再说一次')
    } catch {
      update('错误', '识别失败，请重试或打字')
    }
  }

  private fail(reason: string): void {
    const update = this.update
    this.cancel()
    update?.('错误', reason)
  }

  cancel(): void {
    this.generation++
    clearTimeout(this.timer)
    this.update = undefined
    this.stream = undefined
    const mic = this.mic
    this.mic = undefined
    if (mic) this.release(mic)
  }

  private async release(mic: audio.AudioCapturer): Promise<void> {
    try { mic.off('readData') } catch {}
    try { await mic.stop() } catch {}
    try { await mic.release() } catch {}
  }
}
