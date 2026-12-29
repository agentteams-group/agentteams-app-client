import Foundation
@testable import ATCore
import Testing
import ZIPFoundation
@testable import ATUI

struct PreviewTests {
    @Test(arguments:[false,true])
    func disconnectedLayoutIsRepairedOnlyInThePreviewCopy(hasMaster: Bool) async throws {
        let input = try Archive(accessMode:.create)
        let drawing = #"xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main""#
        func put(_ path:String, _ xml:String) throws {
            let data = Data(xml.utf8)
            try input.addEntry(with:path,type:.file,uncompressedSize:Int64(data.count),compressionMethod:.deflate) {
                data.subdata(in:Int($0)..<(Int($0) + $1))
            }
        }
        let master = #"<sld:sldMasterIdLst><sld:sldMasterId id="2147483648" r:id="rIdSMaster1"/></sld:sldMasterIdLst>"#
        let relation = #"<Relationship Id="rIdSMaster1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>"#
        let type = #"<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>"#
        if hasMaster {
            try put("ppt/slideMasters/slideMaster1.xml","<sld:sldMaster/>")
            try put("ppt/slideMasters/_rels/slideMaster1.xml.rels",#"<Relationships><Relationship Target="../slideLayouts/slideLayout1.xml"/></Relationships>"#)
        }
        try put("[Content_Types].xml","<Types>\(hasMaster ? type : "")</Types>")
        try put("ppt/presentation.xml","<sld:presentation><sld:sldIdLst></sld:sldIdLst>\(hasMaster ? master : "")</sld:presentation>")
        try put("ppt/_rels/presentation.xml.rels","<Relationships>\(hasMaster ? relation : "")</Relationships>")
        try put("ppt/slideLayouts/slideLayout1.xml",#"<sld:sldLayout type="blank"/>"#)
        try put("ppt/slideLayouts/_rels/slideLayout1.xml.rels",#"<Relationships><Relationship Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/></Relationships>"#)
        try put("ppt/theme/theme1.xml","<a:theme/>")
        try put("ppt/slides/slide1.xml","<sld:sld \(drawing) \(drawing)><sld:r><a:rPr><a:b /></a:rPr><a:t>标题</a:t></sld:r></sld:sld>")
        let existing = #"<Relationships><Relationship Id="custom" Target="../slideLayouts/slideLayout1.xml"/></Relationships>"#
        let rect = #"<sld:cNvPr id="1" name="Rect" />"#
        let shapes = rect + #"<sld:cNvPr id="281473115684928004" name="TextBox" />"# + rect
        try put("ppt/slides/slide2.xml","<sld:sld>\(shapes)</sld:sld>")
        try put("ppt/slides/slide3.xml","<sld:sld>\(shapes)</sld:sld>")
        let timed = "<sld:sld>\(shapes)<sld:timing><sld:spTgt spid=\"1\" /></sld:timing></sld:sld>"
        let ordinary = #"<sld:sld><sld:cNvPr id="8" name="Rect" /></sld:sld>"#
        try put("ppt/slides/slide4.xml",timed)
        try put("ppt/slides/slide5.xml",ordinary)
        try put("ppt/slides/_rels/slide2.xml.rels",existing)
        let bytes = try #require(input.data)
        let original = try FileDownload(previewing:bytes,name:"原件.pptx")
        let preview = try await PresentationPreview.compatibleCopy(original.url)
        let copy = try #require(preview)
        #expect(copy.url != original.url)
        #expect(try Data(contentsOf:original.url) == bytes)
        let output = try Archive(url:copy.url,accessMode:.read)
        func read(_ path: String) throws -> String {
            let part = try #require(output[path])
            var xml = Data()
            _ = try output.extract(part) { xml.append($0) }
            return String(decoding:xml,as:UTF8.self)
        }
        let repaired = try read("ppt/presentation.xml")
        #expect(repaired.contains("</sld:sldMasterIdLst><sld:sldIdLst>"))
        #expect(try read("ppt/slideLayouts/_rels/slideLayout1.xml.rels").contains("../slideMasters/slideMaster1.xml"))
        #expect(try read("ppt/_rels/presentation.xml.rels").components(separatedBy:"/slideMaster\"").count == 2)
        #expect(try read("[Content_Types].xml").components(separatedBy:type).count == 2)
        #expect(try read("ppt/slides/_rels/slide1.xml.rels").contains("../slideLayouts/slideLayout1.xml"))
        #expect(try read("ppt/slides/_rels/slide2.xml.rels") == existing)
        let drawings = try read("ppt/slides/slide2.xml") + read("ppt/slides/slide3.xml")
        let ids = drawings.matches(of: #/cNvPr id="(\d+)"/#).compactMap { UInt32($0.output.1) }
        #expect(Set(ids).count == 6)
        #expect(try read("ppt/slides/slide4.xml") == timed)
        #expect(try read("ppt/slides/slide5.xml") == ordinary)
        if hasMaster {
            #expect(repaired.contains(master))
            #expect(try read("ppt/slideMasters/slideMaster1.xml") == "<sld:sldMaster/>")
        } else { #expect(output["ppt/slideMasters/slideMaster1.xml"] != nil) }
        let text = try read("ppt/slides/slide1.xml")
        #expect(text.components(separatedBy:drawing).count == 2)
        #expect(text.contains(#"<a:r><a:rPr b="1"></a:rPr><a:t>标题</a:t></a:r>"#))
        #expect(try await PresentationPreview.compatibleCopy(copy.url) == nil)
        try put("../unexpected.xml","<x/>")
        let invalid = try FileDownload(previewing:#require(input.data),name:"invalid.pptx")
        #expect(try await PresentationPreview.compatibleCopy(invalid.url) == nil)
    }

    @Test func roomFilesKeepReferencesInMessageOrderAndDeduplicateOnlyGalleryPhotos() throws {
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"t","teamName":"blue"}"#.utf8))
        func message(_ id: String, _ time: Double, _ names: [String]) -> MatrixEvent {
            let refs = names.map { name in
                JSONValue.object(["key":.string("teams/blue/shared/" + name),
                                  "workspace":.object(["kind":.string("team"),"ownerName":.string("t")])])
            }
            var content: [String:JSONValue] = ["body":.string("配图"),TeamFile.contentKey:.array(refs)]
            if time == 1 {
                content["msgtype"] = .string("m.image")
                content["filename"] = .string("photo.png")
                content["url"] = .string("mxc://s/1")
            }
            return MatrixEvent(event_id:id,sender:"@a:s",type:"m.room.message",origin_server_ts:time,
                               state_key:nil,redacts:nil,content:content,room_id:"!r:s")
        }
        var room = ChatRoom(id:"!r:s")
        room.ingest([message("$first",1,["a.jpg","note.pdf"]),message("$last",2,["b.png","a.jpg","c.svg"])])
        let rows = room.conversation(agents:[])
        let result = roomFiles(rows,teams:[team])
        #expect(conversationFiles(room,agents:[],teams:[team]).map(\.file.name) == ["b.png","a.jpg","c.svg","photo.png","note.pdf"])
        #expect(conversationFiles(room,agents:[],teams:[]).map(\.file.name) == ["photo.png"])
        #expect(result.items.map(\.name) == ["photo.png","a.jpg","note.pdf","b.png","a.jpg","c.svg"])
        #expect(result.photos.map(\.name) == ["b.png","a.jpg","photo.png"])
        let restricted = roomFiles(rows,teams:[])
        #expect(restricted.items.map(\.name) == ["photo.png"])
        #expect(restricted.photos.count == 1)
    }

    @Test func conversationFilesKeepDistinctVersionsButExcludeRedactions() throws {
        var room = ChatRoom(id:"!c:s")
        room.previousBatch = "a"
        let page = try JSONDecoder().decode(MessagePage.self,from:Data(#"""
        {"chunk":[
           {"event_id":"$new","sender":"@u:s","type":"m.room.message","origin_server_ts":3,
            "content":{"msgtype":"m.file","body":"deck.pptx","url":"mxc://s/new"}},
           {"event_id":"$removed","sender":"@u:s","type":"m.room.message","origin_server_ts":2,
            "content":{"msgtype":"m.file","body":"secret.pdf","url":"mxc://s/remove"}},
           {"event_id":"$old","sender":"@u:s","type":"m.room.message","origin_server_ts":1,
            "content":{"msgtype":"m.file","body":"deck.pptx","url":"mxc://s/old"}}
        ]}
        """#.utf8))
        room.ingest([MatrixEvent(event_id:"$r",sender:"@u:s",type:"m.room.redaction",origin_server_ts:4,
                                 state_key:nil,redacts:"$removed",content:[:],room_id:room.id)])
        var copy = room
        copy.prepend(page,from:"a")
        let files = conversationFiles(copy,agents:[],teams:[])
        #expect(files.map(\.file.name) == ["deck.pptx","deck.pptx"])
        #expect(files.map(\.message.timestamp) == [3,1])
        #expect(room.previousBatch == "a" && conversationFiles(room,agents:[],teams:[]).isEmpty)
    }

    @Test func galleryKeepsImageOrderAndLeavesSingleImagesAndDocumentsAlone() throws {
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"t","teamName":"blue"}"#.utf8))
        func ref(_ path: String) -> JSONValue {
            .object(["key":.string("teams/blue/shared/" + path),
                     "workspace":.object(["kind":.string("team"),"ownerName":.string("t")])])
        }
        let payload = JSONValue.array([ref("a/pic.JPG"),ref("report.pdf"),ref("b/pic.JPG"),ref("a/pic.JPG")])
        let refs = TeamFile.references(payload,teams:[team])
        #expect(chatGalleryImages(refs,photo:nil) == [.team(refs[0]),.team(refs[2])])
        #expect(chatGalleryImages(Array(refs.prefix(2)),photo:nil).isEmpty)
        #expect(chatGalleryImages([refs[0],refs[0]],photo:nil).isEmpty)
        let photo = WorkspaceFile(name:"图片",source:.matrix("mxc://example.org/1"))
        #expect(chatGalleryImages([refs[0]],photo:photo) == [.workspace(photo),.team(refs[0])])
        #expect(chatGalleryImages(TeamFile.references(payload,teams:[]),photo:photo).isEmpty)
    }

    @Test func previewAndConfirmedSaveUseCurrentTeamAndExactRoot() throws {
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"t","teamName":"blue","humanMembers":["alice"]}"#.utf8))
        let renamed = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"t","teamName":"green","humanMembers":["alice"]}"#.utf8))
        let other = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"u","teamName":"blue","humanMembers":["alice"]}"#.utf8))
        let readOnly = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"t","teamName":"blue"}"#.utf8))
        let payload: JSONValue = .array([.object(["key":.string("teams/blue/shared/photo.png"),
            "workspace":.object(["kind":.string("team"),"ownerName":.string("t")])])])
        let file = try #require(TeamFile.references(payload,teams:[team]).first)
        #expect(file.isVisible(in:[team]))
        #expect(file.isVisible(in:[readOnly]))
        #expect(!file.isVisible(in:[other,renamed]))
        #expect(!file.isVisible(in:[]))
        #expect(team.writeTarget(in:[other,team],human:"alice")?.name == team.name)
        #expect(team.writeTarget(in:[renamed,other],human:"alice") == nil)
        #expect(team.writeTarget(in:[readOnly],human:"alice") == nil)
        #expect(team.writeTarget(in:[team],human:"bob") == nil)
    }

    @Test func fileFailuresPreservePrivacyAndChooseRecoveryBySource() {
        #expect(FilePreviewIssue(APIError.http(403,"private"),team:false) == .denied)
        #expect(FilePreviewIssue(APIError.http(403,"private"),team:true) == .denied)
        #expect(FilePreviewIssue(APIError.http(404,"private"),team:true) == .retry("文件不存在或当前账号不可见。"))
        #expect(FilePreviewIssue(APIError.http(401,"private"),team:true) == .expiredSession)
        #expect(FilePreviewIssue(APIError.http(401,"private"),team:false) != .expiredSession)
        #expect(FilePreviewIssue(URLError(.networkConnectionLost),team:false) == .retry("网络连接已中断。"))
        #expect(FilePreviewIssue(APIError.http(206,"partial"),team:false) == .retry("文件下载不完整，请重新下载。"))
    }

    @Test func previewUsesDocumentAndOrdinaryLimitsWithUnknownSizeAllowed() {
        for ext in ["mp3","WAV","flac","m4a","ogg","aac"] {
            #expect(!PreviewLimit.exceeded(ext,size:64*1024*1024))
            #expect(PreviewLimit.exceeded(ext,size:64*1024*1024+1))
            #expect(!PreviewLimit.canDecode(ext,size:6*1024*1024))
        }
        for ext in ["PDF","PpT","pptx"] {
            #expect(!PreviewLimit.exceeded(ext,size:50*1024*1024))
            #expect(PreviewLimit.exceeded(ext,size:50*1024*1024+1))
        }
        #expect(PreviewLimit.exceeded("log",size:5243856))
        #expect(!PreviewLimit.exceeded("png",size:nil))
        #expect(!PreviewLimit.exceeded("md",size:5*1024*1024))
    }
}

extension PreviewTests {
    @Test func notesCompatibilityKeepsMediaAndOriginal() async throws {
        let archive = try Archive(accessMode:.create)
        let path = "ppt/slides/_rels/slide1.xml.rels"
        let notes = "ppt/notesSlides/notesSlide1.xml"
        let photo = "ppt/media/image1.png"
        let links = #"<Relationships><Relationship Type="x/notesSlide" Target="../notesSlides/notesSlide1.xml"/><Relationship Type="x/image" Target="../media/image1.png"/></Relationships>"#
        for (name,data) in [(path,Data(links.utf8)),(notes,Data("speaker".utf8)),(photo,Data([0,255,2]))] {
            try archive.addEntry(with:name,type:.file,uncompressedSize:Int64(data.count)) {
                data.subdata(in:Int($0)..<(Int($0)+$1))
            }
        }
        let bytes = try #require(archive.data)
        let file = try FileDownload(previewing:bytes,name:"deck.pptx")
        let result = try await PresentationPreview.compatibleCopy(file.url)
        let copy = try #require(result)
        #expect(try Data(contentsOf:file.url) == bytes)
        let preview = try Archive(url:copy.url,accessMode:.read)
        #expect(preview[photo]?.checksum == archive[photo]?.checksum)
        #expect(preview[notes]?.checksum == archive[notes]?.checksum)
        let part = try #require(preview[path])
        var rels = Data()
        _ = try preview.extract(part) { rels.append($0) }
        #expect(!String(decoding:rels,as:UTF8.self).contains("notesSlide"))
        #expect(String(decoding:rels,as:UTF8.self).contains("x/image"))
    }
}

extension PreviewTests {
    @Test func themeFallbackPreservesSourceAndSlideContent() async throws {
        let archive = try Archive(accessMode:.create)
        let theme = "ppt/slideMasters/theme/theme8.xml"
        let xml = """
        <d:theme xmlns:d="http://schemas.openxmlformats.org/drawingml/2006/main">
        <d:themeElements><d:clrScheme name="Custom"/></d:themeElements>
        <d:objectDefaults>
        <d:txDef/>
        </d:objectDefaults><d:extraClrSchemeLst/></d:theme>
        """
        let page = "ppt/slides/slide3.xml"
        for (key,text) in [(theme,xml),(page,"<p:sld/>")] {
            let bytes = Data(text.utf8)
            try archive.addEntry(with:key,type:.file,uncompressedSize:Int64(bytes.count)) {
                bytes.subdata(in:Int($0)..<(Int($0)+$1))
            }
        }
        let original = try #require(archive.data)
        let file = try FileDownload(previewing:original,name:"演示.PPTX")
        let result = try await PresentationPreview.compatibleCopy(file.url)
        let copy = try #require(result)
        let preview = try Archive(url:copy.url,accessMode:.read)
        var data = Data()
        let part = try #require(preview[theme])
        _ = try preview.extract(part) { data.append($0) }
        let value = String(decoding:data,as:UTF8.self)
        #expect(!value.contains("objectDefaults"))
        #expect(value.contains("Custom") && value.contains("extraClrSchemeLst"))
        #expect(preview[page]?.checksum == archive[page]?.checksum)
        #expect(try Data(contentsOf:file.url) == original)
    }

    @Test func movedCopyUsesReadableName() {
        let key = UUID().uuidString + "-文件.pptx"
        for folder in [[],["聊天附件"],["新目录","资料"]] {
            let file = BrowserFile.workspace(WorkspaceFile(name:key,source:.personal(owner:"test",folder:folder)))
            #expect(file.displayName == "文件.pptx")
            #expect(file.path.last == key)
        }
    }
}
