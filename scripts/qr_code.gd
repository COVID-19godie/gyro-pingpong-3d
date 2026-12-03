extends RefCounted
## Pure-GDScript ISO/IEC 18004 QR Code generator (Byte mode, Error Correction L, Versions 1-4).
## Works identically on Windows, macOS, and Linux with zero external dependencies.

# Version 1..9 capacities for EC Level L: [size, data_codewords, ec_per_block, blocks, align_coords]
const VERSIONS := {
	1: [21, 19, 7, 1, []],
	2: [25, 34, 10, 1, [6, 18]],
	3: [29, 55, 15, 1, [6, 22]],
	4: [33, 80, 20, 1, [6, 26]],
	5: [37, 108, 26, 1, [6, 30]],
	6: [41, 136, 18, 2, [6, 34]],
	7: [45, 156, 20, 2, [6, 22, 38]],
	8: [49, 194, 24, 2, [6, 24, 42]],
	9: [53, 232, 30, 2, [6, 26, 46]],
}

const VERSION_INFO := {
	7: 0x07C94,
	8: 0x085BC,
	9: 0x09A99,
}

static var _gf_exp: PackedInt32Array = PackedInt32Array()
static var _gf_log: PackedInt32Array = PackedInt32Array()


static func generate_texture(text: String, module_px: int = 8) -> ImageTexture:
	var bytes := text.to_utf8_buffer()
	var ver := _pick_version(bytes.size())
	if ver == -1:
		return null

	_init_gf()
	var cfg: Array = VERSIONS[ver]
	var size: int = cfg[0]
	var data_cw: int = cfg[1]
	var ec_cw: int = cfg[2]
	var blocks: int = cfg[3]
	var align_list: Array = cfg[4]

	var codewords := _encode_data(bytes, data_cw)
	var all_cw := PackedByteArray()
	if blocks == 1:
		var ec := _rs_encode(codewords, ec_cw)
		all_cw.append_array(codewords)
		all_cw.append_array(ec)
	else:
		var blk_len := data_cw / blocks
		var data_blocks: Array[PackedByteArray] = []
		var ec_blocks: Array[PackedByteArray] = []
		for b in range(blocks):
			var slice := codewords.slice(b * blk_len, (b + 1) * blk_len)
			data_blocks.append(slice)
			ec_blocks.append(_rs_encode(slice, ec_cw))
		for i in range(blk_len):
			for b in range(blocks):
				all_cw.append(data_blocks[b][i])
		for i in range(ec_cw):
			for b in range(blocks):
				all_cw.append(ec_blocks[b][i])

	# Build base matrix (-1 = empty, 0 = white, 1 = black) and function mask
	var mat := PackedInt32Array()
	mat.resize(size * size)
	mat.fill(-1)
	var is_func := PackedByteArray()
	is_func.resize(size * size)
	is_func.fill(0)

	_place_finder(mat, is_func, size, 0, 0)
	_place_finder(mat, is_func, size, size - 7, 0)
	_place_finder(mat, is_func, size, 0, size - 7)
	_place_timing(mat, is_func, size)
	for ay in align_list:
		for ax in align_list:
			var ix := int(ax)
			var iy := int(ay)
			if (ix == 6 and iy == 6) or (ix == 6 and iy == size - 7) or (ix == size - 7 and iy == 6):
				continue
			_place_alignment(mat, is_func, size, ix, iy)
	# Dark module
	mat[(4 * ver + 9) * size + 8] = 1
	is_func[(4 * ver + 9) * size + 8] = 1
	# Reserve format info strips
	_reserve_format(is_func, size)
	if ver >= 7:
		_place_version_info(mat, is_func, size, ver)

	_place_data_bits(mat, is_func, size, all_cw)

	# Choose best mask (0..7)
	var best_mask := 0
	var best_pen := 999999999
	for m in range(8):
		var cand := _apply_mask(mat, is_func, size, m)
		_place_format(cand, size, m)
		var pen := _penalty(cand, size)
		if pen < best_pen:
			best_pen = pen
			best_mask = m

	var final_mat := _apply_mask(mat, is_func, size, best_mask)
	_place_format(final_mat, size, best_mask)

	var quiet := 4
	var full_mod := size + quiet * 2
	var img_px := full_mod * module_px
	var img := Image.create(img_px, img_px, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)

	for my in range(size):
		for mx in range(size):
			if final_mat[my * size + mx] == 1:
				var rect := Rect2i((mx + quiet) * module_px, (my + quiet) * module_px, module_px, module_px)
				img.fill_rect(rect, Color.BLACK)

	return ImageTexture.create_from_image(img)


static func _pick_version(byte_len: int) -> int:
	# 4-bit mode + 8-bit count + payload + 4-bit terminator -> need 2 + byte_len bytes <= data_cw
	for v in [1, 2, 3, 4, 5, 6, 7, 8, 9]:
		if byte_len + 2 <= int(VERSIONS[v][1]):
			return v
	return -1


static func _encode_data(bytes: PackedByteArray, data_cw: int) -> PackedByteArray:
	var bits: Array[int] = []
	# Mode: 0100 (Byte)
	_push_bits(bits, 0b0100, 4)
	# Char count (8 bits for v1-v9)
	_push_bits(bits, bytes.size(), 8)
	for b in bytes:
		_push_bits(bits, b, 8)
	# Terminator (up to 4 zeros)
	var max_bits := data_cw * 8
	for _i in range(mini(4, max_bits - bits.size())):
		bits.append(0)
	while bits.size() % 8 != 0:
		bits.append(0)

	var out := PackedByteArray()
	for i in range(0, bits.size(), 8):
		var val := 0
		for j in range(8):
			val = (val << 1) | bits[i + j]
		out.append(val)

	var pad_idx := 0
	while out.size() < data_cw:
		out.append(0xEC if (pad_idx % 2 == 0) else 0x11)
		pad_idx += 1
	return out


static func _push_bits(bits: Array[int], val: int, count: int) -> void:
	for i in range(count - 1, -1, -1):
		bits.append((val >> i) & 1)


static func _init_gf() -> void:
	if _gf_exp.size() > 0:
		return
	_gf_exp.resize(512)
	_gf_log.resize(256)
	var x := 1
	for i in range(255):
		_gf_exp[i] = x
		_gf_log[x] = i
		x <<= 1
		if x & 0x100:
			x ^= 0x11D
	for i in range(255, 512):
		_gf_exp[i] = _gf_exp[i - 255]


static func _gf_mul(a: int, b: int) -> int:
	if a == 0 or b == 0:
		return 0
	return _gf_exp[_gf_log[a] + _gf_log[b]]


static func _rs_encode(data: PackedByteArray, ec_len: int) -> PackedByteArray:
	var gen: Array[int] = [1]
	for i in range(ec_len):
		var next_gen: Array[int] = []
		next_gen.resize(gen.size() + 1)
		next_gen.fill(0)
		var factor := _gf_exp[i]
		for j in range(gen.size()):
			next_gen[j] ^= gen[j]
			next_gen[j + 1] ^= _gf_mul(gen[j], factor)
		gen = next_gen

	var rem: Array[int] = []
	rem.resize(data.size() + ec_len)
	rem.fill(0)
	for i in range(data.size()):
		rem[i] = data[i]

	for i in range(data.size()):
		var coef: int = rem[i]
		if coef != 0:
			for j in range(gen.size()):
				rem[i + j] ^= _gf_mul(gen[j], coef)

	var ec := PackedByteArray()
	for i in range(data.size(), rem.size()):
		ec.append(rem[i])
	return ec


static func _set_func(mat: PackedInt32Array, is_func: PackedByteArray, size: int, x: int, y: int, val: int) -> void:
	if x < 0 or y < 0 or x >= size or y >= size:
		return
	mat[y * size + x] = val
	is_func[y * size + x] = 1


static func _place_finder(mat: PackedInt32Array, is_func: PackedByteArray, size: int, ox: int, oy: int) -> void:
	for dy in range(-1, 8):
		for dx in range(-1, 8):
			var x := ox + dx
			var y := oy + dy
			if x < 0 or y < 0 or x >= size or y >= size:
				continue
			var on_border := (dx == -1 or dx == 7 or dy == -1 or dy == 7)
			var is_black := false
			if not on_border:
				var ring := maxi(absi(dx - 3), absi(dy - 3))
				is_black = (ring != 2)
			_set_func(mat, is_func, size, x, y, 1 if is_black else 0)


static func _place_timing(mat: PackedInt32Array, is_func: PackedByteArray, size: int) -> void:
	for i in range(8, size - 8):
		var v := 1 if (i % 2 == 0) else 0
		_set_func(mat, is_func, size, i, 6, v)
		_set_func(mat, is_func, size, 6, i, v)


static func _place_alignment(mat: PackedInt32Array, is_func: PackedByteArray, size: int, cx: int, cy: int) -> void:
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var ring := maxi(absi(dx), absi(dy))
			_set_func(mat, is_func, size, cx + dx, cy + dy, 1 if (ring != 1) else 0)


static func _reserve_format(is_func: PackedByteArray, size: int) -> void:
	for i in range(9):
		is_func[8 * size + i] = 1
		is_func[i * size + 8] = 1
	for i in range(8):
		is_func[8 * size + (size - 1 - i)] = 1
		is_func[(size - 1 - i) * size + 8] = 1


static func _place_version_info(mat: PackedInt32Array, is_func: PackedByteArray, size: int, ver: int) -> void:
	var bits: int = int(VERSION_INFO.get(ver, 0))
	for i in range(18):
		var bit := (bits >> i) & 1
		var r := i / 3
		var c := size - 11 + (i % 3)
		_set_func(mat, is_func, size, c, r, bit)
		_set_func(mat, is_func, size, r, c, bit)


static func _place_data_bits(mat: PackedInt32Array, is_func: PackedByteArray, size: int, cw: PackedByteArray) -> void:
	var bit_idx := 0
	var total_bits := cw.size() * 8
	var x := size - 1
	var upward := true
	while x > 0:
		if x == 6:
			x -= 1
		for step in range(size):
			var y := (size - 1 - step) if upward else step
			for dx in [0, -1]:
				var xx: int = x + int(dx)
				if is_func[y * size + xx] == 0:
					var b := 0
					if bit_idx < total_bits:
						b = (cw[bit_idx >> 3] >> (7 - (bit_idx & 7))) & 1
						bit_idx += 1
					mat[y * size + xx] = b
		x -= 2
		upward = not upward


static func _apply_mask(mat: PackedInt32Array, is_func: PackedByteArray, size: int, mask: int) -> PackedInt32Array:
	var out := mat.duplicate()
	for y in range(size):
		for x in range(size):
			if is_func[y * size + x] == 1:
				continue
			var flip := false
			match mask:
				0: flip = ((x + y) % 2 == 0)
				1: flip = (y % 2 == 0)
				2: flip = (x % 3 == 0)
				3: flip = ((x + y) % 3 == 0)
				4: flip = (((y / 2) + (x / 3)) % 2 == 0)
				5: flip = (((x * y) % 2) + ((x * y) % 3) == 0)
				6: flip = ((((x * y) % 2) + ((x * y) % 3)) % 2 == 0)
				7: flip = ((((x + y) % 2) + ((x * y) % 3)) % 2 == 0)
			if flip:
				out[y * size + x] ^= 1
	return out


static func _place_format(mat: PackedInt32Array, size: int, mask: int) -> void:
	# Format bits for EC Level L (01) + 3-bit mask, BCH(15,5) + XOR 0x5412
	var data := (0b01 << 3) | mask
	var rem := data << 10
	for i in range(14, 9, -1):
		if (rem >> i) & 1:
			rem ^= (0b10100110111 << (i - 10))
	var fmt := ((data << 10) | rem) ^ 0x5412

	# Copy 1 (around top-left finder): bits 14..0
	for i in range(6):
		var bit_msb := (fmt >> (14 - i)) & 1
		mat[8 * size + i] = bit_msb
		mat[i * size + 8] = (fmt >> i) & 1
	mat[8 * size + 7] = (fmt >> 8) & 1
	mat[8 * size + 8] = (fmt >> 7) & 1
	mat[7 * size + 8] = (fmt >> 6) & 1

	# Copy 2 (bottom-left vertical bits 14..8, top-right horizontal bits 7..0)
	for i in range(7):
		mat[(size - 1 - i) * size + 8] = (fmt >> (14 - i)) & 1
	for i in range(8):
		mat[8 * size + (size - 8 + i)] = (fmt >> (7 - i)) & 1


static func _penalty(mat: PackedInt32Array, size: int) -> int:
	var pen := 0
	for y in range(size):
		var run := 1
		for x in range(1, size):
			if mat[y * size + x] == mat[y * size + x - 1]:
				run += 1
				if run == 5:
					pen += 3
				elif run > 5:
					pen += 1
			else:
				run = 1
	for x in range(size):
		var run := 1
		for y in range(1, size):
			if mat[y * size + x] == mat[(y - 1) * size + x]:
				run += 1
				if run == 5:
					pen += 3
				elif run > 5:
					pen += 1
			else:
				run = 1
	return pen
