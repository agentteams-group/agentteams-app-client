import AVFoundation

extension AVAudioConverter {
    func speechPCM(_ input:AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let format = outputFormat
        let frames = ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate)
        guard frames > 0,let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames)+16) else { return nil }
        var supplied = false
        var error:NSError?
        let status = convert(to:pcm,error:&error) { _,state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true
            state.pointee = .haveData
            return input
        }
        return status == .error ? nil : pcm
    }
}

#if compiler(>=6.2)
import Speech

@available(macOS 26.0,*)
final class LocalSpeech {
    private enum Failure:Error { case conversion, backlog }
    private let module: SpeechTranscriber
    private let converter: AVAudioConverter
    private let feed = AsyncThrowingStream<AnalyzerInput,Error>.makeStream(bufferingPolicy:.bufferingOldest(128))

    init?(format:AVAudioFormat,language:SpeechLanguage = .zh) async {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.installedLocales.first(where:{ $0.identifier == (language == .en ? "en_US" : "zh_CN") }) else { return nil }
        let module = SpeechTranscriber(locale:locale,preset:.progressiveTranscription)
        guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module]),
              let converter = AVAudioConverter(from:format,to:target) else { return nil }
        converter.primeMethod = .none
        self.module = module
        self.converter = converter
    }

    // The input tap owns its buffer. Convert synchronously and queue only the new PCM.
    func append(_ input:AVAudioPCMBuffer) {
        guard let pcm = converter.speechPCM(input) else {
            feed.continuation.finish(throwing:Failure.conversion); return
        }
        if pcm.frameLength > 0,case .dropped = feed.continuation.yield(AnalyzerInput(buffer:pcm)) {
            feed.continuation.finish(throwing:Failure.backlog)
        }
    }

    func finish() { feed.continuation.finish() }

    func transcribe(progress:@escaping @MainActor (String)->Void) async throws -> String {
        let analyzer = SpeechAnalyzer(modules:[module])
        let results = Task {
            defer { finish() }
            var committed = ""
            for try await result in module.results {
                let text = committed + String(result.text.characters)
                if result.isFinal { committed = text }
                else { await progress(text) }
            }
            return committed
        }
        do {
            try await analyzer.prepareToAnalyze(in:converter.outputFormat)
            let end = try await analyzer.analyzeSequence(feed.stream)
            try Task.checkCancellation()
            guard end != nil else {
                await analyzer.cancelAndFinishNow()
                return ""
            }
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await results.value
        } catch {
            results.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}
#endif
