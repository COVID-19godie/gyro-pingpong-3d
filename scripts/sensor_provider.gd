class_name SensorProvider
extends Node
## Unified IMU sensor provider supporting:
## 1) Native iOS CMDeviceMotion / Android GameRotationVector plugin singleton
## 2) Godot built-in complementary filter fallback (gyro + gravity)
## 3) Companion Browser WebSocket IMU stream
## 4) Desktop Mouse/Keyboard mock for Mac editor testing

signal swing_detected(power: float, tangential_vel: Vector3)
signal calibrated()

@export var player_id: int = 1
@export var slerp_smooth: float = 18.0
@export var wrist_amplification: float = 2.5 # ±30° -> ±75°
@export var swing_accel_threshold: float = 8.5
@export var swing_gyro_threshold: float = 3.2
@export var swing_cooldown: float = 0.22

var _q_zero: Quaternion = Quaternion.IDENTITY
var _q_curr_raw: Quaternion = Quaternion.IDENTITY
var _q_filtered: Quaternion = Quaternion.IDENTITY
var _has_calibrated: bool = false

# Quaternion 1-Euro Filter state
var _one_euro_q_prev: Quaternion = Quaternion.IDENTITY
var _one_euro_dx_hat: float = 0.0
var _one_euro_init: bool = false

var _linear_accel: Vector3 = Vector3.ZERO
var _angular_vel: Vector3 = Vector3.ZERO
var _swing_cooldown_timer: float = 0.0
var _peak_accel: float = 0.0
var _is_swinging: bool = false

# Remote browser / BLE IMU state
var _remote_connected: bool = false
var _remote_last_packet_msec: int = 0
var _remote_idle_timer: float = 0.0
var _ble_rssi_smooth: float = 0.0
var _ble_rssi_zero: float = 0.0
var _has_ble_rssi: bool = false
var _depth_offset: float = 0.0
var _depth_vel: float = 0.0

# Mac Vision camera pose fusion state
var _cam_pos: Vector3 = Vector3.ZERO
var _cam_conf: float = 0.0
var _cam_last_msec: int = 0
var _cam_source: String = "MacBook"

# Native plugin singleton (optional: "GyroMotionPlugin")
var _native_plugin: Object = null

# Desktop mock state
var _mock_pitch: float = 0.0
var _mock_yaw: float = 0.0
var _mock_roll: float = 0.0

# Mac Trackpad 2D PanGesture state
var _pan_vel: Vector2 = Vector2.ZERO
var _pan_active_timer: float = 0.0


func _ready() -> void:
	if Engine.has_singleton("GyroMotionPlugin"):
		_native_plugin = Engine.get_singleton("GyroMotionPlugin")
	# Auto-detect desktop vs mobile
	if OS.has_feature("mobile"):
		GameState.control_mode = GameState.ControlMode.STANDALONE_WRIST
	else:
		GameState.control_mode = GameState.ControlMode.DESKTOP_MOCK


func _process(delta: float) -> void:
	if _swing_cooldown_timer > 0.0:
		_swing_cooldown_timer = maxf(0.0, _swing_cooldown_timer - delta)

	match GameState.control_mode:
		GameState.ControlMode.COMPANION_BROWSER:
			if _remote_connected and Time.get_ticks_msec() - _remote_last_packet_msec > 2000:
				_remote_connected = false
			elif _remote_connected:
				if _angular_vel.length() < 0.25 and _linear_accel.length() < 1.0:
					_remote_idle_timer += delta
					if _remote_idle_timer > 1.8:
						_q_zero = _q_zero.slerp(_q_curr_raw.normalized(), clampf(0.18 * delta, 0.0, 1.0)).normalized()
				else:
					_remote_idle_timer = 0.0
		GameState.ControlMode.STANDALONE_WRIST:
			_read_device_sensors(delta)
		GameState.ControlMode.DESKTOP_MOCK:
			if not _remote_connected:
				_update_desktop_mock(delta)

	if not _has_calibrated:
		calibrate()

	var q_rel: Quaternion = _q_zero.inverse() * _q_curr_raw
	q_rel = q_rel.normalized()

	# Apply wrist amplification only in standalone mode (±30° -> ±75°)
	if GameState.control_mode == GameState.ControlMode.STANDALONE_WRIST:
		q_rel = _amplify_quaternion(q_rel, wrist_amplification)

	# Quaternion 1-Euro Filter (Casiez et al.): ultra-steady at rest, zero-lag on fast swings
	if _q_filtered.dot(q_rel) < 0.0:
		q_rel = -q_rel
	if not _one_euro_init:
		_one_euro_q_prev = q_rel
		_one_euro_dx_hat = 0.0
		_one_euro_init = true

	var dt := maxf(delta, 0.0005)
	var step_angle := 2.0 * acos(clampf(absf(_one_euro_q_prev.dot(q_rel)), 0.0, 1.0))
	# Only update derivative when a new quaternion sample actually arrives (50Hz BLE vs 60/120Hz render)
	if step_angle > 0.0001:
		var raw_dx := step_angle / dt
		_one_euro_dx_hat = lerpf(_one_euro_dx_hat, raw_dx, _one_euro_alpha(2.0, dt))
		_one_euro_q_prev = q_rel

	var is_seated := (GameState.posture_mode == GameState.PostureMode.SEATED)
	var min_cutoff := 2.4 if is_seated else 2.8
	var beta := 3.2 if is_seated else 3.8
	var eff_speed := maxf(_one_euro_dx_hat, _angular_vel.length())
	var cutoff := min_cutoff + beta * eff_speed
	if _q_filtered.angle_to(q_rel) < deg_to_rad(0.8) and eff_speed < 0.22:
		cutoff = 0.8

	_q_filtered = _q_filtered.slerp(q_rel, _one_euro_alpha(cutoff, dt)).normalized()

	# Forward/backward depth estimation:
	# - When Mac Camera Vision is active: true pinhole shoulder-span Z + 50Hz IMU thrust
	# - Fallback: posture-aware BLE RSSI stance + 50Hz IMU thrust
	var accel_gain := 0.068 if is_seated else 0.045
	var stance_bias := 0.0
	if is_camera_active():
		stance_bias = clampf(_cam_pos.z, -0.35, 0.35)
	elif _has_ble_rssi and _ble_rssi_zero < -1.0:
		var rssi_weight := 0.25 if is_seated else 1.0
		var delta_rssi := _ble_rssi_smooth - _ble_rssi_zero
		if absf(delta_rssi) > 2.2:
			var effective := delta_rssi - signf(delta_rssi) * 2.2
			stance_bias = clampf(effective * 0.032, -0.24, 0.24) * rssi_weight
	var fwd_accel := -_linear_accel.z
	if absf(fwd_accel) > 1.4:
		_depth_vel += fwd_accel * accel_gain * delta
	_depth_vel *= exp(-6.5 * delta)
	_depth_offset = lerpf(_depth_offset, stance_bias, clampf(5.5 * delta, 0.0, 1.0)) + _depth_vel * delta
	_depth_offset = clampf(_depth_offset, -0.38, 0.38)

	_detect_swing()


func _one_euro_alpha(cutoff_hz: float, dt: float) -> float:
	var tau := 1.0 / (2.0 * PI * maxf(cutoff_hz, 0.001))
	return 1.0 / (1.0 + tau / maxf(dt, 0.0005))


func calibrate() -> void:
	_q_zero = _q_curr_raw.normalized()
	_q_filtered = Quaternion.IDENTITY
	_one_euro_q_prev = Quaternion.IDENTITY
	_one_euro_dx_hat = 0.0
	_one_euro_init = false
	if _has_ble_rssi:
		_ble_rssi_zero = _ble_rssi_smooth
	_depth_offset = 0.0
	_depth_vel = 0.0
	_has_calibrated = true
	calibrated.emit()


func get_paddle_orientation() -> Quaternion:
	return _q_filtered


func get_relative_euler() -> Vector3:
	return _q_filtered.get_euler()


func get_pointing_offset() -> Vector2:
	# Maps calibrated yaw (Y) -> X [-1, 1] and pitch (X) -> Y [-1, 1]
	var e := _q_filtered.get_euler()
	var sens := GameState.pointing_sensitivity
	var nx := clampf((-e.y / deg_to_rad(42.0)) * sens, -1.0, 1.0)
	var ny := clampf((e.x / deg_to_rad(32.0)) * sens, -1.0, 1.0)
	var imu_pt := Vector2(nx, ny)
	if is_camera_active():
		# Keep Watch IMU primary; fade camera contribution smoothly by pose confidence
		var conf_factor := clampf((_cam_conf - 0.40) / 0.45, 0.0, 1.0)
		var max_w := 0.20 if GameState.posture_mode == GameState.PostureMode.SEATED else 0.26
		var cam_xy := Vector2(clampf(_cam_pos.x, -1.0, 1.0), clampf(_cam_pos.y, -1.0, 1.0))
		return imu_pt.lerp(cam_xy, max_w * conf_factor)
	return imu_pt


func is_camera_active() -> bool:
	return GameState.camera_fusion_enabled and _cam_conf > 0.40 and (Time.get_ticks_msec() - _cam_last_msec) < 220


func get_camera_confidence() -> float:
	return _cam_conf if is_camera_active() else 0.0


func get_camera_source() -> String:
	return _cam_source


func feed_camera_pose(pos: Vector3, conf: float, source: String = "MacBook") -> void:
	# Prioritize iPhone Vision stream over MacBook fallback if both are running
	if source != "iPhone" and _cam_source == "iPhone" and (Time.get_ticks_msec() - _cam_last_msec) < 1000:
		return
	_cam_pos = pos
	_cam_conf = conf
	_cam_source = source
	_cam_last_msec = Time.get_ticks_msec()


func get_angular_velocity() -> Vector3:
	return _angular_vel


func get_linear_acceleration() -> Vector3:
	return _linear_accel


func is_remote_active() -> bool:
	return _remote_connected and GameState.control_mode == GameState.ControlMode.COMPANION_BROWSER


func get_depth_offset() -> float:
	return _depth_offset


func feed_remote_imu(q: Quaternion, accel: Vector3, gyro: Vector3, remote_swing: bool = false, rssi: float = 0.0, lead_sec: float = 0.0) -> void:
	var first_packet := not _remote_connected
	_remote_connected = true
	_remote_last_packet_msec = Time.get_ticks_msec()
	var q_norm := q.normalized()
	if lead_sec > 0.0 and gyro.length_squared() > 0.001:
		var ang := clampf(gyro.length() * lead_sec, 0.0, 0.35)
		var q_lead := Quaternion(gyro.normalized(), ang)
		q_norm = (q_norm * q_lead).normalized()
	_q_curr_raw = q_norm
	_linear_accel = accel
	_angular_vel = gyro
	if rssi < -1.0 and rssi > -120.0:
		if not _has_ble_rssi:
			_ble_rssi_smooth = rssi
			_ble_rssi_zero = rssi
			_has_ble_rssi = true
		else:
			_ble_rssi_smooth = lerpf(_ble_rssi_smooth, rssi, 0.08)
	if first_packet:
		calibrate()
	if remote_swing and _swing_cooldown_timer <= 0.0:
		var power := clampf(accel.length() / 22.0, 0.45, 1.4)
		_trigger_swing(power)


func _read_device_sensors(delta: float) -> void:
	if _native_plugin != null and _native_plugin.has_method("get_attitude_quaternion"):
		_q_curr_raw = _native_plugin.call("get_attitude_quaternion")
		_linear_accel = _native_plugin.call("get_linear_acceleration")
		_angular_vel = _native_plugin.call("get_angular_velocity")
		return

	# Built-in Godot fallback: complementary filter (Gyro + Gravity)
	var gyro := Input.get_gyroscope()
	var grav := Input.get_gravity()
	var accel := Input.get_accelerometer()
	_angular_vel = gyro
	_linear_accel = accel - grav

	var gyro_delta := Quaternion.from_euler(gyro * delta)
	var q_gyro := (_q_curr_raw * gyro_delta).normalized()

	if grav.length_squared() > 0.1:
		var down := grav.normalized()
		var target_up := -down
		var current_up := q_gyro * Vector3.UP
		var tilt_fix := Quaternion(current_up, target_up)
		_q_curr_raw = q_gyro.slerp(tilt_fix * q_gyro, 0.04).normalized()
	else:
		_q_curr_raw = q_gyro


func _update_desktop_mock(delta: float) -> void:
	if player_id == 2:
		var ix := Input.get_axis("ui_left", "ui_right")
		var iy := Input.get_axis("ui_down", "ui_up")
		_mock_yaw = lerpf(_mock_yaw, -ix * deg_to_rad(45.0), clampf(14.0 * delta, 0.0, 1.0))
		_mock_pitch = lerpf(_mock_pitch, iy * deg_to_rad(35.0), clampf(14.0 * delta, 0.0, 1.0))
		_q_curr_raw = Quaternion.from_euler(Vector3(_mock_pitch, _mock_yaw, 0.0))
		return

	if _pan_active_timer > 0.0:
		_pan_active_timer = maxf(0.0, _pan_active_timer - delta)
		_pan_vel = _pan_vel.lerp(Vector2.ZERO, clampf(10.0 * delta, 0.0, 1.0))
		_mock_yaw = lerpf(_mock_yaw, clampf(-_pan_vel.x * 0.14, -deg_to_rad(55.0), deg_to_rad(55.0)), clampf(22.0 * delta, 0.0, 1.0))
		_mock_pitch = lerpf(_mock_pitch, clampf(-_pan_vel.y * 0.12, -deg_to_rad(45.0), deg_to_rad(45.0)), clampf(22.0 * delta, 0.0, 1.0))
		_mock_roll = lerpf(_mock_roll, clampf(-_pan_vel.x * 0.08, -deg_to_rad(28.0), deg_to_rad(28.0)), clampf(22.0 * delta, 0.0, 1.0))
		_q_curr_raw = Quaternion.from_euler(Vector3(_mock_pitch, _mock_yaw, _mock_roll))
		_angular_vel = Vector3(clampf(-_pan_vel.y * 3.2, -8.0, 8.0), clampf(-_pan_vel.x * 3.5, -8.0, 8.0), 0.0)
		return

	var vp := get_viewport()
	if vp == null:
		return
	var mouse_pos := vp.get_mouse_position()
	var vp_size := vp.get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return

	var nx := clampf((mouse_pos.x / vp_size.x) * 2.0 - 1.0, -1.0, 1.0)
	var ny := clampf((mouse_pos.y / vp_size.y) * 2.0 - 1.0, -1.0, 1.0)

	var target_yaw := -nx * deg_to_rad(55.0)
	var target_pitch := -ny * deg_to_rad(45.0)
	var target_roll := -nx * deg_to_rad(25.0)

	_mock_yaw = lerpf(_mock_yaw, target_yaw, clampf(16.0 * delta, 0.0, 1.0))
	_mock_pitch = lerpf(_mock_pitch, target_pitch, clampf(16.0 * delta, 0.0, 1.0))
	_mock_roll = lerpf(_mock_roll, target_roll, clampf(16.0 * delta, 0.0, 1.0))

	_q_curr_raw = Quaternion.from_euler(Vector3(_mock_pitch, _mock_yaw, _mock_roll))
	_angular_vel = Vector3(-ny * 3.0, -nx * 4.0, 0.0)


func _unhandled_input(event: InputEvent) -> void:
	if GameState.control_mode != GameState.ControlMode.DESKTOP_MOCK and _remote_connected:
		return
	if player_id == 2:
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_ENTER and _swing_cooldown_timer <= 0.0:
				_trigger_swing(1.05)
		return
	if event is InputEventPanGesture and GameState.trackpad_enabled:
		var d: Vector2 = event.delta
		if GameState.trackpad_invert_y:
			d.y = -d.y
		var aim_s := GameState.trackpad_aim_sensitivity
		_pan_vel = _pan_vel.lerp(d, 0.6)
		_pan_active_timer = 0.28
		_mock_yaw = clampf(-_pan_vel.x * 0.14 * aim_s, -deg_to_rad(55.0), deg_to_rad(55.0))
		_mock_pitch = clampf(-_pan_vel.y * 0.12 * aim_s, -deg_to_rad(45.0), deg_to_rad(45.0))
		_mock_roll = clampf(-_pan_vel.x * 0.08 * aim_s, -deg_to_rad(28.0), deg_to_rad(28.0))
		_q_curr_raw = Quaternion.from_euler(Vector3(_mock_pitch, _mock_yaw, _mock_roll))
		_angular_vel = Vector3(clampf(-_pan_vel.y * 3.2 * aim_s, -8.0, 8.0), clampf(-_pan_vel.x * 3.5 * aim_s, -8.0, 8.0), 0.0)

		var pan_speed := d.length()
		var sens := maxf(0.3, GameState.trackpad_swipe_sensitivity)
		var thresh := 1.45 / sens
		if pan_speed >= thresh and _swing_cooldown_timer <= 0.0:
			var power := clampf(0.65 + (pan_speed - thresh) * 0.16, 0.65, 1.40)
			_trigger_swing(power)
		return

	if event is InputEventScreenTouch and event.pressed:
		if _swing_cooldown_timer <= 0.0:
			_trigger_swing(1.02)
	elif event is InputEventScreenDrag:
		var vp := get_viewport()
		if vp != null:
			var vp_size := vp.get_visible_rect().size
			if vp_size.x > 0.0 and vp_size.y > 0.0:
				var nx := clampf((event.position.x / vp_size.x) * 2.0 - 1.0, -1.0, 1.0)
				var ny := clampf((event.position.y / vp_size.y) * 2.0 - 1.0, -1.0, 1.0)
				_mock_yaw = -nx * deg_to_rad(52.0)
				_mock_pitch = -ny * deg_to_rad(38.0)
				_mock_roll = -nx * deg_to_rad(25.0)
				_q_curr_raw = Quaternion.from_euler(Vector3(_mock_pitch, _mock_yaw, _mock_roll))
		if event.relative.length() >= 18.0 and _swing_cooldown_timer <= 0.0:
			_trigger_swing(clampf(0.8 + event.relative.length() * 0.015, 0.8, 1.35))
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if _swing_cooldown_timer <= 0.0:
			_trigger_swing(1.0)
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_SPACE and _swing_cooldown_timer <= 0.0:
			_trigger_swing(1.15)
		elif event.keycode == KEY_C:
			calibrate()


func _detect_swing() -> void:
	if GameState.control_mode == GameState.ControlMode.DESKTOP_MOCK:
		return
	if _swing_cooldown_timer > 0.0:
		return

	var sens := maxf(0.3, GameState.swing_sensitivity)
	var accel_thresh := swing_accel_threshold / sens
	var gyro_thresh := swing_gyro_threshold / sens
	var accel_mag := _linear_accel.length()
	var gyro_mag := _angular_vel.length()

	# Rising-edge zero-latency trigger (Wii Sports / JoyShock style):
	# Fire immediately when wrist angular velocity or acceleration crosses threshold
	if gyro_mag >= gyro_thresh or accel_mag >= accel_thresh:
		var power := clampf(maxf(gyro_mag / 6.5, accel_mag / 18.0) * sqrt(sens), 0.5, 1.45)
		_trigger_swing(power)


func _trigger_swing(power: float) -> void:
	_swing_cooldown_timer = swing_cooldown
	var tangential := Vector3(_angular_vel.y * 0.45, _angular_vel.x * 0.45, 0.0)
	swing_detected.emit(power, tangential)


func _amplify_quaternion(q: Quaternion, factor: float) -> Quaternion:
	var angle := q.get_angle()
	if angle < 0.0001:
		return Quaternion.IDENTITY
	var axis := q.get_axis()
	var amplified_angle := clampf(angle * factor, -deg_to_rad(85.0), deg_to_rad(85.0))
	return Quaternion(axis, amplified_angle)
