class_name PaddleController
extends Node3D
## Wii Sports-style 3D paddle controller supporting P1 (+Z) and P2 (-Z):
## - Adjustable auto-follow X/Y + phone pointing
## - Guaranteed net-clearing & table-landing ballistic solver steered by wrist angle, power, and timing
## - Crisp forehand/backhand color & per-player haptic feedback

@export var sensor_path: NodePath
@export var ball_path: NodePath
@export var track_speed: float = 16.0
@export var is_player_two: bool = false

const HIT_ZONE_MIN_Z: float = 0.65
const HIT_ZONE_MAX_Z: float = 2.20
const OPTIMAL_HIT_Z: float = 1.42

const PaddleVisualsScript = preload("res://scripts/paddle_visuals.gd")

var _sensor: SensorProvider
var _ball: PingPongBall
var _swing_anim_timer: float = 0.0
var _is_smashing_anim: bool = false
var _base_pos: Vector3 = Vector3(0.0, 1.02, 1.48)
var _is_forehand: bool = true
var _visuals: Node

@onready var blade_mesh: MeshInstance3D = $BladeMesh


func _ready() -> void:
	_sensor = get_node_or_null(sensor_path) as SensorProvider
	_ball = get_node_or_null(ball_path) as PingPongBall
	if _sensor != null:
		_sensor.swing_detected.connect(_on_swing_detected)
	_base_pos = Vector3(0.0, 1.02, -1.48 if is_player_two else 1.48)
	position = _base_pos

	# Hide legacy cylinder meshes and build Wii translucent rim paddle
	for child in get_children():
		if child is MeshInstance3D:
			child.visible = false
	_visuals = PaddleVisualsScript.new()
	add_child(_visuals)
	var init_col := Color(0.95, 0.28, 0.42) if is_player_two else Color(0.22, 0.78, 1.0)
	_visuals.setup(self, init_col)


func _process(delta: float) -> void:
	if is_player_two:
		var active := GameState.game_mode == GameState.GameMode.PVP_SPLIT
		visible = active
		if not active:
			return
	if GameState.is_paused or _ball == null or _sensor == null:
		return

	var z_sign := -1.0 if is_player_two else 1.0
	var ptr := _sensor.get_pointing_offset()
	# P2 faces +Z, so left/right pointing X is mirrored in world space
	var manual_x := ptr.x * 0.98 * z_sign
	var manual_y := clampf(1.02 + ptr.y * 0.34, 0.76, 1.42)

	var auto_x := 0.0
	var auto_y := 1.02
	var ball_coming := (_ball.velocity.z < 0.0) if is_player_two else (_ball.velocity.z > 0.0)
	if _ball.is_active and ball_coming:
		auto_x = clampf(_ball.position.x, -0.95, 0.95)
		auto_y = clampf(_ball.position.y, 0.78, 1.38)
	elif _ball.is_active:
		auto_x = clampf(_ball.position.x * 0.45, -0.55, 0.55)

	var assist := clampf(GameState.move_assist_ratio, 0.0, 0.9)
	if GameState.control_mode == GameState.ControlMode.DESKTOP_MOCK and not _sensor.is_remote_active():
		assist = maxf(assist, 0.65)
	elif _sensor.is_camera_active():
		# Gently soften assist when camera is tracking, without killing auto-follow
		assist = minf(assist, 0.68)
	var target_x := lerpf(manual_x, auto_x, assist)
	var target_y := lerpf(manual_y, auto_y, assist)

	var hand_sign := 1.0 if GameState.handedness == GameState.Handedness.RIGHT_HAND else -1.0
	match GameState.forehand_mode:
		GameState.ForehandMode.AUTO_BALL_SIDE:
			_is_forehand = ((target_x * z_sign) * hand_sign) >= -0.05
		GameState.ForehandMode.WRIST_ROLL:
			var roll := _sensor.get_relative_euler().z
			_is_forehand = (roll * hand_sign) <= deg_to_rad(14.0)
		GameState.ForehandMode.MANUAL_LOCK:
			_is_forehand = GameState.manual_is_forehand

	_update_paddle_color()

	var side_roll := deg_to_rad(-32.0 * hand_sign) if _is_forehand else deg_to_rad(32.0 * hand_sign)
	var swing_z_offset := 0.0
	var swing_y_offset := 0.0
	var swing_pitch := 0.0
	var swing_yaw := 0.0
	if _swing_anim_timer > 0.0:
		_swing_anim_timer = maxf(0.0, _swing_anim_timer - delta)
		var phase := sin((_swing_anim_timer / 0.16) * PI)
		if _is_smashing_anim:
			swing_z_offset = -phase * 0.28 * z_sign
			swing_y_offset = -phase * 0.05
			swing_pitch = deg_to_rad(-34.0) * phase
			swing_yaw = deg_to_rad(32.0 * hand_sign) * phase * (1.0 if _is_forehand else -1.0)
		else:
			swing_z_offset = -phase * 0.20 * z_sign
			swing_pitch = deg_to_rad(-18.0) * phase
			swing_yaw = deg_to_rad(28.0 * hand_sign) * phase * (1.0 if _is_forehand else -1.0)

	# Offset Y by -0.135 so handle grip is at wrist while blade center meets target_y
	var depth_z := _sensor.get_depth_offset()
	var raw_z := _base_pos.z - depth_z * z_sign + swing_z_offset
	var target_z := clampf(raw_z, 0.88, 1.92) if z_sign > 0.0 else clampf(raw_z, -1.92, -0.88)
	var target_pos := Vector3(target_x, target_y - 0.135 + swing_y_offset, target_z)
	position = position.lerp(target_pos, clampf(track_speed * delta, 0.0, 1.0))

	# Clamp wrist pitch/roll so the blade always stays above the handle and never flips upside-down
	var we := _sensor.get_paddle_orientation().get_euler()
	var safe_pitch := clampf(we.x, deg_to_rad(-28.0), deg_to_rad(25.0))
	var safe_yaw := clampf(we.y, deg_to_rad(-55.0), deg_to_rad(55.0))
	var safe_roll := clampf(we.z, deg_to_rad(-35.0), deg_to_rad(35.0))
	var q_wrist := Quaternion.from_euler(Vector3(safe_pitch, safe_yaw, safe_roll))
	var q_face := Quaternion.from_euler(Vector3(0.0, PI if is_player_two else 0.0, 0.0))
	var q_base := Quaternion.from_euler(Vector3(deg_to_rad(-8.0) + swing_pitch, swing_yaw, side_roll))
	quaternion = q_face * q_base * q_wrist


func _update_paddle_color() -> void:
	if _visuals:
		if is_player_two:
			_visuals.set_tint(Color(0.95, 0.28, 0.42) if _is_forehand else Color(0.75, 0.35, 0.95))
		else:
			_visuals.set_tint(Color(0.22, 0.78, 1.0) if _is_forehand else Color(1.0, 0.56, 0.18))


func is_forehand() -> bool:
	return _is_forehand


func _on_swing_detected(power: float, tangential_vel: Vector3) -> void:
	if is_player_two and GameState.game_mode != GameState.GameMode.PVP_SPLIT:
		return
	if GameState.is_paused or GameState.is_match_over or _ball == null:
		return

	_swing_anim_timer = 0.16

	var my_hitter := "ai" if is_player_two else "player"
	if not _ball.is_active or _ball.last_hitter == my_hitter:
		return

	# Check hit zone along my half's Z axis (with Time-Warp forgiveness for remote phone/web latency)
	var z_sign := -1.0 if is_player_two else 1.0
	var local_bz := _ball.position.z * z_sign
	var warp_margin := 0.24 if GameState.control_mode == GameState.ControlMode.COMPANION_BROWSER else 0.0
	var past_bz := (_ball.position.z - _ball.velocity.z * 0.045) * z_sign
	var cur_ok := (local_bz >= HIT_ZONE_MIN_Z - warp_margin and local_bz <= HIT_ZONE_MAX_Z + warp_margin)
	var past_ok := (warp_margin > 0.0 and past_bz >= HIT_ZONE_MIN_Z - warp_margin and past_bz <= HIT_ZONE_MAX_Z + warp_margin)
	if not cur_ok and not past_ok:
		return

	var timing_label := "Good"
	var timing_color := Color(0.5, 0.9, 1.0)
	var timing_x_bias := 0.0
	var is_perfect := false

	var dz := local_bz - OPTIMAL_HIT_Z
	if absf(dz) <= 0.18:
		timing_label = "Perfect!"
		timing_color = Color(1.0, 0.85, 0.2)
		is_perfect = true
	elif dz < -0.18:
		timing_label = "Early"
		timing_color = Color(0.45, 0.85, 1.0)
		timing_x_bias = -0.18
	else:
		timing_label = "Late"
		timing_color = Color(1.0, 0.6, 0.35)
		timing_x_bias = 0.18

	var euler := _sensor.get_relative_euler()
	var aim_x := clampf((-euler.y * 0.95 + timing_x_bias) * z_sign, -GameState.HALF_WIDTH + 0.12, GameState.HALF_WIDTH - 0.12)

	var depth_norm := clampf(0.45 + (power - 0.75) * 0.45 - euler.x * 0.25, 0.2, 0.94)
	var opp_end_z := GameState.PLAYER_END_Z if is_player_two else GameState.AI_END_Z
	var target_z := lerpf(0.35 * z_sign * -1.0, opp_end_z - 0.14 * (-z_sign), depth_norm)

	var is_smash := (is_perfect and power >= 0.95) or (_ball.position.y > GameState.TABLE_HEIGHT + GameState.NET_HEIGHT + 0.13 and power >= 0.88)
	_is_smashing_anim = is_smash

	var flight_t := clampf(0.54 - power * 0.15 - (0.04 if is_perfect else 0.0), 0.31, 0.58)
	if is_smash:
		flight_t = clampf(0.30 - (power - 0.85) * 0.14, 0.21, 0.28)

	var spin_dir := -1.0 if is_player_two else 1.0
	var pitch_spin := (-tangential_vel.y * 36.0 - (34.0 if is_smash else (18.0 if is_perfect else 8.0))) * spin_dir
	var side_spin := tangential_vel.x * 22.0
	var new_spin := Vector3(clampf(pitch_spin, -48.0, 30.0), side_spin, 0.0)

	var target_pos := Vector3(aim_x, GameState.TABLE_HEIGHT + GameState.BALL_RADIUS, target_z)
	var launch_vel := _solve_wii_trajectory(_ball.position, target_pos, flight_t, new_spin, is_smash)

	_ball.hit_by(my_hitter, launch_vel, new_spin)
	GameState.increment_rally()
	if _visuals:
		_visuals.trigger_hit_flash(Color(1.0, 0.95, 0.55) if is_perfect else Color(0.85, 0.96, 1.0))

	var pid := 2 if is_player_two else 1
	var p_tag := ("P2 " if is_player_two else "P1 ") if GameState.game_mode == GameState.GameMode.PVP_SPLIT else ""
	var fh_prefix := p_tag + (GameState.t("FH ", "正手 ") if _is_forehand else GameState.t("BH ", "反手 "))
	if is_smash:
		GameState.haptic_requested.emit("smash", pid)
		GameState.hitstop_requested.emit(0.04, 0.035)
		GameState.feedback_requested.emit(fh_prefix + timing_label + GameState.t(" SMASH!", " 扣杀!"), timing_color)
	else:
		GameState.haptic_requested.emit("hit", pid)
		var spin_tag := GameState.t(" Topspin", " 上旋") if absf(new_spin.x) > 20.0 else ""
		GameState.feedback_requested.emit(fh_prefix + timing_label + spin_tag, timing_color)


func _solve_wii_trajectory(start_pos: Vector3, target_pos: Vector3, flight_t: float, spin: Vector3, is_smash: bool = false) -> Vector3:
	var g := _ball.gravity
	var v := Vector3(
		(target_pos.x - start_pos.x) / flight_t,
		(target_pos.y - start_pos.y + 0.5 * g * flight_t * flight_t) / flight_t,
		(target_pos.z - start_pos.z) / flight_t
	)

	for _iter in range(2):
		var sim := _simulate_flight(start_pos, v, spin, flight_t)
		var err: Vector3 = target_pos - sim["end_pos"]
		v += err / flight_t

	var net_check := _simulate_flight(start_pos, v, spin, flight_t)
	var clearance := 0.025 if is_smash else 0.075
	var min_net_y := GameState.TABLE_HEIGHT + GameState.NET_HEIGHT + GameState.BALL_RADIUS + clearance
	var net_y: float = net_check["net_y"]
	if net_y < min_net_y:
		var lift: float = (min_net_y - net_y) / (flight_t * 0.45)
		v.y += lift

	return v


func _simulate_flight(start_pos: Vector3, v0: Vector3, spin: Vector3, total_t: float) -> Dictionary:
	var p := start_pos
	var v := v0
	var steps := 18
	var dt := total_t / float(steps)
	var net_y := 99.0
	for i in range(steps):
		var prev_z := p.z
		var speed := v.length()
		var accel := Vector3(0.0, -_ball.gravity, 0.0)
		accel += -_ball.air_drag * speed * v
		accel += _ball.magnus_coeff * spin.cross(v)
		v += accel * dt
		p += v * dt
		if (prev_z > 0.0 and p.z <= 0.0) or (prev_z < 0.0 and p.z >= 0.0):
			net_y = p.y
	return {"end_pos": p, "net_y": net_y}
