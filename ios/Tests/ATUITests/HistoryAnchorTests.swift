import Testing
import CoreGraphics
@testable import ATUI

struct HistoryAnchorTests {
    @Test func keepsBubbleOffsetAndAvoidsOffscreenSearchMatch() {
        let frames = HistoryFrames()
        frames.record("a",frame:CGRect(x:0,y:80,width:300,height:44),viewport:600)
        frames.record("b",frame:CGRect(x:0,y:133,width:300,height:68),viewport:600)
        frames.record("off",frame:CGRect(x:0,y:700,width:300,height:20),viewport:600)
        let anchor = frames.anchor(["a","b","off"],highlighted:"b")
        #expect(anchor?.id == "b")
        #expect(anchor?.alignment == 0.25)
        #expect(frames.anchor(["a","b","off"],highlighted:"off")?.id == "a")
        #expect(frames.anchor(["off"],highlighted:nil) == nil)
        frames.record("a",frame:CGRect(x:0,y:12,width:300,height:604),viewport:600)
        #expect(frames.anchor(["a"],highlighted:nil)?.alignment == 0)
    }
}
