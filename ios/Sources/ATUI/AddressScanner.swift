import CoreImage

func addressQRCode(in data: Data) -> String? {
    guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
          let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                    options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return nil }
    let codes = detector.features(in: image)
    guard codes.count == 1 else { return nil }
    return (codes.first as? CIQRCodeFeature)?.messageString
}

#if os(iOS)
import ATCore
import AVFoundation
import PhotosUI
import SwiftUI
import VisionKit

struct AddressScanButton: View {
    @Binding var address: String
    @Binding var password: String
    @Binding var fingerprint: String?
    @State private var scanning = false
    @State private var error: String?

    var body: some View {
        Button { scanning = true } label: {
            Image(systemName: "qrcode.viewfinder").frame(width: 44, height: 44)
        }
        .accessibilityLabel("扫码填入地址")
        .sheet(isPresented: $scanning) {
            AddressScanSheet { raw in
                scanning = false
                apply(raw)
            }
        }
        .alert("未能扫码", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func apply(_ raw: String) {
        guard let entry = ServerAddress.scannedEntry(raw) else {
            error = "请扫描 Dashboard「局域网连接」中的地址二维码。"
            return
        }
        if address != entry.address || fingerprint != entry.fingerprint { password = "" }
        address = entry.address
        fingerprint = entry.fingerprint
    }
}

private struct AddressScanSheet: View {
    let onResult: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cameraReady: Bool?
    @State private var choosing = false
    @State private var photo: PhotosPickerItem?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    Color.black
                    if photo != nil {
                        ProgressView("正在识别二维码…").tint(.white)
                    } else if cameraReady == false {
                        Text("相机不可用，请从相册选择二维码。")
                    } else if cameraReady == true && !choosing {
                        AddressScanner { raw in
                            guard !choosing, photo == nil else { return }
                            if let raw { onResult(raw) } else { cameraReady = false }
                        }
                    }
                }
                .foregroundStyle(.white)
                if let message { Text(message).font(.callout) }
                Button { choosing = true } label: {
                    Label("从相册选择", systemImage: "photo").frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(photo != nil)
                .padding(.bottom)
            }
            .foregroundStyle(.white)
            .background(.black)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationTitle("扫描局域网地址")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
            .photosPicker(isPresented: $choosing, selection: $photo, matching: .images)
            .task {
                guard DataScannerViewController.isSupported,
                      await AVCaptureDevice.requestAccess(for: .video) else {
                    cameraReady = false
                    return
                }
                cameraReady = DataScannerViewController.isAvailable
            }
            .task(id: photo) {
                guard let photo else { return }
                defer { self.photo = nil }
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        message = "无法读取照片，请重新选择。"
                        return
                    }
                    let raw = await Task.detached { addressQRCode(in: data) }.value
                    try Task.checkCancellation()
                    guard let raw else {
                        message = "请选择只包含一个清晰地址二维码的照片。"
                        return
                    }
                    onResult(raw)
                } catch {
                    if !Task.isCancelled { message = "无法读取照片，请重新选择。" }
                }
            }
        }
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
