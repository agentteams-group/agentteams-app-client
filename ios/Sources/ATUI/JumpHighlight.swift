import SwiftUI

// Keep the scroll anchor after the visual cue fades. Lazy stacks can create
// off-screen rows, so start the cue and receipt only when the target is in view.
struct JumpHighlight: View {
    let active: Bool
    let seen: () -> Void
    let finished: () -> Void
    @State private var inView = false
    @State private var fading = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        RoundedRectangle(cornerRadius:10)
            .fill(Color.actionPrimary.opacity(0.14))
            .overlay { RoundedRectangle(cornerRadius:10).stroke(Color.running,lineWidth:1) }
            .padding(-3).opacity(fading ? 0 : 1)
            .allowsHitTesting(false)
            .onGeometryChange(for:Bool.self) { geometry in
                guard let viewport = geometry.bounds(of:.scrollView) else { return false }
                let frame = geometry.frame(in:.scrollView)
                return frame.intersection(CGRect(origin:.zero,size:viewport.size)).height >= min(40,frame.height)
            } action: { inView = $0 }
            .task(id:active && inView) {
                guard active && inView else { return }
                do {
                    try await Task.sleep(for:.milliseconds(300))
                    seen()
                    try await Task.sleep(for:.milliseconds(1000))
                    if !reduced {
                        withAnimation(.easeOut(duration:0.55)) { fading = true }
                        try await Task.sleep(for:.milliseconds(550))
                    }
                    finished()
                } catch { /* The target moved out of view or a newer jump replaced it. */ }
            }
    }
}
