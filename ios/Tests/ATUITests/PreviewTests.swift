import Foundation
@testable import ATCore
import Testing
@testable import ATUI

struct PreviewTests {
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
        #expect(result.items.map(\.name) == ["photo.png","a.jpg","note.pdf","b.png","a.jpg","c.svg"])
        #expect(result.photos.map(\.name) == ["b.png","a.jpg","photo.png"])
        let restricted = roomFiles(rows,teams:[])
        #expect(restricted.items.map(\.name) == ["photo.png"])
        #expect(restricted.photos.count == 1)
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
        #expect(FilePreviewIssue(APIError.http(401,"private"),team:true) == .dashboard)
        #expect(FilePreviewIssue(APIError.http(401,"private"),team:false) != .dashboard)
        #expect(FilePreviewIssue(URLError(.networkConnectionLost),team:false) == .retry("网络连接已中断。"))
        #expect(FilePreviewIssue(APIError.http(206,"partial"),team:false) == .retry("文件下载不完整，请重新下载。"))
    }

    @Test func previewUsesDocumentAndOrdinaryLimitsWithUnknownSizeAllowed() {
        for ext in ["PDF","PpT","pptx"] {
            #expect(!PreviewLimit.exceeded(ext,size:50*1024*1024))
            #expect(PreviewLimit.exceeded(ext,size:50*1024*1024+1))
        }
        #expect(PreviewLimit.exceeded("log",size:5243856))
        #expect(!PreviewLimit.exceeded("png",size:nil))
        #expect(!PreviewLimit.exceeded("md",size:5*1024*1024))
    }
}
