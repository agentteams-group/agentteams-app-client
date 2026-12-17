import ATCore
import CoreImage
import Testing
@testable import ATUI

struct AddressPhotoTests {
    @Test func readsPinnedAddressFromImage() throws {
        let pin = String(repeating: "AB", count: 32)
        let address = "https://192.168.1.2:19443"
        let raw = address + "#at-ca-sha256=" + pin
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(raw.utf8), forKey: "inputMessage")
        let qr = try #require(filter.outputImage).transformed(by: .init(scaleX: 5, y: 5))
        let background = CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -60, dy: -90))
        let context = CIContext()
        func png(_ image: CIImage) throws -> Data {
            try #require(context.pngRepresentation(of: image, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()))
        }
        let decoded = try addressQRCode(in: png(qr.composited(over: background)))
        let value = try #require(decoded)
        #expect(ServerAddress.scannedEntry(value)?.address == address)
        #expect(ServerAddress.scannedEntry(value)?.fingerprint == pin)
        let blank = try addressQRCode(in: png(background))
        #expect(blank == nil)
    }
}
