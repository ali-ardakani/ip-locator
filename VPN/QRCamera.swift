// Scanning a 2FA QR code with the Mac's camera: the phone (e.g. Google Authenticator's export screen,
// which Android will not screenshot) is held up to it.
import AppKit
import AVFoundation
import CoreImage

final class QRCameraScanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, NSWindowDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "qr-camera")
    private var window: NSWindow?
    private var onFound: ((String) -> Void)?
    private var lastCheck = Date.distantPast
    private var done = false

    /// Opens the camera window; `onFound` gets the first QR text that starts with "otpauth".
    func start(onFound: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        self.onFound = onFound
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            open(onError)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? self.open(onError) : onError("Camera access was not allowed.") }
            }
        default:
            onError("Camera access is off for IP Locator. Turn it on in System Settings → Privacy & Security → Camera.")
        }
    }

    private func open(_ onError: (String) -> Void) {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            onError("No camera found."); return
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 390))
        view.wantsLayer = true
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.bounds
        preview.videoGravity = .resizeAspectFill
        preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(preview)
        let hint = NSTextField(labelWithString: "Hold the QR code up to the camera")
        hint.font = .systemFont(ofSize: 13, weight: .semibold)
        hint.textColor = .white
        hint.drawsBackground = true
        hint.backgroundColor = NSColor.black.withAlphaComponent(0.55)
        hint.alignment = .center
        hint.frame = NSRect(x: 0, y: 0, width: view.bounds.width, height: 30)
        hint.autoresizingMask = [.width]
        view.addSubview(hint)

        let w = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Scan the 2FA QR code"
        w.contentView = view
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.level = .modalPanel  // above Settings
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
        queue.async { self.session.startRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !done, Date().timeIntervalSince(lastCheck) > 0.25,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastCheck = Date()
        let image = CIImage(cvPixelBuffer: pixels)
        // Some cameras deliver a mirrored picture; a mirrored QR code does not decode, so try both.
        let found = readQRTexts(in: image) + readQRTexts(in: image.oriented(.upMirrored))
        guard let text = found.first(where: { $0.lowercased().hasPrefix("otpauth") }) else { return }
        done = true
        DispatchQueue.main.async {
            self.window?.close()
            self.onFound?(text)
        }
    }

    func windowWillClose(_ notification: Notification) {
        done = true
        queue.async { self.session.stopRunning() }
    }
}
