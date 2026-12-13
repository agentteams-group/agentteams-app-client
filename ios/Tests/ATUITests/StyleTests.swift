import SwiftUI
import Testing
@testable import ATUI

@MainActor
struct StyleTests {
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
        #expect(contrast(.rgb(0x22252A),.lime) >= 12)
        #expect(contrast(.rgb(0x22252A),.rgb(0xCEE36E)) >= 10.8)
    }
}
