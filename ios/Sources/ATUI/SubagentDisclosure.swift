import SwiftUI
import ATCore

struct SubagentDisclosure<Content: View>: View {
    let group: SubagentGroup
    let reveal: Bool
    var rowHeight: CGFloat = 26
    @ViewBuilder let content: () -> Content
    @State private var expanded = false

    private var robot: Image {
        #if SWIFT_PACKAGE
        Portrait.portrait("childbot-\(group.avatar)")
        #else
        Bundle.main.image(forResource:"childbot-\(group.avatar)").map { Image(nsImage:$0) }
            ?? Image(systemName:"person.crop.circle")
        #endif
    }

    var body: some View {
        if group.name.isEmpty {
            content()
        } else {
            VStack(alignment:.leading,spacing:4) {
                Button { expanded.toggle() } label: {
                    HStack(spacing:5) {
                        robot.resizable().frame(width:18,height:18).accessibilityHidden(true)
                        Text(group.name).fontWeight(.medium).lineLimit(1).frame(maxWidth:120,alignment:.leading)
                            .fixedSize(horizontal:true,vertical:false)
                        Text(group.task).foregroundStyle(.secondary).lineLimit(1)
                            .frame(maxWidth:.infinity,alignment:.leading)
                        Text(group.status).fixedSize().foregroundStyle(group.status == "失败" ? Color.red : group.status == "已完成" ? .green : .secondary)
                        Image(systemName:expanded ? "chevron.down" : "chevron.right").foregroundStyle(.secondary)
                    }.font(.caption).frame(minHeight:rowHeight).padding(.trailing,6).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(expanded ? "已展开" : "已折叠")
                if expanded { content().padding(.leading,12) }
            }.onChange(of:reveal,initial:true) { _, value in if value { expanded = true } }
        }
    }
}
