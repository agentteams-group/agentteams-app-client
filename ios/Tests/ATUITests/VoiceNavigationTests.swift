import XCTest
@testable import ATUI

final class VoiceNavigationTests: XCTestCase {
    func testFixedDestinationsResolveLocally() {
        XCTAssertEqual(VoiceNavigationAction.local("  打开产物。 "), .init(action:.openArtifacts))
        XCTAssertEqual(VoiceNavigationAction.local("打开我的产物"), .init(action:.openArtifacts))
        XCTAssertEqual(VoiceNavigationAction.local("打开任务首页"), .init(action:.openTaskBoard))
        XCTAssertEqual(VoiceNavigationAction.local("打开 Agent Teams 助手"), .init(action:.openAssistant,target:"AgentTeams 助手"))
        XCTAssertEqual(VoiceNavigationAction.local("打开我的待办"), .init(action:.openPage,target:"inbox"))
        XCTAssertEqual(VoiceNavigationAction.local("谁@了我？"), .init(action:.openPage,target:"mentions"))
        XCTAssertNil(VoiceNavigationAction.local("打开端侧项目的产物"))
    }

    func testNamesPreferExactMatchAndKeepAmbiguousResults() {
        let labels = ["End Team助手", "End Team · 运维助手", "End Team 助手"]
        let matched = VoiceNavigationAction.matches("end team", in:labels) { [$0.replacingOccurrences(of:"助手",with:"")] }
        XCTAssertEqual(matched, [labels[0],labels[2]])
    }

    func testUnknownControllerActionKeepsTheResponseDecodable() throws {
        let decoder = JSONDecoder()
        let response = Data(#"{"action":"open_inbox","target":"me","scope":"personal"}"#.utf8)
        let action = try decoder.decode(VoiceNavigationAction.self,from:response)
        XCTAssertEqual(action,.init(action:.unrecognized,target:"me",scope:"personal"))
        let unsupported = try decoder.decode(VoiceNavigationAction.self,from:Data(#"{"action":"unsupported"}"#.utf8))
        XCTAssertEqual(unsupported.action,.unsupported)
    }
}
