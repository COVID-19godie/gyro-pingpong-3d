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

    if (msg.type === "hello") {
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
    overlayEl.style.cssText = "position:fixed;inset:0;background:rgba(2,6,23,0.75);display:flex;align-items:center;justify-content:center;z-index:9999;font-family:-apple-system,BlinkMacSystemFont,sans-serif;";
    const card = document.createElement("div");
    card.style.cssText = "background:#0f172a;color:#f8fafc;border:1px solid #334155;border-radius:16px;padding:24px;max-width:380px;width:90%;text-align:center;box-shadow:0 20px 50px rgba(0,0,0,0.6);";
    const title = document.createElement("div");
    title.textContent = "Apple Watch (Web Bluetooth)";
    title.style.cssText = "font-size:18px;font-weight:700;margin-bottom:10px;color:#38bdf8;";
    const desc = document.createElement("div");
    desc.textContent = navigator.bluetooth
      ? "请在手表端打开 PingPongWatch 并切换到「Web BLE」模式，然后点击下方按钮配对。"
      : "当前浏览器不支持 Web Bluetooth（请使用桌面版 Chrome / Edge，或使用「扫码连手机」）。";
    desc.style.cssText = "font-size:13px;color:#cbd5e1;line-height:1.5;margin-bottom:16px;";
    const statusEl = document.createElement("div");
    statusEl.style.cssText = "font-size:12px;color:#34d399;min-height:18px;margin-bottom:14px;";
    const pairBtn = document.createElement("button");
    pairBtn.textContent = "配对 Apple Watch";
    pairBtn.disabled = !navigator.bluetooth;
    pairBtn.style.cssText = "width:100%;padding:12px;border:none;border-radius:10px;background:#0284c7;color:#fff;font-size:15px;font-weight:700;cursor:pointer;margin-bottom:8px;opacity:" + (navigator.bluetooth ? "1" : "0.45") + ";";
    pairBtn.onclick = () => connectWatchBLE(statusEl);
    const closeBtn = document.createElement("button");
    closeBtn.textContent = "关闭";
    closeBtn.style.cssText = "width:100%;padding:10px;border:1px solid #334155;border-radius:10px;background:transparent;color:#94a3b8;font-size:14px;cursor:pointer;";
    closeBtn.onclick = closeWatchPairOverlay;

    card.append(title, desc, statusEl, pairBtn, closeBtn);
    overlayEl.appendChild(card);
    document.body.appendChild(overlayEl);
  }

  function getControllerUrl(code) {
    const h = window.location.hostname;
    if (!h || h === "127.0.0.1" || h === "localhost" || window.location.protocol === "file:") {
      return "https://covid-19godie.github.io/gyro-pingpong-3d/?room=" + encodeURIComponent(code);
    }
    return new URL("./controller.html", window.location.href).href + "?room=" + encodeURIComponent(code);
  }

  window.PPWebBridge = {
    startRoom,
    getControllerUrl,
    drainPackets,
    getStatus,
    sendToControllers,
    openWatchPairOverlay,
    closeWatchPairOverlay
  };
})();
