extends Node
## Upgrades a paddle's visual mesh into a Wii Sports-style translucent
## glowing-rim paddle with wooden handle, silver collar, and hit flash.

var _blade_mat: StandardMaterial3D
var _rim_mat: StandardMaterial3D
var _flash_timer: float = 0.0
var _base_color: Color = Color(0.95, 0.34, 0.28)
var _rim_color: Color = Color(1.0, 0.48, 0.36)
var _visual_root: Node3D


func setup(paddle_node: Node3D, initial_color: Color) -> void:
	_base_color = initial_color
	_rim_color = initial_color.lightened(0.25)

	# Hide or remove legacy bare meshes under Visual (or Paddle root)
	var visual := paddle_node.get_node_or_null("Visual") as Node3D
	if visual == null:
		visual = Node3D.new()
		visual.name = "Visual"
		paddle_node.add_child(visual)
	_visual_root = visual

	for child in visual.get_children():
		if child is MeshInstance3D:
			child.visible = false

	# Translucent Wii-style blade disc (oriented facing +/-Z)
	_blade_mat = StandardMaterial3D.new()
	_blade_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_blade_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_blade_mat.albedo_color = Color(_base_color.r, _base_color.g, _base_color.b, 0.34)
	_blade_mat.emission_enabled = true
	_blade_mat.emission = _base_color
	_blade_mat.emission_energy_multiplier = 0.45
	_blade_mat.roughness = 0.15

	# Pivot at handle grip (y = 0); blade extends upward (+0.135m) so wrist rotation whips the blade
	var blade_y := 0.135

	var blade := MeshInstance3D.new()
	blade.name = "WiiBlade"
	var blade_mesh := CylinderMesh.new()
	blade_mesh.top_radius = 0.084
	blade_mesh.bottom_radius = 0.084
	blade_mesh.height = 0.008
	blade_mesh.radial_segments = 32
	blade.mesh = blade_mesh
	blade.position = Vector3(0.0, blade_y, 0.0)
	blade.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	blade.scale = Vector3(1.0, 1.0, 1.08) # Slight ping-pong oval
	blade.material_override = _blade_mat
	visual.add_child(blade)

	# Glowing outer rim torus
	_rim_mat = StandardMaterial3D.new()
	_rim_mat.albedo_color = _rim_color
	_rim_mat.emission_enabled = true
	_rim_mat.emission = _rim_color
	_rim_mat.emission_energy_multiplier = 1.6
	_rim_mat.roughness = 0.2

	var rim := MeshInstance3D.new()
	rim.name = "WiiRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = 0.080
	rim_mesh.outer_radius = 0.088
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 14
	rim.mesh = rim_mesh
	rim.position = Vector3(0.0, blade_y, 0.0)
	rim.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	rim.scale = Vector3(1.0, 1.0, 1.08)
	rim.material_override = _rim_mat
	visual.add_child(rim)

	# Silver neck collar
	var collar_mat := StandardMaterial3D.new()
	collar_mat.albedo_color = Color(0.85, 0.88, 0.94)
	collar_mat.metallic = 0.85
	collar_mat.roughness = 0.22
	var collar := MeshInstance3D.new()
	collar.name = "Collar"
	var collar_mesh := CylinderMesh.new()
	collar_mesh.top_radius = 0.017
	collar_mesh.bottom_radius = 0.015
	collar_mesh.height = 0.018
	collar.mesh = collar_mesh
	collar.position = Vector3(0.0, blade_y - 0.092, 0.0)
	collar.material_override = collar_mat
	visual.add_child(collar)

	# Flared wooden handle anchored around wrist pivot (y = 0)
	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.72, 0.50, 0.30)
	wood_mat.roughness = 0.58
	var handle := MeshInstance3D.new()
	handle.name = "WoodHandle"
	var handle_mesh := CylinderMesh.new()
	handle_mesh.top_radius = 0.014
	handle_mesh.bottom_radius = 0.020
	handle_mesh.height = 0.095
	handle_mesh.radial_segments = 16
	handle.mesh = handle_mesh
	handle.position = Vector3(0.0, blade_y - 0.145, 0.0)
	handle.scale = Vector3(1.15, 1.0, 0.78)
	handle.material_override = wood_mat
	visual.add_child(handle)


func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer = maxf(0.0, _flash_timer - delta)
		var t := _flash_timer / 0.16
		if _blade_mat:
			_blade_mat.emission_energy_multiplier = 0.45 + 2.6 * t
			_blade_mat.albedo_color.a = 0.34 + 0.42 * t
		if _rim_mat:
			_rim_mat.emission_energy_multiplier = 1.6 + 3.2 * t
		if _visual_root:
			var s := 1.0 + 0.14 * t
			_visual_root.scale = Vector3(s, s, s)


func set_tint(color: Color) -> void:
	_base_color = color
	_rim_color = color.lightened(0.28)
	if _flash_timer <= 0.0:
		if _blade_mat:
			_blade_mat.albedo_color = Color(_base_color.r, _base_color.g, _base_color.b, 0.34)
			_blade_mat.emission = _base_color
		if _rim_mat:
			_rim_mat.albedo_color = _rim_color
			_rim_mat.emission = _rim_color


func trigger_hit_flash(flash_color: Color = Color(1.0, 0.96, 0.72)) -> void:
	_flash_timer = 0.16
	if _blade_mat:
		_blade_mat.emission = flash_color
	if _rim_mat:
		_rim_mat.emission = flash_color
