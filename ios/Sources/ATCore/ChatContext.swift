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
        guard status != "unsupported", let used_tokens, let window_tokens, used_tokens >= 0, window_tokens > 0 else { return nil }
        return Double(used_tokens) / Double(window_tokens)
    }
    package var summary: String? {
        guard let fraction, let used_tokens, let window_tokens else { return nil }
        let locale = Locale(identifier:"en_US")
        func count(_ tokens: Int) -> String {
            if tokens >= 1_000_000 {
                return (Double(tokens) / 1_000_000).formatted(.number.locale(locale)
                    .precision(.fractionLength(0...2)).rounded(rule:.toNearestOrAwayFromZero)) + "M"
            }
            if tokens >= 1_000 {
                return (Double(tokens) / 1_000).formatted(.number.locale(locale)
                    .precision(.fractionLength(0...1)).rounded(rule:.toNearestOrAwayFromZero)) + "K"
            }
            return String(tokens)
        }
        let percent = fraction > 0 && fraction < 0.001 ? "<0.1%" :
            fraction.formatted(.percent.locale(locale).precision(.fractionLength(0...1)).rounded(rule:.toNearestOrAwayFromZero))
        return "\(count(used_tokens)) / \(count(window_tokens)) · \(percent)"
    }
    package var band: ContextBand? {
        guard let fraction else { return nil }
        if fraction < 0.5 { return .green }
        if fraction < 0.65 { return .yellow }
        if fraction < 0.8 { return .orange }
        return .red
    }
}
