extends Node
## Global game state, rules, scoring, and customizable control settings.

enum GameMode {
	AI_MATCH_11,
	ENDLESS_RALLY,
	PVP_SPLIT,
}

enum Difficulty {
	EASY,
	NORMAL,
	HARD,
}

enum ControlMode {
	STANDALONE_WRIST,   # Phone standalone: ±30° -> ±75° amplified wrist mapping
	COMPANION_BROWSER,  # Mac renders + Phone browser QR WSS: 1:1 swing + pointing
	DESKTOP_MOCK,       # Mac editor/desktop testing with mouse + click/spacebar
}

enum ForehandMode {
	AUTO_BALL_SIDE,     # Auto switch by ball X side
	WRIST_ROLL,         # Switch by wrist roll tilt
	MANUAL_LOCK,        # Manual toggle / lock
}

enum Handedness {
	RIGHT_HAND,
	LEFT_HAND,
}

enum PostureMode {
	SEATED,
	STANDING,
}

enum ArenaTheme {
	WII_GYM,        # 明亮清爽 Wii 运动馆
	NEON_ARENA,     # 现代电竞赛场
	ISLAND_TERRACE, # 海岛户外露台
}

enum Language {
	EN,
	ZH,
}

signal score_changed(player_score: int, ai_score: int)
signal rally_changed(rally_count: int, best_rally: int)
signal match_finished(player_won: bool)
signal feedback_requested(text: String, color: Color)
signal hitstop_requested(duration_sec: float, shake_strength: float)
signal haptic_requested(kind: String, player_id: int) # player_id: 0=all, 1=P1, 2=P2
signal control_settings_changed()
signal arena_theme_changed(theme: ArenaTheme)
signal sfx_requested(kind: String)
signal language_changed(lang: Language)

var game_mode: GameMode = GameMode.AI_MATCH_11
var difficulty: Difficulty = Difficulty.NORMAL
var control_mode: ControlMode = ControlMode.DESKTOP_MOCK
var arena_theme: ArenaTheme = ArenaTheme.WII_GYM
var language: Language = Language.EN

# Customizable control settings (default: Seated Watch / Casual preset)
var posture_mode: PostureMode = PostureMode.SEATED
var forehand_mode: ForehandMode = ForehandMode.AUTO_BALL_SIDE
var handedness: Handedness = Handedness.RIGHT_HAND
var manual_is_forehand: bool = true
var move_assist_ratio: float = 0.88      # 0.0 = pure phone pointing, 0.88 = seated auto-follow
var pointing_sensitivity: float = 1.45   # Yaw/Pitch -> X/Y range multiplier
var swing_sensitivity: float = 1.25      # Higher = easier swing trigger
var aim_assist_strength: float = 0.45    # 0.0 = pure physics, 0.65 = strong table assist
var camera_fusion_enabled: bool = false  # [Beta] Mac/iPhone Vision body/wrist pose fusion

# Mac Trackpad 2D gesture settings
var trackpad_enabled: bool = true
var trackpad_invert_y: bool = false
var trackpad_swipe_sensitivity: float = 1.15
var trackpad_aim_sensitivity: float = 1.00

var player_score: int = 0
var ai_score: int = 0
var rally_count: int = 0
var best_rally: int = 0
var is_paused: bool = false
var is_match_over: bool = false

# Table dimensions (ITTF standard in meters)
const TABLE_LENGTH: float = 2.74
const TABLE_WIDTH: float = 1.525
const TABLE_HEIGHT: float = 0.76
const NET_HEIGHT: float = 0.1525
const BALL_RADIUS: float = 0.02

const PLAYER_END_Z: float = TABLE_LENGTH * 0.5
const AI_END_Z: float = -TABLE_LENGTH * 0.5
const HALF_WIDTH: float = TABLE_WIDTH * 0.5

const SETTINGS_PATH := "user://settings.cfg"


func _ready() -> void:
	load_settings()


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("controls", "posture_mode", posture_mode)
	cfg.set_value("controls", "forehand_mode", forehand_mode)
	cfg.set_value("controls", "handedness", handedness)
	cfg.set_value("controls", "move_assist_ratio", move_assist_ratio)
	cfg.set_value("controls", "pointing_sensitivity", pointing_sensitivity)
	cfg.set_value("controls", "swing_sensitivity", swing_sensitivity)
	cfg.set_value("controls", "aim_assist_strength", aim_assist_strength)
	cfg.set_value("controls", "camera_fusion_enabled", camera_fusion_enabled)
	cfg.set_value("visuals", "arena_theme", arena_theme)
	cfg.set_value("visuals", "language", language)
	cfg.set_value("trackpad", "enabled", trackpad_enabled)
	cfg.set_value("trackpad", "invert_y", trackpad_invert_y)
	cfg.set_value("trackpad", "swipe_sensitivity", trackpad_swipe_sensitivity)
	cfg.set_value("trackpad", "aim_sensitivity", trackpad_aim_sensitivity)
	cfg.save(SETTINGS_PATH)
	control_settings_changed.emit()


func set_arena_theme(new_theme: ArenaTheme) -> void:
	if arena_theme == new_theme:
		return
	arena_theme = new_theme
	save_settings()
	arena_theme_changed.emit(arena_theme)


func set_posture_mode(new_mode: PostureMode, emit_feedback: bool = true) -> void:
	posture_mode = new_mode
	if posture_mode == PostureMode.SEATED:
		pointing_sensitivity = 1.45
		move_assist_ratio = 0.88
		swing_sensitivity = 1.25
		if emit_feedback:
			feedback_requested.emit(t("Posture: Seated", "已切换：坐下模式"), Color(0.35, 0.85, 1.0))
	else:
		pointing_sensitivity = 1.25
		move_assist_ratio = 0.78
		swing_sensitivity = 1.15
		if emit_feedback:
			feedback_requested.emit(t("Posture: Standing", "已切换：站立模式"), Color(0.45, 0.95, 0.6))
	save_settings()


func set_language(new_lang: Language) -> void:
	if language == new_lang:
		return
	language = new_lang
	save_settings()
	language_changed.emit(language)


func t(en_text: String, zh_text: String) -> String:
	return zh_text if language == Language.ZH else en_text


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	posture_mode = int(cfg.get_value("controls", "posture_mode", posture_mode)) as PostureMode
	forehand_mode = int(cfg.get_value("controls", "forehand_mode", forehand_mode)) as ForehandMode
	handedness = int(cfg.get_value("controls", "handedness", handedness)) as Handedness
	move_assist_ratio = float(cfg.get_value("controls", "move_assist_ratio", move_assist_ratio))
	pointing_sensitivity = float(cfg.get_value("controls", "pointing_sensitivity", pointing_sensitivity))
	swing_sensitivity = float(cfg.get_value("controls", "swing_sensitivity", swing_sensitivity))
	aim_assist_strength = float(cfg.get_value("controls", "aim_assist_strength", aim_assist_strength))
	camera_fusion_enabled = bool(cfg.get_value("controls", "camera_fusion_enabled", camera_fusion_enabled))
	arena_theme = int(cfg.get_value("visuals", "arena_theme", arena_theme)) as ArenaTheme
	language = int(cfg.get_value("visuals", "language", language)) as Language
	trackpad_enabled = bool(cfg.get_value("trackpad", "enabled", trackpad_enabled))
	trackpad_invert_y = bool(cfg.get_value("trackpad", "invert_y", trackpad_invert_y))
	trackpad_swipe_sensitivity = float(cfg.get_value("trackpad", "swipe_sensitivity", trackpad_swipe_sensitivity))
	trackpad_aim_sensitivity = float(cfg.get_value("trackpad", "aim_sensitivity", trackpad_aim_sensitivity))


func reset_match() -> void:
	player_score = 0
	ai_score = 0
	rally_count = 0
	is_match_over = false
	score_changed.emit(player_score, ai_score)
	rally_changed.emit(rally_count, best_rally)


func increment_rally() -> void:
	rally_count += 1
	if rally_count > best_rally:
		best_rally = rally_count
	rally_changed.emit(rally_count, best_rally)


func award_point(to_player: bool, reason: String = "") -> void:
	if is_match_over:
		return

	if game_mode == GameMode.ENDLESS_RALLY:
		rally_count = 0
		rally_changed.emit(rally_count, best_rally)
		if not reason.is_empty():
			feedback_requested.emit(reason, Color(0.95, 0.75, 0.3))
		return

	if to_player:
		player_score += 1
		feedback_requested.emit(t("POINT! ", "得分! ") + reason, Color(0.3, 0.95, 0.55))
		sfx_requested.emit("score_win")
	else:
		ai_score += 1
		feedback_requested.emit(t("FAULT ", "失分 ") + reason, Color(0.95, 0.4, 0.4))
		sfx_requested.emit("score_lose")

	rally_count = 0
	score_changed.emit(player_score, ai_score)
	rally_changed.emit(rally_count, best_rally)

	if (player_score >= 11 or ai_score >= 11) and abs(player_score - ai_score) >= 2:
		is_match_over = true
		sfx_requested.emit("victory" if (player_score > ai_score) else "defeat")
		match_finished.emit(player_score > ai_score)


func get_ai_params() -> Dictionary:
	match difficulty:
		Difficulty.EASY:
			return {
				"move_speed": 2.4,
				"return_speed": 5.2,
				"error_margin": 0.14,
				"spin_factor": 0.25,
				"miss_chance": 0.18,
			}
		Difficulty.HARD:
			return {
				"move_speed": 5.8,
				"return_speed": 8.4,
				"error_margin": 0.03,
				"spin_factor": 0.85,
				"miss_chance": 0.03,
			}
		_:
			return {
				"move_speed": 3.8,
				"return_speed": 6.6,
				"error_margin": 0.08,
				"spin_factor": 0.55,
				"miss_chance": 0.08,
			}
