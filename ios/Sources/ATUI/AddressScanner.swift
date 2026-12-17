#if os(iOS)
import ATCore
import AVFoundation
import SwiftUI
import VisionKit

struct AddressScanButton: View {
    @Binding var address: String
    @Binding var password: String
    @Binding var fingerprint: String?
    @State private var scanning = false
    @State private var error: String?

    var body: some View {
        Button {
            Task {
                guard DataScannerViewController.isSupported,
                      await AVCaptureDevice.requestAccess(for: .video),
                      DataScannerViewController.isAvailable else {
                    error = "相机不可用，请检查相机权限或手动填写地址。"
                    return
                }
                scanning = true
            }
        } label: {
            Image(systemName: "qrcode.viewfinder").frame(width: 44, height: 44)
        }
        .accessibilityLabel("扫码填入地址")
        .sheet(isPresented: $scanning) {
            NavigationStack {
                AddressScanner { raw in
                    scanning = false
                    guard let raw else {
                        error = "相机不可用，请手动填写地址。"
                        return
                    }
                    guard let entry = ServerAddress.scannedEntry(raw) else {
                        error = "请扫描 Dashboard「局域网连接」中的地址二维码。"
                        return
                    }
                    if address != entry.address || fingerprint != entry.fingerprint { password = "" }
                    address = entry.address
                    fingerprint = entry.fingerprint
                }
                .navigationTitle("扫描局域网地址")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { scanning = false } }
            }
        }
        .alert("未能扫码", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}

private struct AddressScanner: UIViewControllerRepresentable {
    let onResult: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onResult) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() }
            catch { context.coordinator.finish(nil) }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: DataScannerViewControllerDelegate {
        private var callback: ((String?) -> Void)?
        init(_ callback: @escaping (String?) -> Void) { self.callback = callback }

        func finish(_ value: String?) {
            callback?(value)
            callback = nil
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in items {
                scanner.stopScanning()
                finish(barcode.payloadStringValue ?? "")
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(nil)
        }
    }
}
#endif
