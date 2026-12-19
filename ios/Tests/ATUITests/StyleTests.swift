import SwiftUI
import Testing
@testable import ATCore
@testable import ATUI

@MainActor
struct StyleTests {
    @Test func foldedChildUsesOneToolLine() throws {
        let child: [String:JSONValue] = ["name":.string("Avicenna"),"task":.string("扫描工作区\n核对配置"),"status":.string("running")]
        let group = try #require(SubagentGroup.rows([["subagents":.array([.object(child)])]]).first)
        for height: CGFloat in [22, 26, 44] {
            let row = SubagentDisclosure(group:group,reveal:false,rowHeight:height) { Text("details") }.frame(width:330)
            let image = try #require(ImageRenderer(content:row).cgImage)
            #expect(image.height == Int(height))
        }
    }

    @Test func topologyKeepsDistinctTouchTargetsAtSmallestScale() {
        for columns in [1,2,3,5,16] {
            let scale = TaskGraphScale(viewport:292,columns:columns,statusWidth:54)
            #expect(scale.fit <= 1)
            #expect(scale.minimum <= scale.fit)
            let width = CGFloat(columns) * scale.width(at:scale.fit) + CGFloat(columns + 1) * 8
            if columns <= 3 { #expect(width <= 292.01) }
            else { #expect(scale.fit == 0.6) }
            for zoom in [scale.fit,scale.minimum,scale.clamp(0.01),scale.clamp(3)] {
                #expect(zoom <= 2)
                #expect(scale.width(at:zoom) >= 85)
            }
        }
        let large = TaskGraphScale(viewport:292,columns:3,statusWidth:132)
        #expect(large.width(at:large.fit) >= 152)
        let pending = TaskGraphScale(viewport:0,columns:1,statusWidth:54)
        #expect(pending.fit == 1)
        #expect(pending.minimum == 0.6)
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func workspaceTextContrast(_ scheme: ColorScheme) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        func luminance(_ color: Color) -> Float {
            let value = color.resolve(in:environment)
            return 0.2126 * value.linearRed + 0.7152 * value.linearGreen + 0.0722 * value.linearBlue
        }
        func contrast(_ text: Color, _ background: Color) -> Float {
            let a = luminance(text), b = luminance(background)
            return (max(a,b) + 0.05) / (min(a,b) + 0.05)
        }
        #expect((luminance(.surface) > luminance(.ink)) == (scheme == .light))
        for background in [Color.surface, .canvas, .selected] {
            #expect(contrast(.tabIndicator,background) >= 3)
            for text in [Color.ink, .muted, .running, .waiting, .danger, .success] {
                #expect(contrast(text,background) >= 4.5)
            }
        }
        #expect(Color.actionPrimary == .rgb(0x1BC67B))
        #expect(contrast(.actionPrimaryInk,.actionPrimary) >= 4.5)
        #expect(contrast(.actionPrimaryInk,.actionPrimaryPressed) >= 4.5)
    }
}
