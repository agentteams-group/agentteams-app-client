import AppKit
import SwiftUI

@main struct Preview {
    @MainActor static func main() throws {
        let board = Board.sample
        precondition(board.pending.count == 2 && board.active.count == 1)
        let pages: [(String, AnyView)] = [
            (
                "AgentTeams",
                AnyView(
                    Home(board: board, assistant: "Manager") { _ in }.fixedSize(horizontal: false, vertical: true)
                        .frame(height: 170, alignment: .top).clipped())
            ),
            ("待我处理", AnyView(Cards(cards: board.pending) { _ in })),
            ("请求审批", AnyView(Detail(card: board.pending[0], approve: { _ in }, compose: {}, stop: {}))),
            ("语音指令", AnyView(Composer(name: "Manager", text: .constant("查一下昨天的 PR 通过测试了吗？"), dictate: {}, send: {}))),
            ("执行中", AnyView(Detail(card: board.active[0], approve: { _ in }, compose: {}, stop: {}))),
            ("消息与提醒", AnyView(Cards(cards: board.recent) { _ in })),
            ("", AnyView(ConfirmationPanel(action: .deliver, title: "手表提醒验证") { _ in })),
            ("", AnyView(ConfirmationPanel(action: .reject, title: "手表提醒验证") { _ in })),
        ]
        for size in [42, 46] {
            for i in pages.indices {
                let sheet = Group {
                    VStack(spacing: size == 42 ? 6 : 10) {
                        if !pages[i].0.isEmpty { HStack(spacing: 4) {
                            if i == 0, let logo = NSImage(contentsOfFile: "ios/Sources/ATUI/Brand/AgentTeamsBrand.png")
                            {
                                Image(nsImage: logo).resizable().frame(width: 28, height: 28).padding(-6)
                            }
                            Text(pages[i].0).lineLimit(1).minimumScaleFactor(0.82).foregroundStyle(Color.white)
                            Spacer()
                            Text("10:09").foregroundStyle(Color.quiet)
                        }.font(.watchMeta).padding(.horizontal, 10) }
                        pages[i].1
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 10).padding(.top, size == 42 ? 10 : 12).frame(
                        width: size == 46 ? 208 : 187, height: size == 46 ? 248 : 223, alignment: .top
                    )
                    .background(.black).clipShape(RoundedRectangle(cornerRadius: 47))
                    .overlay(RoundedRectangle(cornerRadius: 47).stroke(.gray.opacity(0.5), lineWidth: 5))
                }
                .foregroundStyle(.white).environment(\.colorScheme, .dark)
                let renderer = ImageRenderer(content: sheet)
                renderer.scale = 2
                let image = NSBitmapImageRep(cgImage: renderer.cgImage!)
                try image.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: CommandLine.arguments[1] + "/watch-\(size)-\(i).png"))
            }
        }
    }
}
