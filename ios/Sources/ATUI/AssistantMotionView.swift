import SwiftUI
import ATCore
import ImageIO

struct AssistantMotionView<Fallback: View>: View {
    let api: APIClient
    let session: AccountSession?
    var cookie: String? = nil
    let name: String
    let motion: AssistantMotion
    let workingUntil: Date
    let size: CGFloat
    @ViewBuilder let fallback: () -> Fallback
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var frames: [CGImage] = []
    @State private var expired: Date?

    var body: some View {
        let transient = expired != workingUntil && workingUntil > .now
        let requested = motion == .idle && transient ? AssistantMotion.working : motion
        let mode = phase == .active && !reduce ? requested : .still
        Group {
            if mode != .still, frames.count == 20 {
                PlayingPortrait(frames:frames,mode:mode)
                    .id(mode)
                    .clipShape(RoundedRectangle(cornerRadius:size*0.28))
            } else { fallback() }
        }.frame(width:size,height:size)
            .task(id:workingUntil) {
                let delay = workingUntil.timeIntervalSinceNow
                guard delay > 0 else { return }
                do { try await Task.sleep(for:.seconds(min(delay,120))) } catch { return }
                expired = workingUntil
            }
            .task(id:mode != .still) {
                guard mode != .still, let session else { return }
                repeat {
                    do {
                        let bytes = try await api.assistantPoses(session,name:name,cookie:cookie)
                        if !Task.isCancelled, let source = CGImageSourceCreateWithData(bytes as CFData,nil),
                           let atlas = CGImageSourceCreateImageAtIndex(source,0,nil),
                           atlas.width == 384, atlas.height == 480 {
                            frames = (0..<20).compactMap { index in
                                atlas.cropping(to:CGRect(x:index%4*96,y:index/4*96,width:96,height:96))
                            }
                        }
                    } catch is APIError { frames = [] }
                    catch { if Task.isCancelled { return } }
                    do { try await Task.sleep(for:.seconds(60)) } catch { return }
                } while !Task.isCancelled
            }
    }
}

private struct PlayingPortrait: View {
    let frames: [CGImage]
    let mode: AssistantMotion
    @State private var tick = 0

    var body: some View {
        Image(decorative:frames[mode.step(tick).frame],scale:1).resizable()
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.milliseconds(mode.step(tick).milliseconds)) }
                    catch { return }
                    tick += 1
                }
            }
    }
}
