import Testing
@testable import ATUI

struct PreviewTests {
    @Test func previewUsesDocumentAndOrdinaryLimitsWithUnknownSizeAllowed() {
        #expect(!PreviewLimit.exceeded("PDF",size:50*1024*1024))
        #expect(PreviewLimit.exceeded("pptx",size:50*1024*1024+1))
        #expect(!PreviewLimit.exceeded("ppt",size:7*1024*1024))
        #expect(PreviewLimit.exceeded("log",size:5243856))
        #expect(!PreviewLimit.exceeded("png",size:nil))
        #expect(!PreviewLimit.exceeded("md",size:5*1024*1024))
    }
}
