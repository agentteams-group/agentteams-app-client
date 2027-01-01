import Testing
@testable import ATUI

struct LyricTimelineTests {
    @Test func synchronizedLyricsAndSeeking() {
        let t = LyricTimeline("[ti:title]\r\n[00:10.25][00:20]A\n[00:05.200]B\n[offset:+200]",duration:42)
        #expect(!t.estimated)
        #expect(t.lines.map(\.text) == ["B","A","A"])
        #expect(t.current(at:4.99) == nil)
        #expect(t.current(at:5) == 0)
        #expect(t.current(at:22) == 2)
        #expect(t.current(at:10.06) == 1)
    }
    @Test func plainLyricsAreExplicitlyEstimated() {
        let t = LyricTimeline("[Verse 1]\nA\n\nB\nC",duration:90)
        #expect(t.estimated)
        #expect(t.current(at:30) == 1)
        #expect(t.current(at:90) == 2)
        #expect(t.current(at:0) == 0)
    }
    @Test func emptyAndMalformedTags() {
        let empty = LyricTimeline("[ar:test]\n\n",duration:5)
        #expect(empty.current(at:0) == nil)
        #expect(!empty.estimated)
        let t = LyricTimeline("[]\n[01:60]bad\n[00:05]A\n[offset:-300]",duration:20)
        #expect(t.lines == [.init(time:5.3,text:"A")])
    }
}
