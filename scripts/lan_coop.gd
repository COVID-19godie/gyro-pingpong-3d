class_name LanCoop
extends Node
## LAN Dual-Mac full-screen multiplayer sync over UDP:
## - Port 8445: UDP broadcast auto-discovery on local Wi-Fi
## - Port 8444: 60Hz state snapshot (Host -> Client) & P2 IMU input (Client -> Host)

enum Role { NONE, HOST, CLIENT }

signal status_changed(role: Role, msg: String)
signal host_discovered(ip: String)

const SYNC_PORT: int = 8444
const DISCOVERY_PORT: int = 8445

@export var ball_path: NodePath
@export var p1_paddle_path: NodePath
@export var p2_paddle_path: NodePath
@export var sensor_p1_path: NodePath
@export var sensor_p2_path: NodePath

var role: Role = Role.NONE

var _udp_sync: PacketPeerUDP = PacketPeerUDP.new()
var _udp_disc: PacketPeerUDP = PacketPeerUDP.new()
var _peer_ip: String = ""
var _peer_port: int = SYNC_PORT
var _broadcast_timer: float = 0.0
var _sync_timer: float = 0.0
var _discovered_ip: String = ""

var _ball: PingPongBall
var _p1_paddle: PaddleController
var _p2_paddle: PaddleController
var _sensor_p1: SensorProvider
var _sensor_p2: SensorProvider


func _ready() -> void:
	_ball = get_node_or_null(ball_path) as PingPongBall
	_p1_paddle = get_node_or_null(p1_paddle_path) as PaddleController
	_p2_paddle = get_node_or_null(p2_paddle_path) as PaddleController
	_sensor_p1 = get_node_or_null(sensor_p1_path) as SensorProvider
	_sensor_p2 = get_node_or_null(sensor_p2_path) as SensorProvider
	if _sensor_p1 != null:
		_sensor_p1.swing_detected.connect(_on_local_p1_swing)
	GameState.haptic_requested.connect(_on_haptic_requested)


func start_host() -> void:
	stop()
	role = Role.HOST
	_udp_sync.bind(SYNC_PORT, "0.0.0.0")
	_udp_disc.set_broadcast_enabled(true)
	var ip := _get_lan_ip()
	status_changed.emit(role, "已创建房间 (%s)\n等待另一台电脑加入..." % ip)


func start_client_search() -> void:
	stop()
	role = Role.CLIENT
	_udp_sync.bind(0, "0.0.0.0")
	_udp_disc.bind(DISCOVERY_PORT, "0.0.0.0")
	status_changed.emit(role, "正在局域网搜索主机...")


func connect_to_host(ip: String) -> void:
	if ip.strip_edges().is_empty():
		return
	role = Role.CLIENT
	_peer_ip = ip.strip_edges()
	_peer_port = SYNC_PORT
	_udp_sync.set_dest_address(_peer_ip, _peer_port)
	var hello := JSON.stringify({"hello": true}).to_utf8_buffer()
	_udp_sync.put_packet(hello)
	status_changed.emit(role, "已连接主机 %s (P2 全屏视角)" % _peer_ip)


func stop() -> void:
	role = Role.NONE
	_peer_ip = ""
	_discovered_ip = ""
	_udp_sync.close()
	_udp_disc.close()


func _process(delta: float) -> void:
	if role == Role.NONE:
		return

	if role == Role.HOST:
		_broadcast_timer += delta
		if _broadcast_timer >= 0.5:
			_broadcast_timer = 0.0
			_udp_disc.set_dest_address("255.255.255.255", DISCOVERY_PORT)
			_udp_disc.put_packet(("GYRO_PP_HOST:" + _get_lan_ip()).to_utf8_buffer())

		while _udp_sync.get_available_packet_count() > 0:
			var pkt := _udp_sync.get_packet().get_string_from_utf8()
			var sip := _udp_sync.get_packet_ip()
			var sport := _udp_sync.get_packet_port()
			if _peer_ip != sip or _peer_port != sport:
				_peer_ip = sip
				_peer_port = sport
				_udp_sync.set_dest_address(_peer_ip, _peer_port)
				status_changed.emit(role, "客机已连入 (%s) · 双电脑全屏对战中!" % _peer_ip)
			_handle_client_packet(pkt)

		_sync_timer += delta
		if _sync_timer >= 0.016 and not _peer_ip.is_empty():
			_sync_timer = 0.0
			_send_host_snapshot()

	elif role == Role.CLIENT:
		while _udp_disc.get_available_packet_count() > 0:
			var msg := _udp_disc.get_packet().get_string_from_utf8()
			if msg.begins_with("GYRO_PP_HOST:"):
				var hip := msg.split(":", false, 1)[1]
				if _discovered_ip != hip:
					_discovered_ip = hip
					host_discovered.emit(hip)
					if _peer_ip.is_empty():
						connect_to_host(hip)

		while _udp_sync.get_available_packet_count() > 0:
			var pkt := _udp_sync.get_packet().get_string_from_utf8()
			_handle_host_snapshot(pkt)

		_sync_timer += delta
		if _sync_timer >= 0.016 and not _peer_ip.is_empty() and _sensor_p1 != null:
			_sync_timer = 0.0
			_send_client_input(false)


func _on_local_p1_swing(_power: float, _tangential: Vector3) -> void:
	if role == Role.CLIENT and not _peer_ip.is_empty():
		_send_client_input(true)


func _on_haptic_requested(kind: String, player_id: int) -> void:
	if role == Role.HOST and not _peer_ip.is_empty() and (player_id == 0 or player_id == 2):
		var pkt := JSON.stringify({"haptic": kind}).to_utf8_buffer()
		_udp_sync.put_packet(pkt)


func _send_client_input(swing_flag: bool) -> void:
	var q := _sensor_p1.get_paddle_orientation()
	var a := _sensor_p1.get_linear_acceleration()
	var g := _sensor_p1.get_angular_velocity()
	var d := {
		"q": [q.x, q.y, q.z, q.w],
		"a": [a.x, a.y, a.z],
		"g": [g.x, g.y, g.z],
		"swing": swing_flag,
	}
	_udp_sync.put_packet(JSON.stringify(d).to_utf8_buffer())


func _handle_client_packet(text: String) -> void:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary) or _sensor_p2 == null:
		return
	var d: Dictionary = parsed
	if d.has("q"):
		var q_arr: Array = d["q"]
		var a_arr: Array = d.get("a", [0.0, 0.0, 0.0])
		var g_arr: Array = d.get("g", [0.0, 0.0, 0.0])
		if q_arr.size() >= 4:
			var q := Quaternion(float(q_arr[0]), float(q_arr[1]), float(q_arr[2]), float(q_arr[3]))
			var accel := Vector3(float(a_arr[0]), float(a_arr[1]), float(a_arr[2]))
			var gyro := Vector3(float(g_arr[0]), float(g_arr[1]), float(g_arr[2]))
			_sensor_p2.feed_remote_imu(q, accel, gyro, bool(d.get("swing", false)))


func _send_host_snapshot() -> void:
	if _ball == null or _p1_paddle == null or _p2_paddle == null:
		return
	var bp := _ball.position
	var p1p := _p1_paddle.position
	var p1q := _p1_paddle.quaternion
	var p2p := _p2_paddle.position
	var p2q := _p2_paddle.quaternion
	var d := {
		"bp": [bp.x, bp.y, bp.z],
		"p1p": [p1p.x, p1p.y, p1p.z],
		"p1q": [p1q.x, p1q.y, p1q.z, p1q.w],
		"p2p": [p2p.x, p2p.y, p2p.z],
		"p2q": [p2q.x, p2q.y, p2q.z, p2q.w],
		"sc": [GameState.player_score, GameState.ai_score, GameState.rally_count],
	}
	_udp_sync.put_packet(JSON.stringify(d).to_utf8_buffer())


func _handle_host_snapshot(text: String) -> void:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var d: Dictionary = parsed
	if d.has("haptic"):
		GameState.haptic_requested.emit(str(d["haptic"]), 1)
		return
	if d.has("bp") and _ball != null:
		_ball.is_active = false
		var bp: Array = d["bp"]
		_ball.position = Vector3(float(bp[0]), float(bp[1]), float(bp[2]))
	if d.has("p1p") and _p1_paddle != null:
		var p1p: Array = d["p1p"]
		var p1q: Array = d["p1q"]
		_p1_paddle.position = Vector3(float(p1p[0]), float(p1p[1]), float(p1p[2]))
		_p1_paddle.quaternion = Quaternion(float(p1q[0]), float(p1q[1]), float(p1q[2]), float(p1q[3]))
	if d.has("p2p") and _p2_paddle != null:
		var p2p: Array = d["p2p"]
		var p2q: Array = d["p2q"]
		_p2_paddle.position = Vector3(float(p2p[0]), float(p2p[1]), float(p2p[2]))
		_p2_paddle.quaternion = Quaternion(float(p2q[0]), float(p2q[1]), float(p2q[2]), float(p2q[3]))
	if d.has("sc"):
		var sc: Array = d["sc"]
		var s1 := int(sc[0])
		var s2 := int(sc[1])
		var rl := int(sc[2])
		if s1 != GameState.player_score or s2 != GameState.ai_score or rl != GameState.rally_count:
			GameState.player_score = s1
			GameState.ai_score = s2
			GameState.rally_count = rl
			GameState.score_changed.emit(s1, s2)


func _get_lan_ip() -> String:
	for addr in IP.get_local_addresses():
		if addr.begins_with("192.168.") or addr.begins_with("10.") or addr.begins_with("172."):
			return addr
	return "127.0.0.1"
