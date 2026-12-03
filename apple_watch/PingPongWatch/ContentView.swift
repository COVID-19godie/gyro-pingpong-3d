import SwiftUI

struct ContentView: View {
    @StateObject private var mgr = WatchMotionManager()

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("PingPong Watch")
                    .font(.headline)
                    .foregroundColor(.cyan)

                if mgr.isConnected {
                    Text(mgr.scoreText)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("Rally \(mgr.rallyCount) • \(mgr.statusText)")
                        .font(.caption2)
                        .foregroundColor(.green)

                    Button("Calibrate (Zero)") {
                        mgr.calibrate()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)

                    Button(mgr.isLeftWrist ? "Wrist: Left" : "Wrist: Right") {
                        mgr.toggleWrist()
                    }
                    .buttonStyle(.bordered)

                    Button(mgr.isSeated ? "Mode: Seated" : "Mode: Standing") {
                        mgr.togglePosture()
                    }
                    .buttonStyle(.bordered)
                    .tint(mgr.isSeated ? .cyan : .green)

                    Button("Disconnect") {
                        mgr.disconnect()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                } else {
                    Button(mgr.isSearching ? "Scanning BLE..." : "Connect Bluetooth") {
                        mgr.connectBluetooth()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
                    .disabled(mgr.isSearching)

                    Button(mgr.isLeftWrist ? "Wrist: Left" : "Wrist: Right") {
                        mgr.toggleWrist()
                    }
                    .buttonStyle(.bordered)

                    Button(mgr.isSeated ? "Mode: Seated" : "Mode: Standing") {
                        mgr.togglePosture()
                    }
                    .buttonStyle(.bordered)
                    .tint(mgr.isSeated ? .cyan : .green)

                    Text(mgr.statusText)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 6)
        }
    }
}
