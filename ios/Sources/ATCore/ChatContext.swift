import Foundation

package enum ContextAction: String { case compact, cancel }
package enum ContextBand { case green, yellow, orange, red }

package struct ChatContextUsage: Decodable, Sendable {
    package let status: String
    package var used_tokens: Int? = nil
    package var window_tokens: Int? = nil
    package var read_only: Bool? = nil

    package var pending: Bool { status == "queued" || status == "compacting" }
    package var canOptimize: Bool {
        read_only != true && ["ready","busy","failed"].contains(status)
    }
    package var fraction: Double? {
        guard let used_tokens, let window_tokens, used_tokens >= 0, window_tokens > 0 else { return nil }
        return min(1, Double(used_tokens) / Double(window_tokens))
    }
    package var band: ContextBand? {
        guard let fraction else { return nil }
        if fraction < 0.5 { return .green }
        if fraction < 0.65 { return .yellow }
        if fraction < 0.8 { return .orange }
        return .red
    }
}
