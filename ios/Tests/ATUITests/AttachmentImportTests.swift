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

    @Test func uploadsVideoAsNativeMediaAndDocumentsAsFiles() {
        let movie = Attachment(name:"clip.mp4",mime:"video/mp4",data:Data(),mxc:"mxc://s/movie")
        let document = Attachment(name:"report.pdf",mime:"application/pdf",data:Data(),mxc:"mxc://s/doc")
        #expect(movie.content["msgtype"]?.string == "m.video")
        #expect(document.content["msgtype"]?.string == "m.file")
    }

    @Test func draftThumbnailLimitsTextAndNeverDecodesBinaryAsText() {
        let data = Data(String(repeating:"中文",count:1000).utf8)
        let note = Attachment(name:"说明.MD",mime:"application/octet-stream",data:data)
        let excerpt = note.textExcerpt
        #expect(excerpt?.hasPrefix("中文") == true)
        #expect((excerpt?.utf8.count ?? 0) <= 4096)
        #expect(excerpt?.contains("�") == false)
        #expect(Attachment(name:"note",mime:"text/plain",data:Data("Hello".utf8)).textExcerpt == "Hello")
        #expect(Attachment(name:"archive.zip",mime:"application/zip",data:data).textExcerpt == nil)
        #expect(Attachment(name:"demo.PPT",mime:"application/vnd.ms-powerpoint",data:data).textExcerpt == nil)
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

    @Test func imageImportTriesOtherEncodingsOfTheSameItem() async throws {
        let url = try #require(Bundle.module.url(forResource:"animal-1",withExtension:"png"))
        let png = try Data(contentsOf:url)
        let item = provider(Data("invalid".utf8),type:.heic,name:"avatar.heic")
        item.registerDataRepresentation(forTypeIdentifier:UTType.jpeg.identifier,visibility:.all) { completion in
            completion(nil,CocoaError(.fileReadUnknown))
            return nil
        }
        item.registerDataRepresentation(forTypeIdentifier:UTType.png.identifier,visibility:.all) { completion in
            completion(png,nil)
            return nil
        }
        for paste in [true,false] {
            let file = try await Attachment.imported([item],imagesOnly:paste)
            #expect(file.data == png && file.mime == "image/png" && file.name == "avatar.png")
        }
    }

    @Test func brokenImageDoesNotFallBackToItsCaption() async throws {
        let item = provider(Data("invalid".utf8),type:.jpeg)
        item.registerDataRepresentation(forTypeIdentifier:UTType.plainText.identifier,visibility:.all) { completion in
            completion(Data("caption".utf8),nil)
            return nil
        }
        await #expect(throws: Error.self) { try await Attachment.imported([item],imagesOnly:false) }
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
