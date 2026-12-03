class_name AIOpponent
extends Node3D
## AI opponent paddle that tracks incoming shots and returns them
## according to current difficulty and game mode.

@export var ball_path: NodePath

const PaddleVisualsScript = preload("res://scripts/paddle_visuals.gd")

var _ball: PingPongBall
var _base_pos: Vector3 = Vector3(0.0, 1.02, -1.52)
var _hit_cooldown: float = 0.0
var _swing_timer: float = 0.0
var _visuals: Node


func _ready() -> void:
	_ball = get_node(ball_path) as PingPongBall
	position = _base_pos
	for child in get_children():
		if child is MeshInstance3D:
			child.visible = false
	_visuals = PaddleVisualsScript.new()
	add_child(_visuals)
	_visuals.setup(self, Color(0.95, 0.30, 0.34))


func _process(delta: float) -> void:
	var active := GameState.game_mode != GameState.GameMode.PVP_SPLIT
	visible = active
	if not active or GameState.is_paused or _ball == null:
		return

	if _hit_cooldown > 0.0:
		_hit_cooldown = maxf(0.0, _hit_cooldown - delta)
	if _swing_timer > 0.0:
		_swing_timer = maxf(0.0, _swing_timer - delta)

	var params := GameState.get_ai_params()
	var move_speed: float = params["move_speed"]
	if GameState.game_mode == GameState.GameMode.ENDLESS_RALLY:
		move_speed = 6.2

	var target_x := 0.0
	var target_y := 1.02
	if _ball.is_active and _ball.velocity.z < 0.0:
		target_x = clampf(_ball.position.x, -0.95, 0.95)
		target_y = clampf(_ball.position.y, 0.78, 1.38)

	var swing_z := 0.0
	if _swing_timer > 0.0:
		swing_z = sin((_swing_timer / 0.16) * PI) * 0.22

	position.x = move_toward(position.x, target_x, move_speed * delta)
	position.y = move_toward(position.y, target_y, move_speed * 0.85 * delta)
	position.z = _base_pos.z + swing_z

	# Check hit condition
	if _ball.is_active and _ball.last_hitter == "player" and _ball.has_bounced_after_hit and _hit_cooldown <= 0.0:
		if _ball.position.z <= GameState.AI_END_Z + 0.05 and _ball.position.z >= -1.85:
			var dist_x := absf(_ball.position.x - position.x)
			if dist_x <= 0.34:
				_attempt_return(params)


func _attempt_return(params: Dictionary) -> void:
	_hit_cooldown = 0.35
	_swing_timer = 0.16
	if _visuals:
		_visuals.trigger_hit_flash(Color(1.0, 0.65, 0.60))

	# In match mode, AI can occasionally miss fast/wide shots
	if GameState.game_mode == GameState.GameMode.AI_MATCH_11:
		var miss_chance: float = params["miss_chance"]
		if _ball.velocity.length() > 8.5:
			miss_chance *= 1.6
		if randf() < miss_chance:
			return

	var err: float = params["error_margin"]
	if GameState.game_mode == GameState.GameMode.ENDLESS_RALLY:
		err = 0.04

	var target_x := randf_range(-0.56, 0.56) + randf_range(-err, err)
	var target_z := randf_range(0.55, 1.12)
	target_x = clampf(target_x, -GameState.HALF_WIDTH + 0.1, GameState.HALF_WIDTH - 0.1)

	var flight_t := randf_range(0.46, 0.62)
	if GameState.difficulty == GameState.Difficulty.HARD and GameState.game_mode == GameState.GameMode.AI_MATCH_11:
		flight_t = randf_range(0.38, 0.50)

	var dx := target_x - _ball.position.x
	var dz := target_z - _ball.position.z
	var g := 9.81
	var target_y := GameState.TABLE_HEIGHT + GameState.BALL_RADIUS
	var vy := (target_y - _ball.position.y + 0.5 * g * flight_t * flight_t) / flight_t

	var new_vel := Vector3(dx / flight_t, vy, dz / flight_t)
	var spin_factor: float = params["spin_factor"]
	var new_spin := Vector3(randf_range(-24.0, 14.0) * spin_factor, randf_range(-12.0, 12.0) * spin_factor, 0.0)

	_ball.hit_by("ai", new_vel, new_spin)
	GameState.increment_rally()
