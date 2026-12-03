import Foundation
import CoreBluetooth
import Darwin

let SERVICE_UUID = CBUUID(string: "7E570001-5A4D-4731-8000-50494E47504F")
let RX_CHAR_UUID = CBUUID(string: "7E570002-5A4D-4731-8000-50494E47504F") // Watch -> Mac
let TX_CHAR_UUID = CBUUID(string: "7E570003-5A4D-4731-8000-50494E47504F") // Mac -> Watch
let GODOT_UDP_PORT: UInt16 = 8447
let BRIDGE_UDP_PORT: UInt16 = 8448

final class MacBLEBridge: NSObject, CBPeripheralManagerDelegate {
    private var pm: CBPeripheralManager!
    private var txChar: CBMutableCharacteristic!
    private var subscribedCentrals: [CBCentral] = []
    private let udpFd: Int32
    private var godotAddr = sockaddr_in()

    override init() {
        udpFd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        super.init()

        var reuse: Int32 = 1
        setsockopt(udpFd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var bindAddr = sockaddr_in()
        bindAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        bindAddr.sin_family = sa_family_t(AF_INET)
        bindAddr.sin_port = BRIDGE_UDP_PORT.bigEndian
        bindAddr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &bindAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(udpFd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        godotAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        godotAddr.sin_family = sa_family_t(AF_INET)
        godotAddr.sin_port = GODOT_UDP_PORT.bigEndian
        godotAddr.sin_addr.s_addr = inet_addr("127.0.0.1")

        pm = CBPeripheralManager(delegate: self, queue: DispatchQueue.main)
        startUdpRxLoop()
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        if peripheral.state == .poweredOn {
            let rx = CBMutableCharacteristic(
                type: RX_CHAR_UUID,
                properties: [.writeWithoutResponse, .write],
                value: nil,
                permissions: [.writeable]
            )
            txChar = CBMutableCharacteristic(
                type: TX_CHAR_UUID,
                properties: [.notify],
                value: nil,
                permissions: [.readable]
            )
            let service = CBMutableService(type: SERVICE_UUID, primary: true)
            service.characteristics = [rx, txChar]
            pm.removeAllServices()
            pm.add(service)
            pm.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [SERVICE_UUID],
                CBAdvertisementDataLocalNameKey: "PingPong3D"
            ])
            fputs("BLE_READY\n", stderr)
        } else {
            fputs("BLE_STATE=\(peripheral.state.rawValue)\n", stderr)
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        if !subscribedCentrals.contains(where: { $0.identifier == central.identifier }) {
            subscribedCentrals.append(central)
        }
        sendToGodot(Data("{\"cmd\":\"ble_connected\"}".utf8))
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        subscribedCentrals.removeAll { $0.identifier == central.identifier }
        sendToGodot(Data("{\"cmd\":\"ble_disconnected\"}".utf8))
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        for req in requests {
            if let data = req.value, !data.isEmpty {
                sendToGodot(data)
            }
            if req.characteristic.properties.contains(.write) {
                peripheral.respond(to: req, withResult: .success)
            }
        }
    }

    private func sendToGodot(_ data: Data) {
        _ = data.withUnsafeBytes { ptr in
            withUnsafePointer(to: &godotAddr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.sendto(udpFd, ptr.baseAddress, data.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func startUdpRxLoop() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var buf = [UInt8](repeating: 0, count: 1024)
            while true {
                let n = Darwin.recv(self.udpFd, &buf, buf.count, 0)
                if n > 0 {
                    let data = Data(buf[0..<n])
                    DispatchQueue.main.async {
                        guard let tx = self.txChar, !self.subscribedCentrals.isEmpty else { return }
                        self.pm.updateValue(data, for: tx, onSubscribedCentrals: self.subscribedCentrals)
                    }
                }
            }
        }
    }
}

let bridge = MacBLEBridge()
RunLoop.main.run()
