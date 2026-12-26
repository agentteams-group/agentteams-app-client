import Foundation
import ATCore

func checkFilmReview() {
    let story = """
    ## S01｜开场（00:00–00:04）
    ### s02 转场 00:04 至 00:12
    """
    let shots = FilmShot.plan(story)
    precondition(shots.map(\.id) == ["S01","S02"] && shots[1].title == "转场")
    precondition(FilmShot.segments(12.1,plan:shots) == shots)
    precondition(FilmShot.plan(story.replacingOccurrences(of:"04 至",with:"05 至")).isEmpty)
    precondition(FilmShot.segments(12,plan:[]).map(\.start) == [0,4,8])
    precondition(FilmShot.segments(180,plan:shots).count == 20)
    precondition(FilmShot.segments(.nan,plan:[]).isEmpty)
    let item = WorkItemRecord(["task_id":.string("exec-a")])
    func file(_ name:String) -> WorkFile {
        WorkFile(source:.task(item,["artifactId":.string("123456789012345"),"version":.string("abcdef123456789")]),path:name,size:42)
    }
    precondition(file("preview/s01-title.mp4").clipID == "S01")
    precondition(file("S01-S02.mp4").clipID == nil)
    let point = FilmPoint(seconds:1.234,position:CGPoint(x:0.23,y:0.55))
    let token = point.token(for:file("cut.mp4"))
    precondition(token == "【审片 00:01.234 · 左起23% 顶起55% · cut.mp4 · exec-a · 123456789012 · abcdef123456】")
    precondition(FilmPoint.parse("请看"+token)?.1 == point)
    precondition(FilmPoint.parse(token.replacingOccurrences(of:"23%",with:"123%")) == nil)
    precondition(FilmPoint.parse("【审片 01:02.001 · cut.mp4 · exec-a】")?.1.position == nil)
    precondition(FilmPoint.clock(59.9999) == "01:00.000")
}
