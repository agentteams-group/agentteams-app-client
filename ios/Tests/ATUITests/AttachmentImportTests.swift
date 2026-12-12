import Foundation
import Testing
import UniformTypeIdentifiers
@testable import ATUI

@MainActor
struct AttachmentImportTests {
    private func provider(_ bytes: Data, type: UTType, name: String? = nil) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = name
        provider.registerDataRepresentation(forTypeIdentifier:type.identifier,visibility:.all) { completion in
            completion(bytes,nil)
            return nil
        }
        return provider
    }

    @Test func imageUsesActualEncodingAndPreservesBytes() async throws {
        let url = try #require(Bundle.module.url(forResource:"animal-1",withExtension:"png"))
        let png = try Data(contentsOf:url)
        let file = try await Attachment.imported([provider(png,type:.jpeg,name:"../avatar.jpg")],imagesOnly:true)
        #expect(file.name == "avatar.png")
        #expect(file.data == png && file.mime == "image/png" && file.mxc == nil)
        #expect(try Attachment.photo(png).name == "照片.png")
        #expect(throws: CocoaError.self) { try Attachment.photo(Data("corrupt".utf8)) }
    }

    @Test func fileRepresentationKeepsOriginalBytes() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        let data = Data("%PDF-test".utf8)
        try data.write(to:file)
        defer { try? FileManager.default.removeItem(at:file) }
        let provider = NSItemProvider()
        provider.suggestedName = "report.pdf"
        provider.registerFileRepresentation(forTypeIdentifier:UTType.pdf.identifier,fileOptions:[],visibility:.all) { completion in
            completion(file,false,nil)
            return nil
        }
        let result = try await Attachment.imported([provider],imagesOnly:false)
        #expect(result.name == "report.pdf" && result.mime == "application/pdf")
        #expect(result.data == data)
    }

    @Test func fileDropUsesFilenameButNeverTreatsURLBytesAsContents() async throws {
        let data = Data("报告".utf8)
        let txt = provider(data,type:.plainText,name:"notes.txt")
        let file = try await Attachment.imported([txt],imagesOnly:false)
        #expect(file.data == data && file.name == "notes.txt" && file.mime == "text/plain")
        await #expect(throws: Error.self) { try await Attachment.imported([txt],imagesOnly:true) }
        let url = provider(Data("file:///private/file".utf8),type:.fileURL)
        await #expect(throws: Error.self) { try await Attachment.imported([url],imagesOnly:false) }
        await #expect(throws: Error.self) { try await Attachment.imported([txt,txt],imagesOnly:false) }
    }
}
