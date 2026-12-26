import Foundation
import ATCore

func checkSlideReview() {
    func deck(_ key:String,_ version:String,_ status:String = "running") -> WorkFile {
        let node = WorkItemRecord(["task_id":.string(key),"status":.string(status)])
        let entry: Object = ["artifactId":.string("deck-reference"),"version":.string(version),"kind":.string("intermediate")]
        return WorkFile(source:.task(node,entry),path:"preview/talk.pptx",size:31)
    }
    let first = deck("exec-a","v1")
    let next = deck("exec-a","v2")
    let other = deck("exec-b","v2")
    let done = deck("exec-c","v3","completed")
    precondition(WorkFile.liveDeck([next,other],matching:first)?.id == next.id)
    precondition(WorkFile.liveDeck([next,other],matching:nil) == nil)
    precondition(WorkFile.liveDeck([done],matching:nil) == nil)
    let token = SlideJump(page:7,reference:first.reviewReference).request
    precondition(token == "【审稿 第7页 · preview/talk.pptx · exec-a · deck-referen · v1】 请安排返工：")
    let jump = SlideJump.parse("看这里 " + token + "改一下标题")
    precondition(jump?.page == 7 && jump?.resolve([next,other,first])?.id == first.id)
    precondition(jump?.resolve([next,other]) == nil && jump?.resolve([first,first]) == nil)
    precondition(SlideJump.parse("【审稿 第0页 · deck】") == nil)
    let receipt = Data(#"{"name":"preview/talk.pptx","version":"v2","location":{"page":3}}"#.utf8)
    precondition(first.reviewPage(receipt) == nil && next.reviewPage(receipt) == 3)
    let edit = Data(#"{"name":"preview/talk.pptx","version":"v2","location":{"page":3,"editing":{"x":0.1,"y":0.3,"width":0.5,"height":0.2,"startedAt":100000}}}"#.utf8)
    precondition(next.reviewPosition(edit,now:101)?.edit?.width == 0.5)
    precondition(first.reviewPosition(edit,now:101) == nil)
    precondition(next.reviewPosition(edit,now:160)?.edit == nil)
    precondition(next.reviewPosition(edit,now:90)?.edit == nil)
    precondition(next.reviewPosition(Data(String(decoding:edit,as:UTF8.self).replacingOccurrences(of:"0.5",with:"1").utf8),now:101)?.edit == nil)
    for field in ["0","-1","2.1","null","1,\"seconds\":0"] {
        let data = Data("{\"name\":\"preview/talk.pptx\",\"version\":\"v2\",\"page\":\(field)}".utf8)
        precondition(next.reviewPage(data) == nil)
    }
    print("PASS · slide review draft isolation, version-bound page updates and Web review links")
}
