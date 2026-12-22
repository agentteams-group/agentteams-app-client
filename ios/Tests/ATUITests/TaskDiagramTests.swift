import Testing
import SwiftUI
@testable import ATUI

@MainActor
struct TaskDiagramTests {
    @Test func revisedRequirements() {
        #expect(TaskDiagram.requirement(" 新要求 ", "旧要求") == "新要求")
        #expect(TaskDiagram.requirement(" ", "原要求") == "原要求")
        #expect(TaskDiagram.requirement(nil, "") == nil)
    }
    @Test func skipLevelAvoidsReview() {
        let a = CGRect(x:80,y:16,width:142,height:75)
        let b = a.offsetBy(dx:0,dy:99)
        let c = b.offsetBy(dx:-75,dy:99)
        let d = c.offsetBy(dx:150,dy:0)
        let e = b.offsetBy(dx:0,dy:198)
        let rows = [a,b,c.union(d),e]
        for target in [c,d] {
            let points = TaskDiagram.route(a,target,rows:rows,from:0,to:2)
            #expect(points.count == 6)
            #expect(points[2].x < b.minX || points[2].x > b.maxX)
            #expect(points[2].y < b.minY && points[3].y > b.maxY)
            #expect(points.last?.x == target.midX)
        }
        #expect(TaskDiagram.route(d,e,rows:rows,from:2,to:3).count == 4)
    }
}
