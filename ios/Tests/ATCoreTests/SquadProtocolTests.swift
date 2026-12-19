import Foundation
import Testing
@testable import ATCore

struct SquadProtocolTests {
    @Test func directoryUsesItsFirstSixteenEntriesAndRejectsUnsafeIDs() throws {
        let data = Data(#"{"version":1,"squads":["../bad","docs","docs","http://example.invalid","Dev","a","b","c","d","e","f","g","h","i","j","k","later"]}"#.utf8)
        #expect(try SquadCatalog.ids(in:data) == ["docs","a","b","c","d","e","f","g","h","i","j","k"])
        #expect(throws: APIError.self) { try SquadCatalog.ids(in:Data(#"{"version":2,"squads":["docs"]}"#.utf8)) }
    }

    @Test func catalogKeepsValidTemplatesInIndexOrderAfterAnIndependentFailure() async {
        let index = Data(#"{"version":1,"squads":["first","missing","second","invalid"]}"#.utf8)
        let entries = await SquadCatalog.load { url in
            #expect(url.host == "agentteams.cloud")
            switch url.path {
            case "/skills/squads.json": return index
            case "/skills/first/manifest.json":
                try await Task.sleep(for:.milliseconds(30))
                return Self.manifest
            case "/skills/second/manifest.json": return Self.manifest
            case "/skills/invalid/manifest.json": return Data(#"{"version":"9.3.0"}"#.utf8)
            default: throw APIError.http(404,"missing")
            }
        }
        #expect(entries.map(\.id) == ["first","second"])
        let none = await SquadCatalog.load { _ in throw APIError.http(404,"missing") }
        #expect(none.isEmpty)
    }

    @Test func ordinaryTemplateAllowsOnlyListedModelAndNoGitHubInstructions() throws {
        let template = try SquadCatalog.parse(Self.manifest,id:"docs")
        let id = try #require(UUID(uuidString:"00000000-0000-4000-8000-000000000001"))
        let prompt = try template.deploymentPrompt(name:"team-1",repository:"",model:"codex/gpt-5",requestID:id)
        #expect(prompt.contains("team-1-leader · codex · docs-leader · https://agentteams.cloud/skills/docs/v1/docs-leader/SKILL.md"))
        #expect(!prompt.contains("github"))
        #expect(prompt.contains("### 模型连接"))
        #expect(prompt.contains("agt get humans -o json"))
        #expect(prompt.contains("agt create team --admin"))
        #expect(prompt.contains("agt gateway models verify --worker"))
        #expect(prompt.contains("source=shared"))
        #expect(prompt.contains("--skills"))
        #expect(prompt.contains("skillWarnings"))
        #expect(prompt.contains("不得报告部署完成"))
        #expect(!prompt.contains("push-worker-skills.sh"))
        #expect(throws: APIError.self) {
            try template.deploymentPrompt(name:"team-1",repository:"",model:"unlisted",requestID:id)
        }
        let traversed = String(decoding:Self.manifest,as:UTF8.self).replacingOccurrences(of:"v1/docs-leader",with:"../docs-leader")
        #expect(throws: APIError.self) { try SquadCatalog.parse(Data(traversed.utf8),id:"docs") }
    }

    private static let manifest = Data(#"""
    {"version":"1.3.0","form":{"title":"部署文档小队","description":"发布文档","submitLabel":"部署","fields":[{"key":"name","label":"小队"},{"key":"model","label":"模型","options":["codex/gpt-5"]}]},"team":{"name":"docs"},"agents":[{"role":"leader","title":"负责人","runtime":"codex"}],"mcps":[],"skills":[{"role":"leader","name":"docs-leader","path":"v1/docs-leader/SKILL.md"}]}
    """#.utf8)
}
