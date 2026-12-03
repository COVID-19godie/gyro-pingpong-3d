import SwiftUI
import AVFoundation
import Vision
import Combine
import Darwin

private let DISCOVERY_PORT: UInt16 = 8446
private let GODOT_UDP_PORT: UInt16 = 8447

private final class Kalman1D {
    private var x = 0.0, v = 0.0
    private var p00 = 1.0, p01 = 0.0, p10 = 0.0, p11 = 1.0
    private var initialized = false
    let qPos: Double, qVel: Double, rMeas: Double

    init(qPos: Double = 0.005, qVel: Double = 0.25, rMeas: Double = 0.015) {
        self.qPos = qPos; self.qVel = qVel; self.rMeas = rMeas
    }

    func reset(_ val: Double = 0.0) {
        x = val; v = 0.0; p00 = 0.5; p01 = 0; p10 = 0; p11 = 0.5; initialized = true
    }

    func update(meas: Double, dt: Double, gate: Double = 1.25) -> Double {
        let dtC = max(0.005, min(dt, 0.2))
        if !initialized { reset(meas); return x }
        let xP = x + v * dtC
        let np00 = p00 + dtC * (p10 + p01) + dtC * dtC * p11 + qPos * dtC
        let np01 = p01 + dtC * p11
        let np10 = p10 + dtC * p11
        let np11 = p11 + qVel * dtC
        let innov = meas - xP
        if abs(innov) > gate {
            x = xP; v *= 0.7; p00 = np00; p01 = np01; p10 = np10; p11 = np11
            return x
        }
        let s = np00 + rMeas
        let k0 = np00 / s, k1 = np10 / s
        x = xP + k0 * innov
        v += k1 * innov
        p00 = (1 - k0) * np00; p01 = (1 - k0) * np01
        p10 = np10 - k1 * np00; p11 = np11 - k1 * np01
        return x
    }
}

final class PhoneCameraTracker: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published var isTracking = false
    @Published var useFrontCamera = false
    @Published var useLeftHand = false
    @Published var macIP = ""
    @Published var statusText = "Searching Mac on Wi-Fi..."
    @Published var confidencePct = 0

    let session = AVCaptureSession()
    private let videoQueue = DispatchQueue(label: "com.zmg.pingpong.ios.vision", qos: .userInteractive)
    private var udpFd: Int32 = -1
    private var macAddr = sockaddr_in()
    private var hasMacAddr = false

    private let kfX = Kalman1D()
    private let kfY = Kalman1D()
    private let kfZ = Kalman1D(qPos: 0.002, qVel: 0.08, rMeas: 0.035)
    private var lastFrameTime: TimeInterval = 0
    private var baselineSpan = 0.0
    private var zeroRelX = 0.0, zeroRelY = 0.0
    private var needCalibrate = true

    override init() {
        super.init()
        udpFd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        discoverMac()
    }

    func discoverMac() {
        statusText = "Scanning LAN for Mac..."
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            var bc: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &bc, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 1, tv_usec: 500_000)
            setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            var bAddr = sockaddr_in()
            bAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            bAddr.sin_family = sa_family_t(AF_INET)
            bAddr.sin_port = DISCOVERY_PORT.bigEndian
            bAddr.sin_addr.s_addr = inet_addr("255.255.255.255")

            let ping = Array("PINGPONG_DISCOVER".utf8)
            for _ in 0..<3 {
                _ = withUnsafePointer(to: &bAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        Darwin.sendto(sock, ping, ping.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                var buf = [UInt8](repeating: 0, count: 256)
                var from = sockaddr_in()
                var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = withUnsafeMutablePointer(to: &from) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        Darwin.recvfrom(sock, &buf, buf.count, 0, sa, &fromLen)
                    }
                }
                if n > 0, let reply = String(bytes: buf[0..<n], encoding: .utf8), reply.hasPrefix("PINGPONG_MAC|") {
                    let parts = reply.split(separator: "|")
                    if parts.count >= 2 {
                        let ip = String(parts[1])
                        DispatchQueue.main.async {
                            self.setMacIP(ip)
                        }
                        Darwin.close(sock)
                        return
                    }
                }
            }
            Darwin.close(sock)
            DispatchQueue.main.async {
                if self.macIP.isEmpty {
                    self.statusText = "Mac not found (enter IP or check Wi-Fi)"
                }
            }
        }
    }

    func setMacIP(_ ip: String) {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        macIP = trimmed
        macAddr = sockaddr_in()
        macAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        macAddr.sin_family = sa_family_t(AF_INET)
        macAddr.sin_port = GODOT_UDP_PORT.bigEndian
        macAddr.sin_addr.s_addr = inet_addr(trimmed)
        hasMacAddr = (macAddr.sin_addr.s_addr != INADDR_NONE)
        if hasMacAddr {
            statusText = isTracking ? "Streaming to \(trimmed)" : "Ready (Mac: \(trimmed))"
        }
    }

    func toggleTracking() {
        if isTracking { stopTracking() } else { startTracking() }
    }

    func startTracking() {
        if !hasMacAddr { discoverMac() }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self = self else { return }
            guard granted else {
                DispatchQueue.main.async { self.statusText = "Camera permission denied" }
                return
            }
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = true
                self.isTracking = true
                self.needCalibrate = true
                self.statusText = self.macIP.isEmpty ? "Tracking (waiting Mac IP)" : "Streaming to \(self.macIP)"
            }
            self.videoQueue.async { self.configureSession() }
        }
    }

    func stopTracking() {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = false
            self.isTracking = false
            self.confidencePct = 0
            self.statusText = self.macIP.isEmpty ? "Stopped" : "Ready (Mac: \(self.macIP))"
        }
        videoQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func switchCamera() {
        useFrontCamera.toggle()
        if isTracking {
            needCalibrate = true
            videoQueue.async { self.configureSession() }
        }
    }

    func calibrate() {
        videoQueue.async { self.needCalibrate = true }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        for inp in session.inputs { session.removeInput(inp) }

        let pos: AVCaptureDevice.Position = useFrontCamera ? .front : .back
        let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: pos)
            ?? AVCaptureDevice.default(for: .video)
        guard let device = dev,
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)

        if session.outputs.isEmpty {
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(output) { session.addOutput(output) }
        }
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard isTracking, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastFrameTime == 0 ? 0.033 : (now - lastFrameTime)
        lastFrameTime = now

        let req = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .right, options: [:])
        do { try handler.perform([req]) } catch { return }

        guard let obs = req.results?.first,
              let pts = try? obs.recognizedPoints(.all),
              let ls = pts[.leftShoulder], let rs = pts[.rightShoulder],
              ls.confidence > 0.25, rs.confidence > 0.25 else {
            DispatchQueue.main.async { self.confidencePct = 0 }
            return
        }

        let wristKey: VNHumanBodyPoseObservation.JointName = useLeftHand ? .leftWrist : .rightWrist
        guard let wrist = pts[wristKey], wrist.confidence > 0.25 else {
            DispatchQueue.main.async { self.confidencePct = 0 }
            return
        }

        let mirror = useFrontCamera
        let lsX = mirror ? (1.0 - Double(ls.location.x)) : Double(ls.location.x)
        let rsX = mirror ? (1.0 - Double(rs.location.x)) : Double(rs.location.x)
        let wX  = mirror ? (1.0 - Double(wrist.location.x)) : Double(wrist.location.x)
        let lsY = Double(ls.location.y), rsY = Double(rs.location.y), wY = Double(wrist.location.y)

        let span = max(0.05, hypot(lsX - rsX, lsY - rsY))
        let midX = (lsX + rsX) * 0.5
        let midY = (lsY + rsY) * 0.5
        let relX = (wX - midX) / span
        let relY = (wY - midY) / span

        if needCalibrate || baselineSpan <= 0.01 {
            baselineSpan = span; zeroRelX = relX; zeroRelY = relY
            kfX.reset(0); kfY.reset(0); kfZ.reset(0)
            needCalibrate = false
        }

        let measX = max(-1.0, min(1.0, (relX - zeroRelX) * 1.15))
        let measY = max(-1.0, min(1.0, (relY - zeroRelY) * 1.30))
        let measZ = max(-0.45, min(0.45, (span / baselineSpan - 1.0) * 1.65))

        let fx = kfX.update(meas: measX, dt: dt, gate: 1.25)
        let fy = kfY.update(meas: measY, dt: dt, gate: 1.25)
        let fz = kfZ.update(meas: measZ, dt: dt, gate: 0.45)
        let conf = min(Double(wrist.confidence), min(Double(ls.confidence), Double(rs.confidence)))
        let pct = Int(round(conf * 100.0))
        DispatchQueue.main.async { self.confidencePct = pct }

        if hasMacAddr {
            let json = String(format: "{\"cam\":{\"x\":%.3f,\"y\":%.3f,\"z\":%.3f,\"c\":%.2f,\"src\":\"iPhone\"}}", fx, fy, fz, conf)
            let bytes = Array(json.utf8)
            var addr = macAddr
            _ = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.sendto(udpFd, bytes, bytes.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = UIScreen.main.bounds
        view.layer.addSublayer(layer)
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        if let layer = uiView.layer.sublayers?.first as? AVCaptureVideoPreviewLayer {
            layer.frame = uiView.bounds
        }
    }
}

@main
struct CompanionApp: App {
    @StateObject private var tracker = PhoneCameraTracker()
    @State private var ipInput = ""

    var body: some Scene {
        WindowGroup {
            ZStack {
                if tracker.isTracking {
                    CameraPreview(session: tracker.session)
                        .ignoresSafeArea()
                        .overlay(Color.black.opacity(0.22))
                } else {
                    Color(.systemBackground).ignoresSafeArea()
                }

                VStack(spacing: 14) {
                    Text("PingPong 3D • iPhone Camera [Beta]")
                        .font(.title3.bold())
                        .foregroundColor(.cyan)

                    Text(tracker.isTracking ? "Pose Confidence: \(tracker.confidencePct)%" : tracker.statusText)
                        .font(.subheadline.monospacedDigit())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())

                    Spacer()

                    HStack(spacing: 10) {
                        TextField("Mac IP (auto)", text: $ipInput)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)
                        Button("Set IP") { tracker.setMacIP(ipInput) }
                            .buttonStyle(.bordered)
                        Button("Scan") { tracker.discoverMac() }
                            .buttonStyle(.bordered)
                    }
                    .padding(.horizontal)

                    HStack(spacing: 12) {
                        Button(tracker.useFrontCamera ? "Front Cam" : "Back Cam") {
                            tracker.switchCamera()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)

                        Button(tracker.useLeftHand ? "Left Hand" : "Right Hand") {
                            tracker.useLeftHand.toggle()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)

                        Button("Zero") {
                            tracker.calibrate()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                    }

                    Button(tracker.isTracking ? "Stop Camera Tracking" : "Start iPhone Camera [Beta]") {
                        tracker.toggleTracking()
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(tracker.isTracking ? Color.red : Color.green, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundColor(.white)
                    .padding(.horizontal)
                }
                .padding(.vertical, 24)
            }
            .onReceive(tracker.$macIP) { ip in
                if !ip.isEmpty && ipInput != ip { ipInput = ip }
            }
        }
    }
}
