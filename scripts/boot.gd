extends Control
# Cena de abertura LEVE: aparece logo depois do splash do sistema e
# carrega a cena principal (script grande) em segundo plano com barra
# de verdade — nada de ficar parado no splash sem loading.
# A barra continua na tela de loading da cena principal (mesma arte).
var fill: ColorRect
var label: Label
var tip: Label
var t = 0.0
var started = false

func _ready() -> void:
	print("[boot] tela de loading em ", Time.get_ticks_msec(), "ms")
	var bg = TextureRect.new()
	bg.texture = load("res://splash.png")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	add_child(bg)
	var bar_bg = ColorRect.new()
	bar_bg.color = Color(0.03, 0.05, 0.12, 0.92)
	bar_bg.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bar_bg.position = Vector2(-340, -86); bar_bg.size = Vector2(680, 30)
	add_child(bar_bg)
	fill = ColorRect.new()
	fill.color = Color(1, 0.66, 0.12)
	fill.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	fill.position = Vector2(-335, -81); fill.size = Vector2(0, 20)
	add_child(fill)
	label = Label.new()
	label.text = "CARREGANDO"
	label.add_theme_font_size_override("font_size", 30)
	label.add_theme_color_override("font_color", Color(1, 0.94, 0.78))
	label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	label.position = Vector2(-340, -132); label.size = Vector2(680, 40)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(label)
	tip = Label.new()
	tip.text = "Acordando o guerreiro…"
	tip.add_theme_font_size_override("font_size", 20)
	tip.add_theme_color_override("font_color", Color(0.82, 0.92, 1))
	tip.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	tip.position = Vector2(-340, -48); tip.size = Vector2(680, 30)
	tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(tip)
	# primeiro frame desenhado -> só então dispara o carregamento pesado
	await get_tree().process_frame
	await get_tree().process_frame
	ResourceLoader.load_threaded_request("res://scenes/main.tscn")
	started = true

func _process(delta: float) -> void:
	t += delta
	label.text = "CARREGANDO" + ".".repeat(1 + int(t * 2.4) % 3)
	if not started:
		return
	var progress: Array = []
	var status = ResourceLoader.load_threaded_get_status("res://scenes/main.tscn", progress)
	if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		var p = float(progress[0]) if progress.size() > 0 else 0.0
		# cena principal = primeira metade da barra; texturas/mundo/UI
		# completam a outra metade já na tela de loading dela
		fill.size.x = 670.0 * (0.04 + 0.31 * p)
	elif status == ResourceLoader.THREAD_LOAD_LOADED:
		fill.size.x = 670.0 * 0.35
		print("[boot] cena principal carregada em ", Time.get_ticks_msec(), "ms")
		var scene = ResourceLoader.load_threaded_get("res://scenes/main.tscn")
		get_tree().change_scene_to_packed(scene)
	elif status == ResourceLoader.THREAD_LOAD_FAILED:
		tip.text = "Erro ao carregar. Feche e abra o jogo de novo."
		started = false
