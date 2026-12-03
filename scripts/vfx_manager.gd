extends Node3D
## Spawns Wii Sports-style 3D impact shockwaves, radial sparks, and table bounce ripples.

var _effects: Array[Dictionary] = []


func _process(delta: float) -> void:
	var i := _effects.size() - 1
	while i >= 0:
		var fx: Dictionary = _effects[i]
		fx["age"] = float(fx["age"]) + delta
		var t: float = clampf(float(fx["age"]) / float(fx["duration"]), 0.0, 1.0)
		var node: Node3D = fx["node"]
		var mat: StandardMaterial3D = fx["mat"]
		var kind: String = fx["kind"]

		if t >= 1.0:
			if is_instance_valid(node):
				node.queue_free()
			_effects.remove_at(i)
		else:
			if kind == "ring":
				var s := lerpf(float(fx["start_scale"]), float(fx["end_scale"]), 1.0 - pow(1.0 - t, 2.5))
				node.scale = Vector3(s, s, s)
				mat.albedo_color.a = (1.0 - t) * float(fx["base_alpha"])
				mat.emission_energy_multiplier = (1.0 - t) * float(fx["base_em"])
			elif kind == "spark":
				var vel: Vector3 = fx["vel"]
				vel.y -= 6.5 * delta
				fx["vel"] = vel
				node.position += vel * delta
				var s := lerpf(1.0, 0.1, t)
				node.scale = Vector3(s, s, s)
				mat.albedo_color.a = 1.0 - t
		i -= 1


func spawn_hit_burst(pos: Vector3, color: Color, is_smash: bool) -> void:
	# 1. Expanding shockwave ring facing Z
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.055
	torus.outer_radius = 0.075
	torus.rings = 24
	torus.ring_segments = 8
	ring.mesh = torus
	ring.position = pos
	ring.rotation_degrees = Vector3(90.0, 0.0, 0.0)

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(color.r, color.g, color.b, 0.85)
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 3.2 if is_smash else 2.0
	ring.material_override = mat
	add_child(ring)

	_effects.append({
		"kind": "ring",
		"node": ring,
		"mat": mat,
		"age": 0.0,
		"duration": 0.24 if is_smash else 0.18,
		"start_scale": 0.45,
		"end_scale": 3.4 if is_smash else 2.2,
		"base_alpha": 0.85,
		"base_em": 3.2 if is_smash else 2.0,
	})

	# 2. Radial glowing spark droplets
	var count := 12 if is_smash else 7
	for j in range(count):
		var spark := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.011 if is_smash else 0.008
		sm.height = sm.radius * 2.0
		spark.mesh = sm
		spark.position = pos

		var smat := StandardMaterial3D.new()
		smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		smat.albedo_color = Color(1.0, 0.96, 0.72, 1.0) if is_smash else Color(color.r, color.g, color.b, 1.0)
		smat.emission_enabled = true
		smat.emission = smat.albedo_color
		smat.emission_energy_multiplier = 2.8
		spark.material_override = smat
		add_child(spark)

		var ang := (float(j) / float(count)) * TAU + randf_range(-0.25, 0.25)
		var spd := randf_range(1.6, 3.2 if is_smash else 2.2)
		var vel := Vector3(cos(ang) * spd, sin(ang) * spd * 0.7 + 0.6, randf_range(-0.8, 0.8))
		_effects.append({
			"kind": "spark",
			"node": spark,
			"mat": smat,
			"vel": vel,
			"age": 0.0,
			"duration": randf_range(0.18, 0.30),
		})


func spawn_bounce_ripple(pos: Vector3, color: Color) -> void:
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.035
	torus.outer_radius = 0.048
	torus.rings = 24
	torus.ring_segments = 6
	ring.mesh = torus
	ring.position = Vector3(pos.x, GameState.TABLE_HEIGHT + 0.004, pos.z)

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(color.r, color.g, color.b, 0.75)
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 1.8
	ring.material_override = mat
	add_child(ring)

	_effects.append({
		"kind": "ring",
		"node": ring,
		"mat": mat,
		"age": 0.0,
		"duration": 0.26,
		"start_scale": 0.4,
		"end_scale": 2.4,
		"base_alpha": 0.75,
		"base_em": 1.8,
	})
