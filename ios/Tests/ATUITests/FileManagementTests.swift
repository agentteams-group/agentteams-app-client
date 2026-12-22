import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct FileManagementTests {
    @Test func htmlBounds() {
        #expect(PreviewLimit.canDecode("html",size:3376787))
        #expect(PreviewLimit.canDecode("HTM",size:5*1024*1024))
        #expect(!PreviewLimit.canDecode("html",size:5*1024*1024+1))
        #expect(!PreviewLimit.canDecode("md",size:2000001))
    }

    @Test func targets() {
        #expect(FileArea.destination(["a"],in:["a","b"],copying:true) == nil)
        #expect(FileArea.destination(["a"],in:[],copying:false) == nil)
        #expect(FileArea.destination(["a"],in:[],copying:true) == ["副本-a"])
        #expect(FileArea.destination(["a"],in:["b"],copying:false) == ["b","a"])
        #expect(!FileArea.validName(".keep"))
        #expect(!FileArea.validName("../a"))
    }

    @Test func removeLibraryFolder() throws {
        let original = try JSONDecoder().decode(ArtifactLibrary.self,from:Data(#"{"folders":["a","ab","a/b"],"locations":{"task:1":"a/b","task:2":"ab","upload:u":"a"},"uploads":["u"]}"#.utf8))
        let after = original.deleting("folder:a")
        #expect(after.folders == ["ab"])
        #expect(after.uploads.isEmpty)
        #expect(after.locations == ["task:2":"ab"])
        #expect(after.removed == ["task:1"])
        #expect(try JSONDecoder().decode(ArtifactLibrary.self,from:JSONEncoder().encode(after)) == after)
    }
}
