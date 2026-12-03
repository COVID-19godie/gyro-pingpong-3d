extends Node
## Procedural Wii Sports-style Sound Effects (SFX) synthesizer.
## Generates crisp 16-bit 44.1kHz PCM AudioStreamWAV assets at startup.

const SAMPLE_RATE := 44100
const POOL_SIZE := 10

var _streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next_idx: int = 0


func _ready() -> void:
	for i in range(POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.volume_db = -4.0
		add_child(p)
		_players.append(p)

	_streams["hit"] = _make_ping_pong_hit(false)
	_streams["smash"] = _make_ping_pong_hit(true)
	_streams["bounce"] = _make_table_bounce()
	_streams["fault"] = _make_tone_sweep(240.0, 155.0, 0.16, 0.35, false)
	_streams["score_win"] = _make_chime([523.25, 783.99], 0.09, 0.22, 0.38)
	_streams["score_lose"] = _make_chime([392.00, 293.66], 0.11, 0.24, 0.30)
	_streams["victory"] = _make_chime([523.25, 659.25, 783.99, 1046.50], 0.085, 0.35, 0.42)
	_streams["defeat"] = _make_chime([392.00, 329.63, 261.63], 0.12, 0.32, 0.30)
	_streams["ui_click"] = _make_tone_sweep(880.0, 1040.0, 0.045, 0.22, true)
	_streams["ui_start"] = _make_chime([659.25, 987.77], 0.075, 0.26, 0.35)

	GameState.sfx_requested.connect(play_sfx)


func play_sfx(kind: String) -> void:
	if not _streams.has(kind):
		return
	var p := _players[_next_idx]
	_next_idx = (_next_idx + 1) % POOL_SIZE
	p.stream = _streams[kind]
	p.pitch_scale = randf_range(0.96, 1.05) if kind in ["hit", "bounce"] else 1.0
	p.play()


func _make_ping_pong_hit(is_smash: bool) -> AudioStreamWAV:
	var dur := 0.11 if is_smash else 0.075
	var n := int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var env := exp(-t * (28.0 if is_smash else 48.0))
		var f := lerpf(1050.0 if is_smash else 780.0, 180.0 if is_smash else 260.0, clampf(t / 0.03, 0.0, 1.0))
		phase += TAU * f / float(SAMPLE_RATE)
		var body := sin(phase)
		if is_smash:
			body += 0.45 * sin(phase * 0.5)
		var click := randf_range(-1.0, 1.0) * exp(-t * 220.0) * (0.55 if is_smash else 0.35)
		var sample := clampf((body * 0.72 + click) * env * (0.85 if is_smash else 0.68), -1.0, 1.0)
		data.encode_s16(i * 2, int(sample * 32767.0))
	return _wrap_wav(data)


func _make_table_bounce() -> AudioStreamWAV:
	var dur := 0.042
	var n := int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var env := exp(-t * 95.0)
		var f := lerpf(1520.0, 740.0, clampf(t / 0.018, 0.0, 1.0))
		phase += TAU * f / float(SAMPLE_RATE)
		var click := randf_range(-1.0, 1.0) * exp(-t * 320.0) * 0.25
		var sample := clampf((sin(phase) * 0.65 + click) * env * 0.62, -1.0, 1.0)
		data.encode_s16(i * 2, int(sample * 32767.0))
	return _wrap_wav(data)


func _make_tone_sweep(f0: float, f1: float, dur: float, gain: float, bright: bool) -> AudioStreamWAV:
	var n := int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var k := clampf(t / dur, 0.0, 1.0)
		var env := sin(k * PI) * exp(-t * 14.0)
		var f := lerpf(f0, f1, k)
		phase += TAU * f / float(SAMPLE_RATE)
		var w := sin(phase) + (0.25 * sin(phase * 2.0) if bright else 0.0)
		var sample := clampf(w * env * gain, -1.0, 1.0)
		data.encode_s16(i * 2, int(sample * 32767.0))
	return _wrap_wav(data)


func _make_chime(freqs: Array, step_sec: float, tail_sec: float, gain: float) -> AudioStreamWAV:
	var total_dur := step_sec * float(freqs.size() - 1) + tail_sec
	var n := int(SAMPLE_RATE * total_dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in range(n):
		var t := float(i) / float(SAMPLE_RATE)
		var mix := 0.0
		for idx in range(freqs.size()):
			var note_t := t - float(idx) * step_sec
			if note_t >= 0.0:
				var f: float = freqs[idx]
				var env := (1.0 - exp(-note_t * 120.0)) * exp(-note_t * 9.5)
				mix += (sin(TAU * f * note_t) + 0.22 * sin(TAU * f * 2.0 * note_t)) * env
		var sample := clampf(mix * gain / maxf(1.0, sqrt(float(freqs.size()))), -1.0, 1.0)
		data.encode_s16(i * 2, int(sample * 32767.0))
	return _wrap_wav(data)


func _wrap_wav(pcm_data: PackedByteArray) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = pcm_data
	return wav
