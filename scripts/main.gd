extends Node3D
## Main scene coordinator: auto-serve loop, hitstop/camera shake,
## diegetic 3D LED scoreboard, minimal HUD, and QR companion pairing.

const ArenaVisualsScript = preload("res://scripts/arena_visuals.gd")
const VFXManagerScript = preload("res://scripts/vfx_manager.gd")
const SoundFXScript = preload("res://scripts/sound_fx.gd")
const LobbyUIScript = preload("res://scripts/lobby_ui.gd")

@onready var ball: PingPongBall = $Ball
@onready var sensor: SensorProvider = $SensorProvider
@onready var sensor_p2: SensorProvider = $SensorProviderP2
@onready var paddle: PaddleController = $PlayerPaddle
@onready var ai: AIOpponent = $AIOpponent
@onready var camera: Camera3D = $Camera3D
@onready var companion: CompanionServer = $CompanionServer
@onready var lan_coop: LanCoop = $LanCoop
@onready var split_screen: HBoxContainer = $HUD/SplitScreen
@onready var p1_viewport: SubViewport = $HUD/SplitScreen/P1Container/P1Viewport
@onready var p2_viewport: SubViewport = $HUD/SplitScreen/P2Container/P2Viewport
@onready var p1_cam: Camera3D = $HUD/SplitScreen/P1Container/P1Viewport/P1Cam
@onready var p2_cam: Camera3D = $HUD/SplitScreen/P2Container/P2Viewport/P2Cam

# Diegetic 3D LED Scoreboard behind AI end
@onready var led_score_label: Label3D = $Scoreboard3D/ScoreLabel3D
@onready var led_rally_label: Label3D = $Scoreboard3D/RallyLabel3D

# Minimal HUD
@onready var feedback_label: Label = $HUD/FeedbackLabel
@onready var mode_label: Label = $HUD/TopLeft/ModeLabel
@onready var qr_panel: PanelContainer = $HUD/QRPanel
@onready var qr_rect: TextureRect = $HUD/QRPanel/VBox/QRTexture
@onready var qr_url_label: Label = $HUD/QRPanel/VBox/URLLabel
@onready var match_over_panel: PanelContainer = $HUD/MatchOverPanel
@onready var match_over_title: Label = $HUD/MatchOverPanel/VBox/TitleLabel

# Control Settings UI
@onready var settings_panel: PanelContainer = $HUD/SettingsPanel
@onready var fh_option: OptionButton = $HUD/SettingsPanel/VBox/FHRow/FHOption
@onready var hand_option: OptionButton = $HUD/SettingsPanel/VBox/HandRow/HandOption
@onready var move_assist_label: Label = $HUD/SettingsPanel/VBox/MoveAssistLabel
@onready var move_assist_slider: HSlider = $HUD/SettingsPanel/VBox/MoveAssistSlider
@onready var ptr_sens_label: Label = $HUD/SettingsPanel/VBox/PtrSensLabel
@onready var ptr_sens_slider: HSlider = $HUD/SettingsPanel/VBox/PtrSensSlider
@onready var swing_sens_label: Label = $HUD/SettingsPanel/VBox/SwingSensLabel
@onready var swing_sens_slider: HSlider = $HUD/SettingsPanel/VBox/SwingSensSlider
@onready var aim_assist_label: Label = $HUD/SettingsPanel/VBox/AimAssistLabel
@onready var aim_assist_slider: HSlider = $HUD/SettingsPanel/VBox/AimAssistSlider

@onready var lan_panel: PanelContainer = $HUD/LanPanel
@onready var lan_status_label: Label = $HUD/LanPanel/VBox/LanStatusLabel
@onready var lan_ip_edit: LineEdit = $HUD/LanPanel/VBox/IPRow/IPEdit

var _cam_base_pos: Vector3
var _shake_timer: float = 0.0
var _shake_strength: float = 0.0
var _hitstop_timer: float = 0.0
var _serve_delay_timer: float = 0.0
var _feedback_timer: float = 0.0
var _feedback_tween: Tween
var _lobby_hidden_for_settings: bool = false
var _web_hw_title: Label
var _web_hw_desc: Label
var _itch_btn: Button
var _settings_vbox: VBoxContainer
var _menu_drawer: PanelContainer
var _arena_btn: Button
var _lobby: Node
var _hud_sync_accum: float = 0.0
var _watch_panel: PanelContainer
var _watch_ip_label: Label
var _watch_hint_label: Label
var _watch_title_label: Label
var _watch_posture_btn: Button
var _watch_cam_btn: Button
var _watch_close_btn: Button
var _menu_orbit_t: float = 0.0


func _ready() -> void:
	var arena := ArenaVisualsScript.new()
	arena.name = "Arena"
	add_child(arena)
	var vfx := VFXManagerScript.new()
	vfx.name = "VFX"
	add_child(vfx)
	var sfx := SoundFXScript.new()
	sfx.name = "SoundFX"
	add_child(sfx)

	var sb := get_node_or_null("Scoreboard3D") as Node3D
	if sb:
		sb.position.y = 1.62
	if led_score_label:
		led_score_label.pixel_size = 0.0040
	if led_rally_label:
		led_rally_label.pixel_size = 0.0038
		led_rally_label.position.y = -0.24

	_cam_base_pos = camera.position
	p1_viewport.world_3d = get_viewport().world_3d
	p2_viewport.world_3d = get_viewport().world_3d
	p1_cam.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
	p2_cam.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
	split_screen.visible = false
	qr_panel.visible = false
	qr_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	if qr_panel.get_node_or_null("VBox/CloseQRBtn") == null:
		var qr_vbox := qr_panel.get_node_or_null("VBox")
		if qr_vbox != null:
			var close_qr := Button.new()
			close_qr.name = "CloseQRBtn"
			close_qr.text = GameState.t("Close", "关闭")
			close_qr.pressed.connect(func():
				GameState.sfx_requested.emit("ui_click")
				qr_panel.visible = false
			)
			qr_vbox.add_child(close_qr)
	match_over_panel.visible = false
	feedback_label.visible = false

	ball.rally_ended.connect(_on_rally_ended)
	GameState.score_changed.connect(_on_score_changed)
	GameState.rally_changed.connect(_on_rally_changed)
	GameState.match_finished.connect(_on_match_finished)
	GameState.feedback_requested.connect(_show_feedback)
	GameState.hitstop_requested.connect(_on_hitstop_requested)
	GameState.haptic_requested.connect(_on_haptic_requested)

	companion.server_started.connect(_on_companion_started)
	companion.http_page_served.connect(func():
		qr_url_label.text = "手机已打开网页！\n请点击手机上的「授权陀螺仪并连接」"
	)
	companion.client_connected.connect(func(pid: int):
		qr_panel.visible = false
		if _watch_panel:
			_watch_panel.visible = false
		_update_mode_label()
		if _lobby:
			_lobby.update_phone_status(companion.get_connected_count())
		_show_feedback("P%d 手机球拍已联动!" % pid, Color(0.3, 0.95, 0.55))
	)
	companion.client_disconnected.connect(func(pid: int):
		_update_mode_label()
		if _lobby:
			_lobby.update_phone_status(companion.get_connected_count())
		_show_feedback("P%d 手机球拍已断开" % pid, Color(0.95, 0.5, 0.35))
	)

	companion.start_ble_bridge()
	_update_scoreboard()
	_update_mode_label()
	_init_settings_ui()
	_setup_wii_hud()
	_lobby = LobbyUIScript.new()
	_lobby.name = "LobbyUI"
	add_child(_lobby)
	_lobby.setup(self, $HUD)
	_lobby.play_mode_selected.connect(_on_play_mode_selected)
	get_viewport().size_changed.connect(_on_viewport_resized)
	_on_viewport_resized()
	_lobby.start_match_requested.connect(func():
		if GameState.game_mode != GameState.GameMode.PVP_SPLIT:
			camera.position = Vector3(0.0, 1.48, 2.38)
			camera.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
			_cam_base_pos = camera.position
		GameState.reset_match()
		_update_split_screen()
		_update_scoreboard()
		_serve_delay_timer = 0.45
	)
	_lobby.return_to_lobby_requested.connect(func():
		ball.is_active = false
		split_screen.visible = false
		GameState.reset_match()
		_update_scoreboard()
	)
	GameState.language_changed.connect(func(_l): _apply_language())
	_apply_language()
	lan_panel.visible = false
	lan_coop.status_changed.connect(func(role: LanCoop.Role, msg: String):
		lan_status_label.text = msg
		if role != LanCoop.Role.NONE:
			GameState.game_mode = GameState.GameMode.PVP_SPLIT
			_update_split_screen()
			_update_mode_label()
			if role == LanCoop.Role.CLIENT:
				camera.position = Vector3(0.0, 1.48, -2.38)
				camera.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
			_cam_base_pos = camera.position
			else:
				camera.position = Vector3(0.0, 1.48, 2.38)
				camera.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
			_cam_base_pos = camera.position
	)
	_schedule_next_serve(0.9)


func _process(delta: float) -> void:
	# Hitstop (brief Engine time_scale freeze for Perfect smash)
	if _hitstop_timer > 0.0:
		_hitstop_timer -= delta / maxf(0.05, Engine.time_scale)
		if _hitstop_timer <= 0.0:
			Engine.time_scale = 1.0

	# Camera shake or 3D menu orbit showcase
	if _lobby != null and _lobby.has_method("is_in_menu") and _lobby.call("is_in_menu"):
		_menu_orbit_t += delta * 0.24
		var orbit_r := 2.65
		var orbit_pos := Vector3(
			sin(_menu_orbit_t) * orbit_r,
			1.42 + 0.14 * sin(_menu_orbit_t * 1.7),
			cos(_menu_orbit_t) * orbit_r
		)
		camera.position = camera.position.lerp(orbit_pos, clampf(3.0 * delta, 0.0, 1.0))
		camera.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
	elif _shake_timer > 0.0:
		_shake_timer = maxf(0.0, _shake_timer - delta)
		camera.position = _cam_base_pos + Vector3(
			randf_range(-_shake_strength, _shake_strength),
			randf_range(-_shake_strength, _shake_strength),
			0.0
		)
	else:
		camera.position = camera.position.lerp(_cam_base_pos, clampf(15.0 * delta, 0.0, 1.0))

	# Floating feedback fade
	if _feedback_timer > 0.0:
		_feedback_timer -= delta
		if _feedback_timer <= 0.0:
			feedback_label.visible = false

	# Auto-serve countdown
	if _serve_delay_timer > 0.0 and not GameState.is_paused and not GameState.is_match_over:
		_serve_delay_timer -= delta
		if _serve_delay_timer <= 0.0:
			ball.launch_serve_to_player()

	if _watch_panel != null and _watch_panel.visible:
		_update_watch_panel_lang()

	# Stream live Wii U GamePad HUD state to connected phones (~20Hz)
	if companion.get_connected_count() > 0:
		_hud_sync_accum += delta
		if _hud_sync_accum >= 0.05:
			_hud_sync_accum = 0.0
			var p2_paddle := get_node_or_null("Player2Paddle") as PaddleController
			var p2_fh := p2_paddle.is_forehand() if p2_paddle else true
			var b_norm := clampf((ball.position.z + GameState.HALF_WIDTH) / (GameState.TABLE_LENGTH + 0.4), 0.0, 1.0)
			var inc_p1 := ball.is_active and ball.velocity.z > 0.2 and ball.position.z > -0.4
			var inc_p2 := ball.is_active and ball.velocity.z < -0.2 and ball.position.z < 0.4
			companion.broadcast_hud_state(GameState.player_score, GameState.ai_score, GameState.rally_count, paddle.is_forehand(), p2_fh, b_norm, inc_p1, inc_p2)


func _schedule_next_serve(delay: float) -> void:
	_serve_delay_timer = delay


func _on_rally_ended(winner_is_player: bool, reason: String) -> void:
	GameState.award_point(winner_is_player, reason)
	if not GameState.is_match_over:
		_schedule_next_serve(0.85)


func _on_score_changed(_p: int, _a: int) -> void:
	_update_scoreboard()


func _on_rally_changed(_r: int, _b: int) -> void:
	_update_scoreboard()


func _update_scoreboard() -> void:
	if _lobby:
		_lobby.update_pvp_score(GameState.player_score, GameState.ai_score)
	if GameState.game_mode == GameState.GameMode.ENDLESS_RALLY:
		led_score_label.text = GameState.t("ENDLESS", "无限对拉")
		led_rally_label.text = GameState.t("RALLY %d  |  BEST %d" % [GameState.rally_count, GameState.best_rally], "当前 %d 连击  |  最高 %d" % [GameState.rally_count, GameState.best_rally])
	elif GameState.game_mode == GameState.GameMode.PVP_SPLIT:
		led_score_label.text = "%02d  :  %02d" % [GameState.player_score, GameState.ai_score]
		led_rally_label.text = GameState.t("P1 vs P2  |  RALLY %d" % GameState.rally_count, "P1 vs P2 双人对战  |  连击 %d" % GameState.rally_count)
	else:
		led_score_label.text = "%02d  :  %02d" % [GameState.player_score, GameState.ai_score]
		led_rally_label.text = GameState.t("YOU vs AI  |  RALLY %d" % GameState.rally_count, "玩家 vs AI  |  连击 %d" % GameState.rally_count)


func _update_mode_label() -> void:
	var mode_str := "11分制"
	if GameState.game_mode == GameState.GameMode.ENDLESS_RALLY:
		mode_str = "无限对拉"
	elif GameState.game_mode == GameState.GameMode.PVP_SPLIT:
		mode_str = "双人分屏"
	var diff_names := ["简单", "普通", "困难"]
	var ctrl_names := ["手机陀螺仪", "扫码联动中", "桌面鼠标模拟"]
	mode_label.text = "%s (%s) · %s" % [mode_str, diff_names[GameState.difficulty], ctrl_names[GameState.control_mode]]


func _update_split_screen() -> void:
	# Do not split screen when playing over LAN Dual-Mac (each Mac gets its own full screen)
	var use_split := (GameState.game_mode == GameState.GameMode.PVP_SPLIT) and (lan_coop == null or lan_coop.role == LanCoop.Role.NONE)
	split_screen.visible = use_split


func _show_feedback(text: String, color: Color) -> void:
	feedback_label.text = text
	feedback_label.modulate = color
	feedback_label.visible = true
	feedback_label.pivot_offset = feedback_label.size * 0.5
	if _feedback_tween and _feedback_tween.is_valid():
		_feedback_tween.kill()
	feedback_label.scale = Vector2(0.55, 0.55)
	_feedback_tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_feedback_tween.tween_property(feedback_label, "scale", Vector2(1.12, 1.12), 0.14)
	_feedback_tween.tween_property(feedback_label, "scale", Vector2(1.0, 1.0), 0.10)
	_feedback_timer = 0.72


func _on_hitstop_requested(duration_sec: float, shake_strength: float) -> void:
	Engine.time_scale = 0.08
	_hitstop_timer = duration_sec
	_shake_timer = 0.14
	_shake_strength = shake_strength


func _on_haptic_requested(kind: String, _player_id: int) -> void:
	if OS.has_feature("mobile"):
		match kind:
			"smash": Input.vibrate_handheld(45)
			"hit": Input.vibrate_handheld(22)
			"bounce": Input.vibrate_handheld(8)


func _on_match_finished(player_won: bool) -> void:
	match_over_panel.visible = true
	match_over_panel.move_to_front()
	match_over_title.text = GameState.t("VICTORY! %d : %d", "胜利! %d : %d") % [GameState.player_score, GameState.ai_score] if player_won else GameState.t("DEFEAT %d : %d", "惜败 %d : %d") % [GameState.player_score, GameState.ai_score]


func _on_calibrate_pressed() -> void:
	sensor.calibrate()
	if sensor_p2 != null:
		sensor_p2.calibrate()
	_show_feedback("姿态已归零!", Color(0.35, 0.85, 1.0))


func _on_pause_pressed() -> void:
	GameState.is_paused = not GameState.is_paused
	_show_feedback("已暂停" if GameState.is_paused else "继续", Color.WHITE)


func _on_switch_mode_pressed() -> void:
	GameState.game_mode = ((GameState.game_mode + 1) % 3) as GameState.GameMode
	if GameState.game_mode != GameState.GameMode.PVP_SPLIT:
		camera.position = Vector3(0.0, 1.48, 2.38)
		camera.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
		_cam_base_pos = camera.position
		companion.promote_sole_client_to_p1()
	GameState.reset_match()
	_update_split_screen()
	_update_scoreboard()
	_update_mode_label()
	_schedule_next_serve(0.7)


func _on_switch_diff_pressed() -> void:
	GameState.difficulty = ((GameState.difficulty + 1) % 3) as GameState.Difficulty
	_update_mode_label()


func _on_viewport_resized() -> void:
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	var is_portrait := vp.x < vp.y
	if camera != null:
		camera.keep_aspect = Camera3D.KEEP_WIDTH if is_portrait else Camera3D.KEEP_HEIGHT
		camera.fov = 66.0 if is_portrait else 58.0
	if _lobby != null:
		_lobby.update_responsive_layout(vp)
	var pw := minf(440.0, maxf(280.0, vp.x - 28.0))
	if qr_panel != null:
		qr_panel.offset_left = -pw * 0.5
		qr_panel.offset_right = pw * 0.5
	if settings_panel != null:
		var sw := minf(560.0, maxf(290.0, vp.x - 28.0))
		var sh := minf(660.0, maxf(320.0, vp.y - 40.0))
		settings_panel.offset_left = -sw * 0.5
		settings_panel.offset_right = sw * 0.5
		settings_panel.offset_top = -sh * 0.5
		settings_panel.offset_bottom = sh * 0.5


func _on_play_mode_selected(mode_id: String) -> void:
	match mode_id:
		"mobile_direct":
			_lobby.is_mobile_direct = true
			_lobby.set_in_lobby(true)
			if OS.has_feature("web"):
				companion.open_web_local_gyro()
		"mouse":
			_lobby.is_mobile_direct = false
			GameState.control_mode = GameState.ControlMode.DESKTOP_MOCK
			_lobby.set_in_lobby(true)
		"trackpad":
			if OS.has_feature("web"):
				companion.open_web_watch_pair()
			else:
				_lobby.is_mobile_direct = false
				GameState.trackpad_enabled = true
				GameState.control_mode = GameState.ControlMode.DESKTOP_MOCK
				_lobby.set_in_lobby(true)
		"phone_qr":
			_lobby.is_mobile_direct = false
			_lobby.set_in_lobby(true)
			_on_qr_connect_pressed()
		"watch":
			if OS.has_feature("web"):
				companion.open_web_watch_pair()
			else:
				_lobby.is_mobile_direct = false
				_lobby.set_in_lobby(true)
				_on_watch_connect_pressed()


func _on_mobile_calibrate_pressed() -> void:
	if sensor != null:
		sensor.calibrate()
		_show_feedback(GameState.t("Zeroed!", "球拍已回正!"), Color(0.4, 0.9, 1.0))


func _on_mobile_toggle_fh_pressed() -> void:
	GameState.manual_is_forehand = not GameState.manual_is_forehand
	GameState.forehand_mode = GameState.ForehandMode.MANUAL_LOCK
	_show_feedback(GameState.t("FH", "正手") if GameState.manual_is_forehand else GameState.t("BH", "反手"), Color(0.95, 0.85, 0.35))


func _on_mobile_swing_pressed() -> void:
	if sensor != null:
		sensor._trigger_swing(1.08)


func _on_qr_connect_pressed() -> void:
	if qr_panel.visible:
		qr_panel.visible = false
	else:
		companion.start_server()
		qr_panel.visible = true
		qr_panel.move_to_front()


func _on_toggle_camera_fusion() -> void:
	if OS.has_feature("web"):
		companion.open_web_watch_pair()
		return
	GameState.camera_fusion_enabled = not GameState.camera_fusion_enabled
	GameState.save_settings()
	if companion != null:
		if GameState.camera_fusion_enabled and companion.has_method("start_camera_tracker"):
			companion.start_camera_tracker()
		elif not GameState.camera_fusion_enabled and companion.has_method("stop_camera_tracker"):
			companion.stop_camera_tracker()
	_update_watch_panel_lang()
	if _lobby != null and _lobby.has_method("_apply_language"):
		_lobby.call("_apply_language")


func _on_watch_connect_pressed() -> void:
	if OS.has_feature("web"):
		companion.open_web_watch_pair()
		return
	if _watch_panel == null:
		_build_watch_panel()
	if _watch_panel.visible:
		_watch_panel.visible = false
		return
	companion.start_server()
	var lan_ip := companion._get_lan_ip()
	_watch_ip_label.text = "%s  (Port: %d)" % [lan_ip, companion.port]
	_update_watch_panel_lang()
	_watch_panel.visible = true
	_watch_panel.move_to_front()


func _build_watch_panel() -> void:
	var hud := get_node("HUD")
	_watch_panel = PanelContainer.new()
	_watch_panel.name = "WatchPanel"
	_watch_panel.anchor_left = 0.5
	_watch_panel.anchor_top = 0.5
	_watch_panel.anchor_right = 0.5
	_watch_panel.anchor_bottom = 0.5
	_watch_panel.offset_left = -230.0
	_watch_panel.offset_top = -200.0
	_watch_panel.offset_right = 230.0
	_watch_panel.offset_bottom = 200.0
	_watch_panel.visible = false
	hud.add_child(_watch_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	_watch_panel.add_child(vbox)

	_watch_title_label = Label.new()
	_watch_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_watch_title_label.add_theme_font_size_override("font_size", 24)
	_watch_title_label.add_theme_color_override("font_color", Color(0.08, 0.36, 0.78))
	vbox.add_child(_watch_title_label)

	_watch_ip_label = Label.new()
	_watch_ip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_watch_ip_label.add_theme_font_size_override("font_size", 22)
	_watch_ip_label.add_theme_color_override("font_color", Color(0.05, 0.55, 0.35))
	vbox.add_child(_watch_ip_label)

	_watch_hint_label = Label.new()
	_watch_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_watch_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_watch_hint_label.add_theme_font_size_override("font_size", 15)
	vbox.add_child(_watch_hint_label)

	_watch_posture_btn = Button.new()
	_watch_posture_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		var next_mode := GameState.PostureMode.STANDING if GameState.posture_mode == GameState.PostureMode.SEATED else GameState.PostureMode.SEATED
		GameState.set_posture_mode(next_mode)
		if companion != null and companion.has_method("send_ble_posture"):
			companion.send_ble_posture(next_mode)
		if companion != null and companion.has_method("send_camera_cmd"):
			companion.send_camera_cmd({"cmd": "calibrate"})
		_update_watch_panel_lang()
	)
	vbox.add_child(_watch_posture_btn)

	_watch_cam_btn = Button.new()
	_watch_cam_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		GameState.camera_fusion_enabled = not GameState.camera_fusion_enabled
		GameState.save_settings()
		if companion != null:
			if GameState.camera_fusion_enabled and companion.has_method("start_camera_tracker"):
				companion.start_camera_tracker()
			elif not GameState.camera_fusion_enabled and companion.has_method("stop_camera_tracker"):
				companion.stop_camera_tracker()
		_update_watch_panel_lang()
	)
	vbox.add_child(_watch_cam_btn)

	_watch_close_btn = Button.new()
	_watch_close_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_watch_panel.visible = false
	)
	vbox.add_child(_watch_close_btn)
	GameState.control_settings_changed.connect(_update_watch_panel_lang)


func _update_watch_panel_lang() -> void:
	if _watch_panel == null:
		return
	_watch_title_label.text = GameState.t("Connect Apple Watch (BLE)", "蓝牙直连 Apple Watch")
	_watch_hint_label.text = GameState.t(
		"Bluetooth BLE is broadcasting automatically!\n1. Open \"PingPong Watch\" on your Apple Watch\n2. Tap \"Connect Bluetooth\" → \"Calibrate (Zero)\"",
		"Mac 蓝牙广播已自动开启！\n1. 在手表打开「PingPong Watch」\n2. 点击「蓝牙连接 Mac」→「Calibrate」即可挥拍"
	)
	if _watch_posture_btn != null:
		if GameState.posture_mode == GameState.PostureMode.SEATED:
			_watch_posture_btn.text = GameState.t("Posture: Seated (Click to Switch)", "当前预设：坐下模式（点击切换站立）")
		else:
			_watch_posture_btn.text = GameState.t("Posture: Standing (Click to Switch)", "当前预设：站立模式（点击切换坐下）")
	if _watch_cam_btn != null:
		_watch_cam_btn.text = GameState.t(
			"Camera Fusion [Beta]: ON" if GameState.camera_fusion_enabled else "Camera Fusion [Beta]: OFF",
			"摄像头融合[测试]：已开启（点击关闭）" if GameState.camera_fusion_enabled else "摄像头融合[测试]：已关闭（点击开启）"
		)
	if _watch_ip_label != null:
		if not GameState.camera_fusion_enabled:
			_watch_ip_label.text = GameState.t("Camera: OFF", "摄像头融合：已关闭")
		elif sensor != null and sensor.is_camera_active():
			var src := sensor.get_camera_source()
			var pct := int(round(sensor.get_camera_confidence() * 100.0))
			_watch_ip_label.text = GameState.t(
				"Camera [%s]: Tracking (%d%%)" % [src, pct],
				"摄像头[%s]追踪中（%d%%）" % [src, pct]
			)
		else:
			_watch_ip_label.text = GameState.t("Camera: Waiting for body pose...", "等待摄像头识别上半身/手腕...")
	_watch_close_btn.text = GameState.t("Close", "关闭")


func _on_companion_started(url: String, qr_tex: ImageTexture) -> void:
	if OS.has_feature("web"):
		qr_url_label.text = url + GameState.t("\n(Scan with Phone → Enable Gyro → Auto Link)", "\n(手机扫码 → 授权陀螺仪 → 自动连接)")
	else:
		qr_url_label.text = url + GameState.t("\n(Scan with Phone → Trust Cert → Enable Gyro)", "\n(手机扫码 → 信任证书 → 授权陀螺仪)")
	if qr_tex != null:
		qr_rect.texture = qr_tex


func _on_restart_pressed() -> void:
	match_over_panel.visible = false
	GameState.reset_match()
	_update_scoreboard()
	_schedule_next_serve(0.7)


func _init_settings_ui() -> void:
	settings_panel.visible = false
	fh_option.clear()
	fh_option.add_item("自动按球位切换", GameState.ForehandMode.AUTO_BALL_SIDE)
	fh_option.add_item("手腕翻滚(Roll)切换", GameState.ForehandMode.WRIST_ROLL)
	fh_option.add_item("手动切换/锁死", GameState.ForehandMode.MANUAL_LOCK)
	fh_option.selected = GameState.forehand_mode

	hand_option.clear()
	hand_option.add_item("右手持拍", GameState.Handedness.RIGHT_HAND)
	hand_option.add_item("左手持拍", GameState.Handedness.LEFT_HAND)
	hand_option.selected = GameState.handedness

	move_assist_slider.value = GameState.move_assist_ratio
	ptr_sens_slider.value = GameState.pointing_sensitivity
	swing_sens_slider.value = GameState.swing_sensitivity
	aim_assist_slider.value = GameState.aim_assist_strength
	_refresh_settings_labels()

	move_assist_slider.value_changed.connect(func(v: float):
		GameState.move_assist_ratio = v
		_refresh_settings_labels()
	)
	ptr_sens_slider.value_changed.connect(func(v: float):
		GameState.pointing_sensitivity = v
		_refresh_settings_labels()
	)
	swing_sens_slider.value_changed.connect(func(v: float):
		GameState.swing_sensitivity = v
		_refresh_settings_labels()
	)
	aim_assist_slider.value_changed.connect(func(v: float):
		GameState.aim_assist_strength = v
		_refresh_settings_labels()
	)
	fh_option.item_selected.connect(func(idx: int):
		GameState.forehand_mode = idx as GameState.ForehandMode
	)
	hand_option.item_selected.connect(func(idx: int):
		GameState.handedness = idx as GameState.Handedness
	)

	# Dedicated Mac Trackpad 2D gesture settings section (on Web, guide to itch.io Mac release)
	var vbox := settings_panel.get_node("VBox") as VBoxContainer
	_settings_vbox = vbox
	vbox.add_theme_constant_override("separation", 8)
	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	settings_panel.add_child(scroll)
	vbox.reparent(scroll)
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close_btn := vbox.get_node_or_null("CloseBtn")
	if OS.has_feature("web"):
		_web_hw_title = Label.new()
		_web_hw_title.add_theme_font_size_override("font_size", 18)
		_web_hw_title.add_theme_color_override("font_color", Color(0.08, 0.36, 0.78))
		vbox.add_child(_web_hw_title)

		_web_hw_desc = Label.new()
		_web_hw_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vbox.add_child(_web_hw_desc)

		_itch_btn = Button.new()
		_itch_btn.pressed.connect(func():
			GameState.sfx_requested.emit("ui_click")
			_on_settings_close_pressed()
			companion.open_web_watch_pair()
		)
		vbox.add_child(_itch_btn)
		if close_btn != null:
			vbox.move_child(close_btn, vbox.get_child_count() - 1)
		_apply_language()
		return
	settings_panel.offset_top = -340.0
	settings_panel.offset_bottom = 340.0

	var tp_title := Label.new()
	tp_title.text = "Mac 触控板 & 摄像头融合设置"
	tp_title.add_theme_font_size_override("font_size", 18)
	tp_title.add_theme_color_override("font_color", Color(0.08, 0.36, 0.78))
	vbox.add_child(tp_title)

	var cam_enable := CheckButton.new()
	cam_enable.text = "开启摄像头人体手腕融合追踪（测试功能）"
	cam_enable.button_pressed = GameState.camera_fusion_enabled
	cam_enable.toggled.connect(func(on: bool):
		GameState.camera_fusion_enabled = on
		GameState.save_settings()
		if companion != null:
			if on and companion.has_method("start_camera_tracker"):
				companion.start_camera_tracker()
			elif not on and companion.has_method("stop_camera_tracker"):
				companion.stop_camera_tracker()
		_update_watch_panel_lang()
	)
	vbox.add_child(cam_enable)

	var tp_toggles := HBoxContainer.new()
	tp_toggles.add_theme_constant_override("separation", 12)
	vbox.add_child(tp_toggles)

	var tp_enable := CheckButton.new()
	tp_enable.text = "启用双指挥拍"
	tp_enable.button_pressed = GameState.trackpad_enabled
	tp_enable.toggled.connect(func(on: bool): GameState.trackpad_enabled = on)
	tp_toggles.add_child(tp_enable)

	var tp_invert := CheckButton.new()
	tp_invert.text = "反转纵向滑动"
	tp_invert.button_pressed = GameState.trackpad_invert_y
	tp_invert.toggled.connect(func(on: bool): GameState.trackpad_invert_y = on)
	tp_toggles.add_child(tp_invert)

	var tp_swipe_lbl := Label.new()
	tp_swipe_lbl.text = "触控板挥拍灵敏度: %.2fx" % GameState.trackpad_swipe_sensitivity
	vbox.add_child(tp_swipe_lbl)
	var tp_swipe_slider := HSlider.new()
	tp_swipe_slider.min_value = 0.5
	tp_swipe_slider.max_value = 2.2
	tp_swipe_slider.step = 0.05
	tp_swipe_slider.value = GameState.trackpad_swipe_sensitivity
	tp_swipe_slider.value_changed.connect(func(v: float):
		GameState.trackpad_swipe_sensitivity = v
		tp_swipe_lbl.text = "触控板挥拍灵敏度: %.2fx" % v
	)
	vbox.add_child(tp_swipe_slider)

	var tp_aim_lbl := Label.new()
	tp_aim_lbl.text = "触控板落点/旋转幅度: %.2fx" % GameState.trackpad_aim_sensitivity
	vbox.add_child(tp_aim_lbl)
	var tp_aim_slider := HSlider.new()
	tp_aim_slider.min_value = 0.4
	tp_aim_slider.max_value = 2.0
	tp_aim_slider.step = 0.05
	tp_aim_slider.value = GameState.trackpad_aim_sensitivity
	tp_aim_slider.value_changed.connect(func(v: float):
		GameState.trackpad_aim_sensitivity = v
		tp_aim_lbl.text = "触控板落点/旋转幅度: %.2fx" % v
	)
	vbox.add_child(tp_aim_slider)

	if close_btn:
		vbox.move_child(close_btn, vbox.get_child_count() - 1)


func _refresh_settings_labels() -> void:
	move_assist_label.text = GameState.t("Auto-Move Assist: %d%% (0%%=Manual)", "移动自动辅助: %d%% (0%%=纯手控)") % int(round(GameState.move_assist_ratio * 100.0))
	ptr_sens_label.text = GameState.t("Phone Pointing Sens: %.2fx", "手机移动灵敏度: %.2fx") % GameState.pointing_sensitivity
	swing_sens_label.text = GameState.t("Swing Trigger Sens: %.2fx", "挥拍触发灵敏度: %.2fx") % GameState.swing_sensitivity
	aim_assist_label.text = GameState.t("Table Aim Assist: %d%%", "台内落点辅助: %d%%") % int(round(GameState.aim_assist_strength * 100.0))


func _on_settings_pressed() -> void:
	settings_panel.visible = not settings_panel.visible
	var lobby_panel := _lobby.get("_lobby_panel") as Control if _lobby != null else null
	var sb := get_node_or_null("Scoreboard3D") as Node3D
	if settings_panel.visible:
		if lobby_panel != null and lobby_panel.visible:
			lobby_panel.visible = false
			_lobby_hidden_for_settings = true
		if sb:
			sb.visible = false
		settings_panel.move_to_front()
	else:
		if _lobby_hidden_for_settings and lobby_panel != null:
			lobby_panel.visible = true
			_lobby_hidden_for_settings = false
		if sb:
			sb.visible = (lobby_panel == null or not lobby_panel.visible)
	var in_lobby: bool = (lobby_panel != null and lobby_panel.visible) or _lobby_hidden_for_settings
	GameState.is_paused = settings_panel.visible or in_lobby


func _on_settings_close_pressed() -> void:
	GameState.save_settings()
	settings_panel.visible = false
	var lobby_panel := _lobby.get("_lobby_panel") as Control if _lobby != null else null
	if _lobby_hidden_for_settings and lobby_panel != null:
		lobby_panel.visible = true
		_lobby_hidden_for_settings = false
	var sb := get_node_or_null("Scoreboard3D") as Node3D
	if sb:
		sb.visible = (lobby_panel == null or not lobby_panel.visible)
	var in_lobby: bool = lobby_panel != null and lobby_panel.visible
	GameState.is_paused = in_lobby
	_show_feedback(GameState.t("Settings Saved!", "控制设置已保存!"), Color(0.35, 0.9, 1.0))


func _on_wii_preset_pressed() -> void:
	GameState.forehand_mode = GameState.ForehandMode.AUTO_BALL_SIDE
	GameState.move_assist_ratio = 0.85
	GameState.swing_sensitivity = 1.15
	GameState.aim_assist_strength = 0.45
	_sync_settings_ui()
	_show_feedback("已切换: 经典 Wii 休闲预设", Color(0.35, 0.95, 0.6))


func _on_free_preset_pressed() -> void:
	GameState.forehand_mode = GameState.ForehandMode.WRIST_ROLL
	GameState.move_assist_ratio = 0.25
	GameState.pointing_sensitivity = 1.45
	GameState.swing_sensitivity = 1.25
	GameState.aim_assist_strength = 0.35
	_sync_settings_ui()
	_show_feedback(GameState.t("Preset: Wii U Auto-Gyro", "已切换: Wii U 自动陀螺仪"), Color(0.45, 0.85, 1.0))


func _sync_settings_ui() -> void:
	fh_option.selected = GameState.forehand_mode
	hand_option.selected = GameState.handedness
	move_assist_slider.value = GameState.move_assist_ratio
	ptr_sens_slider.value = GameState.pointing_sensitivity
	swing_sens_slider.value = GameState.swing_sensitivity
	aim_assist_slider.value = GameState.aim_assist_strength
	_refresh_settings_labels()


func _setup_wii_hud() -> void:
	# Style FeedbackLabel with crisp outline & drop shadow for Wii popups
	feedback_label.add_theme_font_size_override("font_size", 42)
	feedback_label.add_theme_constant_override("outline_size", 7)
	feedback_label.add_theme_color_override("font_outline_color", Color(0.06, 0.12, 0.24, 0.92))

	# Style TopLeft mode pill with white rounded card look
	var top_left := get_node_or_null("HUD/TopLeft") as Control
	if top_left:
		var pill := PanelContainer.new()
		pill.name = "ModePill"
		pill.position = Vector2(16, 14)
		var hud := get_node("HUD")
		hud.add_child(pill)
		mode_label.reparent(pill)
		top_left.visible = false

	# Collapse TopRight clutter into sleek Wii floating bar + drawer
	var top_right := get_node_or_null("HUD/TopRight") as HBoxContainer
	if top_right == null:
		return

	var hud := get_node("HUD")
	var bar := HBoxContainer.new()
	bar.name = "WiiTopBar"
	bar.anchor_left = 1.0
	bar.anchor_right = 1.0
	bar.offset_left = -460.0
	bar.offset_top = 14.0
	bar.offset_right = -16.0
	bar.offset_bottom = 60.0
	bar.alignment = BoxContainer.ALIGNMENT_END
	bar.add_theme_constant_override("separation", 8)
	hud.add_child(bar)

	# Direct 1-click QR connect button on top bar
	var qr_btn := get_node_or_null("HUD/TopLeft/Buttons/QRBtn") as Button
	if qr_btn:
		qr_btn.reparent(bar)
		qr_btn.text = "手机扫码"
	else:
		var fallback_qr := Button.new()
		fallback_qr.text = "手机扫码"
		fallback_qr.pressed.connect(_on_qr_connect_pressed)
		bar.add_child(fallback_qr)

	_arena_btn = Button.new()
	_arena_btn.text = _arena_label(GameState.arena_theme)
	_arena_btn.pressed.connect(_on_cycle_arena_pressed)
	bar.add_child(_arena_btn)

	var menu_btn := Button.new()
	menu_btn.text = "菜单"
	menu_btn.pressed.connect(func():
		if _menu_drawer:
			_menu_drawer.visible = not _menu_drawer.visible
	)
	bar.add_child(menu_btn)

	_menu_drawer = PanelContainer.new()
	_menu_drawer.name = "WiiMenuDrawer"
	_menu_drawer.anchor_left = 1.0
	_menu_drawer.anchor_right = 1.0
	_menu_drawer.offset_left = -220.0
	_menu_drawer.offset_top = 68.0
	_menu_drawer.offset_right = -16.0
	_menu_drawer.offset_bottom = 360.0
	_menu_drawer.visible = false
	hud.add_child(_menu_drawer)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_menu_drawer.add_child(vbox)

	# Reparent all remaining TopLeft/Buttons and TopRight buttons into the drawer
	var top_left_btns := get_node_or_null("HUD/TopLeft/Buttons") as Control
	if top_left_btns:
		for child in top_left_btns.get_children():
			if child is Button:
				child.reparent(vbox)
				child.pressed.connect(func(): _menu_drawer.visible = false)

	for child in top_right.get_children():
		if child is Button:
			child.reparent(vbox)
			child.pressed.connect(func(): _menu_drawer.visible = false)
	top_right.visible = false

	# Soften BottomHint into subtle pill
	var hint := get_node_or_null("HUD/BottomHint") as Label
	if hint:
		hint.text = "Mac双指触控板滑动挥拍  |  点击/空格挥拍  |  右上角「扫码连手机」体感对战"
		hint.add_theme_font_size_override("font_size", 15)
		hint.add_theme_constant_override("outline_size", 4)
		hint.add_theme_color_override("font_outline_color", Color(0.05, 0.10, 0.18, 0.8))


func _arena_label(theme: GameState.ArenaTheme) -> String:
	match theme:
		GameState.ArenaTheme.NEON_ARENA: return "电竞赛场"
		GameState.ArenaTheme.ISLAND_TERRACE: return "海岛露台"
		_: return "Wii 运动馆"


func _on_cycle_arena_pressed() -> void:
	var next_t := ((GameState.arena_theme + 1) % 3) as GameState.ArenaTheme
	GameState.set_arena_theme(next_t)
	if _arena_btn:
		_arena_btn.text = _arena_label(next_t)
	_show_feedback(GameState.t("Arena: ", "场景: ") + _arena_label(next_t), Color(0.28, 0.88, 1.0))


func _apply_language() -> void:
	_refresh_settings_labels()
	_update_scoreboard()
	_update_watch_panel_lang()
	var vb := _settings_vbox if _settings_vbox != null else settings_panel.get_node_or_null("VBox") as VBoxContainer
	var s_title := vb.get_node_or_null("Title") as Label if vb != null else null
	if s_title:
		s_title.text = GameState.t("Controls & Trackpad Settings", "控制与触控板设置")
	var fh_lbl := vb.get_node_or_null("FHRow/Label") as Label if vb != null else null
	if fh_lbl:
		fh_lbl.text = GameState.t("FH / BH Mode", "正反手切换")
	if fh_option and fh_option.item_count >= 3:
		fh_option.set_item_text(0, GameState.t("Auto by Ball Side", "自动按球位切换"))
		fh_option.set_item_text(1, GameState.t("Wrist Roll", "手腕翻滚(Roll)切换"))
		fh_option.set_item_text(2, GameState.t("Manual Lock", "手动切换/锁死"))
	var hand_lbl := vb.get_node_or_null("HandRow/Label") as Label if vb != null else null
	if hand_lbl:
		hand_lbl.text = GameState.t("Handedness", "持拍手")
	if hand_option and hand_option.item_count >= 2:
		hand_option.set_item_text(0, GameState.t("Right Hand", "右手持拍"))
		hand_option.set_item_text(1, GameState.t("Left Hand", "左手持拍"))
	if _web_hw_title:
		_web_hw_title.text = GameState.t("Mac Hardware Features (Desktop Only)", "硬件功能（仅限 Mac 桌面版）")
	if _web_hw_desc:
		_web_hw_desc.text = GameState.t(
			"Web supports Mouse & Phone QR.\nFor Mac Trackpad, Camera & Apple Watch, download on itch.io.",
			"网页端支持鼠标与「扫码连手机」。\nMac 原生触控板手势、摄像头追踪与 Apple Watch 请前往 itch.io 下载 Mac 版。"
		)
	if _itch_btn:
		_itch_btn.text = GameState.t("Get Mac Version on itch.io", "前往 itch.io 下载 Mac 版 / 查看 IPA")
	var wii_btn := vb.get_node_or_null("PresetRow/WiiPresetBtn") as Button if vb != null else null
	if wii_btn:
		wii_btn.text = GameState.t("Wii Casual Preset", "Wii 休闲预设")
	var free_btn := vb.get_node_or_null("PresetRow/FreePresetBtn") as Button if vb != null else null
	if free_btn:
		free_btn.text = GameState.t("Wii U Auto-Gyro", "Wii U 自动陀螺仪")
	var close_btn := vb.get_node_or_null("CloseBtn") as Button if vb != null else null
	if close_btn:
		close_btn.text = GameState.t("Save & Close", "保存并关闭")
	var restart_btn := match_over_panel.get_node_or_null("VBox/RestartBtn") as Button
	if restart_btn:
		restart_btn.text = GameState.t("Play Again", "再来一局")
	var qr_title := qr_panel.get_node_or_null("VBox/Title") as Label
	if qr_title:
		qr_title.text = GameState.t("Scan QR with Phone", "手机扫码体感联动")
	var qr_close := qr_panel.get_node_or_null("VBox/CloseQRBtn") as Button
	if qr_close:
		qr_close.text = GameState.t("Close", "关闭")
	var lan_title := lan_panel.get_node_or_null("VBox/Title") as Label
	if lan_title:
		lan_title.text = GameState.t("Dual-Mac LAN Coop", "双电脑局域网联机")
	var lan_host := lan_panel.get_node_or_null("VBox/HostBtn") as Button
	if lan_host:
		lan_host.text = GameState.t("Host Match (P1)", "创建房间 (P1 主机)")
	var lan_join := lan_panel.get_node_or_null("VBox/JoinBtn") as Button
	if lan_join:
		lan_join.text = GameState.t("Auto-Discover (P2)", "自动搜索加入 (P2)")
	var lan_conn := lan_panel.get_node_or_null("VBox/IPRow/ConnectIPBtn") as Button
	if lan_conn:
		lan_conn.text = GameState.t("Connect IP", "直连 IP")
	var lan_close := lan_panel.get_node_or_null("VBox/CloseLanBtn") as Button
	if lan_close:
		lan_close.text = GameState.t("Close", "关闭")


func _on_lan_btn_pressed() -> void:
	lan_panel.visible = not lan_panel.visible
	if lan_panel.visible:
		lan_panel.move_to_front()


func _on_lan_host_pressed() -> void:
	lan_coop.start_host()
	GameState.reset_match()
	_schedule_next_serve(0.8)


func _on_lan_join_pressed() -> void:
	lan_coop.start_client_search()


func _on_lan_connect_ip_pressed() -> void:
	lan_coop.connect_to_host(lan_ip_edit.text)


func _on_lan_close_pressed() -> void:
	lan_panel.visible = false
