import Foundation

func checkOfficePreview() async throws {
    let bad = Data("broken".utf8)
    do {
        _ = try await OfficePreview(bad,type:"pptx")
        preconditionFailure("corrupt PowerPoint accepted")
    } catch CocoaError.fileReadCorruptFile {}
    var copy:OfficePreview? = try await OfficePreview(bad,type:"docx")
    let url = copy!.url
    let bytes = try Data(contentsOf:url)
    precondition(bytes == bad)
    copy = nil
    precondition(!FileManager.default.fileExists(atPath:url.deletingLastPathComponent().path))
    print("PASS · invalid slides rejected, Office temporary original removed on release")
    guard let file = ProcessInfo.processInfo.environment["AT_TEST_PPTX"] else { return }
    let deck = try await OfficePreview(Data(contentsOf:URL(filePath:file)),type:"pptx")
    let html = try String(contentsOf:deck.url,encoding:.utf8)
    precondition(html.hasPrefix("<meta http-equiv=\"Content-Security-Policy\""))
    precondition(html.components(separatedBy:"class=\"slide\"").count > 2)
    print("PASS · offline PowerPoint conversion with multiple slides and leading content policy")
}
