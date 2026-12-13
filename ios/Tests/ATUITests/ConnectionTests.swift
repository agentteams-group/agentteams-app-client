import Foundation
import Testing
import ATCore
@testable import ATUI

struct ConnectionTests {
    @Test func transportFailuresHaveActionableMessagesAndRetainServiceDetail() {
        #expect(connectionMessage(URLError(.notConnectedToInternet)) == "网络不可用，请检查网络连接。")
        #expect(connectionMessage(URLError(.networkConnectionLost)) == "网络连接已中断。")
        #expect(connectionMessage(URLError(.timedOut)) == "服务响应超时。")
        #expect(connectionMessage(URLError(.cannotConnectToHost)) == "暂时无法连接服务器，请检查服务地址和网络。")
        #expect(connectionMessage(APIError.http(503,"storage unavailable")).contains("storage unavailable"))
    }
}
