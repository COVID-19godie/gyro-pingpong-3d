class_name PingPongBall
extends Node3D
## 3D Ping Pong ball with gravity, air drag, Magnus spin physics,
## table/net collision, shadow projection, and dynamic trail color.

signal bounced_on_table(side: String, pos: Vector3)
signal rally_ended(winner_is_player: bool, reason: String)

@export var gravity: float = 9.81
@export var air_drag: float = 0.06
@export var magnus_coeff: float = 0.012
@export var table_restitution: float = 0.88

var velocity: Vector3 = Vector3.ZERO
var spin: Vector3 = Vector3.ZERO # rad/s; -X = topspin when moving -Z, +X = backspin
var is_active: bool = false
var last_hitter: String = "" # "player" or "ai"
var bounce_count_on_target: int = 0
var has_bounced_after_hit: bool = false

@onready var mesh: MeshInstance3D = $BallMesh
@onready var shadow_mesh: MeshInstance3D = get_node_or_null("../BallShadow")
@onready var timing_ring: MeshInstance3D = get_node_or_null("../TimingRing")

var _trail_points: PackedVector3Array = PackedVector3Array()
var _trail_mesh: ImmediateMesh = ImmediateMesh.new()
var _trail_instance: MeshInstance3D = null
var _trail_mat: StandardMaterial3D = StandardMaterial3D.new()
var _vfx: Node = null
var _arena: Node = null


func _ready() -> void:
	_trail_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_trail_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_trail_mat.vertex_color_use_as_albedo = true
	_trail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_trail_mat.albedo_color = Color(1.0, 1.0, 1.0, 0.85)
	_trail_instance = MeshInstance3D.new()
	_trail_instance.mesh = _trail_mesh
	_trail_instance.material_override = _trail_mat
	get_parent().call_deferred("add_child", _trail_instance)
	_vfx = get_parent().get_node_or_null("VFX")
	_arena = get_parent().get_node_or_null("Arena")


func launch_serve_to_player() -> void:
	position = Vector3(randf_range(-0.32, 0.32), GameState.TABLE_HEIGHT + 0.28, GameState.AI_END_Z + 0.18)
	var target := Vector3(randf_range(-0.38, 0.38), GameState.TABLE_HEIGHT + 0.02, 0.82)
	var flight_t := 0.56
	var dx := target.x - position.x
	var dz := target.z - position.z
	var vy := (target.y - position.y + 0.5 * gravity * flight_t * flight_t) / flight_t
	velocity = Vector3(dx / flight_t, vy, dz / flight_t)
	spin = Vector3(-12.0, 0.0, 0.0) # Light topspin serve
	last_hitter = "ai"
	has_bounced_after_hit = false
	bounce_count_on_target = 0
	is_active = true
	_trail_points.clear()


func hit_by(hitter: String, new_vel: Vector3, new_spin: Vector3) -> void:
	last_hitter = hitter
	velocity = new_vel
	spin = new_spin
	has_bounced_after_hit = false
	bounce_count_on_target = 0
	is_active = true

	var spd := new_vel.length()
	var is_smash := spd > 8.2 or new_spin.x < -25.0
	GameState.sfx_requested.emit("smash" if is_smash else "hit")
	var burst_col := Color(1.0, 0.55, 0.15) if is_smash else (Color(0.25, 0.88, 1.0) if hitter == "player" else Color(1.0, 0.35, 0.45))
	if _vfx == null:
		_vfx = get_parent().get_node_or_null("VFX")
	if _vfx and _vfx.has_method("spawn_hit_burst"):
		_vfx.spawn_hit_burst(position, burst_col, is_smash)
	if is_smash:
		if _arena == null:
			_arena = get_parent().get_node_or_null("Arena")
		if _arena and _arena.has_method("flash_table_rim"):
			_arena.flash_table_rim(burst_col)


func _physics_process(delta: float) -> void:
	if not is_active or GameState.is_paused or GameState.is_match_over:
		return

	var prev_pos := position
	# Sub-step for accurate bounce & net detection
	var substeps := 3
	var dt := delta / float(substeps)
	for i in range(substeps):
		var speed := velocity.length()
		var accel := Vector3(0.0, -gravity, 0.0)
		accel += -air_drag * speed * velocity
		accel += magnus_coeff * spin.cross(velocity)

		velocity += accel * dt
		position += velocity * dt

		if _check_net_collision(prev_pos, position):
			return
		if _check_table_bounce():
			return
		prev_pos = position

	_update_visual_cues()
	_check_out_of_bounds()


func _check_net_collision(prev_pos: Vector3, curr_pos: Vector3) -> bool:
	if (prev_pos.z > 0.0 and curr_pos.z <= 0.0) or (prev_pos.z < 0.0 and curr_pos.z >= 0.0):
		var net_top := GameState.TABLE_HEIGHT + GameState.NET_HEIGHT + GameState.BALL_RADIUS
		if curr_pos.y <= net_top and absf(curr_pos.x) <= GameState.HALF_WIDTH + 0.15:
			velocity.z *= -0.25
			velocity.x *= 0.4
			velocity.y = maxf(velocity.y * 0.2, -0.5)
			is_active = false
			GameState.sfx_requested.emit("fault")
			rally_ended.emit(last_hitter == "ai", GameState.t("NET!", "触网!"))
			return true
	return false


func _check_table_bounce() -> bool:
	var bounce_y := GameState.TABLE_HEIGHT + GameState.BALL_RADIUS
	if position.y <= bounce_y and velocity.y < 0.0:
		var on_table_x := absf(position.x) <= GameState.HALF_WIDTH
		var on_table_z := position.z >= GameState.AI_END_Z and position.z <= GameState.PLAYER_END_Z
		if on_table_x and on_table_z:
			position.y = bounce_y
			velocity.y = -velocity.y * table_restitution
			# Spin-to-speed transfer on bounce
			velocity.z += spin.x * 0.012
			spin *= 0.78

			var side := "player" if position.z > 0.0 else "ai"
			has_bounced_after_hit = true
			bounce_count_on_target += 1
			bounced_on_table.emit(side, position)
			GameState.sfx_requested.emit("bounce")
			if _vfx == null:
				_vfx = get_parent().get_node_or_null("VFX")
			if _vfx and _vfx.has_method("spawn_bounce_ripple"):
				var r_col := Color(0.35, 0.92, 1.0) if side == "player" else Color(1.0, 0.88, 0.45)
				_vfx.spawn_bounce_ripple(position, r_col)
			if _arena == null:
				_arena = get_parent().get_node_or_null("Arena")
			if _arena and _arena.has_method("flash_table_rim"):
				_arena.flash_table_rim(Color(0.45, 0.90, 1.0, 0.5))

			if side == "player":
				GameState.haptic_requested.emit("bounce", 1)
			elif side == "ai" and GameState.game_mode == GameState.GameMode.PVP_SPLIT:
				GameState.haptic_requested.emit("bounce", 2)

			# Double bounce or bouncing on own side immediately
			if (last_hitter == "ai" and side == "ai") or (last_hitter == "player" and side == "player"):
				is_active = false
				rally_ended.emit(last_hitter == "ai", GameState.t("NO RETURN!", "未过网!"))
				return true
			if bounce_count_on_target >= 2:
				is_active = false
				rally_ended.emit(side == "ai", GameState.t("DOUBLE BOUNCE!", "两跳失分!"))
				return true
	return false


func _check_out_of_bounds() -> void:
	if position.y < 0.15 or absf(position.z) > 2.85 or absf(position.x) > 2.0:
		is_active = false
		if not has_bounced_after_hit:
			# Ball flew out without touching opponent's table
			rally_ended.emit(last_hitter == "ai", GameState.t("OUT!", "出界!"))
		else:
			# Ball bounced once on target side and opponent missed it
			var hitter_won := (last_hitter == "player")
			rally_ended.emit(hitter_won, GameState.t("WINNER!", "制胜分!") if hitter_won else GameState.t("MISS!", "漏球!"))


func _update_visual_cues() -> void:
	# 1. Vertical shadow on table
	if shadow_mesh != null:
		var over_table := absf(position.x) <= GameState.HALF_WIDTH and position.z >= GameState.AI_END_Z and position.z <= GameState.PLAYER_END_Z
		shadow_mesh.visible = over_table and position.y >= GameState.TABLE_HEIGHT
		if shadow_mesh.visible:
			var h := maxf(0.0, position.y - GameState.TABLE_HEIGHT)
			shadow_mesh.position = Vector3(position.x, GameState.TABLE_HEIGHT + 0.003, position.z)
			var s := clampf(1.0 - h * 0.45, 0.35, 1.0)
			shadow_mesh.scale = Vector3(s, 1.0, s)

	# 2. Shrinking timing ring when ball is approaching player
	if timing_ring != null:
		var approaching := velocity.z > 0.2 and position.z > -0.6 and position.z < 1.85
		timing_ring.visible = approaching
		if approaching:
			var optimal_z := 1.45
			var dist := absf(optimal_z - position.z)
			var ring_scale := clampf(0.35 + dist * 0.85, 0.32, 1.8)
			timing_ring.position = Vector3(clampf(position.x, -0.85, 0.85), GameState.TABLE_HEIGHT + 0.04, optimal_z)
			timing_ring.scale = Vector3(ring_scale, 1.0, ring_scale)

	# 3. Wii-style glowing arc ribbon trail colored by speed & spin
	var speed := velocity.length()
	var base_col := Color(0.92, 0.97, 1.0, 0.72)
	if speed > 8.2 or spin.x < -25.0:
		base_col = Color(1.0, 0.46, 0.14, 0.92) # Smash / Topspin orange-gold
	elif spin.x > 18.0:
		base_col = Color(0.22, 0.88, 1.0, 0.85) # Backspin cyan-blue

	_trail_points.append(position)
	if _trail_points.size() > 18:
		_trail_points.remove_at(0)

	_trail_mesh.clear_surfaces()
	var n := _trail_points.size()
	if n >= 2:
		_trail_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		for i in range(n):
			var pt := _trail_points[i]
			var t := float(i) / float(n - 1) # 0 at tail, 1 at ball
			var half_w := lerpf(0.002, 0.024, t)
			var tangent := (_trail_points[mini(i + 1, n - 1)] - _trail_points[maxi(i - 1, 0)]).normalized()
			var side_vec := tangent.cross(Vector3.UP)
			if side_vec.length_squared() < 0.001:
				side_vec = Vector3.RIGHT
			else:
				side_vec = side_vec.normalized()
			var col := Color(base_col.r, base_col.g, base_col.b, base_col.a * t * t)
			_trail_mesh.surface_set_color(col)
			_trail_mesh.surface_add_vertex(pt + side_vec * half_w)
			_trail_mesh.surface_set_color(col)
			_trail_mesh.surface_add_vertex(pt - side_vec * half_w)
		_trail_mesh.surface_end()
