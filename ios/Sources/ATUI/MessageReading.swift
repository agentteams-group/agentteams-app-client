import SwiftUI

struct MessageReading {
    private(set) var visible = false
    private(set) var reading = false

    func expanded(revision: Double?, now: Double) -> Bool {
        reading || revision.map { now - $0 < 60_000 } == true
    }

    mutating func update(visible: Bool, revision: Double?, now: Double) {
        reading = visible && expanded(revision: revision, now: now)
        self.visible = visible
    }
}

private struct InitiallyExpanded: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var initiallyExpanded: Bool {
        get { self[InitiallyExpanded.self] }
        set { self[InitiallyExpanded.self] = newValue }
    }
}

struct ReadingLatestMessage: ViewModifier {
    let revision: Double?
    @State private var state = MessageReading()
    private var now: Double { Date.now.timeIntervalSince1970 * 1000 }

    func body(content: Content) -> some View {
        content.environment(\.initiallyExpanded, state.expanded(revision: revision, now: now))
            .background {
                // Only track the latest row and an earlier reply still being read.
                if revision != nil || state.reading {
                    Color.clear.onGeometryChange(for: Bool.self) { geometry in
                        guard let bounds = geometry.bounds(of: .scrollView) else { return false }
                        let frame = geometry.frame(in: .scrollView)
                        return frame.maxY > 0 && frame.minY < bounds.height
                    } action: { visible in
                        state.update(visible: visible, revision: revision, now: now)
                    }
                }
            }
            .onChange(of: revision) { _, value in
                state.update(visible: state.visible, revision: value, now: now)
            }
            .onDisappear { state = MessageReading() }
    }
}
