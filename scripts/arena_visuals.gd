extends Node3D
## Builds the detailed ITTF 3D Ping Pong Table and 3 switchable arena themes
## (Wii Gym, Neon E-Sports Arena, Island Terrace) plus table rim flash feedback.

var _world_env: WorldEnvironment
var _sun: DirectionalLight3D
var _fill_light: DirectionalLight3D
var _table_top_mat: StandardMaterial3D
var _rim_flash_mat: StandardMaterial3D
var _rim_flash_timer: float = 0.0

var _gym_group: Node3D
var _neon_group: Node3D
var _island_group: Node3D


func _ready() -> void:
	_world_env = get_parent().get_node_or_null("WorldEnvironment") as WorldEnvironment
	_sun = get_parent().get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	_build_fill_light()
	_upgrade_table_details()
	_build_wii_gym()
	_build_neon_arena()
	_build_island_terrace()

	# Hide legacy bare floor if present
	var old_floor := get_parent().get_node_or_null("Floor") as Node3D
	if old_floor:
		old_floor.visible = false

	GameState.arena_theme_changed.connect(_on_arena_theme_changed)
	_apply_theme(GameState.arena_theme)


func _process(delta: float) -> void:
	if _rim_flash_timer > 0.0 and _rim_flash_mat:
		_rim_flash_timer = maxf(0.0, _rim_flash_timer - delta)
		var t := _rim_flash_timer / 0.22
		_rim_flash_mat.emission_energy_multiplier = 2.6 * t
		_rim_flash_mat.albedo_color.a = 0.75 * t


func flash_table_rim(color: Color = Color(0.35, 0.88, 1.0)) -> void:
	if not _rim_flash_mat:
		return
	_rim_flash_mat.albedo_color = Color(color.r, color.g, color.b, 0.75)
	_rim_flash_mat.emission = color
	_rim_flash_mat.emission_energy_multiplier = 2.6
	_rim_flash_timer = 0.22


func _build_fill_light() -> void:
	_fill_light = DirectionalLight3D.new()
	_fill_light.name = "FillLight"
	_fill_light.rotation_degrees = Vector3(-35.0, 145.0, 0.0)
	_fill_light.light_energy = 0.45
	_fill_light.shadow_enabled = false
	add_child(_fill_light)


func _upgrade_table_details() -> void:
	var table_node := get_parent().get_node_or_null("Table") as Node3D
	if not table_node:
		return

	# Upgrade TableTop material for crisp ITTF matte blue finish
	var table_top := table_node.get_node_or_null("TableTop") as MeshInstance3D
	if table_top:
		_table_top_mat = StandardMaterial3D.new()
		_table_top_mat.albedo_color = Color(0.08, 0.27, 0.56)
		_table_top_mat.roughness = 0.38
		_table_top_mat.metallic = 0.05
		table_top.material_override = _table_top_mat

	var y_line := GameState.TABLE_HEIGHT + 0.0012
	var half_l := GameState.TABLE_LENGTH * 0.5
	var half_w := GameState.TABLE_WIDTH * 0.5
	var line_w := 0.02

	var white_mat := StandardMaterial3D.new()
	white_mat.albedo_color = Color(0.97, 0.98, 1.0)
	white_mat.roughness = 0.55

	# Outer white border lines (2 sidelines + 2 endlines)
	_add_box(table_node, "LineLeft", Vector3(line_w, 0.002, GameState.TABLE_LENGTH), Vector3(-half_w + line_w * 0.5, y_line, 0.0), white_mat)
	_add_box(table_node, "LineRight", Vector3(line_w, 0.002, GameState.TABLE_LENGTH), Vector3(half_w - line_w * 0.5, y_line, 0.0), white_mat)
	_add_box(table_node, "LineEndP1", Vector3(GameState.TABLE_WIDTH, 0.002, line_w), Vector3(0.0, y_line, half_l - line_w * 0.5), white_mat)
	_add_box(table_node, "LineEndP2", Vector3(GameState.TABLE_WIDTH, 0.002, line_w), Vector3(0.0, y_line, -half_l + line_w * 0.5), white_mat)
	# Center doubles line
	_add_box(table_node, "LineCenter", Vector3(0.006, 0.002, GameState.TABLE_LENGTH), Vector3(0.0, y_line, 0.0), white_mat)

	# Dark navy apron / skirt under table top
	var apron_mat := StandardMaterial3D.new()
	apron_mat.albedo_color = Color(0.05, 0.10, 0.19)
	apron_mat.roughness = 0.45
	apron_mat.metallic = 0.2
	_add_box(table_node, "TableApron", Vector3(GameState.TABLE_WIDTH - 0.08, 0.065, GameState.TABLE_LENGTH - 0.08), Vector3(0.0, GameState.TABLE_HEIGHT - 0.055, 0.0), apron_mat)

	# 4 metallic legs + horizontal support bars
	var leg_mat := StandardMaterial3D.new()
	leg_mat.albedo_color = Color(0.18, 0.22, 0.28)
	leg_mat.metallic = 0.65
	leg_mat.roughness = 0.35
	var leg_h := GameState.TABLE_HEIGHT - 0.06
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_box(
				table_node,
				"Leg_%d_%d" % [int(sx), int(sz)],
				Vector3(0.05, leg_h, 0.05),
				Vector3(sx * (half_w - 0.16), leg_h * 0.5, sz * (half_l - 0.32)),
				leg_mat
			)
	_add_box(table_node, "CrossBarL", Vector3(0.035, 0.035, GameState.TABLE_LENGTH - 0.64), Vector3(-(half_w - 0.16), 0.22, 0.0), leg_mat)
	_add_box(table_node, "CrossBarR", Vector3(0.035, 0.035, GameState.TABLE_LENGTH - 0.64), Vector3((half_w - 0.16), 0.22, 0.0), leg_mat)

	# Net posts & white top tape
	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.22, 0.26, 0.32)
	post_mat.metallic = 0.75
	post_mat.roughness = 0.28
	var post_x := half_w + 0.13
	for sx in [-1.0, 1.0]:
		_add_box(table_node, "NetPost_%d" % int(sx), Vector3(0.025, GameState.NET_HEIGHT + 0.03, 0.025), Vector3(sx * post_x, GameState.TABLE_HEIGHT + GameState.NET_HEIGHT * 0.5, 0.0), post_mat)
	_add_box(table_node, "NetTopTape", Vector3(GameState.TABLE_WIDTH + 0.26, 0.016, 0.012), Vector3(0.0, GameState.TABLE_HEIGHT + GameState.NET_HEIGHT - 0.004, 0.0), white_mat)

	# Translucent net mesh override
	var net_node := table_node.get_node_or_null("Net") as MeshInstance3D
	if net_node:
		var net_mat := StandardMaterial3D.new()
		net_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		net_mat.albedo_color = Color(0.92, 0.96, 1.0, 0.42)
		net_mat.roughness = 0.8
		net_node.material_override = net_mat

	# Rim flash strip around table edge for hit/bounce feedback
	_rim_flash_mat = StandardMaterial3D.new()
	_rim_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_rim_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_rim_flash_mat.albedo_color = Color(0.35, 0.88, 1.0, 0.0)
	_rim_flash_mat.emission_enabled = true
	_rim_flash_mat.emission = Color(0.35, 0.88, 1.0)
	_rim_flash_mat.emission_energy_multiplier = 0.0
	var rim_y := GameState.TABLE_HEIGHT - 0.015
	_add_box(table_node, "RimFlashL", Vector3(0.012, 0.025, GameState.TABLE_LENGTH + 0.02), Vector3(-half_w - 0.008, rim_y, 0.0), _rim_flash_mat)
	_add_box(table_node, "RimFlashR", Vector3(0.012, 0.025, GameState.TABLE_LENGTH + 0.02), Vector3(half_w + 0.008, rim_y, 0.0), _rim_flash_mat)
	_add_box(table_node, "RimFlashP1", Vector3(GameState.TABLE_WIDTH + 0.02, 0.025, 0.012), Vector3(0.0, rim_y, half_l + 0.008), _rim_flash_mat)
	_add_box(table_node, "RimFlashP2", Vector3(GameState.TABLE_WIDTH + 0.02, 0.025, 0.012), Vector3(0.0, rim_y, -half_l - 0.008), _rim_flash_mat)


func _build_wii_gym() -> void:
	_gym_group = Node3D.new()
	_gym_group.name = "ArenaWiiGym"
	add_child(_gym_group)

	# Warm maple sports floor
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.76, 0.59, 0.39)
	floor_mat.roughness = 0.42
	_add_box(_gym_group, "GymFloor", Vector3(24.0, 0.1, 28.0), Vector3(0.0, -0.05, 0.0), floor_mat)

	# Crisp court boundary lines on floor
	var court_line_mat := StandardMaterial3D.new()
	court_line_mat.albedo_color = Color(0.95, 0.96, 0.98)
	court_line_mat.roughness = 0.6
	_add_box(_gym_group, "CourtL", Vector3(0.06, 0.004, 11.0), Vector3(-3.6, 0.002, 0.0), court_line_mat)
	_add_box(_gym_group, "CourtR", Vector3(0.06, 0.004, 11.0), Vector3(3.6, 0.002, 0.0), court_line_mat)
	_add_box(_gym_group, "CourtF", Vector3(7.2, 0.004, 0.06), Vector3(0.0, 0.002, 5.5), court_line_mat)
	_add_box(_gym_group, "CourtB", Vector3(7.2, 0.004, 0.06), Vector3(0.0, 0.002, -5.5), court_line_mat)

	# Wii Sports blue & white court surround barriers
	var barrier_mat := StandardMaterial3D.new()
	barrier_mat.albedo_color = Color(0.14, 0.46, 0.85)
	barrier_mat.roughness = 0.45
	var barrier_trim := StandardMaterial3D.new()
	barrier_trim.albedo_color = Color(0.96, 0.98, 1.0)
	for sz in [-1.0, 1.0]:
		_add_box(_gym_group, "BarrierEnd_%d" % int(sz), Vector3(7.2, 0.72, 0.08), Vector3(0.0, 0.36, sz * 5.6), barrier_mat)
		_add_box(_gym_group, "BarrierEndTrim_%d" % int(sz), Vector3(7.2, 0.08, 0.09), Vector3(0.0, 0.72, sz * 5.6), barrier_trim)
	for sx in [-1.0, 1.0]:
		_add_box(_gym_group, "BarrierSide_%d" % int(sx), Vector3(0.08, 0.72, 11.2), Vector3(sx * 3.65, 0.36, 0.0), barrier_mat)
		_add_box(_gym_group, "BarrierSideTrim_%d" % int(sx), Vector3(0.09, 0.08, 11.2), Vector3(sx * 3.65, 0.72, 0.0), barrier_trim)

	# Bright gym walls + ceiling light panels
	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.90, 0.94, 0.98)
	wall_mat.roughness = 0.85
	_add_box(_gym_group, "BackWall", Vector3(24.0, 7.0, 0.2), Vector3(0.0, 3.5, -11.5), wall_mat)
	_add_box(_gym_group, "FrontWall", Vector3(24.0, 7.0, 0.2), Vector3(0.0, 3.5, 11.5), wall_mat)


func _build_neon_arena() -> void:
	_neon_group = Node3D.new()
	_neon_group.name = "ArenaNeon"
	add_child(_neon_group)

	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.06, 0.07, 0.11)
	floor_mat.roughness = 0.28
	floor_mat.metallic = 0.25
	_add_box(_neon_group, "NeonFloor", Vector3(24.0, 0.1, 28.0), Vector3(0.0, -0.05, 0.0), floor_mat)

	var cyan_glow := StandardMaterial3D.new()
	cyan_glow.albedo_color = Color(0.15, 0.85, 1.0)
	cyan_glow.emission_enabled = true
	cyan_glow.emission = Color(0.15, 0.85, 1.0)
	cyan_glow.emission_energy_multiplier = 2.2

	var magenta_glow := StandardMaterial3D.new()
	magenta_glow.albedo_color = Color(1.0, 0.22, 0.65)
	magenta_glow.emission_enabled = true
	magenta_glow.emission = Color(1.0, 0.22, 0.65)
	magenta_glow.emission_energy_multiplier = 2.0

	_add_box(_neon_group, "NeonStripL", Vector3(0.05, 0.01, 11.0), Vector3(-3.5, 0.005, 0.0), cyan_glow)
	_add_box(_neon_group, "NeonStripR", Vector3(0.05, 0.01, 11.0), Vector3(3.5, 0.005, 0.0), cyan_glow)
	_add_box(_neon_group, "NeonStripF", Vector3(7.0, 0.01, 0.05), Vector3(0.0, 0.005, 5.5), magenta_glow)
	_add_box(_neon_group, "NeonStripB", Vector3(7.0, 0.01, 0.05), Vector3(0.0, 0.005, -5.5), magenta_glow)

	var dark_barrier := StandardMaterial3D.new()
	dark_barrier.albedo_color = Color(0.09, 0.11, 0.16)
	dark_barrier.roughness = 0.4
	for sz in [-1.0, 1.0]:
		_add_box(_neon_group, "NeonBarrierEnd_%d" % int(sz), Vector3(7.2, 0.72, 0.08), Vector3(0.0, 0.36, sz * 5.65), dark_barrier)
		_add_box(_neon_group, "NeonBarrierGlow_%d" % int(sz), Vector3(7.2, 0.05, 0.09), Vector3(0.0, 0.72, sz * 5.65), cyan_glow)


func _build_island_terrace() -> void:
	_island_group = Node3D.new()
	_island_group.name = "ArenaIsland"
	add_child(_island_group)

	# Coastal wooden terrace deck
	var deck_mat := StandardMaterial3D.new()
	deck_mat.albedo_color = Color(0.66, 0.46, 0.28)
	deck_mat.roughness = 0.65
	_add_box(_island_group, "WoodenDeck", Vector3(9.5, 0.24, 13.0), Vector3(0.0, -0.12, 0.0), deck_mat)

	# Turquoise ocean plane around the deck
	var ocean_mat := StandardMaterial3D.new()
	ocean_mat.albedo_color = Color(0.06, 0.56, 0.74)
	ocean_mat.roughness = 0.18
	ocean_mat.metallic = 0.15
	_add_box(_island_group, "Ocean", Vector3(90.0, 0.1, 90.0), Vector3(0.0, -0.35, 0.0), ocean_mat)

	# White terrace railing posts + glass/wood rail
	var rail_mat := StandardMaterial3D.new()
	rail_mat.albedo_color = Color(0.96, 0.96, 0.94)
	rail_mat.roughness = 0.5
	for sx in [-1.0, 1.0]:
		_add_box(_island_group, "DeckRailSide_%d" % int(sx), Vector3(0.08, 0.08, 12.8), Vector3(sx * 4.65, 0.78, 0.0), rail_mat)
		for z_pos in [-6.0, -3.0, 0.0, 3.0, 6.0]:
			_add_box(_island_group, "DeckPost_%d_%d" % [int(sx), int(z_pos)], Vector3(0.09, 0.80, 0.09), Vector3(sx * 4.65, 0.40, z_pos), rail_mat)


func _on_arena_theme_changed(theme: GameState.ArenaTheme) -> void:
	_apply_theme(theme)


func _apply_theme(theme: GameState.ArenaTheme) -> void:
	_gym_group.visible = (theme == GameState.ArenaTheme.WII_GYM)
	_neon_group.visible = (theme == GameState.ArenaTheme.NEON_ARENA)
	_island_group.visible = (theme == GameState.ArenaTheme.ISLAND_TERRACE)

	if not _world_env or not _world_env.environment:
		return
	var env := _world_env.environment
	var sky_mat := env.sky.sky_material as ProceduralSkyMaterial if env.sky else null

	match theme:
		GameState.ArenaTheme.WII_GYM:
			if sky_mat:
				sky_mat.sky_top_color = Color(0.36, 0.68, 0.96)
				sky_mat.sky_horizon_color = Color(0.84, 0.93, 1.0)
				sky_mat.ground_bottom_color = Color(0.75, 0.80, 0.86)
				sky_mat.ground_horizon_color = Color(0.86, 0.92, 0.98)
			env.ambient_light_color = Color(0.95, 0.97, 1.0)
			env.ambient_light_energy = 0.72
			if _sun:
				_sun.light_color = Color(1.0, 0.98, 0.94)
				_sun.light_energy = 1.25
			if _fill_light:
				_fill_light.light_energy = 0.48
			if _table_top_mat:
				_table_top_mat.albedo_color = Color(0.08, 0.28, 0.58)

		GameState.ArenaTheme.NEON_ARENA:
			if sky_mat:
				sky_mat.sky_top_color = Color(0.03, 0.04, 0.09)
				sky_mat.sky_horizon_color = Color(0.08, 0.12, 0.22)
				sky_mat.ground_bottom_color = Color(0.02, 0.03, 0.06)
				sky_mat.ground_horizon_color = Color(0.06, 0.09, 0.16)
			env.ambient_light_color = Color(0.55, 0.72, 0.95)
			env.ambient_light_energy = 0.42
			if _sun:
				_sun.light_color = Color(0.88, 0.94, 1.0)
				_sun.light_energy = 1.35
			if _fill_light:
				_fill_light.light_energy = 0.30
			if _table_top_mat:
				_table_top_mat.albedo_color = Color(0.05, 0.11, 0.24)

		GameState.ArenaTheme.ISLAND_TERRACE:
			if sky_mat:
				sky_mat.sky_top_color = Color(0.18, 0.58, 0.96)
				sky_mat.sky_horizon_color = Color(0.74, 0.92, 1.0)
				sky_mat.ground_bottom_color = Color(0.06, 0.48, 0.68)
				sky_mat.ground_horizon_color = Color(0.58, 0.88, 0.96)
			env.ambient_light_color = Color(1.0, 0.97, 0.90)
			env.ambient_light_energy = 0.78
			if _sun:
				_sun.light_color = Color(1.0, 0.94, 0.84)
				_sun.light_energy = 1.45
			if _fill_light:
				_fill_light.light_energy = 0.52
			if _table_top_mat:
				_table_top_mat.albedo_color = Color(0.06, 0.34, 0.62)


func _add_box(parent: Node3D, box_name: String, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = box_name
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi
