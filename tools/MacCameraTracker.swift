import Foundation
import AVFoundation
import Vision
import CoreMedia
import Darwin

let GODOT_UDP_PORT: UInt16 = 8447
let CAM_CMD_UDP_PORT: UInt16 = 8449

/// 1D Constant-Velocity Kalman Filter for smooth 30fps Vision pose tracking
final class Kalman1D {
    private var x: Double = 0.0   // position
    private var v: Double = 0.0   // velocity
    private var p00: Double = 1.0
    private var p01: Double = 0.0
    private var p10: Double = 0.0
    private var p11: Double = 1.0
    private var initialized = false

    let qPos: Double
    let qVel: Double
    let rMeas: Double

    init(qPos: Double = 0.004, qVel: Double = 0.18, rMeas: Double = 0.018) {
        self.qPos = qPos
        self.qVel = qVel
        self.rMeas = rMeas
    }

    func reset(_ value: Double = 0.0) {
        x = value
        v = 0.0
        p00 = 0.5
        p01 = 0.0
        p10 = 0.0
        p11 = 0.5
        initialized = true
    }

    func update(meas: Double, dt: Double, gate: Double = 0.45) -> Double {
        let dtClamped = max(0.005, min(dt, 0.2))
        if !initialized {
            reset(meas)
            return x
        }

        // Predict: x = x + v*dt
        let xPred = x + v * dtClamped
        let vPred = v

        let np00 = p00 + dtClamped * (p10 + p01) + dtClamped * dtClamped * p11 + qPos * dtClamped
        let np01 = p01 + dtClamped * p11
        let np10 = p10 + dtClamped * p11
        let np11 = p11 + qVel * dtClamped

        // Outlier rejection gate
        let innov = meas - xPred
        if abs(innov) > gate {
            // Softly damp toward prediction rather than teleporting on a Vision glitch
            x = xPred
            v = vPred * 0.7
            p00 = np00
            p01 = np01
            p10 = np10
            p11 = np11
            return x
        }

        // Update
        let s = np00 + rMeas
        let k0 = np00 / s
        let k1 = np10 / s

        x = xPred + k0 * innov
        v = vPred + k1 * innov

        p00 = (1.0 - k0) * np00
        p01 = (1.0 - k0) * np01
        p10 = np10 - k1 * np00
        p11 = np11 - k1 * np01
        return x
    }
}

final class MacCameraTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let videoQueue = DispatchQueue(label: "com.zmg.pingpong.cam.vision", qos: .userInteractive)
    private let udpFd: Int32
    private let cmdFd: Int32
    private var godotAddr = sockaddr_in()

    private let kfX = Kalman1D(qPos: 0.005, qVel: 0.25, rMeas: 0.015)
    private let kfY = Kalman1D(qPos: 0.005, qVel: 0.25, rMeas: 0.015)
    private let kfZ = Kalman1D(qPos: 0.002, qVel: 0.08, rMeas: 0.035)

    private var useLeftHand = false
    private var lastFrameTime: TimeInterval = 0
    private var baselineSpan: Double = 0.0
    private var zeroRelX: Double = 0.0
    private var zeroRelY: Double = 0.0
    private var lastRawSpan: Double = 0.0
    private var lastRawRelX: Double = 0.0
    private var lastRawRelY: Double = 0.0
    private var needCalibrate = true
    private var cameraSourceLabel = "MacBook"

    override init() {
        udpFd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        cmdFd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        super.init()

        godotAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        godotAddr.sin_family = sa_family_t(AF_INET)
        godotAddr.sin_port = GODOT_UDP_PORT.bigEndian
        godotAddr.sin_addr.s_addr = inet_addr("127.0.0.1")

        var reuse: Int32 = 1
        setsockopt(cmdFd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var bindAddr = sockaddr_in()
        bindAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        bindAddr.sin_family = sa_family_t(AF_INET)
        bindAddr.sin_port = CAM_CMD_UDP_PORT.bigEndian
        bindAddr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &bindAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(cmdFd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        startCmdLoop()
        startCamera()
    }

    private func startCmdLoop() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var buf = [UInt8](repeating: 0, count: 1024)
            while true {
                let n = Darwin.recv(self.cmdFd, &buf, buf.count, 0)
                if n > 0 {
                    let data = Data(buf[0..<n])
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let cmd = obj["cmd"] as? String {
                        self.videoQueue.async {
                            if cmd == "calibrate" {
                                self.needCalibrate = true
                            } else if cmd == "set_hand" {
                                self.useLeftHand = (obj["hand"] as? String) == "left"
                            }
                        }
                    }
                }
            }
        }
    }

    private func startCamera() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self = self, granted else {
                fputs("[MacCameraTracker] Camera permission denied\n", stderr)
                exit(0)
            }
            self.videoQueue.async {
                self.configureSession()
            }
        }
    }

    private func pickBestCamera() -> AVCaptureDevice? {
        var types: [AVCaptureDevice.DeviceType] = [.external, .builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            types = [.continuityCamera, .external, .builtInWideAngleCamera]
        }
        let disc = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified)
        if #available(macOS 14.0, *) {
            if let iphone = disc.devices.first(where: { $0.deviceType == .continuityCamera }) {
                return iphone
            }
        }
        if let ext = disc.devices.first(where: { $0.deviceType == .external }) {
            return ext
        }
        return disc.devices.first ?? AVCaptureDevice.default(for: .video)
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        for oldInput in session.inputs {
            session.removeInput(oldInput)
        }

        guard let device = pickBestCamera(),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            fputs("[MacCameraTracker] No video device available\n", stderr)
            session.commitConfiguration()
            return
        }
        session.addInput(input)
        let name = device.localizedName
        cameraSourceLabel = (name.localizedCaseInsensitiveContains("iPhone") || name.localizedCaseInsensitiveContains("连续") || device.deviceType.rawValue.contains("Continuity")) ? "iPhone" : "MacBook"

        if session.outputs.isEmpty {
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(output) {
                session.addOutput(output)
            }
        }
        session.commitConfiguration()
        if !session.isRunning {
            session.startRunning()
        }
        NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: nil) { [weak self] _ in
            self?.videoQueue.async {
                if self?.cameraSourceLabel != "iPhone" {
                    self?.configureSession()
                }
            }
        }
        fputs("[MacCameraTracker] Active camera: \(name) [\(cameraSourceLabel)]\n", stderr)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastFrameTime == 0 ? 0.033 : (now - lastFrameTime)
        lastFrameTime = now

        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let req = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        do {
            try handler.perform([req])
        } catch {
            return
        }

        guard let obs = req.results?.first,
              let pts = try? obs.recognizedPoints(.all) else { return }

        guard let ls = pts[.leftShoulder], let rs = pts[.rightShoulder],
              ls.confidence > 0.25, rs.confidence > 0.25 else { return }

        let wristKey: VNHumanBodyPoseObservation.JointName = useLeftHand ? .leftWrist : .rightWrist
        guard let wrist = pts[wristKey], wrist.confidence > 0.25 else { return }

        // Vision coordinates: (0,0) bottom-left, (1,1) top-right; mirror X for natural selfie/mirror control
        let lsX = 1.0 - Double(ls.location.x)
        let lsY = Double(ls.location.y)
        let rsX = 1.0 - Double(rs.location.x)
        let rsY = Double(rs.location.y)
        let wX = 1.0 - Double(wrist.location.x)
        let wY = Double(wrist.location.y)

        let span = max(0.06, hypot(lsX - rsX, lsY - rsY))
        let midX = (lsX + rsX) * 0.5
        let midY = (lsY + rsY) * 0.5

        // Scale-invariant hand offset relative to shoulder midpoint
        let relX = (wX - midX) / span
        let relY = (wY - midY) / span

        lastRawSpan = span
        lastRawRelX = relX
        lastRawRelY = relY

        if needCalibrate || baselineSpan <= 0.01 {
            baselineSpan = span
            zeroRelX = relX
            zeroRelY = relY
            kfX.reset(0.0)
            kfY.reset(0.0)
            kfZ.reset(0.0)
            needCalibrate = false
        }

        // Normalize into [-1, 1] pointing & [-0.42, 0.42]m depth
        let measX = max(-1.0, min(1.0, (relX - zeroRelX) * 1.05))
        let measY = max(-1.0, min(1.0, (relY - zeroRelY) * 1.25))
        let measZ = max(-0.45, min(0.45, (span / baselineSpan - 1.0) * 1.65))

        let fx = kfX.update(meas: measX, dt: dt, gate: 1.25)
        let fy = kfY.update(meas: measY, dt: dt, gate: 1.25)
        let fz = kfZ.update(meas: measZ, dt: dt, gate: 0.45)
        let conf = min(Double(wrist.confidence), min(Double(ls.confidence), Double(rs.confidence)))

        let json = String(format: "{\"cam\":{\"x\":%.3f,\"y\":%.3f,\"z\":%.3f,\"c\":%.2f,\"src\":\"%@\"}}", fx, fy, fz, conf, cameraSourceLabel)
        sendToGodot(json)
    }

    private func sendToGodot(_ text: String) {
        let bytes = Array(text.utf8)
        var addr = godotAddr
        let addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.sendto(udpFd, bytes, bytes.count, 0, sa, addrLen)
            }
        }
    }
}

let tracker = MacCameraTracker()
RunLoop.main.run()
