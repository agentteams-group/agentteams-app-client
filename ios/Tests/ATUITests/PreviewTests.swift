import Foundation
import ATCore
import Testing
@testable import ATUI

struct PreviewTests {
    @Test func fileFailuresPreservePrivacyAndChooseRecoveryBySource() {
        #expect(FilePreviewIssue(APIError.http(403,"private"),team:false) == .denied)
        #expect(FilePreviewIssue(APIError.http(403,"private"),team:true) == .denied)
        #expect(FilePreviewIssue(APIError.http(404,"private"),team:true) == .retry("文件不存在或当前账号不可见。"))
        #expect(FilePreviewIssue(APIError.http(401,"private"),team:true) == .dashboard)
        #expect(FilePreviewIssue(APIError.http(401,"private"),team:false) != .dashboard)
        #expect(FilePreviewIssue(URLError(.networkConnectionLost),team:false) == .retry("网络连接已中断。"))
        #expect(FilePreviewIssue(APIError.http(206,"partial"),team:false) == .retry("文件下载不完整，请重新下载。"))
    }

    @Test func previewUsesDocumentAndOrdinaryLimitsWithUnknownSizeAllowed() {
        #expect(!PreviewLimit.exceeded("PDF",size:50*1024*1024))
        #expect(PreviewLimit.exceeded("pptx",size:50*1024*1024+1))
        #expect(!PreviewLimit.exceeded("ppt",size:7*1024*1024))
        #expect(PreviewLimit.exceeded("log",size:5243856))
        #expect(!PreviewLimit.exceeded("png",size:nil))
        #expect(!PreviewLimit.exceeded("md",size:5*1024*1024))
    }
}
