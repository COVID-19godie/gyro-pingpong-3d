# Gyro PingPong 3D

A Wii Sports-inspired 3D table tennis game for macOS with **zero-install Phone Gyroscope pairing** (via QR code), **Mac Trackpad 2D gesture controls**, **3 switchable 3D arenas**, and **Split-Screen / Dual-Mac LAN 2-Player modes**.

---

## 1. Mac Trackpad Controls (No Phone Needed)

You can play immediately on a MacBook using your built-in **Trackpad** without moving the system mouse cursor:

- **Two-Finger Swipe (`PanGesture`) to Swing**:
  - **Auto-Positioning**: Wii-style assist automatically aligns your paddle X/Y with the incoming ball so you can focus on timing, placement, and spin.
  - **Swing Trigger**: Quickly flick/swipe **two fingers** on the trackpad in any direction as the ball arrives.
  - **Speed = Power**: Faster swipes produce faster drives and **SMASH!** shots; gentle swipes produce soft drops.
  - **Direction `(dx, dy)` = Aim & Spin**:
    - Horizontal swipe (`dx`) steers left/right table placement and **sidespin**.
    - Vertical swipe (`dy`) controls **topspin / backspin** and depth.
- **Fallback Controls**:
  - `Left Click` or `Space`: Instant swing (P1)
  - `C`: Re-center / calibrate paddle orientation
  - `Arrow Keys` + `Enter`: P2 keyboard fallback in Split-Screen 2P
- **Dedicated Trackpad Settings** (`Controls` -> **Mac Trackpad Settings**):
  - **Two-Finger Swing**: Enable/disable Trackpad PanGesture input
  - **Invert Vertical Swipe**: Flip `Y` swipe direction to match your macOS Natural Scrolling preference
  - **Swipe Sensitivity (`0.50x – 2.20x`)**: Adjust how easily a two-finger flick triggers a swing
  - **Aim / Spin Scale (`0.40x – 2.00x`)**: Adjust horizontal aim & spin intensity

---

## 2. Phone Gyroscope Connection (QR Code Pairing)

Turn your iPhone or Android phone into a **Wii Remote-style 3D paddle** with zero app installation:

1. **Same Wi-Fi**: Make sure your Mac and phone are on the **same Wi-Fi network**.
2. **Open QR Code**: In the Lobby (or Pause menu), click **`Phone QR`** (`扫码连手机`).
3. **Scan with Phone Camera**: Scan the QR code shown on your Mac screen and open the `https://<Mac-IP>:8443` link.
4. **Trust Self-Signed HTTPS Certificate (First Time Only)**:
   - *iOS Safari*: Tap **Show Details** -> **visit this website** -> **Visit Website** (needed once for WebSocket Gyroscope permissions).
   - *Android Chrome*: Tap **Advanced** -> **Proceed to ... (unsafe)**.
5. **Grant Motion & Connect**: Tap **"Enable Gyro & Connect"** on your phone screen.
   - Your phone screen displays a live **3D CSS Paddle** (P1 or P2 badge), **Calibration (`Calibrate`)** button, **Pocket / Black-Screen Anti-Misstouch Lock**, and **Haptic Vibration** on every hit, smash, and table bounce!
6. **2-Player Phone Mode**:
   - Select **2P Split-Screen** in the Lobby, then scan with **two phones** — the first becomes **P1**, the second becomes **P2** automatically.
   - In **Single-Player** modes, reconnecting your phone always stays **P1**.

---

## 3. Dual-Mac LAN Multiplayer (Full-Screen 2P)

1. Connect two Macs to the same Wi-Fi / LAN.
2. In the Lobby, click **`LAN Coop (2 Macs)`** under **2-Player**.
3. Mac A clicks **Host**, Mac B clicks **Auto-Discover** (or enters Mac A's LAN IP).
4. Both Macs run in full-screen at 60Hz sync without split-screen.

---

## 中文说明（触控板与手机连接指南）

### Mac 触控板双指操作
- **双指滑动挥拍**：球拍位置由 Wii 辅助自动对准来球；来球时用**双指在触控板上快速搓动/滑动**即可击球，不移动系统鼠标指针。
- **力度与落点**：滑动越快球速越猛（触发 **SMASH! 扣杀**）；左右滑控制落点与侧旋，上下滑控制上/下旋。
- **触控板专属设置**：在 **控制设置** 中可单独开关双指挥拍、反转纵向滑动方向、调节 **触控板挥拍灵敏度** 与 **落点/旋转幅度**。

### 手机扫码体感连接
1. 确保 Mac 与手机处于**同一局域网 Wi-Fi**。
2. 在大厅点击 **扫码连手机 (`Phone QR`)**，用手机相机扫码打开 `https://<Mac-IP>:8443`。
3. 首次打开自签名 HTTPS 时，点击「继续访问 / 前往此网站」信任证书，随后点击页面上的 **授权陀螺仪并连接**。
4. 连接成功后手机屏幕会显示 3D 球拍与防误触黑屏锁，击球/扣杀/弹台均带马达震动反馈。
