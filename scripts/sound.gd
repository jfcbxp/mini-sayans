class_name MSSound
extends Node
# Sons sintetizados em código (sem arquivos externos)
var players: Array = []
var streams := {}
var muted := false
func _ready() -> void:
	for i in 12:
		var p := AudioStreamPlayer.new()
		add_child(p); players.append(p)
	streams["punch"] = _tone(160.0, 60.0, 0.12, 0.5, true)
	streams["hit"] = _tone(220.0, 90.0, 0.15, 0.5, true)
	streams["beam"] = _tone(90.0, 1400.0, 0.45, 0.35, false)
	streams["charge"] = _tone(300.0, 900.0, 0.5, 0.25, false)
	streams["boom"] = _tone(120.0, 30.0, 0.8, 0.8, true)
	streams["trans"] = _tone(200.0, 1600.0, 0.9, 0.45, false)
	streams["scream"] = _scream()
	streams["thunder"] = _tone(90.0, 40.0, 0.7, 0.6, true)
	streams["repel"] = _tone(500.0, 1800.0, 0.35, 0.4, false)
	streams["ki"] = _tone(400.0, 700.0, 0.3, 0.18, false)
func _tone(f0: float, f1: float, dur: float, vol: float, noise: bool) -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	var rng := RandomNumberGenerator.new(); rng.seed = 12345
	for i in n:
		var t := float(i) / n
		var f := lerpf(f0, f1, t)
		phase += TAU * f / rate
		var s := sin(phase)
		if noise: s = s * 0.5 + rng.randf_range(-1.0, 1.0) * 0.7
		s *= vol * (1.0 - t) * minf(1.0, t * 20.0)
		var v := int(clampf(s, -1.0, 1.0) * 32000.0)
		data.encode_s16(i * 2, v)
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = data
	return w
# grito longo da primeira transformação: sobe com vibrato e rasga no fim
func _scream() -> AudioStreamWAV:
	var rate := 22050
	var dur := 3.6
	var n := int(rate * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	var rng := RandomNumberGenerator.new(); rng.seed = 777
	for i in n:
		var t := float(i) / n
		var f := lerpf(180.0, 880.0, pow(t, 1.4)) * (1.0 + sin(t * 90.0) * 0.03)
		phase += TAU * f / rate
		var s := sin(phase) * 0.7 + sin(phase * 2.02) * 0.3
		if t > 0.72: s = s * 0.75 + rng.randf_range(-1.0, 1.0) * 0.35 * (t - 0.72) * 3.0
		s *= 0.5 * minf(1.0, t * 6.0) * (1.0 - pow(maxf(0.0, t - 0.9) / 0.1, 2.0))
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 30000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = data
	return w
func play(name: String, vol_db := -6.0) -> void:
	if muted or not streams.has(name): return
	for p in players:
		if not p.playing:
			p.stream = streams[name]; p.volume_db = vol_db; p.play(); return
