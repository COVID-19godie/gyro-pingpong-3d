extends Node
## 3D Tactile Card Start/Lobby screen + ultra-minimal in-game HUD (bilingual EN/ZH).

signal start_match_requested()
signal return_to_lobby_requested()
signal play_mode_selected(mode_id: String)

var _landing_panel: PanelContainer
var _land_lang_btn: Button
var _land_badge_lbl: Label
var _land_sub_lbl: Label
var _land_mode_lbl: Label
var _land_btn_mobile: Button
var _land_btn_mouse: Button
var _land_btn_trackpad: Button
var _land_btn_phone_qr: Button
var _land_btn_watch: Button
var _land_guide_lbl: Label

var _lobby_panel: PanelContainer
var _back_land_btn: Button
var _mobile_hud_bar: HBoxContainer
var _mob_calib_btn: Button
var _mob_fh_btn: Button
var _mob_swing_btn: Button
var is_mobile_direct: bool = false
var _pause_btn: Button
var _pause_panel: PanelContainer
var _pvp_score_pill: PanelContainer
var _pvp_score_label: Label

var _mode_btns: Dictionary = {}
var _diff_btns: Dictionary = {}
var _arena_btns: Dictionary = {}
var _phone_status_lbl: Label
var _selected_lan: bool = false
var _last_phone_count: int = 0

var _lang_btn: Button
var _sub_lbl: Label
var _sp_lbl: Label
var _diff_lbl: Label
var _mp_lbl: Label
var _ar_lbl: Label
var _qr_btn: Button
var _watch_btn: Button
var _cam_btn: Button
var _cfg_btn: Button
var _start_btn: Button

var _pause_title: Label
var _resume_btn: Button
var _p_qr_btn: Button
var _p_watch_btn: Button
var _p_cam_btn: Button
var _p_cfg_btn: Button
var _p_lobby_btn: Button

var _main: Node
var _vp_size: Vector2 = Vector2(1280, 720)
var _anim_t: float = 0.0
var _panel_base_offsets: Dictionary = {}


func setup(main_node: Node, hud: Node) -> void:
	_main = main_node
	_build_landing_panel(hud)
	_build_lobby_panel(hud)
	_build_ingame_minimal_hud(hud)
	GameState.language_changed.connect(func(_l): _apply_language())
	_apply_language()
	_refresh_selection_ui()
	set_in_landing(true)


func is_in_menu() -> bool:
	var in_land := _landing_panel != null and _landing_panel.visible
	var in_lob := _lobby_panel != null and _lobby_panel.visible
	return in_land or in_lob


func _process(delta: float) -> void:
	_anim_t += delta
	var vp := get_viewport()
	if vp == null:
		return
	var mpos := vp.get_mouse_position()
	var norm := Vector2.ZERO
	if _vp_size.x > 10.0 and _vp_size.y > 10.0:
		norm = Vector2(
			clampf((mpos.x / _vp_size.x - 0.5) * 2.0, -1.0, 1.0),
			clampf((mpos.y / _vp_size.y - 0.5) * 2.0, -1.0, 1.0)
		)
	var bob_y := sin(_anim_t * 1.5) * 3.5
	var parallax := Vector2(-norm.x * 5.0, -norm.y * 4.0 + bob_y)
	for panel in [_landing_panel, _lobby_panel]:
		if panel != null and panel.visible and _panel_base_offsets.has(panel):
			var base: Rect2 = _panel_base_offsets[panel]
			panel.offset_left = base.position.x + parallax.x
			panel.offset_right = base.size.x + parallax.x
			panel.offset_top = base.position.y + parallax.y
			panel.offset_bottom = base.size.y + parallax.y


func set_in_landing(in_landing: bool) -> void:
	if _landing_panel:
		_landing_panel.visible = in_landing
	if _lobby_panel:
		_lobby_panel.visible = false
	if _pause_btn:
		_pause_btn.visible = false
	if _pause_panel:
		_pause_panel.visible = false
	if _pvp_score_pill:
		_pvp_score_pill.visible = false
	if _mobile_hud_bar:
		_mobile_hud_bar.visible = false
	for n_name in ["ModePill", "WiiTopBar", "WiiMenuDrawer", "BottomHint", "TopLeft", "TopRight"]:
		var node := _main.get_node_or_null("HUD/" + n_name) as CanvasItem
		if node:
			node.visible = false
	var sb := _main.get_node_or_null("Scoreboard3D") as Node3D
	if sb:
		sb.visible = not in_landing
	GameState.is_paused = true


func set_in_lobby(in_lobby: bool) -> void:
	if _landing_panel:
		_landing_panel.visible = false
	if _lobby_panel:
		_lobby_panel.visible = in_lobby
	if _pause_btn:
		_pause_btn.visible = not in_lobby
	if _pause_panel:
		_pause_panel.visible = false
	if _pvp_score_pill:
		_pvp_score_pill.visible = (not in_lobby) and (GameState.game_mode == GameState.GameMode.PVP_SPLIT)
	if _mobile_hud_bar:
		_mobile_hud_bar.visible = (not in_lobby) and is_mobile_direct
	var sb := _main.get_node_or_null("Scoreboard3D") as Node3D
	if sb:
		sb.visible = not in_lobby

	for n_name in ["ModePill", "WiiTopBar", "WiiMenuDrawer", "BottomHint", "TopLeft", "TopRight"]:
		var node := _main.get_node_or_null("HUD/" + n_name) as CanvasItem
		if node:
			node.visible = false

	GameState.is_paused = in_lobby


func update_phone_status(connected_count: int) -> void:
	_last_phone_count = connected_count
	if _phone_status_lbl == null:
		return
	if connected_count <= 0:
		if OS.has_feature("web"):
			_phone_status_lbl.text = GameState.t(
				"Phone: Not Connected (Mouse / Phone QR ready)",
				"手机状态: 未连接 (可用鼠标控制或扫码连手机)"
			)
		else:
			_phone_status_lbl.text = GameState.t(
				"Phone: Not Connected (Mac Trackpad / Mouse ready)",
				"手机状态: 未连接 (可用Mac触控板/鼠标)"
			)
	elif connected_count == 1:
		_phone_status_lbl.text = GameState.t(
			"Phone: 1 Connected (P1)",
			"手机状态: 已连接 1 台 (P1)"
		)
	else:
		_phone_status_lbl.text = GameState.t(
			"Phone: %d Connected (P1 + P2)" % connected_count,
			"手机状态: 已连接 %d 台 (P1 + P2)" % connected_count
		)


func update_pvp_score(p1: int, p2: int) -> void:
	if _pvp_score_label:
		_pvp_score_label.text = "P1  %02d  :  %02d  P2" % [p1, p2]


func update_responsive_layout(vp_size: Vector2) -> void:
	_vp_size = vp_size
	var is_portrait := vp_size.x < vp_size.y
	var max_w := minf(680.0, maxf(300.0, vp_size.x - 24.0))
	var max_h := minf(690.0 if is_portrait else 600.0, maxf(400.0, vp_size.y - 32.0))
	for panel in [_landing_panel, _lobby_panel]:
		if panel:
			var rect := Rect2(-max_w * 0.5, -max_h * 0.5, max_w * 0.5, max_h * 0.5)
			_panel_base_offsets[panel] = rect
			panel.offset_left = rect.position.x
			panel.offset_right = rect.size.x
			panel.offset_top = rect.position.y
			panel.offset_bottom = rect.size.y
	if _pause_panel:
		var pw := minf(360.0, maxf(260.0, vp_size.x - 32.0))
		_pause_panel.offset_left = -pw * 0.5
		_pause_panel.offset_right = pw * 0.5


func _make_3d_subcard(parent: VBoxContainer, accent: Color) -> VBoxContainer:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.99, 0.996, 1.0, 0.92)
	sb.border_width_left = 4
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 4
	sb.border_color = accent
	sb.set_corner_radius_all(16)
	sb.shadow_color = Color(0.06, 0.16, 0.34, 0.12)
	sb.shadow_size = 8
	sb.shadow_offset = Vector2(0, 4)
	sb.content_margin_left = 14.0
	sb.content_margin_top = 10.0
	sb.content_margin_right = 14.0
	sb.content_margin_bottom = 12.0
	card.add_theme_stylebox_override("panel", sb)
	parent.add_child(card)

	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 8)
	card.add_child(inner)
	return inner


func _style_3d_cta(btn: Button, bg: Color, border: Color, text_color: Color = Color.WHITE) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = bg
	normal.border_width_left = 2
	normal.border_width_top = 2
	normal.border_width_right = 2
	normal.border_width_bottom = 6
	normal.border_color = border
	normal.set_corner_radius_all(16)
	normal.shadow_color = Color(border.r * 0.4, border.g * 0.4, border.b * 0.4, 0.34)
	normal.shadow_size = 10
	normal.shadow_offset = Vector2(0, 5)
	normal.content_margin_left = 16.0
	normal.content_margin_top = 10.0
	normal.content_margin_right = 16.0
	normal.content_margin_bottom = 11.0

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = bg.lightened(0.08)
	hover.border_width_bottom = 7
	hover.shadow_size = 14
	hover.shadow_offset = Vector2(0, 7)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = bg.darkened(0.08)
	pressed.border_width_top = 5
	pressed.border_width_bottom = 2
	pressed.shadow_size = 3
	pressed.shadow_offset = Vector2(0, 1)
	pressed.content_margin_top = 13.0
	pressed.content_margin_bottom = 8.0

	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_color_override("font_color", text_color)
	btn.add_theme_color_override("font_hover_color", text_color)
	btn.add_theme_color_override("font_pressed_color", text_color)


func _wire_3d_button(btn: Button) -> void:
	btn.resized.connect(func(): btn.pivot_offset = btn.size * 0.5)
	btn.mouse_entered.connect(func():
		btn.pivot_offset = btn.size * 0.5
		var tw := btn.create_tween()
		tw.tween_property(btn, "scale", Vector2(1.025, 1.025), 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	)
	btn.mouse_exited.connect(func():
		btn.pivot_offset = btn.size * 0.5
		var tw := btn.create_tween()
		tw.tween_property(btn, "scale", Vector2.ONE, 0.10).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	)
	btn.button_down.connect(func():
		btn.pivot_offset = btn.size * 0.5
		var tw := btn.create_tween()
		tw.tween_property(btn, "scale", Vector2(0.975, 0.96), 0.05)
	)
	btn.button_up.connect(func():
		btn.pivot_offset = btn.size * 0.5
		var tw := btn.create_tween()
		tw.tween_property(btn, "scale", Vector2(1.02, 1.02) if btn.is_hovered() else Vector2.ONE, 0.08)
	)


func _build_3d_hero_header(vbox: VBoxContainer, lang_btn_out: Array, font_size: int) -> void:
	var hdr := HBoxContainer.new()
	hdr.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(hdr)

	var sp := Control.new()
	sp.custom_minimum_size = Vector2(76, 0)
	hdr.add_child(sp)

	var title_box := Control.new()
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_box.custom_minimum_size = Vector2(0, font_size + 14)
	hdr.add_child(title_box)

	var shadow_lbl := Label.new()
	shadow_lbl.text = "GYRO PINGPONG 3D"
	shadow_lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	shadow_lbl.offset_left = 0
	shadow_lbl.offset_top = 4
	shadow_lbl.offset_right = 0
	shadow_lbl.offset_bottom = 4
	shadow_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	shadow_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	shadow_lbl.add_theme_font_size_override("font_size", font_size)
	shadow_lbl.add_theme_color_override("font_color", Color(0.55, 0.74, 0.95, 0.7))
	title_box.add_child(shadow_lbl)

	var main_lbl := Label.new()
	main_lbl.text = "GYRO PINGPONG 3D"
	main_lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	main_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	main_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	main_lbl.add_theme_font_size_override("font_size", font_size)
	main_lbl.add_theme_color_override("font_color", Color(0.06, 0.34, 0.78))
	title_box.add_child(main_lbl)

	var lbtn := Button.new()
	lbtn.custom_minimum_size = Vector2(76, 38)
	_wire_3d_button(lbtn)
	lbtn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		var next_lang := GameState.Language.ZH if GameState.language == GameState.Language.EN else GameState.Language.EN
		GameState.set_language(next_lang)
	)
	hdr.add_child(lbtn)
	lang_btn_out.append(lbtn)


func _build_landing_panel(hud: Node) -> void:
	_landing_panel = PanelContainer.new()
	_landing_panel.name = "WiiLandingPanel"
	_landing_panel.anchor_left = 0.5
	_landing_panel.anchor_top = 0.5
	_landing_panel.anchor_right = 0.5
	_landing_panel.anchor_bottom = 0.5
	_landing_panel.offset_left = -340.0
	_landing_panel.offset_top = -300.0
	_landing_panel.offset_right = 340.0
	_landing_panel.offset_bottom = 300.0
	hud.add_child(_landing_panel)
	hud.move_child(_landing_panel, 0)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_landing_panel.add_child(scroll)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 10)
	scroll.add_child(vbox)

	var lbtn_arr := []
	_build_3d_hero_header(vbox, lbtn_arr, 28)
	_land_lang_btn = lbtn_arr[0]

	var badge_pill := PanelContainer.new()
	var bsb := StyleBoxFlat.new()
	bsb.bg_color = Color(0.10, 0.48, 0.92, 0.14)
	bsb.border_width_left = 1
	bsb.border_width_top = 1
	bsb.border_width_right = 1
	bsb.border_width_bottom = 2
	bsb.border_color = Color(0.24, 0.62, 0.98, 0.45)
	bsb.set_corner_radius_all(12)
	bsb.content_margin_left = 12.0
	bsb.content_margin_top = 4.0
	bsb.content_margin_right = 12.0
	bsb.content_margin_bottom = 5.0
	badge_pill.add_theme_stylebox_override("panel", bsb)
	badge_pill.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vbox.add_child(badge_pill)

	_land_badge_lbl = Label.new()
	_land_badge_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_land_badge_lbl.add_theme_font_size_override("font_size", 13)
	_land_badge_lbl.add_theme_color_override("font_color", Color(0.08, 0.40, 0.80))
	badge_pill.add_child(_land_badge_lbl)

	_land_sub_lbl = Label.new()
	_land_sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_land_sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_land_sub_lbl.add_theme_font_size_override("font_size", 14)
	_land_sub_lbl.add_theme_color_override("font_color", Color(0.32, 0.42, 0.56))
	vbox.add_child(_land_sub_lbl)

	var mode_card := _make_3d_subcard(vbox, Color(0.24, 0.62, 0.98, 0.85))
	_land_mode_lbl = Label.new()
	_land_mode_lbl.add_theme_font_size_override("font_size", 16)
	_land_mode_lbl.add_theme_color_override("font_color", Color(0.08, 0.28, 0.58))
	mode_card.add_child(_land_mode_lbl)

	_land_btn_mobile = _add_land_btn(mode_card, "mobile_direct")
	_style_3d_cta(_land_btn_mobile, Color(0.14, 0.60, 0.96), Color(0.06, 0.40, 0.76), Color.WHITE)
	_land_btn_phone_qr = _add_land_btn(mode_card, "phone_qr")
	_style_3d_cta(_land_btn_phone_qr, Color(0.12, 0.70, 0.56), Color(0.05, 0.48, 0.38), Color.WHITE)
	_land_btn_mouse = _add_land_btn(mode_card, "mouse")
	_land_btn_trackpad = _add_land_btn(mode_card, "trackpad")
	_land_btn_watch = _add_land_btn(mode_card, "watch")

	var guide_card := _make_3d_subcard(vbox, Color(0.68, 0.80, 0.94, 0.9))
	_land_guide_lbl = Label.new()
	_land_guide_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_land_guide_lbl.add_theme_font_size_override("font_size", 13)
	_land_guide_lbl.add_theme_color_override("font_color", Color(0.22, 0.32, 0.46))
	guide_card.add_child(_land_guide_lbl)


func _add_land_btn(parent: VBoxContainer, mode_id: String) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 44)
	_wire_3d_button(b)
	b.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		play_mode_selected.emit(mode_id)
	)
	parent.add_child(b)
	return b


func _build_lobby_panel(hud: Node) -> void:
	_lobby_panel = PanelContainer.new()
	_lobby_panel.name = "WiiLobbyPanel"
	_lobby_panel.anchor_left = 0.5
	_lobby_panel.anchor_top = 0.5
	_lobby_panel.anchor_right = 0.5
	_lobby_panel.anchor_bottom = 0.5
	_lobby_panel.offset_left = -340.0
	_lobby_panel.offset_top = -300.0
	_lobby_panel.offset_right = 340.0
	_lobby_panel.offset_bottom = 300.0
	hud.add_child(_lobby_panel)
	hud.move_child(_lobby_panel, 1)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_lobby_panel.add_child(scroll)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 10)
	scroll.add_child(vbox)

	var lbtn_arr := []
	_build_3d_hero_header(vbox, lbtn_arr, 30)
	_lang_btn = lbtn_arr[0]

	_sub_lbl = Label.new()
	_sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub_lbl.add_theme_font_size_override("font_size", 14)
	_sub_lbl.add_theme_color_override("font_color", Color(0.32, 0.42, 0.56))
	vbox.add_child(_sub_lbl)

	# Single-player 3D subcard
	var sp_card := _make_3d_subcard(vbox, Color(0.20, 0.60, 0.98, 0.85))
	_sp_lbl = Label.new()
	_sp_lbl.add_theme_font_size_override("font_size", 16)
	_sp_lbl.add_theme_color_override("font_color", Color(0.08, 0.28, 0.58))
	sp_card.add_child(_sp_lbl)

	var sp_row := HBoxContainer.new()
	sp_row.add_theme_constant_override("separation", 8)
	sp_card.add_child(sp_row)
	_add_mode_btn(sp_row, "sp_11", "11-Point Match (VS AI)", func():
		_selected_lan = false
		GameState.game_mode = GameState.GameMode.AI_MATCH_11
	)
	_add_mode_btn(sp_row, "sp_endless", "Endless Rally", func():
		_selected_lan = false
		GameState.game_mode = GameState.GameMode.ENDLESS_RALLY
	)

	var diff_row := HBoxContainer.new()
	diff_row.add_theme_constant_override("separation", 8)
	sp_card.add_child(diff_row)
	_diff_lbl = Label.new()
	_diff_lbl.custom_minimum_size = Vector2(90, 0)
	diff_row.add_child(_diff_lbl)
	_add_diff_btn(diff_row, GameState.Difficulty.EASY, "Easy")
	_add_diff_btn(diff_row, GameState.Difficulty.NORMAL, "Normal")
	_add_diff_btn(diff_row, GameState.Difficulty.HARD, "Hard")

	# Two-player 3D subcard
	var mp_card := _make_3d_subcard(vbox, Color(0.95, 0.42, 0.52, 0.85))
	_mp_lbl = Label.new()
	_mp_lbl.add_theme_font_size_override("font_size", 16)
	_mp_lbl.add_theme_color_override("font_color", Color(0.62, 0.16, 0.28))
	mp_card.add_child(_mp_lbl)

	var mp_row := HBoxContainer.new()
	mp_row.add_theme_constant_override("separation", 8)
	mp_card.add_child(mp_row)
	_add_mode_btn(mp_row, "mp_split", "Split-Screen 2P", func():
		_selected_lan = false
		GameState.game_mode = GameState.GameMode.PVP_SPLIT
	)
	var lan_btn := Button.new()
	lan_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(lan_btn)
	lan_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_selected_lan = true
		GameState.game_mode = GameState.GameMode.PVP_SPLIT
		_refresh_selection_ui()
		_main.call("_on_lan_btn_pressed")
	)
	mp_row.add_child(lan_btn)
	_mode_btns["mp_lan"] = lan_btn

	# Arena & Devices 3D subcard
	var dev_card := _make_3d_subcard(vbox, Color(0.16, 0.72, 0.60, 0.85))
	var arena_row := HBoxContainer.new()
	arena_row.add_theme_constant_override("separation", 8)
	dev_card.add_child(arena_row)
	_ar_lbl = Label.new()
	_ar_lbl.custom_minimum_size = Vector2(68, 0)
	arena_row.add_child(_ar_lbl)
	_add_arena_btn(arena_row, GameState.ArenaTheme.WII_GYM, "Wii Gym")
	_add_arena_btn(arena_row, GameState.ArenaTheme.NEON_ARENA, "Neon Arena")
	_add_arena_btn(arena_row, GameState.ArenaTheme.ISLAND_TERRACE, "Island Deck")

	var dev_row := GridContainer.new()
	dev_row.columns = 2
	dev_row.add_theme_constant_override("h_separation", 8)
	dev_row.add_theme_constant_override("v_separation", 8)
	dev_card.add_child(dev_row)
	_qr_btn = Button.new()
	_qr_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(_qr_btn)
	_qr_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_main.call("_on_qr_connect_pressed")
	)
	dev_row.add_child(_qr_btn)

	_watch_btn = Button.new()
	_watch_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(_watch_btn)
	_watch_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_main.call("_on_watch_connect_pressed")
	)
	dev_row.add_child(_watch_btn)

	_cam_btn = Button.new()
	_cam_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(_cam_btn)
	_cam_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_main.call("_on_toggle_camera_fusion")
		_apply_language()
	)
	dev_row.add_child(_cam_btn)

	_cfg_btn = Button.new()
	_cfg_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(_cfg_btn)
	_cfg_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_main.call("_on_settings_pressed")
	)
	dev_row.add_child(_cfg_btn)

	_phone_status_lbl = Label.new()
	_phone_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_phone_status_lbl.add_theme_font_size_override("font_size", 14)
	_phone_status_lbl.add_theme_color_override("font_color", Color(0.24, 0.38, 0.54))
	vbox.add_child(_phone_status_lbl)

	_start_btn = Button.new()
	_start_btn.custom_minimum_size = Vector2(0, 52)
	_start_btn.add_theme_font_size_override("font_size", 24)
	_style_3d_cta(_start_btn, Color(0.10, 0.64, 0.96), Color(0.04, 0.40, 0.78), Color.WHITE)
	_wire_3d_button(_start_btn)
	_start_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_start")
		set_in_lobby(false)
		start_match_requested.emit()
	)
	vbox.add_child(_start_btn)

	_back_land_btn = Button.new()
	_back_land_btn.custom_minimum_size = Vector2(0, 36)
	_wire_3d_button(_back_land_btn)
	_back_land_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		set_in_landing(true)
	)
	vbox.add_child(_back_land_btn)


func _build_ingame_minimal_hud(hud: Node) -> void:
	_pause_btn = Button.new()
	_pause_btn.name = "WiiPauseBtn"
	_pause_btn.anchor_left = 1.0
	_pause_btn.anchor_right = 1.0
	_pause_btn.offset_left = -108.0
	_pause_btn.offset_top = 14.0
	_pause_btn.offset_right = -16.0
	_pause_btn.offset_bottom = 54.0
	_wire_3d_button(_pause_btn)
	_pause_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		var show := not _pause_panel.visible
		_pause_panel.visible = show
		GameState.is_paused = show
	)
	hud.add_child(_pause_btn)

	_pvp_score_pill = PanelContainer.new()
	_pvp_score_pill.name = "WiiPvPScorePill"
	_pvp_score_pill.anchor_left = 0.5
	_pvp_score_pill.anchor_right = 0.5
	_pvp_score_pill.offset_left = -140.0
	_pvp_score_pill.offset_top = 12.0
	_pvp_score_pill.offset_right = 140.0
	_pvp_score_pill.offset_bottom = 58.0
	_pvp_score_pill.visible = false
	hud.add_child(_pvp_score_pill)

	_pvp_score_label = Label.new()
	_pvp_score_label.text = "P1  00  :  00  P2"
	_pvp_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pvp_score_label.add_theme_font_size_override("font_size", 20)
	_pvp_score_pill.add_child(_pvp_score_label)

	_pause_panel = PanelContainer.new()
	_pause_panel.name = "WiiPausePanel"
	_pause_panel.anchor_left = 0.5
	_pause_panel.anchor_top = 0.5
	_pause_panel.anchor_right = 0.5
	_pause_panel.anchor_bottom = 0.5
	_pause_panel.offset_left = -170.0
	_pause_panel.offset_top = -175.0
	_pause_panel.offset_right = 170.0
	_pause_panel.offset_bottom = 175.0
	_pause_panel.visible = false
	hud.add_child(_pause_panel)
	hud.move_child(_pause_panel, 2)

	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 10)
	_pause_panel.add_child(pv)

	_pause_title = Label.new()
	_pause_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pause_title.add_theme_font_size_override("font_size", 24)
	_pause_title.add_theme_color_override("font_color", Color(0.06, 0.34, 0.78))
	pv.add_child(_pause_title)

	_resume_btn = Button.new()
	_style_3d_cta(_resume_btn, Color(0.10, 0.64, 0.96), Color(0.04, 0.40, 0.78), Color.WHITE)
	_wire_3d_button(_resume_btn)
	_resume_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_pause_panel.visible = false
		GameState.is_paused = false
	)
	pv.add_child(_resume_btn)

	_p_qr_btn = Button.new()
	_wire_3d_button(_p_qr_btn)
	_p_qr_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_pause_panel.visible = false
		_main.call("_on_qr_connect_pressed")
	)
	pv.add_child(_p_qr_btn)

	_p_watch_btn = Button.new()
	_wire_3d_button(_p_watch_btn)
	_p_watch_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_pause_panel.visible = false
		_main.call("_on_watch_connect_pressed")
	)
	pv.add_child(_p_watch_btn)

	_p_cam_btn = Button.new()
	_wire_3d_button(_p_cam_btn)
	_p_cam_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_main.call("_on_toggle_camera_fusion")
		_apply_language()
	)
	pv.add_child(_p_cam_btn)

	_p_cfg_btn = Button.new()
	_wire_3d_button(_p_cfg_btn)
	_p_cfg_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		_pause_panel.visible = false
		_main.call("_on_settings_pressed")
	)
	pv.add_child(_p_cfg_btn)

	_p_lobby_btn = Button.new()
	_wire_3d_button(_p_lobby_btn)
	_p_lobby_btn.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		set_in_lobby(true)
		return_to_lobby_requested.emit()
	)
	pv.add_child(_p_lobby_btn)

	# Mobile Portrait Quick-Action Bar (bottom of screen)
	_mobile_hud_bar = HBoxContainer.new()
	_mobile_hud_bar.name = "MobileQuickBar"
	_mobile_hud_bar.anchor_left = 0.5
	_mobile_hud_bar.anchor_right = 0.5
	_mobile_hud_bar.anchor_top = 1.0
	_mobile_hud_bar.anchor_bottom = 1.0
	_mobile_hud_bar.offset_left = -170.0
	_mobile_hud_bar.offset_right = 170.0
	_mobile_hud_bar.offset_top = -74.0
	_mobile_hud_bar.offset_bottom = -16.0
	_mobile_hud_bar.add_theme_constant_override("separation", 10)
	_mobile_hud_bar.visible = false
	hud.add_child(_mobile_hud_bar)

	_mob_calib_btn = Button.new()
	_mob_calib_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(_mob_calib_btn)
	_mob_calib_btn.pressed.connect(func():
		_main.call("_on_mobile_calibrate_pressed")
	)
	_mobile_hud_bar.add_child(_mob_calib_btn)

	_mob_fh_btn = Button.new()
	_mob_fh_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(_mob_fh_btn)
	_mob_fh_btn.pressed.connect(func():
		_main.call("_on_mobile_toggle_fh_pressed")
	)
	_mobile_hud_bar.add_child(_mob_fh_btn)

	_mob_swing_btn = Button.new()
	_mob_swing_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_3d_cta(_mob_swing_btn, Color(0.10, 0.64, 0.96), Color(0.04, 0.40, 0.78), Color.WHITE)
	_wire_3d_button(_mob_swing_btn)
	_mob_swing_btn.pressed.connect(func():
		_main.call("_on_mobile_swing_pressed")
	)
	_mobile_hud_bar.add_child(_mob_swing_btn)


func _apply_language() -> void:
	_lang_btn.text = "中文" if GameState.language == GameState.Language.EN else "EN"
	if _land_lang_btn:
		_land_lang_btn.text = _lang_btn.text
	if _land_badge_lbl:
		_land_badge_lbl.text = GameState.t("3D MOTION TABLE TENNIS", "3D 体感乒乓球 · 实时物理引擎")
	if _land_sub_lbl:
		_land_sub_lbl.text = GameState.t("Choose your device & control mode to start", "请选择你的设备与游玩方式（支持手机竖屏直接玩）")
	if _land_mode_lbl:
		_land_mode_lbl.text = GameState.t("Play Mode:", "选择游玩方式:")
	if _land_btn_mobile:
		_land_btn_mobile.text = GameState.t("Play on Phone Directly (Portrait + Gyro / Touch)", "手机直接玩（竖屏优化 + 陀螺仪 / 触屏）")
	if _land_btn_phone_qr:
		_land_btn_phone_qr.text = GameState.t("Phone QR Controller (PC Screen + Phone Racket)", "手机扫码遥控电脑玩（电脑大屏 + 手机当球拍）")
	if _land_btn_mouse:
		_land_btn_mouse.text = GameState.t("Play with PC Mouse", "电脑鼠标玩（移动瞄准 / 点击或空格挥拍）")
	if _land_btn_trackpad:
		_land_btn_trackpad.text = GameState.t("Play with Mac Trackpad (Mac Desktop App)", "电脑触控板玩（Mac 桌面版双指手势）")
	if _land_btn_watch:
		_land_btn_watch.text = GameState.t("Play with Apple Watch (Mac Desktop App)", "Apple Watch 手表控制玩（Mac 桌面版）")
	if _land_guide_lbl:
		_land_guide_lbl.text = GameState.t(
			"Controls Guide:\n- Phone Direct: Portrait view, drag & tap to swing (Note: Bilibili Toy does not support mobile gyro; use PC + Phone QR or itch.io for gyro).\n- Phone QR: Scan QR with phone browser, allow gyro, swing phone.\n- Mouse: Move to position paddle, left-click or Space to swing.\n- Mac Trackpad / Apple Watch: Available on Mac Desktop build (itch.io).",
			"操作说明:\n- 手机直接玩: 竖屏适配，单指拖动控拍+点击挥拍（注: 哔哩哔哩 Toy 暂不支持直接调用手机陀螺仪；如需陀螺仪体感请用电脑扫码遥控或前往 itch.io）。\n- 手机扫码遥控: 电脑开局后手机扫码打开手柄页，授权陀螺仪即可体感挥拍。\n- 电脑鼠标玩: 移动鼠标控制拍面，左键或空格键挥拍击球。\n- 电脑触控板 / Apple Watch: 需在 itch.io 下载 Mac 桌面版使用原生手势与蓝牙直连。"
		)
	if _back_land_btn:
		_back_land_btn.text = GameState.t("Switch Control Device", "切换设备 / 返回欢迎页")
	if _mob_calib_btn:
		_mob_calib_btn.text = GameState.t("Zero", "回正")
	if _mob_fh_btn:
		_mob_fh_btn.text = GameState.t("FH/BH", "正反手")
	if _mob_swing_btn:
		_mob_swing_btn.text = GameState.t("SWING", "挥拍")
	_sub_lbl.text = GameState.t("Choose mode, arena & devices before starting", "选择模式与球馆，调好设备后开始比赛")
	_sp_lbl.text = GameState.t("Single Player", "单人游戏")
	_diff_lbl.text = GameState.t("AI Level:", "AI 难度:")
	_mp_lbl.text = GameState.t("Two Players", "双人游戏")
	_ar_lbl.text = GameState.t("Arena:", "球馆:")

	_mode_btns["sp_11"].text = GameState.t("11-Point (VS AI)", "11分制 (VS AI)")
	_mode_btns["sp_endless"].text = GameState.t("Endless Rally", "无限对拉练习")
	_mode_btns["mp_split"].text = GameState.t("Split-Screen 2P", "同屏分屏双打")
	_mode_btns["mp_lan"].text = GameState.t("LAN Coop (2 Macs)", "双电脑局域网联机")

	_diff_btns[GameState.Difficulty.EASY].text = GameState.t("Easy", "简单")
	_diff_btns[GameState.Difficulty.NORMAL].text = GameState.t("Normal", "普通")
	_diff_btns[GameState.Difficulty.HARD].text = GameState.t("Hard", "困难")

	_arena_btns[GameState.ArenaTheme.WII_GYM].text = GameState.t("Wii Gym", "Wii 运动馆")
	_arena_btns[GameState.ArenaTheme.NEON_ARENA].text = GameState.t("Neon Arena", "电竞赛场")
	_arena_btns[GameState.ArenaTheme.ISLAND_TERRACE].text = GameState.t("Island Deck", "海岛露台")

	_qr_btn.text = GameState.t("Phone QR", "扫码连手机")
	_watch_btn.text = GameState.t("Apple Watch", "连 Apple Watch")
	_cam_btn.text = GameState.t(
		"Cam [Beta]: ON" if GameState.camera_fusion_enabled else "Cam [Beta]: OFF",
		"摄像头[测试]: 开" if GameState.camera_fusion_enabled else "摄像头[测试]: 关"
	)
	_cfg_btn.text = GameState.t("Controls", "控制设置") if OS.has_feature("web") else GameState.t("Controls & Trackpad", "控制与触控板")
	_start_btn.text = GameState.t("START MATCH", "开始比赛")

	_pause_btn.text = GameState.t("Pause", "暂停")
	_pause_title.text = GameState.t("Paused", "比赛暂停")
	_resume_btn.text = GameState.t("Resume", "继续比赛")
	_p_qr_btn.text = GameState.t("Phone QR", "扫码连手机")
	_p_watch_btn.text = GameState.t("Apple Watch", "连 Apple Watch")
	_p_cam_btn.text = GameState.t(
		"Cam [Beta]: ON" if GameState.camera_fusion_enabled else "Cam [Beta]: OFF",
		"摄像头[测试]: 开" if GameState.camera_fusion_enabled else "摄像头[测试]: 关"
	)
	_p_cfg_btn.text = GameState.t("Controls", "控制设置")
	_p_lobby_btn.text = GameState.t("Back to Lobby", "返回主大厅")

	update_phone_status(_last_phone_count)


func _add_mode_btn(parent: HBoxContainer, key: String, label: String, on_select: Callable) -> void:
	var b := Button.new()
	b.text = label
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(b)
	b.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		on_select.call()
		_refresh_selection_ui()
	)
	parent.add_child(b)
	_mode_btns[key] = b


func _add_diff_btn(parent: HBoxContainer, diff: GameState.Difficulty, label: String) -> void:
	var b := Button.new()
	b.text = label
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(b)
	b.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		GameState.difficulty = diff
		_refresh_selection_ui()
	)
	parent.add_child(b)
	_diff_btns[diff] = b


func _add_arena_btn(parent: HBoxContainer, theme: GameState.ArenaTheme, label: String) -> void:
	var b := Button.new()
	b.text = label
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wire_3d_button(b)
	b.pressed.connect(func():
		GameState.sfx_requested.emit("ui_click")
		GameState.set_arena_theme(theme)
		_refresh_selection_ui()
	)
	parent.add_child(b)
	_arena_btns[theme] = b


func _refresh_selection_ui() -> void:
	var active_mode_key := "sp_11"
	if GameState.game_mode == GameState.GameMode.ENDLESS_RALLY:
		active_mode_key = "sp_endless"
	elif GameState.game_mode == GameState.GameMode.PVP_SPLIT:
		active_mode_key = "mp_lan" if _selected_lan else "mp_split"

	for k in _mode_btns.keys():
		var b: Button = _mode_btns[k]
		b.modulate = Color(0.68, 0.88, 1.0) if k == active_mode_key else Color.WHITE

	for d in _diff_btns.keys():
		var b: Button = _diff_btns[d]
		b.modulate = Color(0.68, 0.88, 1.0) if d == GameState.difficulty else Color.WHITE

	for t in _arena_btns.keys():
		var b: Button = _arena_btns[t]
		b.modulate = Color(0.68, 0.88, 1.0) if t == GameState.arena_theme else Color.WHITE
