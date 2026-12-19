import Foundation
import Testing
@testable import ATUI

struct ChatWebLinkTests {
    @Test func previewOnlyExternalWebPages() {
        for s in ["file:///tmp/example", "https://matrix.to/#/!room:host","https://name:pass@example.org","mailto:a@example.org","agentteams-mention://member"] {
            #expect(ChatWebLink(URL(string:s)!) == nil)
        }
        #expect(ChatWebLink(URL(string:"https://doi.org.example/10.1126/science.1152408")!)?.doi == nil)
        #expect(ChatWebLink(URL(string:"https://doi.org/10.1126/science.1152408?source=a#b")!)?.doi == "10.1126/science.1152408")
        #expect(ChatWebLink(URL(string:"https://dx.doi.org/10.1037/a0023956")!)?.doi == "10.1037/a0023956")
    }
}
