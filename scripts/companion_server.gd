class_name CompanionServer
extends Node
## Single-port HTTPS + WSS server running on Mac for zero-install
## phone browser pairing via QR code. Uses direct RFC 6455 framing on
## StreamPeerTLS so HTTP + WSS share the exact same self-signed TLS port.

signal http_page_served()
signal client_connected(player_id: int)
signal client_disconnected(player_id: int)
signal server_started(url: String, qr_texture: ImageTexture)

@export var port: int = 8443
@export var sensor_path: NodePath
@export var sensor_p2_path: NodePath

const DISCOVERY_PORT: int = 8446
const BLE_GODOT_PORT: int = 8447
const BLE_BRIDGE_PORT: int = 8448
const CAM_CMD_PORT: int = 8449
const WEB_CONTROLLER_URL: String = "https://covid-19godie.github.io/gyro-pingpong-3d/"

var _tcp: TCPServer = TCPServer.new()
var _udp_disc: PacketPeerUDP = PacketPeerUDP.new()
var _udp_ble: PacketPeerUDP = PacketPeerUDP.new()
var _ble_pid: int = -1
var _cam_pid: int = -1
var _ble_connected: bool = false
var _cert: X509Certificate
var _key: CryptoKey
var _sensor: SensorProvider
var _sensor_p2: SensorProvider
var _html_bytes: PackedByteArray

class ClientConn:
	var tcp: StreamPeerTCP
	var tls: StreamPeerTLS
	var is_ws: bool = false
	var player_id: int = 1
	var close_at_msec: int = 0
	var http_buf: String = ""
	var ws_rx_buf: PackedByteArray = PackedByteArray()

var _clients: Array[ClientConn] = []
var _server_url: String = ""
var _web_room_code: String = ""
var _web_sources: Dictionary = {}
var _web_status_acc: float = 0.0


func _ready() -> void:
	_sensor = get_node_or_null(sensor_path) as SensorProvider
	_sensor_p2 = get_node_or_null(sensor_p2_path) as SensorProvider
	GameState.haptic_requested.connect(_on_haptic_requested)
	_load_html()


func start_server() -> void:
	if OS.has_feature("web"):
		if _web_room_code.is_empty():
			randomize()
			_web_room_code = "PP%04d" % (randi() % 9000 + 1000)
		JavaScriptBridge.eval("window.PPWebBridge && window.PPWebBridge.startRoom('%s')" % _web_room_code)
		var js_url: Variant = JavaScriptBridge.eval("window.PPWebBridge && window.PPWebBridge.getControllerUrl ? window.PPWebBridge.getControllerUrl('%s') : ''" % _web_room_code)
		if js_url is String and not js_url.is_empty():
			_server_url = js_url
		else:
			_server_url = "%s?room=%s" % [WEB_CONTROLLER_URL, _web_room_code]
		server_started.emit(_server_url, _generate_qr_texture(_server_url))
		return
	if _tcp.is_listening():
		var qr_tex_existing := _generate_qr_texture(_server_url)
		server_started.emit(_server_url, qr_tex_existing)
		return

	var crypto := Crypto.new()
	_key = crypto.generate_rsa(2048)
	var ip := _get_lan_ip()
	# Apple iOS/macOS rejects TLS certs with validity > 825 days (Godot default is 2014-2034).
	var now_unix := int(Time.get_unix_time_from_system())
	var dt_before := Time.get_datetime_dict_from_unix_time(now_unix - 86400)
	var dt_after := Time.get_datetime_dict_from_unix_time(now_unix + 365 * 86400)
	var nb := "%04d%02d%02d000000" % [dt_before["year"], dt_before["month"], dt_before["day"]]
	var na := "%04d%02d%02d235959" % [dt_after["year"], dt_after["month"], dt_after["day"]]
	_cert = crypto.generate_self_signed_certificate(_key, "CN=%s,O=GyroPingPong,C=CN" % ip, nb, na)

	var err := ERR_CANT_CREATE
	for try_port in range(port, port + 8):
		err = _tcp.listen(try_port, "0.0.0.0")
		if err == OK:
			port = try_port
			break
	if err != OK:
		push_warning("CompanionServer failed to listen on port %d: %d" % [port, err])
		server_started.emit("端口被占用，请重试", null)
		return

	_server_url = "https://%s:%d" % [ip, port]
	if not _udp_disc.is_bound():
		_udp_disc.bind(DISCOVERY_PORT, "0.0.0.0")
	start_ble_bridge()
	var qr_tex := _generate_qr_texture(_server_url)
	server_started.emit(_server_url, qr_tex)


func start_ble_bridge() -> void:
	if OS.has_feature("web"):
		return
	if not _udp_ble.is_bound():
		_udp_ble.bind(BLE_GODOT_PORT, "0.0.0.0")
	if OS.get_name() == "macOS" and _ble_pid <= 0:
		var bin_path := ProjectSettings.globalize_path("res://tools/MacWatchBLE")
		if FileAccess.file_exists(bin_path):
			_ble_pid = OS.create_process(bin_path, [])
	if GameState.camera_fusion_enabled:
		start_camera_tracker()


func start_camera_tracker() -> void:
	if OS.has_feature("web"):
		return
	if not _udp_ble.is_bound():
		_udp_ble.bind(BLE_GODOT_PORT, "0.0.0.0")
	if OS.get_name() == "macOS" and _cam_pid <= 0:
		var cam_bin := ProjectSettings.globalize_path("res://tools/MacCameraTracker")
		if FileAccess.file_exists(cam_bin):
			_cam_pid = OS.create_process(cam_bin, [])
			send_camera_cmd({"cmd": "set_hand", "hand": "left" if GameState.handedness == GameState.Handedness.LEFT_HAND else "right"})


func stop_camera_tracker() -> void:
	if _cam_pid > 0:
		OS.kill(_cam_pid)
		_cam_pid = -1


func send_camera_cmd(payload: Dictionary) -> void:
	if _cam_pid > 0 and _udp_ble.is_bound():
		_udp_ble.set_dest_address("127.0.0.1", CAM_CMD_PORT)
		_udp_ble.put_packet(JSON.stringify(payload).to_utf8_buffer())


func _exit_tree() -> void:
	if _udp_disc.is_bound():
		_udp_disc.close()
	if _udp_ble.is_bound():
		_udp_ble.close()
	if _ble_pid > 0:
		OS.kill(_ble_pid)
		_ble_pid = -1
	stop_camera_tracker()


func _process(delta: float) -> void:
	if OS.has_feature("web"):
		_process_web_bridge(delta)
		return
	# Process Apple Watch CoreBluetooth BLE packets from MacWatchBLE bridge
	while _udp_ble.is_bound() and _udp_ble.get_available_packet_count() > 0:
		var ble_txt := _udp_ble.get_packet().get_string_from_utf8()
		_handle_ble_message(ble_txt)

	# Respond to Apple Watch / mobile auto-discovery UDP pings
	while _udp_disc.is_bound() and _udp_disc.get_available_packet_count() > 0:
		var pkt := _udp_disc.get_packet().get_string_from_utf8()
		var sender_ip := _udp_disc.get_packet_ip()
		var sender_port := _udp_disc.get_packet_port()
		if pkt.begins_with("PINGPONG_DISCOVER"):
			var reply := JSON.stringify({"name": "GyroPingPong3D", "ip": _get_lan_ip(), "port": port}).to_utf8_buffer()
			_udp_disc.set_dest_address(sender_ip, sender_port)
			_udp_disc.put_packet(reply)

	if not _tcp.is_listening():
		return

	while _tcp.is_connection_available():
		var tcp_peer := _tcp.take_connection()
		var tls_peer := StreamPeerTLS.new()
		var tls_opts := TLSOptions.server(_key, _cert)
		if tls_peer.accept_stream(tcp_peer, tls_opts) == OK:
			var c := ClientConn.new()
			c.tcp = tcp_peer
			c.tls = tls_peer
			_clients.append(c)

	var to_remove: Array[ClientConn] = []
	for c in _clients:
		c.tls.poll()
		var st := c.tls.get_status()
		if st == StreamPeerTLS.STATUS_HANDSHAKING:
			continue
		if st != StreamPeerTLS.STATUS_CONNECTED:
			if c.is_ws:
				client_disconnected.emit(c.player_id)
			to_remove.append(c)
			continue

		var avail := c.tls.get_available_bytes()
		if avail > 0:
			if c.is_ws:
				var res := c.tls.get_data(avail)
				if res[0] == OK:
					c.ws_rx_buf.append_array(res[1])
					if not _process_ws_frames(c):
						client_disconnected.emit(c.player_id)
						to_remove.append(c)
			else:
				c.http_buf += c.tls.get_utf8_string(avail)
				if "\r\n\r\n" in c.http_buf:
					_handle_http_request(c)

		if c.close_at_msec > 0 and Time.get_ticks_msec() >= c.close_at_msec:
			c.tls.disconnect_from_stream()
			to_remove.append(c)

	for r in to_remove:
		_clients.erase(r)

	if to_remove.size() > 0:
		_sync_control_mode_after_disconnect()


func _sync_control_mode_after_disconnect() -> void:
	var ws_clients: Array[ClientConn] = []
	for c in _clients:
		if c.is_ws and c.tls.get_status() == StreamPeerTLS.STATUS_CONNECTED:
			ws_clients.append(c)
	if ws_clients.is_empty():
		if not OS.has_feature("mobile"):
			GameState.control_mode = GameState.ControlMode.DESKTOP_MOCK
	elif ws_clients.size() == 1 and ws_clients[0].player_id != 1:
		ws_clients[0].player_id = 1
		_send_ws_frame(ws_clients[0], 0x1, JSON.stringify({"assigned_player": 1}).to_utf8_buffer())


func promote_sole_client_to_p1() -> void:
	_sync_control_mode_after_disconnect()


func _handle_http_request(c: ClientConn) -> void:
	var lower := c.http_buf.to_lower()
	if "upgrade: websocket" in lower:
		var ws_key := _extract_header(c.http_buf, "Sec-WebSocket-Key")
		if not ws_key.is_empty():
			var accept := _compute_ws_accept(ws_key)
			var resp := (
				"HTTP/1.1 101 Switching Protocols\r\n" +
				"Upgrade: websocket\r\n" +
				"Connection: Upgrade\r\n" +
				"Sec-WebSocket-Accept: %s\r\n\r\n" % accept
			)
			c.tls.put_data(resp.to_utf8_buffer())
			c.is_ws = true
			c.http_buf = ""
			c.player_id = _assign_player_id()
			GameState.control_mode = GameState.ControlMode.COMPANION_BROWSER
			_send_ws_frame(c, 0x1, JSON.stringify({"assigned_player": c.player_id}).to_utf8_buffer())
			client_connected.emit(c.player_id)
			return

	_load_html()
	var header := (
		"HTTP/1.1 200 OK\r\n" +
		"Content-Type: text/html; charset=utf-8\r\n" +
		"Cache-Control: no-store\r\n" +
		("Content-Length: %d\r\n" % _html_bytes.size()) +
		"Connection: close\r\n\r\n"
	)
	var full_resp := header.to_utf8_buffer()
	full_resp.append_array(_html_bytes)
	c.tls.put_data(full_resp)
	c.http_buf = ""
	c.close_at_msec = Time.get_ticks_msec() + 400
	http_page_served.emit()


func _process_ws_frames(c: ClientConn) -> bool:
	while c.ws_rx_buf.size() >= 2:
		var b0 := c.ws_rx_buf[0]
		var b1 := c.ws_rx_buf[1]
		var opcode := b0 & 0x0F
		var masked := (b1 & 0x80) != 0
		var payload_len := b1 & 0x7F
		var offset := 2

		if payload_len == 126:
			if c.ws_rx_buf.size() < 4:
				return true
			payload_len = (c.ws_rx_buf[2] << 8) | c.ws_rx_buf[3]
			offset = 4
		elif payload_len == 127:
			return false

		var mask_offset := offset
		if masked:
			offset += 4

		if c.ws_rx_buf.size() < offset + payload_len:
			return true

		var payload := c.ws_rx_buf.slice(offset, offset + payload_len)
		if masked:
			var mask := c.ws_rx_buf.slice(mask_offset, mask_offset + 4)
			for i in range(payload_len):
				payload[i] = payload[i] ^ mask[i % 4]

		c.ws_rx_buf = c.ws_rx_buf.slice(offset + payload_len)

		if opcode == 0x8: # Close
			return false
		elif opcode == 0x9: # Ping -> Pong
			_send_ws_frame(c, 0xA, payload)
		elif opcode == 0x1: # Text
			_handle_ws_message(c, payload.get_string_from_utf8())
	return true


func _assign_player_id() -> int:
	if GameState.game_mode != GameState.GameMode.PVP_SPLIT:
		# Single-player modes always assign P1 so reconnecting never spawns a phantom P2
		for existing in _clients:
			if existing.is_ws and existing.player_id == 1:
				existing.player_id = 0
		return 1
	var p1_taken := false
	for existing in _clients:
		if existing.is_ws and existing.player_id == 1:
			p1_taken = true
	return 2 if p1_taken else 1


func get_connected_count() -> int:
	var count := 1 if _ble_connected else 0
	for c in _clients:
		if c.is_ws and c.player_id in [1, 2]:
			count += 1
	return count


func _send_ws_frame(c: ClientConn, opcode: int, payload: PackedByteArray) -> void:
	var frame := PackedByteArray()
	frame.append(0x80 | opcode)
	var n := payload.size()
	if n < 126:
		frame.append(n)
	else:
		frame.append(126)
		frame.append((n >> 8) & 0xFF)
		frame.append(n & 0xFF)
	frame.append_array(payload)
	c.tls.put_data(frame)


func _handle_ws_message(c: ClientConn, text: String) -> void:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var d: Dictionary = parsed
	var target_sensor := _sensor_p2 if (c.player_id == 2 and _sensor_p2 != null) else _sensor

	var cmd := str(d.get("cmd", ""))
	if (d.get("calibrate", false) or cmd == "calibrate") and target_sensor != null:
		target_sensor.calibrate()
		send_camera_cmd({"cmd": "calibrate"})
		return
	if d.get("toggle_fh", false):
		GameState.manual_is_forehand = not GameState.manual_is_forehand
		GameState.forehand_mode = GameState.ForehandMode.MANUAL_LOCK
		GameState.feedback_requested.emit("切换为: " + ("正手" if GameState.manual_is_forehand else "反手"), Color(0.9, 0.9, 0.4))
		return
	if cmd == "set_hand":
		var is_left := (str(d.get("hand", "right")) == "left")
		GameState.handedness = GameState.Handedness.LEFT_HAND if is_left else GameState.Handedness.RIGHT_HAND
		send_camera_cmd({"cmd": "set_hand", "hand": "left" if is_left else "right"})
		GameState.feedback_requested.emit(GameState.t("Left Hand", "左手持拍") if is_left else GameState.t("Right Hand", "右手持拍"), Color(0.45, 0.9, 1.0))
		return
	if cmd == "set_posture":
		var is_standing := (str(d.get("posture", "seated")) == "standing")
		GameState.set_posture_mode(GameState.PostureMode.STANDING if is_standing else GameState.PostureMode.SEATED)
		if target_sensor != null:
			target_sensor.calibrate()
		send_camera_cmd({"cmd": "calibrate"})
		return

	if target_sensor != null and d.has("q"):
		var q_arr: Array = d["q"]
		var a_arr: Array = d.get("a", [0.0, 0.0, 0.0])
		var g_arr: Array = d.get("g", [0.0, 0.0, 0.0])
		if q_arr.size() >= 4:
			var q := Quaternion(float(q_arr[0]), float(q_arr[1]), float(q_arr[2]), float(q_arr[3]))
			var accel := Vector3(float(a_arr[0]), float(a_arr[1]), float(a_arr[2]))
			var gyro := Vector3(float(g_arr[0]), float(g_arr[1]), float(g_arr[2]))
			var net_kind := str(d.get("net", ""))
			var lead_sec := 0.048 if net_kind == "relay" else (0.022 if net_kind == "p2p" else 0.015)
			target_sensor.feed_remote_imu(q, accel, gyro, bool(d.get("swing", false)), float(d.get("r", 0.0)), lead_sec)


func _handle_ble_message(text: String) -> void:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var d: Dictionary = parsed
	if d.has("cam") and _sensor != null and d["cam"] is Dictionary:
		var cdict: Dictionary = d["cam"]
		var cam_pos := Vector3(float(cdict.get("x", 0.0)), float(cdict.get("y", 0.0)), float(cdict.get("z", 0.0)))
		var conf := float(cdict.get("c", 0.0))
		var src := str(cdict.get("src", "MacBook"))
		_sensor.feed_camera_pose(cam_pos, conf, src)
		return
	var cmd := str(d.get("cmd", ""))
	if cmd == "ble_connected":
		_ble_connected = true
		GameState.control_mode = GameState.ControlMode.COMPANION_BROWSER
		client_connected.emit(1)
		return
	if cmd == "ble_disconnected":
		_ble_connected = false
		_sync_control_mode_after_disconnect()
		client_disconnected.emit(1)
		return
	# Reuse same IMU & command handling as WebSocket P1
	var dummy := ClientConn.new()
	dummy.player_id = 1
	_handle_ws_message(dummy, text)


func _on_haptic_requested(kind: String, player_id: int) -> void:
	if OS.has_feature("web"):
		var web_json := JSON.stringify({"haptic": kind})
		JavaScriptBridge.eval("window.PPWebBridge && window.PPWebBridge.sendToControllers(%s)" % JSON.stringify(web_json))
		return
	var payload := JSON.stringify({"haptic": kind}).to_utf8_buffer()
	if _ble_connected and (player_id == 0 or player_id == 1) and _udp_ble.is_bound():
		_udp_ble.set_dest_address("127.0.0.1", BLE_BRIDGE_PORT)
		_udp_ble.put_packet(payload)
	for c in _clients:
		if c.is_ws and c.tls.get_status() == StreamPeerTLS.STATUS_CONNECTED:
			if player_id == 0 or c.player_id == player_id:
				_send_ws_frame(c, 0x1, payload)


func send_ble_posture(mode: GameState.PostureMode) -> void:
	if _ble_connected and _udp_ble.is_bound():
		var ble_pkt := {"p": 1 if mode == GameState.PostureMode.STANDING else 0}
		_udp_ble.set_dest_address("127.0.0.1", BLE_BRIDGE_PORT)
		_udp_ble.put_packet(JSON.stringify(ble_pkt).to_utf8_buffer())


func broadcast_hud_state(p1: int, p2: int, rally: int, p1_fh: bool, p2_fh: bool, ball_z_norm: float, incoming_p1: bool, incoming_p2: bool) -> void:
	if _ble_connected and _udp_ble.is_bound():
		var posture_i := 1 if GameState.posture_mode == GameState.PostureMode.STANDING else 0
		var ble_pkt := {"h": [p1, p2, rally, 1 if p1_fh else 0], "p": posture_i}
		_udp_ble.set_dest_address("127.0.0.1", BLE_BRIDGE_PORT)
		_udp_ble.put_packet(JSON.stringify(ble_pkt).to_utf8_buffer())
	for c in _clients:
		if not c.is_ws or c.tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
			continue
		var is_p2 := (c.player_id == 2)
		var pkt := {
			"hud": {
				"p1": p1,
				"p2": p2,
				"rally": rally,
				"fh": p2_fh if is_p2 else p1_fh,
				"ball": clampf(ball_z_norm, 0.0, 1.0),
				"incoming": incoming_p2 if is_p2 else incoming_p1,
			}
		}
		_send_ws_frame(c, 0x1, JSON.stringify(pkt).to_utf8_buffer())


func _load_html() -> void:
	var f := FileAccess.open("res://web/controller.html", FileAccess.READ)
	if f != null:
		_html_bytes = f.get_as_text().to_utf8_buffer()
	else:
		_html_bytes = "<h1>Controller HTML missing</h1>".to_utf8_buffer()


func _extract_header(req: String, header_name: String) -> String:
	for line in req.split("\r\n"):
		if line.to_lower().begins_with(header_name.to_lower() + ":"):
			return line.split(":", false, 1)[1].strip_edges()
	return ""


func _compute_ws_accept(ws_key: String) -> String:
	var combined := ws_key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	ctx.update(combined.to_utf8_buffer())
	return Marshalls.raw_to_base64(ctx.finish())


func _get_lan_ip() -> String:
	var candidates_192: Array[String] = []
	var candidates_other: Array[String] = []
	for addr in IP.get_local_addresses():
		if ":" in addr or addr.begins_with("127.") or addr.begins_with("169.254."):
			continue
		# Skip common virtual/container/Tailscale adapters (VirtualBox .56., Docker/WSL 172.17-31., CGNAT 100.64-127.)
		if addr.begins_with("192.168.56.") or addr.begins_with("100."):
			continue
		if addr.begins_with("192.168."):
			if not addr.ends_with(".1"):
				candidates_192.append(addr)
		elif addr.begins_with("10."):
			candidates_other.append(addr)
		elif addr.begins_with("172."):
			var parts := addr.split(".")
			if parts.size() >= 2 and int(parts[1]) == 16:
				candidates_other.append(addr)
	if candidates_192.size() > 0:
		return candidates_192[0]
	if candidates_other.size() > 0:
		return candidates_other[0]
	return "127.0.0.1"


const QRCodeScript = preload("res://scripts/qr_code.gd")


func _generate_qr_texture(url: String) -> ImageTexture:
	return QRCodeScript.generate_texture(url, 8)


func open_web_watch_pair() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.PPWebBridge && window.PPWebBridge.openWatchPairOverlay()")


func _process_web_bridge(delta: float) -> void:
	var raw: Variant = JavaScriptBridge.eval("window.PPWebBridge ? window.PPWebBridge.drainPackets() : ''")
	if raw is String and not raw.is_empty():
		var parsed: Variant = JSON.parse_string(raw)
		if parsed is Array:
			for item in parsed:
				if not (item is Dictionary):
					continue
				var d: Dictionary = item
				var ev_name := str(d.get("_event", ""))
				if ev_name == "page_opened":
					http_page_served.emit()
					continue
				var src := str(d.get("_src", "p1"))
				var pid := 1
				if not _web_sources.has(src):
					pid = 1 if _web_sources.is_empty() else 2
					_web_sources[src] = {"pid": pid, "last_msec": Time.get_ticks_msec()}
					GameState.control_mode = GameState.ControlMode.COMPANION_BROWSER
					client_connected.emit(pid)
				else:
					pid = int(_web_sources[src]["pid"])
					_web_sources[src]["last_msec"] = Time.get_ticks_msec()
				if d.has("_event"):
					continue
				var dummy := ClientConn.new()
				dummy.player_id = pid
				_handle_ws_message(dummy, JSON.stringify(d))

	_web_status_acc += delta
	if _web_status_acc >= 1.0:
		_web_status_acc = 0.0
		var now_ms := Time.get_ticks_msec()
		var expired: Array[String] = []
		for src in _web_sources.keys():
			if now_ms - int(_web_sources[src]["last_msec"]) > 6000:
				expired.append(src)
		for src in expired:
			var pid := int(_web_sources[src]["pid"])
			_web_sources.erase(src)
			_sync_control_mode_after_disconnect()
			client_disconnected.emit(pid)
