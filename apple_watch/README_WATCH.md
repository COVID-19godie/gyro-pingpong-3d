# Apple Watch 体感伴侣安装指南 (`PingPong Watch`)

本目录包含一套原生 watchOS SwiftUI 体感 App 源码（参考开源项目 `wrist-jockey` / `Arvos` 的 `CMMotionManager` + `URLSessionWebSocketTask` 架构），可直接通过本机 Xcode 安装到你的 Apple Watch：

## 3 步安装到 Apple Watch
1. **打开工程**：用 Xcode 打开 [PingPongWatch.xcodeproj](file:///Users/zmg/Projects/pingpong-3d/apple_watch/PingPongWatch.xcodeproj)。
2. **选择签名与手表目标**：
   - 点击左侧工程根节点 `PingPongWatch` -> **Signing & Capabilities** -> 在 **Team** 中选择你的个人 Apple ID。
   - 将 iPhone 通过数据线连到 Mac（并确保 Apple Watch 已解锁且与 iPhone 配对），在 Xcode 顶部设备栏选择你的 **Apple Watch**。
3. **点击运行 (`⌘R`)**：安装完成后在手表打开 **PingPong Watch**：
   - 先在 Mac 上启动游戏并点击 **Phone QR Pairing**（开启 `8443` 端口服务并查看 Mac 局域网 IP）。
   - 在手表输入 Mac 局域网 IP，选择 **Wrist: Left / Right**，点击 **Connect Mac** 即可开始用 Apple Watch 挥拍打球（击球/扣杀/弹台都会触发手表 Taptic Engine 震动）。
