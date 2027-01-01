import Foundation
import AVFoundation
import Testing
@testable import ATUI

struct SpeechDraftTests {
    @Test func liveDictationKeepsRawInputAndOnlyCorrectsNewWords() throws {
        var draft = SpeechDraft()
        let a = "请看一下这个皮阿，"
        let b = "让价格师确认一下。"
        draft.text = a + "让"
        let candidate = draft.live.next(draft.text)
        let first = try #require(candidate)
        #expect(first == a)
        draft.live.accept(raw:first,fixed:"请看一下这个PR，",current:a + "让")
        draft.text = a + b
        let next = draft.live.next(draft.text)
        #expect(next == b)
        draft.live.accept(raw:b,fixed:"让架构师确认一下。",current:a + b)
        #expect(draft.preview == "请看一下这个PR，让架构师确认一下。")
        #expect(draft.text == a + b)
        let revised = a + "让开发确认一下。"
        #expect(draft.live.split(revised).tail == "让开发确认一下。")
        #expect(draft.live.split("重说" + revised).prefix.isEmpty)
        let unchanged = draft.live.next(draft.text)
        #expect(unchanged == nil)
    }

    @Test func liveDictationHoldsOnlyUnfinishedTermsAndRejectsStaleResults() throws {
        var live = LiveDictation()
        let candidate = live.next("先帮我查一下这个皮")
        let raw = try #require(candidate)
        #expect(raw == "先帮我查一下这个")
        live.accept(raw:raw,fixed:"过期",current:"改口" + raw)
        #expect(live.split(raw).prefix.isEmpty)
        live.accept(raw:raw,fixed:raw,current:raw + "皮阿")
        let next = live.next(raw + "皮阿")
        #expect(next == "皮阿")
        live.accept(raw:"皮阿",fixed:"PR",current:raw + "皮阿")
        #expect(live.split(raw + "皮阿的状态").tail == "的状态")
    }

    @Test func liveComposerPreservesDraftAndShowsOnlyCurrentHypothesis() {
        var draft = SpeechDraft(scope:"room",phase:.recording)
        let original = "已有内容"
        #expect(draft.preview(addingTo:original) == original)
        draft.text = "看皮阿"
        #expect(draft.preview(addingTo:original) == "已有内容 看皮阿")
        draft.live.accept(raw:"看皮阿",fixed:"看PR",current:"看皮阿")
        draft.text += "状态"
        #expect(draft.preview(addingTo:original) == "已有内容 看PR状态")
        draft.text = "查看任务"
        #expect(draft.preview(addingTo:original) == "已有内容 查看任务")
        draft = SpeechDraft()
        #expect(draft.preview(addingTo:original) == original)
    }

    @Test func correctionDeadlineUsesOnlySpokenCharacters() {
        for (length,seconds) in [(1,1),(49,1),(50,1),(51,2),(100,2),(101,3),(500,10)] {
            let transcript = " " + String(repeating:"字",count:length) + " "
            #expect(VoiceCorrection.waitLimit(for:transcript) == .seconds(seconds))
        }
    }

    @Test func correctionTimeoutAndResponseShareOneSend() throws {
        for direct in [true,false] {
            var pending = VoiceCorrection()
            pending.begin(scope:"A",transaction:"final",direct:direct ? .init(route:.message,transaction:"before") : nil)
            let id = try #require(pending.id)
            #expect((pending.send != nil) == direct)
            for _ in 0..<3 {
                #expect(pending.enqueue(scope:"A",transaction:"final",route:.message,queue:nil) == true)
            }
            #expect(pending.send?.transaction == "final")
            #expect(pending.consume(id,scope:"A",transaction:"final") == true)
            #expect(pending.send == nil)
            #expect(pending.consume(id,scope:"A",transaction:"final") == false)
        }
    }

    @Test func correctionCannotSendAfterEditRoomChangeOrNewRecording() throws {
        var pending = VoiceCorrection()
        pending.begin(scope:"A",transaction:"1",direct:.init(route:.message,transaction:nil))
        let old = try #require(pending.id)
        #expect(pending.consume(old,scope:"B",transaction:"1") == false)
        #expect(pending.consume(old,scope:"A",transaction:"2") == false)
        pending.begin(scope:"A",transaction:"2",direct:nil)
        #expect(pending.consume(old,scope:"A",transaction:"2") == false)
        #expect(pending.send == nil)
        #expect(pending.enqueue(scope:"B",transaction:"2",route:.message,queue:nil) == false)
    }

    @Test func sendWhileRecordingWaitsForFinalAndOnlyAppliesOnce() {
        var speech = SpeechDraft(scope:"room",phase:.recording)
        let id = speech.id
        speech.finish(send:.init(route:.message,transaction:"draft"))
        speech.receive(id:id,text:"临时",final:false)
        #expect(speech.takeTranscript(for:"room",addingTo:"草稿") == nil)
        speech.receive(id:id,text:"最终",final:true)
        #expect(speech.takeTranscript(for:"other",addingTo:"") == nil)
        #expect(speech.pendingSend?.route == .message)
        #expect(speech.pendingSend?.transaction == "draft")
        #expect(speech.takeTranscript(for:"room",addingTo:"草稿") == "草稿 最终")
        #expect(speech.pendingSend == nil)
        speech.receive(id:id,text:"重复",final:true)
        #expect(speech.takeTranscript(for:"room",addingTo:"") == nil)
    }

    @Test func stopOrFailureLeavesNoPendingSend() {
        var speech = SpeechDraft(scope:"room",phase:.recording)
        speech.finish()
        #expect(speech.phase == .transcribing && speech.pendingSend == nil)
        speech = SpeechDraft(scope:"room",phase:.recording)
        speech.receive(id:speech.id,text:"片段",final:false)
        speech.finish(send:.init(route:.message,transaction:nil))
        speech.receive(id:speech.id,text:"",final:true)
        #expect(speech.pendingSend == nil)
        #expect(speech.takeTranscript(for:"room",addingTo:"") == nil)
        #expect(speech.takeTranscript(for:"room",addingTo:"",usePartial:true) == "片段")
    }

    @Test func waveformMeasuresOnlyValidAudioFrames() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate:48000,channels:1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4))
        #expect(SpeechWaveform.rms(buffer) == 0)
        buffer.frameLength = 2
        let channel = try #require(buffer.floatChannelData?[0])
        channel[0] = -0.125
        channel[1] = 0.125
        channel[2] = 1
        channel[3] = 1
        #expect(SpeechWaveform.rms(buffer) == 0.125)
    }

    @MainActor @Test func waveformUsesRecentAudioWithDashboardNoiseFloorAndClipping() {
        let wave = SpeechWaveform()
        #expect(wave.heights == Array(repeating:2,count:40))
        wave.receive(rms:0.004,seconds:0.05)
        #expect(wave.heights.last == 2)
        wave.receive(rms:0.03525,seconds:0.02)
        #expect(wave.heights.last == 2)
        wave.receive(rms:0,seconds:0.031)
        #expect(abs(wave.heights.last! - 12) < 0.01)
        wave.receive(rms:1,seconds:0.05)
        #expect(wave.heights.last == 22)
        for _ in 0..<40 { wave.receive(rms:0,seconds:0.05) }
        #expect(wave.heights == Array(repeating:2,count:40))
    }

    @Test func recordingBarOnlyReplacesComposerWhileCapturingOrFinishing() {
        var draft = SpeechDraft()
        for phase in [SpeechDraft.Phase.ready,.requesting,.recording,.transcribing,.editing] {
            draft.phase = phase
            #expect(draft.showsRecordingBar == (phase == .recording || phase == .transcribing))
        }
    }

    @Test func autoAppendOnlyOnceToTheOriginalRoomAndThread() {
        var speech = SpeechDraft(scope:"!team:s|$topic")
        #expect(!speech.busy)
        speech.phase = .requesting
        #expect(speech.busy)
        speech.phase = .recording
        let id = speech.id
        speech.receive(id:id,text:"会",final:false)
        #expect(speech.takeTranscript(for:"!team:s|$topic",addingTo:"原文") == nil)
        speech.phase = .transcribing
        #expect(speech.busy)
        speech.receive(id:id,text:"会议",final:true)
        #expect(speech.takeTranscript(for:"!team:s|",addingTo:"原文") == nil)
        #expect(speech.takeTranscript(for:"!other:s|$topic",addingTo:"原文") == nil)
        #expect(speech.takeTranscript(for:"!team:s|$topic",addingTo:"原文") == "原文 会议")
        #expect(!speech.busy && speech.id != id)
        speech.receive(id:id,text:"过期",final:true)
        #expect(speech.takeTranscript(for:"!team:s|$topic",addingTo:"原文 会议") == nil)
    }

    @Test func partialTextRequiresExplicitAcceptance() {
        var speech = SpeechDraft(scope:"a")
        speech.phase = .recording
        speech.receive(id:speech.id,text:"前半段",final:false)
        speech.interrupt()
        #expect(speech.busy)
        #expect(speech.takeTranscript(for:"a",addingTo:"draft") == nil)
        #expect(speech.takeTranscript(for:"a",addingTo:"draft",usePartial:true) == "draft 前半段")
        #expect(!speech.busy && speech.failure == nil)
    }

    @Test func emptyFinalDoesNotSilentlyPromoteEarlierPartial() {
        var speech = SpeechDraft(scope:"a")
        speech.phase = .transcribing
        speech.receive(id:speech.id,text:"临时文字",final:false)
        speech.receive(id:speech.id,text:"",final:true)
        #expect(speech.failure != nil)
        #expect(speech.takeTranscript(for:"a",addingTo:"原文") == nil)
        #expect(speech.accepted == "临时文字")
    }

    @Test func onlyRecognizedChineseIsSimplifiedAndUserEditsStayIntact() {
        var draft = SpeechDraft()
        draft.phase = .recording
        draft.receive(id:draft.id,text:"  會議記錄 Team A\n",final:true)
        #expect(draft.text == "会议记录 Team A")
        #expect(draft.appending(to:"保留舊稿") == "保留舊稿 会议记录 Team A")
        draft.text = "  保留手動修改  "
        #expect(draft.appending(to:"原文\n") == "原文\n保留手動修改")
        #expect(draft.appending(to:"") == "保留手動修改")
    }

    @Test func repeatedSegmentsKeepExistingSpacingAndEnglishSpelling() {
        var draft = SpeechDraft(language:.english)
        draft.phase = .transcribing
        draft.receive(id:draft.id,text:"  Team 會議  ",final:true)
        #expect(draft.appending(to:"Agent") == "Agent Team 會議")
        #expect(draft.appending(to:"Agent  ") == "Agent  Team 會議")
        draft.text = " \n "
        #expect(draft.appending(to:"keep") == nil)
    }

    @Test func interruptionKeepsPartialTextAndRejectsLateResults() {
        var draft = SpeechDraft()
        draft.phase = .recording
        let id = draft.id
        draft.receive(id:id,text:"開會",final:false)
        #expect(draft.appending(to:"尚未提交") == nil)
        draft.interrupt()
        draft.receive(id:id,text:"late",final:true)
        #expect(draft.failure != nil)
        #expect(draft.appending(to:"尚未提交") == "尚未提交 开会")
        var empty = SpeechDraft()
        empty.phase = .recording
        empty.interrupt()
        #expect(empty.phase == .ready)
        #expect(empty.appending(to:"keep") == nil)
        var finished = SpeechDraft()
        finished.phase = .transcribing
        finished.interrupt()
        #expect(finished.phase == .transcribing)
    }

    @Test func finalResultCanArriveAfterStopAndBeEditedBeforeAppend() {
        var draft = SpeechDraft()
        let id = draft.id
        draft.phase = .recording
        draft.receive(id:id, text:"中间", final:false)
        #expect(draft.text == "中间")
        #expect(draft.accepted == nil)
        draft.phase = .transcribing
        draft.receive(id:id, text:"中间结果", final:true)
        #expect(draft.phase == .editing)
        draft.text = "编辑后"
        draft.receive(id:id, text:"过期回调", final:true)
        #expect(draft.accepted == "编辑后")
    }

    @Test func cancellationInvalidatesCallbacksAndLeavesOriginalTextAlone() {
        var draft = SpeechDraft()
        let first = draft.id
        draft.phase = .recording
        draft.receive(id:first, text:"上一轮", final:false)
        draft = SpeechDraft()
        draft.phase = .recording
        draft.receive(id:first, text:"不能覆盖", final:true)
        #expect(draft.text.isEmpty)
        #expect(draft.phase == .recording)
        draft.fail("未识别")
        #expect(draft.accepted == nil)
        #expect(draft.failure == "未识别")
    }

    @Test func partialResultSurvivesTranscriptionFailureWithoutSendingIt() {
        var draft = SpeechDraft()
        draft.phase = .transcribing
        draft.receive(id:draft.id, text:"片段", final:false)
        draft.fail("识别超时")
        #expect(draft.phase == .editing)
        #expect(draft.accepted == "片段")
        draft.text = "  \n"
        #expect(draft.accepted == nil)
        var empty = SpeechDraft()
        empty.phase = .transcribing
        empty.receive(id:empty.id,text:"  ",final:true)
        #expect(empty.failure != nil)
        #expect(empty.accepted == nil)
    }
}

struct LongDictationTests {
    @Test func pauseBetweenIdenticalPrefixesCannotReplaceEarlierAudio() {
        var speech = DictationTranscript()
        var expected = ""
        for n in 1...7 {
            let sentence = "第\(n)段内容。"
            speech.update("第")
            #expect(speech.text == expected + "第")
            speech.update(sentence)
            speech.commit()
            expected += sentence
            #expect(speech.text == expected)
        }
    }

    @Test func onlyOneBoundaryPerPause() {
        for gap in [2,4,6,8] {
            var window = SpeechWindow()
            var starts = 0, ends = 0
            for seconds in [1, gap, 1, gap].enumerated() {
                for _ in 0..<(seconds.element * 20) {
                    switch window.ingest(rms:seconds.offset.isMultiple(of:2) ? 0.05 : 0,seconds:0.05) {
                    case .start: starts += 1
                    case .seal: ends += 1; window = SpeechWindow()
                    case .discardSilence: window = SpeechWindow()
                    case .accumulate: break
                    }
                }
            }
            #expect(starts == 2 && ends == 2)
        }
    }

    @Test func pausedSpeechWithSimilarLengthKeepsBothPhrases() {
        var speech = DictationTranscript()
        speech.update("前面的内容也要保留。")
        speech.commit()
        speech.update("但是我觉得这个问题呢？")
        #expect(speech.text == "前面的内容也要保留。但是我觉得这个问题呢？")
    }

    @Test func punctuationAndShortRevisionsStayInOneSpan() {
        var speech = DictationTranscript()
        speech.update("能帮我看一下这个")
        speech.update("请帮我看一下这个问题。")
        #expect(speech.text == "请帮我看一下这个问题。")
    }

    @Test func accumulatedSpeechSurvivesRecognitionRestarts() {
        var speech = DictationTranscript()
        var expected = ""
        for index in 1...16 {
            let sentence = "这是第\(index)段长语音。"
            speech.update("这是")
            speech.update(sentence)
            speech.update("")
            expected += sentence
            #expect(speech.text == expected)
            speech.commit()
        }
        var draft = SpeechDraft(scope:"chat",phase:.recording)
        draft.receive(id:draft.id,text:speech.text,final:false)
        draft.interrupt()
        #expect(draft.takeTranscript(for:"chat",addingTo:"原草稿",usePartial:true) == "原草稿 " + expected)
    }
    @Test func partialRewritesStayInsideTheCurrentAudioWindow() {
        var speech = DictationTranscript()
        speech.update("请调整时常")
        speech.update("请调整时长")
        speech.commit()
        speech.update("然后再继续")
        #expect(speech.text == "请调整时长然后再继续")
        speech.commit()
        speech.update("保留所有内容")
        #expect(speech.text == "请调整时长然后再继续保留所有内容")
    }
    @Test func shorterPartialDoesNotDiscardLongPrefix() {
        var speech = DictationTranscript()
        speech.update("我们先核对第一轮的测试结果")
        speech.commit()
        speech.update("再看看")
        speech.update("再看看权限")
        #expect(speech.text == "我们先核对第一轮的测试结果再看看权限")
        speech.commit()
        speech.update("不要合并")
        #expect(speech.text.hasSuffix("权限不要合并"))
    }
}
