import Foundation
import AVFoundation

extension AVAudioConverter {
    package func speechPCM(_ input:AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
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

// Dashboard validates a fixed 44-byte WAV header, without optional Core Audio chunks.
package final class SpeechWAV {
    package enum Failure:LocalizedError {
        case silent, conversion
        package var errorDescription:String? {
            self == .silent ? "未检测到语音，请靠近麦克风后重试。" : "录音转换失败，请重试。"
        }
    }
    private let converter: AVAudioConverter
    private let lock = NSLock()
    private var samples = Data()
    private var audible = false
    private var failed = false
    private let limit = 16000 * 2 * 60

    package init?(format:AVAudioFormat) {
        guard let target = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:true),
              let converter = AVAudioConverter(from:format,to:target) else { return nil }
        converter.primeMethod = .none
        self.converter = converter
    }

    package func append(_ input:AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard samples.count < limit,!failed else { return }
        guard let buffer = converter.speechPCM(input),let channel = buffer.int16ChannelData?[0] else {
            failed = true; return
        }
        let count = min(Int(buffer.frameLength),(limit - samples.count)/2)
        let frames = UnsafeBufferPointer(start:channel,count:count)
        if !audible { audible = frames.contains { $0 > 32 || $0 < -32 } }
        samples.append(UnsafeRawBufferPointer(frames).bindMemory(to:UInt8.self))
    }

    package func data() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard !failed else { throw Failure.conversion }
        guard audible else { throw Failure.silent }
        var wav = Data("RIFF".utf8)
        func write<T:FixedWidthInteger>(_ value:T) {
            withUnsafeBytes(of:value.littleEndian) { wav.append(contentsOf:$0) }
        }
        write(UInt32(samples.count + 36))
        wav.append(contentsOf:"WAVEfmt ".utf8)
        write(UInt32(16)); write(UInt16(1)); write(UInt16(1))
        write(UInt32(16000)); write(UInt32(32000)); write(UInt16(2)); write(UInt16(16))
        wav.append(contentsOf:"data".utf8)
        write(UInt32(samples.count))
        wav.append(samples)
        return wav
    }
}


extension APIClient {
    public func transcribeSpeech(_ audio:Data,language:String,session:AccountSession) async throws -> String {
        try Task.checkCancellation()
        let (data,_) = try await dashboardRequest(session,route:["agentteams","speech"],
            query:["language":language],data:audio,mime:"audio/wav")
        struct Result:Decodable { let text:String }
        let text = try JSONDecoder().decode(Result.self,from:data).text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { throw APIError.invalidResponse }
        return text
    }
}
