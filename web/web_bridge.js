(function () {
  if (window.PPWebBridge) return;

  const BROKER_URL = "wss://broker.emqx.io:8084/mqtt";
  const BLE_SERVICE = "7e570001-5a4d-4731-8000-50494e47504f";
  const BLE_RX_CHAR = "7e570002-5a4d-4731-8000-50494e47504f";
  const BLE_TX_CHAR = "7e570003-5a4d-4731-8000-50494e47504f";

  const ICE_SERVERS = [
    { urls: "stun:stun.miwifi.com:3478" },
    { urls: "stun:stun.qq.com:3478" },
    { urls: "stun:stun.cloudflare.com:3478" },
    { urls: "stun:stun.l.google.com:19302" }
  ];

  const enc = new TextEncoder();
  const dec = new TextDecoder();

  function encodeVarInt(n) {
    const out = [];
    do {
      let b = n % 128;
      n = Math.floor(n / 128);
      if (n > 0) b |= 128;
      out.push(b);
    } while (n > 0);
    return out;
  }

  function encodeStr(s) {
    const b = enc.encode(s);
    return [(b.length >> 8) & 0xff, b.length & 0xff, ...b];
  }

  function makeMqttClient(onMessage) {
    let ws = null;
    let pingTimer = null;
    let buf = new Uint8Array(0);
    const pendingSubs = [];
    let connected = false;

    function sendRaw(bytes) {
      if (ws && ws.readyState === WebSocket.OPEN) {
        ws.send(new Uint8Array(bytes));
      }
    }

    function sendConnect(clientId) {
      const vh = [0, 4, 77, 81, 84, 84, 4, 2, 0, 30]; // MQTT 3.1.1, CleanSession, KeepAlive 30s
      const payload = encodeStr(clientId);
      const rem = encodeVarInt(vh.length + payload.length);
      sendRaw([0x10, ...rem, ...vh, ...payload]);
    }

    function subscribe(topic) {
      if (!connected) {
        pendingSubs.push(topic);
        return;
      }
      const vh = [0x00, 0x01];
      const pl = [...encodeStr(topic), 0x00];
      const rem = encodeVarInt(vh.length + pl.length);
      sendRaw([0x82, ...rem, ...vh, ...pl]);
    }

    function publish(topic, msg) {
      if (!connected) return;
      const t = encodeStr(topic);
      const p = Array.from(enc.encode(msg));
      const rem = encodeVarInt(t.length + p.length);
      sendRaw([0x30, ...rem, ...t, ...p]);
    }

    function handleBytes(chunk) {
      const merged = new Uint8Array(buf.length + chunk.length);
      merged.set(buf, 0);
      merged.set(chunk, buf.length);
      buf = merged;

      while (buf.length >= 2) {
        const type = buf[0] >> 4;
        let mult = 1, val = 0, idx = 1, hasMore = true;
        while (hasMore) {
          if (idx >= buf.length) return;
          const b = buf[idx++];
          val += (b & 127) * mult;
          mult *= 128;
          hasMore = (b & 128) !== 0;
        }
        const total = idx + val;
        if (buf.length < total) return;

        const pkt = buf.slice(idx, total);
        buf = buf.slice(total);

        if (type === 2) { // CONNACK
          connected = true;
          while (pendingSubs.length) subscribe(pendingSubs.shift());
        } else if (type === 3) { // PUBLISH
          const tLen = (pkt[0] << 8) | pkt[1];
          let pos = 2 + tLen;
          if ((buf[0] & 0x06) > 0) pos += 2; // QoS > 0 packet id
          const topic = dec.decode(pkt.slice(2, 2 + tLen));
          const body = dec.decode(pkt.slice(pos));
          onMessage(topic, body);
        }
      }
    }

    function connect(clientId) {
      if (ws) return;
      ws = new WebSocket(BROKER_URL, ["mqtt"]);
      ws.binaryType = "arraybuffer";
      ws.onopen = () => {
        sendConnect(clientId);
        pingTimer = setInterval(() => sendRaw([0xc0, 0x00]), 20000);
      };
      ws.onmessage = (ev) => handleBytes(new Uint8Array(ev.data));
      ws.onclose = () => {
        connected = false;
        if (pingTimer) clearInterval(pingTimer);
        pingTimer = null;
        ws = null;
      };
      ws.onerror = () => {};
    }

    return { connect, subscribe, publish, isConnected: () => connected };
  }

  let roomCode = "";
  let mqtt = null;
  const peers = new Map(); // peerId -> { pc, dc, lastSeen }
  const packetQueue = [];
  let bleDevice = null;
  let bleTxChar = null;
  let bleConnected = false;
  let overlayEl = null;

  function enqueuePacket(obj, sourceId) {
    obj._src = sourceId || "web";
    packetQueue.push(obj);
    if (packetQueue.length > 64) packetQueue.shift();
  }

  function getOrCreatePeer(peerId) {
    let entry = peers.get(peerId);
    if (entry) return entry;

    const pc = new RTCPeerConnection({ iceServers: ICE_SERVERS });
    entry = { pc, dc: null, lastSeen: Date.now() };
    peers.set(peerId, entry);

    pc.onicecandidate = (ev) => {
      if (ev.candidate && mqtt && roomCode) {
        mqtt.publish(`pp3d/${roomCode}/h2c/${peerId}`, JSON.stringify({
          type: "ice",
          candidate: ev.candidate
        }));
      }
    };

    pc.ondatachannel = (ev) => {
      const dc = ev.channel;
      entry.dc = dc;
      dc.onmessage = (msgEv) => {
        entry.lastSeen = Date.now();
        try {
          const d = JSON.parse(msgEv.data);
          enqueuePacket(d, peerId);
        } catch (_) {}
      };
      dc.onclose = () => { entry.dc = null; };
    };

    return entry;
  }

  async function handleSignaling(topic, raw) {
    let msg;
    try { msg = JSON.parse(raw); } catch (_) { return; }
    const peerId = msg.pid || "p1";

    if (msg.q) {
      let entry = peers.get(peerId);
      if (!entry) entry = getOrCreatePeer(peerId);
      entry.lastSeen = Date.now();
      enqueuePacket(msg, peerId);
      return;
    }

    const entry = getOrCreatePeer(peerId);
    entry.lastSeen = Date.now();

    if (msg.type === "page_opened") {
      enqueuePacket({ _event: "page_opened", pid: peerId }, peerId);
    } else if (msg.type === "hello") {
      enqueuePacket({ _event: "hello", pid: peerId }, peerId);
    } else if (msg.type === "offer" && msg.sdp) {
      try {
        await entry.pc.setRemoteDescription(new RTCSessionDescription(msg.sdp));
        const answer = await entry.pc.createAnswer();
        await entry.pc.setLocalDescription(answer);
        mqtt.publish(`pp3d/${roomCode}/h2c/${peerId}`, JSON.stringify({
          type: "answer",
          sdp: entry.pc.localDescription
        }));
      } catch (_) {}
    } else if (msg.type === "ice" && msg.candidate) {
      try {
        await entry.pc.addIceCandidate(new RTCIceCandidate(msg.candidate));
      } catch (_) {}
    }
  }

  function startRoom(code) {
    if (roomCode === code && mqtt) return;
    roomCode = code;
    if (!mqtt) {
      mqtt = makeMqttClient(handleSignaling);
      mqtt.connect("pp3d_host_" + Math.random().toString(36).slice(2, 8));
    }
    mqtt.subscribe(`pp3d/${roomCode}/c2h`);
  }

  function sendToControllers(jsonStr) {
    for (const [pid, entry] of peers.entries()) {
      if (entry.dc && entry.dc.readyState === "open") {
        try { entry.dc.send(jsonStr); continue; } catch (_) {}
      }
      if (mqtt && roomCode) {
        mqtt.publish(`pp3d/${roomCode}/h2c/${pid}`, jsonStr);
      }
    }
    if (bleConnected && bleTxChar) {
      try {
        const bytes = enc.encode(jsonStr);
        if (bleTxChar.writeValueWithoutResponse) {
          bleTxChar.writeValueWithoutResponse(bytes).catch(() => {});
        } else {
          bleTxChar.writeValue(bytes).catch(() => {});
        }
      } catch (_) {}
    }
  }

  function drainPackets() {
    if (packetQueue.length === 0) return "";
    const out = JSON.stringify(packetQueue.splice(0, packetQueue.length));
    return out;
  }

  function getStatus() {
    const now = Date.now();
    let phoneCount = 0;
    let p2pCount = 0;
    for (const entry of peers.values()) {
      if (now - entry.lastSeen < 5000) {
        phoneCount++;
        if (entry.dc && entry.dc.readyState === "open") p2pCount++;
      }
    }
    return JSON.stringify({
      phoneCount,
      p2pCount,
      bleConnected,
      mqttConnected: mqtt ? mqtt.isConnected() : false
    });
  }

  async function connectWatchBLE(statusEl) {
    if (!navigator.bluetooth) {
      if (statusEl) statusEl.textContent = "当前浏览器不支持 Web Bluetooth（请使用桌面版 Chrome / Edge）";
      return;
    }
    try {
      if (statusEl) statusEl.textContent = "请在弹窗中选择 PingPongWatch...";
      bleDevice = await navigator.bluetooth.requestDevice({
        filters: [{ services: [BLE_SERVICE] }]
      });
      bleDevice.addEventListener("gattserverdisconnected", () => {
        bleConnected = false;
        bleTxChar = null;
      });
      const server = await bleDevice.gatt.connect();
      const service = await server.getPrimaryService(BLE_SERVICE);
      const rxChar = await service.getCharacteristic(BLE_RX_CHAR);
      bleTxChar = await service.getCharacteristic(BLE_TX_CHAR).catch(() => null);
      await rxChar.startNotifications();
      rxChar.addEventListener("characteristicvaluechanged", (ev) => {
        const txt = dec.decode(ev.target.value);
        try {
          const obj = JSON.parse(txt);
          enqueuePacket(obj, "watch_ble");
        } catch (_) {}
      });
      bleConnected = true;
      if (statusEl) statusEl.textContent = "Apple Watch 已通过 Web Bluetooth 连接！";
      setTimeout(() => closeWatchPairOverlay(), 900);
    } catch (err) {
      if (statusEl) statusEl.textContent = "连接取消或失败: " + (err && err.message ? err.message : err);
    }
  }

  function closeWatchPairOverlay() {
    if (overlayEl && overlayEl.parentNode) {
      overlayEl.parentNode.removeChild(overlayEl);
    }
    overlayEl = null;
  }

  function openWatchPairOverlay() {
    if (overlayEl) return;
    overlayEl = document.createElement("div");
    overlayEl.style.cssText = "position:fixed;inset:0;background:rgba(2,6,23,0.78);display:flex;align-items:center;justify-content:center;z-index:9999;font-family:-apple-system,BlinkMacSystemFont,sans-serif;";
    const card = document.createElement("div");
    card.style.cssText = "background:#0f172a;color:#f8fafc;border:1px solid #334155;border-radius:16px;padding:24px;max-width:420px;width:92%;text-align:center;box-shadow:0 20px 50px rgba(0,0,0,0.65);";

    const title = document.createElement("div");
    title.textContent = "Mac 专属硬件功能（Apple Watch / 摄像头 / 触控板手势）";
    title.style.cssText = "font-size:17px;font-weight:700;margin-bottom:10px;color:#38bdf8;";

    const desc = document.createElement("div");
    desc.innerHTML = "网页端受浏览器沙箱限制，暂不支持 <b>Apple Watch</b>、<b>摄像头追踪</b> 与 <b>Mac 原生触控板手势</b>。<br>如需完整硬件体感，请前往 <b>itch.io</b> 下载 <b>macOS 桌面版</b>（仅限 Mac 使用）：";
    desc.style.cssText = "font-size:13px;color:#cbd5e1;line-height:1.6;margin-bottom:14px;";

    const itchBtn = document.createElement("a");
    itchBtn.href = "https://covid-19godie.itch.io/pingpong";
    itchBtn.target = "_blank";
    itchBtn.rel = "noopener noreferrer";
    itchBtn.textContent = "前往 itch.io 下载 Mac 版";
    itchBtn.style.cssText = "display:block;width:100%;box-sizing:border-box;padding:12px;border-radius:10px;background:#fa5c5c;color:#fff;font-size:15px;font-weight:700;text-decoration:none;margin-bottom:14px;";

    const ipaBox = document.createElement("div");
    ipaBox.style.cssText = "background:#1e293b;border:1px solid #334155;border-radius:12px;padding:12px;margin-bottom:14px;text-align:left;font-size:12px;color:#cbd5e1;line-height:1.6;";
    ipaBox.innerHTML =
      "<div style='font-weight:700;color:#fbbf24;margin-bottom:4px;'>手机 / 手表端 IPA（需自行解决自签名）：</div>" +
      "<div style='margin-bottom:6px;'>请从 GitHub Releases 下载 <code>PingPong3D-Watch-iOS.ipa</code>，并使用 AltStore / SideStore / Sideloadly 等工具自签名安装到 iPhone 与 Apple Watch：</div>" +
      "<a href='https://github.com/COVID-19godie/gyro-pingpong-3d/releases/tag/v1.1.0' target='_blank' rel='noopener noreferrer' style='color:#38bdf8;word-break:break-all;'>https://github.com/COVID-19godie/gyro-pingpong-3d/releases/tag/v1.1.0</a>";

    const closeBtn = document.createElement("button");
    closeBtn.textContent = "关闭";
    closeBtn.style.cssText = "width:100%;padding:10px;border:1px solid #334155;border-radius:10px;background:transparent;color:#94a3b8;font-size:14px;cursor:pointer;";
    closeBtn.onclick = closeWatchPairOverlay;

    card.append(title, desc, itchBtn, ipaBox, closeBtn);
    overlayEl.appendChild(card);
    document.body.appendChild(overlayEl);
  }

  function openLocalGyroOverlay() {
    if (overlayEl) return;
    overlayEl = document.createElement("div");
    overlayEl.style.cssText = "position:fixed;inset:0;background:rgba(2,6,23,0.82);display:flex;align-items:center;justify-content:center;z-index:9999;font-family:-apple-system,BlinkMacSystemFont,sans-serif;";
    const card = document.createElement("div");
    card.style.cssText = "background:#0f172a;color:#f8fafc;border:1px solid #334155;border-radius:16px;padding:24px;max-width:360px;width:90%;text-align:center;box-shadow:0 20px 50px rgba(0,0,0,0.65);";

    const title = document.createElement("div");
    title.textContent = "手机竖屏体感模式";
    title.style.cssText = "font-size:18px;font-weight:700;margin-bottom:10px;color:#38bdf8;";

    const desc = document.createElement("div");
    desc.innerHTML = "点击下方按钮授权手机陀螺仪。<br>握持手机像球拍一样挥动即可击球（若浏览器拦截陀螺仪，也可直接触屏滑动控拍）。";
    desc.style.cssText = "font-size:13px;color:#cbd5e1;line-height:1.6;margin-bottom:14px;";

    const statusEl = document.createElement("div");
    statusEl.style.cssText = "font-size:12px;color:#34d399;min-height:18px;margin-bottom:12px;";

    const startBtn = document.createElement("button");
    startBtn.textContent = "授权陀螺仪并开始";
    startBtn.style.cssText = "width:100%;padding:13px;border:none;border-radius:12px;background:#0284c7;color:#fff;font-size:15px;font-weight:700;cursor:pointer;margin-bottom:8px;";
    startBtn.onclick = async () => {
      try {
        if (typeof DeviceOrientationEvent !== "undefined" && typeof DeviceOrientationEvent.requestPermission === "function") {
          const r = await DeviceOrientationEvent.requestPermission();
          if (r !== "granted") {
            statusEl.style.color = "#fbbf24";
            statusEl.textContent = (window.self !== window.top)
              ? "外层框架拦截了陀螺仪，请点下方「在新窗口打开」或改用触屏控拍。"
              : "未授予陀螺仪权限，已切换为触屏滑动控拍。";
            if (window.self === window.top) setTimeout(closeWatchPairOverlay, 1100);
            return;
          }
        }
        if (typeof DeviceMotionEvent !== "undefined" && typeof DeviceMotionEvent.requestPermission === "function") {
          await DeviceMotionEvent.requestPermission().catch(() => {});
        }
        startLocalGyroListeners();
        statusEl.style.color = "#34d399";
        statusEl.textContent = "手机陀螺仪已开启！";
        setTimeout(closeWatchPairOverlay, 600);
      } catch (e) {
        statusEl.style.color = "#fbbf24";
        statusEl.textContent = (window.self !== window.top)
          ? "外层框架拦截了陀螺仪，请点下方「在新窗口打开」或改用触屏控拍。"
          : "当前环境不支持陀螺仪，已启用触屏控拍。";
        if (window.self === window.top) setTimeout(closeWatchPairOverlay, 1000);
      }
    };

    let popoutBtn = null;
    if (window.self !== window.top) {
      popoutBtn = document.createElement("button");
      popoutBtn.textContent = "在新窗口打开（解锁陀螺仪）";
      popoutBtn.style.cssText = "width:100%;padding:12px;border:none;border-radius:12px;background:#10b981;color:#fff;font-size:14px;font-weight:700;cursor:pointer;margin-bottom:8px;";
      popoutBtn.onclick = () => {
        const w = window.open(window.location.href, "_blank", "noopener");
        if (!w) window.top.location.href = window.location.href;
      };
    }

    const closeBtn = document.createElement("button");
    closeBtn.textContent = "改用触屏滑动控拍";
    closeBtn.style.cssText = "width:100%;padding:10px;border:1px solid #334155;border-radius:10px;background:transparent;color:#94a3b8;font-size:13px;cursor:pointer;";
    closeBtn.onclick = closeWatchPairOverlay;

    if (popoutBtn) card.append(title, desc, statusEl, popoutBtn, startBtn, closeBtn);
    else card.append(title, desc, statusEl, startBtn, closeBtn);
    overlayEl.appendChild(card);
    document.body.appendChild(overlayEl);
  }

  let localGyroActive = false;
  let localQuat = [0, 0, 0, 1];
  let localAccel = [0, 0, 0];
  let localGyro = [0, 0, 0];
  let localGrav = [0, 0, 9.81];
  let localLastSend = 0;

  function eulerToQuat(alphaDeg, betaDeg, gammaDeg) {
    const d2r = Math.PI / 180;
    const a = (alphaDeg || 0) * d2r;
    const b = (betaDeg || 0) * d2r;
    const g = (gammaDeg || 0) * d2r;
    const c1 = Math.cos(b / 2), s1 = Math.sin(b / 2);
    const c2 = Math.cos(a / 2), s2 = Math.sin(a / 2);
    const c3 = Math.cos(-g / 2), s3 = Math.sin(-g / 2);
    const qx = s1 * c2 * c3 + c1 * s2 * s3;
    const qy = c1 * s2 * c3 - s1 * c2 * s3;
    const qz = c1 * c2 * s3 - s1 * s2 * c3;
    const qw = c1 * c2 * c3 + s1 * s2 * s3;
    const k = Math.SQRT1_2;
    return [qx * k - qw * k, qy * k + qz * k, qz * k - qy * k, qw * k + qx * k];
  }

  function startLocalGyroListeners() {
    if (localGyroActive) return;
    localGyroActive = true;
    window.addEventListener("deviceorientation", (e) => {
      if (e.alpha === null && e.beta === null && e.gamma === null) return;
      localQuat = eulerToQuat(e.alpha, e.beta, e.gamma);
      const now = performance.now();
      if (now - localLastSend < 16) return;
      localLastSend = now;
      enqueuePacket({ q: localQuat, a: localAccel, g: localGyro, swing: false, net: "local" }, "local_mobile");
    });
    window.addEventListener("devicemotion", (e) => {
      const a = e.acceleration;
      const ag = e.accelerationIncludingGravity;
      if (a && a.x !== null && a.y !== null && a.z !== null) {
        localAccel = [a.x, a.y, a.z];
      } else if (ag) {
        const ax = ag.x || 0, ay = ag.y || 0, az = ag.z || 0;
        localGrav[0] = 0.88 * localGrav[0] + 0.12 * ax;
        localGrav[1] = 0.88 * localGrav[1] + 0.12 * ay;
        localGrav[2] = 0.88 * localGrav[2] + 0.12 * az;
        localAccel = [ax - localGrav[0], ay - localGrav[1], az - localGrav[2]];
      }
      const r = e.rotationRate || {};
      localGyro = [(r.beta || 0) * Math.PI / 180, (r.alpha || 0) * Math.PI / 180, (r.gamma || 0) * Math.PI / 180];
    });
  }

  function getControllerUrl(code) {
    return "https://covid-19godie.github.io/gyro-pingpong-3d/?r=" + encodeURIComponent(code);
  }

  window.PPWebBridge = {
    startRoom,
    getControllerUrl,
    drainPackets,
    getStatus,
    sendToControllers,
    openWatchPairOverlay,
    closeWatchPairOverlay,
    openLocalGyroOverlay
  };
})();
