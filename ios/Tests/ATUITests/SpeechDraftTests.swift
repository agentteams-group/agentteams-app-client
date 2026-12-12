import Foundation
import Testing
@testable import ATUI

struct SpeechDraftTests {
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
