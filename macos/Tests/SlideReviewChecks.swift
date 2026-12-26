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
    for field in ["0","-1","2.1","null","1,\"seconds\":0"] {
        let data = Data("{\"name\":\"preview/talk.pptx\",\"version\":\"v2\",\"page\":\(field)}".utf8)
        precondition(next.reviewPage(data) == nil)
    }
    print("PASS · slide review draft isolation, version-bound page updates and Web review links")
}
