import Foundation
import CoreMotion
import CoreBluetooth
import WatchKit
import Combine

private let SERVICE_UUID = CBUUID(string: "7E570001-5A4D-4731-8000-50494E47504F")
private let RX_CHAR_UUID = CBUUID(string: "7E570002-5A4D-4731-8000-50494E47504F")
private let TX_CHAR_UUID = CBUUID(string: "7E570003-5A4D-4731-8000-50494E47504F")

final class WatchMotionManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var isConnected = false
    @Published var isSearching = false
    @Published var statusText = "Ready (BLE)"
    @Published var isLeftWrist = true
    @Published var isSeated = true
    @Published var scoreText = "00 : 00"
    @Published var rallyCount = 0

    private let motion = CMMotionManager()
    private var central: CBCentralManager?
    private var macPeripheral: CBPeripheral?
    private var rxChar: CBCharacteristic?
    private var lastSendTime: TimeInterval = 0
    private var lastSwingTime: TimeInterval = 0
    private var lastRSSITime: TimeInterval = 0
    private var smoothRSSI: Double = 0
    private var wantConnect = false

    func connectBluetooth() {
        wantConnect = true
        isSearching = true
        statusText = "Scanning BLE..."
        if central == nil {
            central = CBCentralManager(delegate: self, queue: DispatchQueue.main)
        } else if central?.state == .poweredOn {
            startScan()
        }
    }

    func disconnect() {
        wantConnect = false
        isSearching = false
        motion.stopDeviceMotionUpdates()
        central?.stopScan()
        if let p = macPeripheral {
            central?.cancelPeripheralConnection(p)
        }
        macPeripheral = nil
        rxChar = nil
        isConnected = false
        statusText = "Disconnected"
    }

    func toggleWrist() {
        isLeftWrist.toggle()
        if isConnected {
            sendJSONString("{\"cmd\":\"set_hand\",\"hand\":\"\(isLeftWrist ? "left" : "right")\"}")
        }
    }

    func togglePosture() {
        isSeated.toggle()
        WKInterfaceDevice.current().play(.click)
        if isConnected {
            sendJSONString("{\"cmd\":\"set_posture\",\"posture\":\"\(isSeated ? "seated" : "standing")\"}")
        }
    }

    func calibrate() {
        sendJSONString("{\"cmd\":\"calibrate\"}")
        WKInterfaceDevice.current().play(.click)
    }

    // MARK: - CBCentralManagerDelegate
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if wantConnect { startScan() }
        case .poweredOff:
            statusText = "Bluetooth Off"
            isSearching = false
        case .unauthorized:
            statusText = "Bluetooth Denied"
            isSearching = false
        default:
            statusText = "BLE State \(central.state.rawValue)"
        }
    }

    private func startScan() {
        statusText = "Scanning Mac BLE..."
        central?.scanForPeripherals(withServices: [SERVICE_UUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        central.stopScan()
        macPeripheral = peripheral
        peripheral.delegate = self
        statusText = "Connecting BLE..."
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        statusText = "Discovering..."
        peripheral.discoverServices([SERVICE_UUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        isConnected = false
        isSearching = false
        statusText = "Connect Fail: \(error?.localizedDescription ?? "unknown")"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        motion.stopDeviceMotionUpdates()
        isConnected = false
        isSearching = false
        rxChar = nil
        smoothRSSI = 0
        statusText = "BLE Disconnected"
    }

    // MARK: - CBPeripheralDelegate
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for s in services where s.uuid == SERVICE_UUID {
            peripheral.discoverCharacteristics([RX_CHAR_UUID, TX_CHAR_UUID], for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        for c in chars {
            if c.uuid == RX_CHAR_UUID {
                rxChar = c
            } else if c.uuid == TX_CHAR_UUID {
                peripheral.setNotifyValue(true, for: c)
            }
        }
        if rxChar != nil {
            isSearching = false
            isConnected = true
            statusText = "BLE Linked"
            WKInterfaceDevice.current().play(.success)
            sendJSONString("{\"cmd\":\"set_hand\",\"hand\":\"\(isLeftWrist ? "left" : "right")\"}")
            sendJSONString("{\"cmd\":\"set_posture\",\"posture\":\"\(isSeated ? "seated" : "standing")\"}")
            startMotion()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else { return }
        let val = RSSI.doubleValue
        if val < -1 && val > -120 {
            smoothRSSI = smoothRSSI == 0 ? val : (smoothRSSI * 0.72 + val * 0.28)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let h = obj["haptic"] as? String {
            if h == "smash" {
                WKInterfaceDevice.current().play(.directionUp)
            } else if h == "hit" {
                WKInterfaceDevice.current().play(.success)
            } else {
                WKInterfaceDevice.current().play(.click)
            }
        }
        if let hud = obj["h"] as? [Int], hud.count >= 3 {
            scoreText = String(format: "%02d : %02d", hud[0], hud[1])
            rallyCount = hud[2]
        }
        if let p = obj["p"] as? Int {
            isSeated = (p == 0)
        }
    }

    private func startMotion() {
        guard motion.isDeviceMotionAvailable else {
            statusText = "No Motion Sensor"
            return
        }
        motion.deviceMotionUpdateInterval = 1.0 / 50.0
        motion.startDeviceMotionUpdates(using: .xArbitraryCorrectedZVertical, to: .main) { [weak self] data, _ in
            guard let self = self, let m = data, self.isConnected else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if now - self.lastSendTime < 0.019 { return }
            self.lastSendTime = now

            let q = m.attitude.quaternion
            let a = m.userAcceleration
            let g = m.rotationRate

            let accelMag = sqrt(a.x * a.x + a.y * a.y + a.z * a.z) * 9.81
            let gyroMag = sqrt(g.x * g.x + g.y * g.y + g.z * g.z)
            let accelThresh = self.isSeated ? 10.2 : 12.2
            let gyroThresh = self.isSeated ? 3.8 : 4.5
            var swing = false
            if (accelMag > accelThresh || gyroMag > gyroThresh) && (now - self.lastSwingTime > 0.22) {
                swing = true
                self.lastSwingTime = now
            }

            if now - self.lastRSSITime >= 0.25 {
                self.lastRSSITime = now
                self.macPeripheral?.readRSSI()
            }

            // Compact JSON (<135 bytes) so every packet fits cleanly in 1 BLE write
            let rssiInt = Int(round(self.smoothRSSI))
            let str = String(
                format: "{\"q\":[%.3f,%.3f,%.3f,%.3f],\"a\":[%.2f,%.2f,%.2f],\"g\":[%.2f,%.2f,%.2f],\"swing\":%@,\"r\":%d}",
                q.x, q.z, -q.y, q.w,
                a.x * 9.81, a.z * 9.81, -a.y * 9.81,
                g.x, g.z, -g.y,
                swing ? "true" : "false",
                rssiInt
            )
            self.sendJSONString(str)
        }
    }

    private func sendJSONString(_ str: String) {
        guard let p = macPeripheral, let rx = rxChar, let data = str.data(using: .utf8) else { return }
        let writeType: CBCharacteristicWriteType = rx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(data, for: rx, type: writeType)
    }
}
