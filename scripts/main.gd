extends Node2D
# Mini Sayans — versão Godot/GDScript, alinhada com a versão HTML aprovada
# (mesmas mecânicas, números e visual). Solo com bots + Coop online
# (WebRTC/PeerJS com fallback MQTT, host autoritativo — ver net.gd).
const D = preload("res://scripts/data.gd")
const NetScript = preload("res://scripts/net.gd")
var tex = {}
var state = "menu" # menu | lobby | play | over
var net_mode = "solo" # solo | host | guest
var time = 0.0
var fighters: Array = []
var player: Fighter = null
var beams: Array = []
var clashes: Array = []
var vanish = null # luta intensa (choque de socos)
var vanish_cd = 0.0
var projectiles: Array = []
var particles: Array = []
var floaters: Array = []
var bolts: Array = []
var ghosts: Array = [] # afterimages da luta intensa
var props: Array = []
var lakes: Array = []
var decals: Array = []
var water_fx: Array = []
var water_event_at = -9.0
var dummy = {"pos": Vector2(2400, 1600), "lean": 0.0, "lean_v": 0.0, "flash": 0.0, "hits": 0}
var cam: Camera2D
var shake = 0.0
var flash_a = 0.0
var flash_col = Color.WHITE
var trans_dark = 0.0 # céu escurecendo na 1ª transformação (épica)
var boom_fx = null # impacto no mundo: rachaduras/poeira no pedregulho
var boom_count = 0
var cine = null # CINEMÁTICA anime local: arremessado nas pedras (só a vítima vê)
var cine_count = 0
var cine_done = 0
var cine_layer: CanvasLayer
var cine_view: Control
var boomtest = false
var boom_stage = 0
var boom_t = 0.0
var banner_t = 0.0
var rng = RandomNumberGenerator.new()
var sound: MSSound
var day_t = 0.335
var weather = "sun"
var weather_t = 50.0
var bolt_t = 3.0
var planet_stage = 0 # 0 normal, 1 lava, 2 morte do planeta (60s), 3 explodiu
var planet_t = 0.0 # segundos restantes dos 60s (stage 2)
var planet_pending_t = 0.0
# sequência de 60s igual ao HTML (updatePlanetDoom)
var doom_blast_t = 0.0
var doom_crack_t = 0.0
var doom_bolt_t = 0.0
var doom_rumble_t = 0.0
var doom_msg_stage = 0
var doom_count_stage = 6
var doom_ash_acc = 0.0
var doom_cracks: Array = [] # {pts: PackedVector2Array, w}
var explosions: Array = [] # {pos,r,t,life,seed,delay} fogo animado
var over_show_t = 0.0
var doom_blasts_total = 0
var doom_cracks_total = 0
var planettest = false
var planettest_t = 0.0
var planettest_stage = 0
var planettest_start_t = -1.0
var planettest_blasts_at = {}
var next_id = 1
var next_clash_id = 1
var sel_color = 0
var sel_hair = 0
# entrada
var touch_flags = {}
var joy_active = false
var joy_id = -1
var joy_base = Vector2.ZERO
var joy_vec = Vector2.ZERO
var joy_strong_dir = Vector2.ZERO
var last_joy_release = {"vec": Vector2.ZERO, "at": -99.0}
var last_dir_tap = {"dir": Vector2.ZERO, "at": -99.0}
# coop
var net = null
var room_code = ""
var lobby_players: Array = [] # {session,name,color,hair}
var bots_fill = true
var game_started = false
var join_deadline = 0.0
var last_snapshot_at = -99.0
var snap_timer = 0.0
var input_timer = 0.0
var event_queue: Array = []
var sig_base = NetScript.DEFAULT_SIG
var mqtt_url = NetScript.DEFAULT_MQTT
# autotest / screenshots
var autotest = false
var autotest_t = 0.0
var autotest_clash_forced = false
var autotest_vanish_forced = false
var coop_test = "" # host | join
var kbtest = false
var beamtest = false
var beam_stage = 0
var beam_t = 0.0
var beam_a0 = 0.0
var beam_results = {}
var kitest = false
var ki_stage = 0
var ki_t = 0.0
var ki_results = {}
var kb_stage = 0
var kb_t = 0.0
var kb_start = Vector2.ZERO
var kb_max_x = 0.0
var kb_no_control = true
var kb_results = {}
var watertest = false
var water_t2 = 0.0
var water_stage = 0
var water_frames: Array = []
var water_last_usec = 0
var water_draw_calls = 0.0
var shot_name = ""
var cine_form_override = -1
var shot_t = 0.0
var coop_test_t = 0.0
var coop_test_logged = false
var test_input = null
var font: Font
var ready_done = false # loading próprio terminou
var loading_layer: CanvasLayer
var loading_fill: ColorRect
var loading_label: Label
var loading_tip: Label
var loading_t = 0.0
var loading_frac = 0.0
# UI
var ui: CanvasLayer
var menu_panel: PanelContainer
var lobby_panel: PanelContainer
var lobby_title: Label
var lobby_list: Label
var lobby_status: Label
var lobby_start_btn: Button
var bots_check: CheckBox
var hud: Control
var over_panel: PanelContainer
var name_edit: LineEdit
var code_edit: LineEdit
var menu_status: Label
var hair_label: Label
var preview: Control
var hp_fill: ColorRect; var ki_fill: ColorRect
var hp_txt: Label; var ki_txt: Label
var pname_label: Label; var pform_label: Label
var bp_label: Label; var next_form_label: Label
var banner_label: Label
var hint_label: Label
var clock_label: Label
var room_label: Label
var minimap: Control
var clash_bar: Control
var clash_title: Label
var clash_names_a: Label; var clash_names_b: Label
var clash_fill_a: ColorRect; var clash_fill_b: ColorRect
var clash_sub: Label
var charge_wrap: Control
var charge_fill: ColorRect
var charge_label: Label
var action_btns = {}
var color_btns: Array = []

const SPAWNS := [Vector2(2400,1880), Vector2(1960,1360), Vector2(2860,1840),
	Vector2(2400,1120), Vector2(1520,1880), Vector2(3300,1400)]

class Preview:
	extends Control
	var main = null
	func _draw() -> void:
		if main == null: return
		# mesmo desenho em camadas do jogo (corpo + cabelo do estilo/cor)
		var sz = 112.0
		var center = Vector2(size.x/2, size.y - 6)
		var ring_col = Color.html(D.BEAM_HEX[main.sel_color])
		var pts = PackedVector2Array()
		for i in 33:
			var a = TAU * i / 32.0
			pts.append(center + Vector2(cos(a) * 34.0, sin(a) * 10.0))
		draw_polyline(pts, ring_col, 3.0)
		main._draw_warrior_on(self, center, sz, 0, 0, main.sel_color,
			main.sel_hair, false, 0.0, Color.WHITE)

class Cine:
	extends Control
	var main = null
	func _draw() -> void:
		if main != null: main._draw_cinematic(self)

class Minimap:
	extends Control
	var main = null
	func _draw() -> void:
		if main == null: return
		var sb = StyleBoxFlat.new()
		sb.bg_color = Color(0.05, 0.02, 0.02, 0.85) if main.planet_stage >= 2 \
			else Color(0.16, 0.07, 0.04, 0.8) if main.planet_stage == 1 \
			else Color(0.08, 0.24, 0.11, 0.72)
		sb.border_color = Color(1,1,1,0.32)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(10)
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		for l in main.lakes:
			draw_circle(l.pos / D.WORLD * size, 6.0,
				Color(1,0.45,0.1,0.9) if main.planet_stage >= 1 else Color(0.2,0.5,0.9,0.85))
		for c in main.doom_cracks: # rachaduras de lava no minimapa
			var pts = PackedVector2Array()
			for q in c.pts: pts.append(q / D.WORLD * size)
			draw_polyline(pts, Color(1,0.45,0.1,0.9), 1.6)
		draw_circle(main.dummy.pos / D.WORLD * size, 3.0, Color.YELLOW)
		for f in main.fighters:
			if f.dead: continue
			var c = Color.html(D.BEAM_HEX[f.beam_color])
			draw_circle(f.pos / D.WORLD * size, 4.0 if f == main.player else 3.0, c)
			if f == main.player:
				draw_arc(f.pos / D.WORLD * size, 6.5, 0, TAU, 16, Color.WHITE, 1.5)

# Botão de ação desenhado (círculo com brilho, ícone e rótulo limpos,
# no padrão dos botões do HTML; sem foco/quadrado feio)
class ActionButton:
	extends Control
	var label = ""
	var sub = ""
	var icon = ""
	var col = Color(0.3, 0.5, 0.9)
	var held = false
	var active = false # estado ligado (voando/defendendo)
	var main = null
	var flag = ""
	func _init(p_label: String, p_sub: String, p_icon: String, p_col: Color, p_flag: String) -> void:
		label = p_label; sub = p_sub; icon = p_icon; col = p_col; flag = p_flag
		mouse_filter = Control.MOUSE_FILTER_STOP
	func _gui_input(ev: InputEvent) -> void:
		if ev is InputEventScreenTouch or ev is InputEventMouseButton:
			var pressed: bool = ev.pressed
			if pressed != held:
				held = pressed
				if main != null:
					main.touch_flags[flag] = pressed
				queue_redraw()
			accept_event()
	func _draw() -> void:
		var center = size / 2
		var r = minf(size.x, size.y) / 2
		var pill = size.x > size.y * 1.4
		var base_col = col
		if held: base_col = col.lightened(0.38)
		# sombra + corpo com "gradiente" em camadas
		if pill:
			var rect = Rect2(Vector2(2, 4), size - Vector2(4, 4))
			var sb = StyleBoxFlat.new()
			sb.bg_color = Color(0,0,0,0.35); sb.set_corner_radius_all(int(r))
			draw_style_box(sb, rect)
			var sb2 = StyleBoxFlat.new()
			sb2.bg_color = Color(base_col, 0.92); sb2.set_corner_radius_all(int(r))
			sb2.border_color = Color(1,1,1,0.85 if active else 0.55)
			sb2.set_border_width_all(3 if active else 2)
			draw_style_box(sb2, Rect2(Vector2(0, 0), size - Vector2(0, 4)))
			var sb3 = StyleBoxFlat.new()
			sb3.bg_color = Color(1,1,1,0.20); sb3.set_corner_radius_all(int(r * 0.8))
			draw_style_box(sb3, Rect2(Vector2(8, 5), Vector2(size.x - 16, size.y * 0.42)))
		else:
			draw_circle(center + Vector2(0, 4), r - 1, Color(0,0,0,0.35))
			draw_circle(center, r - 1, Color(base_col.darkened(0.25), 0.92))
			draw_circle(center + Vector2(0, -r * 0.12), r * 0.88, Color(base_col, 0.95))
			draw_circle(center + Vector2(-r * 0.3, -r * 0.42), r * 0.42, Color(1,1,1,0.28))
			draw_arc(center, r - 1.5, 0, TAU, 40, Color(1,1,1,0.9 if active else 0.55), 3.0 if active else 2.0)
		_draw_icon(center + Vector2(0, -r * 0.34) if not pill else Vector2(34, size.y / 2), r * 0.34)
		var fnt = get_theme_default_font()
		var fs = 15 if not pill else 17
		var tw = fnt.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		while tw > size.x * 0.94 and fs > 9:
			fs -= 1
			tw = fnt.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var lp = center + Vector2(-tw / 2, r * 0.34) if not pill else Vector2(size.x / 2 - tw / 2 + 14, size.y / 2 + 6)
		draw_string(fnt, lp + Vector2(1, 2), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0,0,0,0.65))
		draw_string(fnt, lp, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
		if sub != "":
			var sw = fnt.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
			draw_string(fnt, center + Vector2(-sw / 2, r * 0.62), sub,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1,1,1,0.85))
	func _draw_icon(c: Vector2, s: float) -> void:
		var w = Color(1,1,1,0.96)
		match icon:
			"punch": # punho: dedos + palma
				for i in 4:
					draw_circle(c + Vector2(-s * 0.55 + i * s * 0.37, -s * 0.42), s * 0.24, w)
				draw_circle(c + Vector2(0, s * 0.12), s * 0.62, w)
				draw_circle(c + Vector2(-s * 0.62, s * 0.3), s * 0.3, w)
			"beam": # esfera + raio
				draw_circle(c + Vector2(-s * 0.45, 0), s * 0.45, w)
				var pts = PackedVector2Array([c + Vector2(-s * 0.1, -s * 0.5),
					c + Vector2(s * 1.05, -s * 0.22), c + Vector2(s * 1.05, s * 0.22),
					c + Vector2(-s * 0.1, s * 0.5)])
				draw_colored_polygon(pts, w)
			"guard": # escudo
				var pts2 = PackedVector2Array([c + Vector2(0, -s), c + Vector2(s * 0.8, -s * 0.65),
					c + Vector2(s * 0.8, s * 0.15), c + Vector2(0, s), c + Vector2(-s * 0.8, s * 0.15),
					c + Vector2(-s * 0.8, -s * 0.65)])
				draw_colored_polygon(pts2, w)
				var pts3 = PackedVector2Array([c + Vector2(0, -s * 0.7), c + Vector2(s * 0.52, -s * 0.45),
					c + Vector2(s * 0.52, s * 0.1), c + Vector2(0, s * 0.68), c + Vector2(-s * 0.52, s * 0.1),
					c + Vector2(-s * 0.52, -s * 0.45)])
				draw_colored_polygon(pts3, Color(col.darkened(0.35), 0.9))
			"fly": # asas
				for side in [-1, 1]:
					var pts4 = PackedVector2Array([c, c + Vector2(side * s * 1.15, -s * 0.55),
						c + Vector2(side * s * 0.95, s * 0.05), c + Vector2(side * s * 1.1, s * 0.45),
						c + Vector2(side * s * 0.35, s * 0.55)])
					draw_colored_polygon(pts4, w)
				draw_circle(c, s * 0.3, w)
			"trans": # estrela
				var pts5 = PackedVector2Array()
				for i in 10:
					var a = -PI / 2 + i * PI / 5
					var rr = s if i % 2 == 0 else s * 0.45
					pts5.append(c + Vector2(cos(a), sin(a)) * rr)
				draw_colored_polygon(pts5, w)
			"ki": # raio
				var pts6 = PackedVector2Array([c + Vector2(s * 0.25, -s), c + Vector2(-s * 0.55, s * 0.18),
					c + Vector2(-s * 0.05, s * 0.18), c + Vector2(-s * 0.25, s),
					c + Vector2(s * 0.55, -s * 0.18), c + Vector2(s * 0.05, -s * 0.18)])
				draw_colored_polygon(pts6, w)

func _ready() -> void:
	rng.seed = 20261222
	font = SystemFont.new()
	var args = OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--sig="): sig_base = a.trim_prefix("--sig=")
		elif a.begins_with("--mqtt="): mqtt_url = a.trim_prefix("--mqtt=")
		elif a.begins_with("--shot="): shot_name = a.trim_prefix("--shot=")
		elif a.begins_with("--cineform="): cine_form_override = int(a.trim_prefix("--cineform="))
		elif a == "--autotest": autotest = true
		elif a == "--kbtest": kbtest = true
		elif a == "--beamtest": beamtest = true
		elif a == "--kitest": kitest = true
		elif a == "--planettest": planettest = true
		elif a == "--boomtest": boomtest = true
		elif a == "--watertest": watertest = true
		elif a == "--coop-host": coop_test = "host"
		elif a == "--coop-join": coop_test = "join"
	var test_mode = autotest or kbtest or kitest or planettest or boomtest or beamtest or watertest or coop_test != "" \
		or (shot_name != "" and shot_name != "loading")
	if test_mode:
		_finish_ready()
	elif shot_name == "loading":
		_build_loading()
		_set_loading(0.62, "Carregando guerreiros…")
	else:
		# abertura NOSSA: splash do Mini Sayans + barra animada enquanto
		# o pesado carrega em etapas (nada de logo do Godot esperando)
		_build_loading()
		_load_async()

func _finish_ready() -> void:
	_load_textures()
	_gen_world()
	cam = Camera2D.new()
	cam.position = Vector2(2400, 1880)
	cam.zoom = Vector2(0.9, 0.9)
	add_child(cam)
	cam.make_current()
	sound = MSSound.new()
	add_child(sound)
	_build_ui()
	_show_menu()
	ready_done = true
	if boomtest:
		name_edit.text = "Teste"
		_start_solo()
		print("[boomtest] iniciado")
	elif kbtest or kitest or planettest or beamtest or watertest:
		name_edit.text = "Teste"
		_start_solo()
		print("[watertest] iniciado" if watertest else "[beamtest] iniciado" if beamtest else "[planettest] iniciado" if planettest else "[kbtest] iniciado" if kbtest else "[kitest] iniciado")
	elif autotest:
		name_edit.text = "Teste"
		_start_solo()
		player.bp_base = 9000.0; player.bp_cur = 8000.0; player.check_unlock()
		print("[autotest] partida iniciada, lutadores=", fighters.size())
	elif coop_test != "":
		_coop_test_start()
	elif shot_name != "":
		_shot_stage()

func _build_loading() -> void:
	loading_layer = CanvasLayer.new()
	loading_layer.layer = 20
	add_child(loading_layer)
	var bg = TextureRect.new()
	bg.texture = load("res://splash.png")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	loading_layer.add_child(bg)
	var bar_bg = ColorRect.new()
	bar_bg.color = Color(0.03, 0.05, 0.12, 0.92)
	bar_bg.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	bar_bg.position = Vector2(-340, -86); bar_bg.size = Vector2(680, 30)
	loading_layer.add_child(bar_bg)
	loading_fill = ColorRect.new()
	loading_fill.color = Color(1, 0.66, 0.12)
	loading_fill.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	loading_fill.position = Vector2(-335, -81); loading_fill.size = Vector2(0, 20)
	loading_layer.add_child(loading_fill)
	loading_label = _mk_label("CARREGANDO", 30, Color(1, 0.94, 0.78))
	loading_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	loading_label.position = Vector2(-340, -132); loading_label.size = Vector2(680, 40)
	loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	loading_layer.add_child(loading_label)
	loading_tip = _mk_label("", 20, Color(0.82, 0.92, 1))
	loading_tip.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	loading_tip.position = Vector2(-340, -48); loading_tip.size = Vector2(680, 30)
	loading_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	loading_layer.add_child(loading_tip)

func _set_loading(frac: float, tip: String) -> void:
	loading_frac = frac
	if loading_fill != null:
		loading_fill.size.x = 670.0 * clampf(frac, 0.0, 1.0)
	if loading_tip != null:
		loading_tip.text = tip

func _load_async() -> void:
	# A barra já vem em ~35% da cena boot (cena principal carregada em
	# segundo plano). Aqui o pesado carrega em ETAPAS, cedendo frame
	# entre elas pra barra andar de verdade (feedback do João: ficava
	# parado no splash e o loading completava de uma vez).
	var t0 = Time.get_ticks_msec()
	print("[loading] cena principal em ", t0, "ms")
	_set_loading(0.38, "Carregando guerreiros…")
	await get_tree().process_frame
	_load_tex_base()
	_set_loading(0.52, "Carregando cabelos…")
	await get_tree().process_frame
	_load_tex_hair()
	_set_loading(0.66, "Carregando roupas e poderes…")
	await get_tree().process_frame
	_load_tex_colors()
	_set_loading(0.76, "Carregando auras…")
	await get_tree().process_frame
	_load_tex_aura()
	_set_loading(0.84, "Criando o planeta…")
	await get_tree().process_frame
	_gen_world()
	cam = Camera2D.new()
	cam.position = Vector2(2400, 1880)
	cam.zoom = Vector2(0.9, 0.9)
	add_child(cam)
	cam.make_current()
	sound = MSSound.new()
	add_child(sound)
	_set_loading(0.92, "Preparando o menu…")
	await get_tree().process_frame
	_build_ui()
	_show_menu()
	ready_done = true
	_set_loading(1.0, "Pronto pra lutar!")
	print("[loading] menu pronto em ", Time.get_ticks_msec(), "ms")
	await get_tree().process_frame
	var tw = create_tween()
	tw.tween_property(loading_layer, "offset:y", -40.0, 0.35)
	tw.parallel().tween_property(loading_fill, "modulate:a", 0.0, 0.35)
	await tw.finished
	if loading_layer != null:
		loading_layer.queue_free()
		loading_layer = null

func _load_textures() -> void:
	_load_tex_base()
	_load_tex_hair()
	_load_tex_colors()
	_load_tex_aura()

func _load_tex_base() -> void:
	for n in ["body","hair","hair-long","scenery","power","aura",
			"grass-tile","cracked-tile","crater-stamp","burnt-stamp","dirt-stamp",
			"water-stamp","ripple-stamp","trench-stamp","hair-long-warp"]:
		tex[n] = load("res://assets/tiles/%s.webp" % n)

func _load_tex_hair() -> void:
	# cores + variantes de cúpula (Liso/Rabo/Raspado) PRÉ-GERADAS em
	# assets — gerar pixel a pixel na abertura era o que segurava o
	# splash (24 folhas 2048x1024 varridas em GDScript).
	for k in ["gold","red","blue","blueevo","silver","ego","uisign"]:
		tex["hair-" + k] = load("res://assets/tiles/hair-%s.webp" % k)
		tex["hair-long-" + k] = load("res://assets/tiles/hair-long-%s.webp" % k)
	for sheet in ["hair","hair-gold","hair-red","hair-blue","hair-blueevo",
			"hair-silver","hair-ego","hair-uisign"]:
		for kind in ["smooth","pony","buzz"]:
			tex[sheet + "-dome-" + kind] = load(
				"res://assets/tiles/%s-dome-%s.webp" % [sheet, kind])

func _load_tex_colors() -> void:
	for i in 7:
		tex["body-%d" % i] = load("res://assets/tiles/body-%d.webp" % i)
		tex["body-%d-ssj4" % i] = load("res://assets/tiles/body-%d-ssj4.webp" % i)
		tex["power-%d" % i] = load("res://assets/tiles/power-%d.webp" % i)

func _load_tex_aura() -> void:
	for i in 13: tex["aura-%d" % i] = load("res://assets/tiles/aura-%d.webp" % i)

func _gen_world() -> void:
	# mesmos lagos/crateras da versão HTML
	lakes = [
		{"pos": Vector2(340,280), "rad": Vector2(430,270)},
		{"pos": Vector2(4480,2840), "rad": Vector2(380,250)},
		{"pos": Vector2(2400,400), "rad": Vector2(360,205)},
		{"pos": Vector2(620,1920), "rad": Vector2(330,230)},
		{"pos": Vector2(4180,1150), "rad": Vector2(350,225)},
		{"pos": Vector2(2500,2840), "rad": Vector2(390,215)}]
	var craters = [Vector2(2400,1600), Vector2(1280,2240), Vector2(3640,1000),
		Vector2(1960,760), Vector2(3560,2380), Vector2(900,720)]
	var r = RandomNumberGenerator.new(); r.seed = 777
	props.clear(); decals.clear()
	for i in 340:
		var p = Vector2(r.randf_range(80, D.WORLD.x-80), r.randf_range(80, D.WORLD.y-80))
		if _in_lake(p, 30) or p.distance_to(dummy.pos) < 260: continue
		var kind = D.SC_PINE if r.randf() < 0.78 else D.SC_BIGTREE
		props.append({"pos": p, "kind": kind, "s": r.randf_range(150, 240), "dead": false, "burn": 0.0, "tree": true})
	for i in 130:
		var p = Vector2(r.randf_range(60, D.WORLD.x-60), r.randf_range(60, D.WORLD.y-60))
		if _in_lake(p, 10) or p.distance_to(dummy.pos) < 200: continue
		var kind = [D.SC_BIGROCK, D.SC_SMALLROCK, D.SC_BUSH][r.randi_range(0,2)]
		props.append({"pos": p, "kind": kind, "s": r.randf_range(70, 150), "dead": false, "burn": 0.0, "tree": false})
	for c in craters:
		decals.append({"pos": c, "kind": D.SC_CRATER, "s": 340.0, "rot": r.randf()*TAU})

func _in_lake(p: Vector2, margin: float) -> bool:
	for l in lakes:
		var d: Vector2 = (p - l.pos) / (l.rad + Vector2(margin, margin))
		if d.length() < 1.0: return true
	return false

func _lake_at(p: Vector2, margin := 0.0) -> bool:
	return _in_lake(p, margin)

# ---------------- UI ----------------
func _mk_label(txt: String, size_px := 20, col := Color.WHITE) -> Label:
	var l = Label.new(); l.text = txt
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_shadow_color", Color(0,0,0,0.8))
	l.add_theme_constant_override("shadow_offset_x", 2)
	l.add_theme_constant_override("shadow_offset_y", 2)
	return l

func _panel_style(bg: Color, border: Color, radius := 18) -> StyleBoxFlat:
	var sb = StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0,0,0,0.45)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 4)
	sb.content_margin_left = 18; sb.content_margin_right = 18
	sb.content_margin_top = 14; sb.content_margin_bottom = 14
	return sb

func _big_button(txt: String, col_top: Color, col_bot: Color) -> Button:
	var b = Button.new(); b.text = txt
	b.custom_minimum_size = Vector2(0, 54)
	b.add_theme_font_size_override("font_size", 20)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_shadow_color", Color(0,0,0,0.6))
	b.add_theme_constant_override("shadow_offset_x", 1)
	b.add_theme_constant_override("shadow_offset_y", 2)
	b.focus_mode = Control.FOCUS_NONE
	for state_name in ["normal", "hover", "pressed", "disabled"]:
		var sb = StyleBoxFlat.new()
		sb.bg_color = col_bot if state_name == "pressed" else col_top
		if state_name == "disabled": sb.bg_color = Color(col_top, 0.45)
		sb.set_corner_radius_all(14)
		sb.border_color = Color(1,1,1,0.35)
		sb.set_border_width_all(1)
		sb.shadow_color = Color(0,0,0,0.4)
		sb.shadow_size = 6
		sb.shadow_offset = Vector2(0, 3)
		b.add_theme_stylebox_override(state_name, sb)
	return b

func _build_ui() -> void:
	ui = CanvasLayer.new(); add_child(ui)
	# ---- menu ----
	menu_panel = PanelContainer.new()
	menu_panel.add_theme_stylebox_override("panel",
		_panel_style(Color(0.035, 0.11, 0.06, 0.92), Color(1, 0.89, 0.48, 0.45), 22))
	menu_panel.set_anchors_preset(Control.PRESET_CENTER)
	menu_panel.position = Vector2(-310, -348); menu_panel.size = Vector2(620, 696)
	ui.add_child(menu_panel)
	var vb = VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	menu_panel.add_child(vb)
	var title = _mk_label("MINI SAYANS", 50, Color(1, 0.78, 0.2))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var sub = _mk_label("Treine, transforme-se e lute! Quem voa só acerta quem voa.", 16, Color(0.84, 0.94, 0.79))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(sub)
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Seu nome de guerreiro"
	name_edit.max_length = 14
	name_edit.custom_minimum_size = Vector2(0, 48)
	name_edit.add_theme_font_size_override("font_size", 22)
	vb.add_child(name_edit)
	var crow = HBoxContainer.new(); crow.alignment = BoxContainer.ALIGNMENT_CENTER
	crow.add_theme_constant_override("separation", 8)
	vb.add_child(crow)
	crow.add_child(_mk_label("Cor:", 17, Color(1, 0.89, 0.48)))
	for i in 7:
		var b = Button.new(); b.custom_minimum_size = Vector2(44, 44)
		b.text = "●"; b.add_theme_font_size_override("font_size", 32)
		b.add_theme_color_override("font_color", Color.html(D.BEAM_HEX[i]))
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_on_color.bind(i))
		crow.add_child(b); color_btns.append(b)
	var hrow = HBoxContainer.new(); hrow.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_child(hrow)
	hrow.add_child(_mk_label("Cabelo:", 17, Color(1, 0.89, 0.48)))
	var prev = _big_button("◀", Color(0.2,0.35,0.22), Color(0.12,0.22,0.14))
	prev.custom_minimum_size = Vector2(54, 44)
	prev.pressed.connect(_on_hair.bind(-1)); hrow.add_child(prev)
	hair_label = _mk_label(D.HAIR_STYLES[0][0], 20)
	hair_label.custom_minimum_size = Vector2(230, 44)
	hair_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hair_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hrow.add_child(hair_label)
	var nxt = _big_button("▶", Color(0.2,0.35,0.22), Color(0.12,0.22,0.14))
	nxt.custom_minimum_size = Vector2(54, 44)
	nxt.pressed.connect(_on_hair.bind(1)); hrow.add_child(nxt)
	preview = Preview.new(); preview.main = self
	preview.custom_minimum_size = Vector2(560, 118)
	vb.add_child(preview)
	var create_btn = _big_button("🌐 Criar sala (jogar com amigo)", Color(1,0.55,0.12), Color(0.9,0.32,0.02))
	create_btn.pressed.connect(_on_create_room)
	vb.add_child(create_btn)
	var jrow = HBoxContainer.new()
	jrow.add_theme_constant_override("separation", 10)
	vb.add_child(jrow)
	code_edit = LineEdit.new()
	code_edit.placeholder_text = "CÓDIGO"
	code_edit.max_length = 5
	code_edit.custom_minimum_size = Vector2(200, 54)
	code_edit.add_theme_font_size_override("font_size", 26)
	code_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	jrow.add_child(code_edit)
	var join_btn = _big_button("Entrar na sala", Color(0.16,0.55,0.95), Color(0.05,0.3,0.65))
	join_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_btn.pressed.connect(_on_join_room)
	jrow.add_child(join_btn)
	var solo_btn = _big_button("▶ Jogar sozinho (contra bots)", Color(0.25,0.68,0.3), Color(0.1,0.42,0.14))
	solo_btn.pressed.connect(_start_solo)
	vb.add_child(solo_btn)
	menu_status = _mk_label("", 16, Color(0.84, 0.94, 0.79))
	menu_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	menu_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(menu_status)
	var help = _mk_label("Joystick move (empurrar forte = correr) · SOCO toque rápido / segurar carrega · PODER segurar e soltar · CARREGAR KI até 125% · TRANSFORMAR toque sobe, segurar volta à base · DEFESA segurar · VOAR alterna. No corpo a corpo pode estourar a LUTA INTENSA: segure SOCO!", 13.5, Color(0.8,0.88,0.8))
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(help)
	# ---- lobby (sala coop) ----
	lobby_panel = PanelContainer.new()
	lobby_panel.add_theme_stylebox_override("panel",
		_panel_style(Color(0.035, 0.11, 0.06, 0.94), Color(1, 0.89, 0.48, 0.5), 22))
	lobby_panel.set_anchors_preset(Control.PRESET_CENTER)
	lobby_panel.position = Vector2(-300, -270); lobby_panel.size = Vector2(600, 540)
	ui.add_child(lobby_panel)
	var lv = VBoxContainer.new()
	lv.add_theme_constant_override("separation", 12)
	lobby_panel.add_child(lv)
	lobby_title = _mk_label("SALA ABCDE", 44, Color(1, 0.89, 0.48))
	lobby_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lv.add_child(lobby_title)
	lobby_status = _mk_label("Passe o código pro seu amigo entrar!", 18, Color(0.84,0.94,0.79))
	lobby_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lobby_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lv.add_child(lobby_status)
	lobby_list = _mk_label("", 22)
	lobby_list.custom_minimum_size = Vector2(0, 150)
	lv.add_child(lobby_list)
	bots_check = CheckBox.new()
	bots_check.text = "Completar vagas com bots"
	bots_check.button_pressed = true
	bots_check.add_theme_font_size_override("font_size", 19)
	bots_check.toggled.connect(func(on: bool) -> void: bots_fill = on)
	lv.add_child(bots_check)
	lobby_start_btn = _big_button("▶ COMEÇAR A LUTA", Color(1,0.55,0.12), Color(0.9,0.32,0.02))
	lobby_start_btn.pressed.connect(_host_start_game)
	lv.add_child(lobby_start_btn)
	var leave_btn = _big_button("Sair da sala", Color(0.35,0.35,0.4), Color(0.2,0.2,0.24))
	leave_btn.pressed.connect(_leave_to_menu)
	lv.add_child(leave_btn)
	lobby_panel.visible = false
	_build_hud()
	# ---- fim de jogo ----
	over_panel = PanelContainer.new()
	over_panel.add_theme_stylebox_override("panel",
		_panel_style(Color(0.1, 0.03, 0.08, 0.95), Color(1, 0.55, 0.38, 0.65), 22))
	over_panel.set_anchors_preset(Control.PRESET_CENTER)
	over_panel.position = Vector2(-290, -230); over_panel.size = Vector2(580, 460)
	ui.add_child(over_panel)
	var ov = VBoxContainer.new(); ov.add_theme_constant_override("separation", 12)
	over_panel.add_child(ov)
	var ot = _mk_label("💥 O PLANETA EXPLODIU!", 38, Color(1,0.55,0.3))
	ot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; ov.add_child(ot)
	var os_ = _mk_label("Todo mundo morreu na explosão total.\nA luta acabou — o planeta não existe mais.", 18)
	os_.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; ov.add_child(os_)
	var again = _big_button("🌐 Criar nova sala", Color(1,0.55,0.12), Color(0.9,0.32,0.02))
	again.pressed.connect(func() -> void: _leave_to_menu(); _on_create_room())
	ov.add_child(again)
	var solo2 = _big_button("▶ Jogar sozinho de novo", Color(0.25,0.68,0.3), Color(0.1,0.42,0.14))
	solo2.pressed.connect(func() -> void: _disconnect_net(); _start_solo())
	ov.add_child(solo2)
	var back = _big_button("🏠 Voltar ao início", Color(0.6,0.3,0.75), Color(0.35,0.15,0.5))
	back.pressed.connect(_leave_to_menu)
	ov.add_child(back)
	over_panel.visible = false

func _bar(parent: Control, y: float, col: Color) -> Array:
	var bg = Panel.new()
	bg.position = Vector2(0, y); bg.size = Vector2(246, 19)
	var sb = StyleBoxFlat.new()
	sb.bg_color = Color(0,0,0,0.55)
	sb.border_color = Color(1,1,1,0.35)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(9)
	bg.add_theme_stylebox_override("panel", sb)
	parent.add_child(bg)
	var fill = ColorRect.new()
	fill.color = col
	fill.position = Vector2(2, 2); fill.size = Vector2(242, 15)
	bg.add_child(fill)
	var shine = ColorRect.new()
	shine.color = Color(1,1,1,0.28)
	shine.position = Vector2(2, 2); shine.size = Vector2(242, 6)
	bg.add_child(shine)
	var txt = _mk_label("", 11)
	txt.position = Vector2(0, 1); txt.size = Vector2(246, 17)
	txt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bg.add_child(txt)
	return [fill, txt, shine]

func _build_hud() -> void:
	hud = Control.new(); hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(hud)
	# painel de status (canto superior esquerdo, igual ao HTML)
	var stats = PanelContainer.new()
	stats.add_theme_stylebox_override("panel",
		_panel_style(Color(0.04, 0.1, 0.055, 0.68), Color(1,1,1,0.22), 14))
	stats.position = Vector2(12, 12); stats.size = Vector2(282, 132)
	stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(stats)
	var sv = VBoxContainer.new()
	sv.add_theme_constant_override("separation", 3)
	sv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats.add_child(sv)
	var name_row = HBoxContainer.new()
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sv.add_child(name_row)
	pname_label = _mk_label("Guerreiro", 17)
	pname_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_child(pname_label)
	pform_label = _mk_label("Base", 14, Color(1, 0.85, 0.3))
	name_row.add_child(pform_label)
	var bars = Control.new()
	bars.custom_minimum_size = Vector2(246, 44)
	bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sv.add_child(bars)
	var hp_parts = _bar(bars, 0, Color(0.9, 0.2, 0.12))
	hp_fill = hp_parts[0]; hp_txt = hp_parts[1]
	var ki_parts = _bar(bars, 23, Color(0.12, 0.5, 0.9))
	ki_fill = ki_parts[0]; ki_txt = ki_parts[1]
	bp_label = _mk_label("PODER 0", 16, Color(1, 0.89, 0.48))
	sv.add_child(bp_label)
	next_form_label = _mk_label("", 12.5, Color(0.73, 0.85, 0.73))
	sv.add_child(next_form_label)
	# canto superior direito: sala + minimapa + relógio + som
	room_label = _mk_label("", 15, Color(1, 0.89, 0.48))
	room_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	room_label.position = Vector2(-252, 12); room_label.size = Vector2(240, 24)
	room_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(room_label)
	minimap = Minimap.new(); minimap.main = self
	minimap.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	minimap.position = Vector2(-196, 42); minimap.size = Vector2(184, 124)
	minimap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(minimap)
	clock_label = _mk_label("", 15)
	clock_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	clock_label.position = Vector2(-252, 172); clock_label.size = Vector2(240, 24)
	clock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(clock_label)
	var mute = _big_button("🔊", Color(0.04,0.1,0.055,0.8), Color(0.04,0.1,0.055,0.9))
	mute.custom_minimum_size = Vector2(52, 44)
	mute.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	mute.position = Vector2(-64, 202)
	mute.pressed.connect(func() -> void:
		sound.muted = not sound.muted
		mute.text = "🔇" if sound.muted else "🔊")
	hud.add_child(mute)
	banner_label = _mk_label("", 54, Color(1, 0.9, 0.4))
	banner_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	banner_label.position = Vector2(-640, 84); banner_label.size = Vector2(1280, 80)
	banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud.add_child(banner_label)
	hint_label = _mk_label("", 21, Color(0.85, 0.95, 1))
	hint_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	hint_label.position = Vector2(-640, 152); hint_label.size = Vector2(1280, 34)
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud.add_child(hint_label)
	# barra do choque de poderes (topo, centro — igual ao HTML)
	clash_bar = Control.new()
	clash_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	clash_bar.position = Vector2(-300, 10); clash_bar.size = Vector2(600, 104)
	clash_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(clash_bar)
	clash_title = _mk_label("⚡ CHOQUE DE PODERES ⚡", 25)
	clash_title.size = Vector2(600, 34)
	clash_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	clash_bar.add_child(clash_title)
	clash_names_a = _mk_label("", 16)
	clash_names_a.position = Vector2(2, 36); clash_names_a.size = Vector2(296, 22)
	clash_bar.add_child(clash_names_a)
	clash_names_b = _mk_label("", 16)
	clash_names_b.position = Vector2(302, 36); clash_names_b.size = Vector2(296, 22)
	clash_names_b.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	clash_bar.add_child(clash_names_b)
	var track = Panel.new()
	track.position = Vector2(0, 60); track.size = Vector2(600, 22)
	var tsb = StyleBoxFlat.new()
	tsb.bg_color = Color(0,0,0,0.55)
	tsb.border_color = Color(1,1,1,0.85)
	tsb.set_border_width_all(2)
	tsb.set_corner_radius_all(11)
	track.add_theme_stylebox_override("panel", tsb)
	clash_bar.add_child(track)
	clash_fill_a = ColorRect.new()
	clash_fill_a.position = Vector2(2, 2); clash_fill_a.size = Vector2(298, 18)
	track.add_child(clash_fill_a)
	clash_fill_b = ColorRect.new()
	clash_fill_b.position = Vector2(300, 2); clash_fill_b.size = Vector2(298, 18)
	track.add_child(clash_fill_b)
	clash_sub = _mk_label("Segure PODER para colocar mais energia no feixe!", 15, Color(0.87, 0.95, 1))
	clash_sub.position = Vector2(0, 84); clash_sub.size = Vector2(600, 22)
	clash_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	clash_bar.add_child(clash_sub)
	clash_bar.visible = false
	# barra de carga do poder
	charge_wrap = Control.new()
	charge_wrap.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	charge_wrap.position = Vector2(-170, -196); charge_wrap.size = Vector2(340, 46)
	charge_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(charge_wrap)
	charge_label = _mk_label("CARREGANDO PODER 0%", 15, Color(1, 0.92, 0.6))
	charge_label.size = Vector2(340, 20)
	charge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	charge_wrap.add_child(charge_label)
	var ctrack = Panel.new()
	ctrack.position = Vector2(0, 22); ctrack.size = Vector2(340, 16)
	var csb = StyleBoxFlat.new()
	csb.bg_color = Color(0,0,0,0.55)
	csb.border_color = Color(1,1,1,0.5)
	csb.set_border_width_all(1)
	csb.set_corner_radius_all(8)
	ctrack.add_theme_stylebox_override("panel", csb)
	charge_wrap.add_child(ctrack)
	charge_fill = ColorRect.new()
	charge_fill.position = Vector2(2, 2); charge_fill.size = Vector2(0, 12)
	charge_fill.color = Color(1, 0.75, 0.2)
	ctrack.add_child(charge_fill)
	charge_wrap.visible = false
	# botões de ação: grade igual ao HTML
	# [CARREGAR KI (pílula larga)] [TRANSFORMAR]
	# [VOAR] [DEFESA] [SOCO] [PODER]
	_action_btn("CARREGAR KI", "", "ki", "ki", Color(0.16,0.62,0.25), Vector2(-386, -196), Vector2(278, 84))
	_action_btn("TRANSFORMAR", "toque rápido", "trans", "trans", Color(0.85,0.62,0.05), Vector2(-100, -196), Vector2(88, 88))
	_action_btn("VOAR", "", "fly", "fly", Color(0.42,0.25,0.75), Vector2(-386, -100), Vector2(88, 88))
	_action_btn("DEFESA", "segure", "guard", "guard", Color(0.05,0.48,0.42), Vector2(-290, -100), Vector2(88, 88))
	_action_btn("SOCO", "toque·segure", "punch", "punch", Color(0.85,0.3,0.1), Vector2(-194, -100), Vector2(88, 88))
	_action_btn("PODER", "", "beam", "beam", Color(0.1,0.42,0.82), Vector2(-100, -100), Vector2(88, 88))
	hud.visible = false
	# camada da CINEMÁTICA do pedregulho (acima do HUD, só p/ vítima local)
	cine_layer = CanvasLayer.new(); cine_layer.layer = 15
	add_child(cine_layer)
	cine_view = Cine.new(); cine_view.main = self
	cine_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	cine_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cine_view.visible = false
	cine_layer.add_child(cine_view)

func _action_btn(txt: String, sub: String, icon: String, flag: String, col: Color, off: Vector2, sz: Vector2) -> void:
	var b = ActionButton.new(txt, sub, icon, col, flag)
	b.main = self
	b.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	b.position = off
	b.size = sz
	hud.add_child(b)
	action_btns[flag] = b

func _on_color(i: int) -> void:
	sel_color = i; preview.queue_redraw()
func _on_hair(d: int) -> void:
	sel_hair = wrapi(sel_hair + d, 0, D.HAIR_STYLES.size())
	hair_label.text = D.HAIR_STYLES[sel_hair][0]
	preview.queue_redraw()

func _player_name() -> String:
	var nm = name_edit.text.strip_edges()
	return nm if nm != "" else "Sayan%d" % rng.randi_range(10, 99)

func _banner(txt: String, col := Color(1, 0.9, 0.4), hint := "") -> void:
	banner_label.text = txt
	var fs = 54
	while fs > 24 and font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > 860.0:
		fs -= 4
	banner_label.add_theme_font_size_override("font_size", fs)
	banner_label.add_theme_color_override("font_color", col)
	hint_label.text = hint
	banner_t = 2.8

# ---------------- menu / salas / início ----------------
func _show_menu() -> void:
	_end_cinematic()
	state = "menu"
	menu_panel.visible = true; hud.visible = false
	over_panel.visible = false; lobby_panel.visible = false
	fighters.clear(); beams.clear(); clashes.clear(); projectiles.clear()
	vanish = null; player = null
	cam.position = Vector2(2400, 1600)

func _disconnect_net() -> void:
	if net != null:
		net.shutdown()
		net.queue_free()
		net = null
	net_mode = "solo"; room_code = ""; game_started = false
	lobby_players.clear()

func _leave_to_menu() -> void:
	_disconnect_net()
	menu_status.text = ""
	_show_menu()

func _reset_match() -> void:
	planet_stage = 0; planet_t = 0.0; planet_pending_t = 0.0
	doom_cracks.clear(); explosions.clear(); over_show_t = 0.0
	doom_blasts_total = 0; doom_cracks_total = 0; doom_msg_stage = 0
	doom_count_stage = 6; doom_ash_acc = 0.0
	fighters.clear(); beams.clear(); clashes.clear(); projectiles.clear()
	particles.clear(); water_fx.clear(); ghosts.clear(); vanish = null
	event_queue.clear()
	_end_cinematic()
	_gen_world()
	dummy.hits = 0; dummy.lean = 0.0; dummy.lean_v = 0.0
	day_t = 0.335; weather = "sun"; weather_t = 50.0
	next_id = 1; next_clash_id = 1

func _spawn(nm: String, is_bot: bool, bp: float, color: int, hair: int, pos: Vector2) -> Fighter:
	var f = Fighter.new()
	f.id = next_id; next_id += 1
	f.pname = nm; f.is_bot = is_bot; f.pos = pos; f.tx_pos = pos
	f.bp_base = bp; f.bp_cur = round(bp * 0.62)
	f.beam_color = color; f.hair_style = hair
	f.max_hp = D.max_hp_for(bp, 0); f.hp = f.max_hp
	f.check_unlock()
	fighters.append(f)
	return f

func _spawn_bots(count: int) -> void:
	# mesmos bots do HTML
	var bot_bp = [1700.0, 2800.0, 1300.0]
	var bot_col = [1, 3, 5]
	var bot_hair = [1, 3, 4]
	var bot_names = ["Kael", "Runa", "Torin"]
	for i in mini(count, 3):
		_spawn(bot_names[i], true, bot_bp[i], bot_col[i], bot_hair[i], SPAWNS[(i + 1) % SPAWNS.size()])

func _enter_game() -> void:
	menu_panel.visible = false; lobby_panel.visible = false
	over_panel.visible = false; hud.visible = true
	state = "play"
	if player != null:
		cam.position = player.pos

func _start_solo() -> void:
	_disconnect_net()
	net_mode = "solo"
	_reset_match()
	player = _spawn(_player_name(), false, 1000.0, sel_color, sel_hair, SPAWNS[0])
	_spawn_bots(3)
	game_started = true
	_enter_game()
	_banner("LUTEM!", Color(1,0.9,0.4), "Treine no boneco (centro), apanhe, fique forte, transforme-se!")
	sound.play("trans")

func _gen_code() -> String:
	var chars = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
	var s = ""
	for i in 5:
		s += chars[rng.randi_range(0, chars.length() - 1)]
	return s

func _make_net() -> void:
	if net != null:
		net.shutdown(); net.queue_free()
	net = NetScript.new()
	add_child(net)
	net.peer_message.connect(_on_net_message)
	net.peer_gone.connect(_on_peer_gone)
	net.id_taken.connect(_on_id_taken)
	net.host_not_found_signal.connect(func() -> void:
		if net_mode == "guest" and state == "lobby":
			lobby_status.text = "Procurando a sala %s…" % room_code)

func _on_create_room(p_code := "") -> void:
	_disconnect_net()
	net_mode = "host"
	room_code = p_code if p_code != "" else _gen_code()
	game_started = false
	lobby_players = [{"session": "host", "name": _player_name(), "color": sel_color, "hair": sel_hair}]
	_make_net()
	net.start_host(room_code, sig_base, mqtt_url)
	state = "lobby"
	menu_panel.visible = false; hud.visible = false; over_panel.visible = false
	lobby_panel.visible = true
	bots_check.visible = true
	lobby_start_btn.visible = true
	lobby_start_btn.disabled = false
	_update_lobby_ui("Passe o código pro seu amigo entrar!")

func _on_id_taken() -> void:
	# código já em uso na nuvem: gera outro (só antes de começar)
	if net_mode != "host" or game_started: return
	room_code = _gen_code()
	net.shutdown(); net.queue_free()
	_make_net()
	net.start_host(room_code, sig_base, mqtt_url)
	_update_lobby_ui("Passe o código pro seu amigo entrar!")

func _on_join_room() -> void:
	var code = code_edit.text.strip_edges().to_upper()
	if code.length() < 4:
		menu_status.text = "Digite o código da sala que seu amigo te passou."
		return
	_disconnect_net()
	net_mode = "guest"
	room_code = code
	game_started = false
	lobby_players.clear()
	_make_net()
	net.start_join(room_code, sig_base, mqtt_url)
	state = "lobby"
	join_deadline = time + 18.0
	last_snapshot_at = -99.0
	menu_panel.visible = false; hud.visible = false; over_panel.visible = false
	lobby_panel.visible = true
	bots_check.visible = false
	lobby_start_btn.visible = false
	_update_lobby_ui("Conectando à sala %s…" % room_code)

func _update_lobby_ui(status: String) -> void:
	lobby_title.text = "SALA " + room_code
	if status != "":
		lobby_status.text = status
	var lines: Array = []
	for p in lobby_players:
		var tag = " (você)" if (net_mode == "host" and p.session == "host") or \
			(net_mode == "guest" and net != null and p.session == net.session) else ""
		lines.append("• %s%s" % [p.name, tag])
	if lines.is_empty():
		lines.append("• conectando…")
	lobby_list.text = "\n".join(lines) + "\n\n%d/4 jogadores" % lobby_players.size()

func _lobby_broadcast() -> void:
	if net_mode != "host" or net == null: return
	net.broadcast({"type": "lobby", "players": lobby_players, "started": game_started})
	_update_lobby_ui("")

func _host_start_game() -> void:
	if net_mode != "host" or game_started: return
	game_started = true
	_reset_match()
	player = _spawn(_player_name(), false, 1000.0, sel_color, sel_hair, SPAWNS[0])
	player.net_session = "host"
	var idx = 1
	for p in lobby_players:
		if p.session == "host": continue
		var f = _spawn(p.name, false, 1000.0, int(p.color), int(p.hair), SPAWNS[idx % SPAWNS.size()])
		f.net_session = p.session
		p["fighter_id"] = f.id
		idx += 1
	if bots_fill:
		_spawn_bots(maxi(0, 4 - fighters.size()))
	_enter_game()
	_banner("LUTEM!", Color(1,0.9,0.4), "Boneco de treino no centro do mapa!")
	sound.play("trans")
	# avisa cada convidado do seu id e manda o primeiro estado
	for p in lobby_players:
		if p.session == "host": continue
		net.send_to(p.session, {"type": "welcome", "id": int(p.get("fighter_id", 0))})
	_broadcast_state(true)

func _on_peer_gone(session: String) -> void:
	if net_mode != "host": return
	_remove_guest(session)

func _remove_guest(session: String) -> void:
	var nm = ""
	lobby_players = lobby_players.filter(func(p): return p.session != session)
	for f in fighters:
		if f.net_session == session:
			nm = f.pname
			if f.beam != null: _end_beam(f)
			fighters.erase(f)
			break
	if state == "lobby":
		_lobby_broadcast()
	elif nm != "":
		_banner(nm + " saiu da sala.", Color(1, 0.8, 0.6))
		_push_event({"k": "feed", "msg": nm + " saiu da sala."})

func _on_net_message(session: String, msg: Dictionary) -> void:
	var ty = str(msg.get("type", ""))
	if net_mode == "host":
		match ty:
			"hello":
				_host_hello(session, msg)
			"input":
				for f in fighters:
					if f.net_session == session:
						f.remote_input = msg.get("input", {})
			"bye":
				_remove_guest(session)
	elif net_mode == "guest":
		match ty:
			"__rtc_open__":
				# datachannel abriu: manda o hello por ele
				net.send_to_host(_hello_msg())
			"__mqtt_ready__":
				net.send_to_host(_hello_msg())
			"welcome":
				_guest_welcome(msg)
			"full":
				lobby_status.text = "Essa sala já está cheia (4 jogadores)."
				join_deadline = 0.0
			"lobby":
				lobby_players = msg.get("players", [])
				_update_lobby_ui("Conectado! Aguardando o host começar…" if not game_started else "")
			"state":
				_apply_snapshot(msg)

func _hello_msg() -> Dictionary:
	return {"type": "hello", "session": net.session, "name": _player_name(),
		"color": sel_color, "hair": sel_hair}

func _host_hello(session: String, msg: Dictionary) -> void:
	# já conhecido? (hello duplicado pelo outro transporte)
	for p in lobby_players:
		if p.session == session:
			if game_started:
				net.send_to(session, {"type": "welcome", "id": int(p.get("fighter_id", 0))})
			else:
				net.send_to(session, {"type": "lobby", "players": lobby_players, "started": false})
			return
	if lobby_players.size() >= 4:
		net.send_to(session, {"type": "full"})
		return
	var entry = {"session": session,
		"name": str(msg.get("name", "Sayan")).substr(0, 14),
		"color": clampi(int(msg.get("color", 0)), 0, 6),
		"hair": clampi(int(msg.get("hair", 0)), 0, 8)}
	lobby_players.append(entry)
	if game_started:
		# entrou no meio da partida
		var f = _spawn(entry.name, false, 1000.0, entry.color, entry.hair,
			SPAWNS[fighters.size() % SPAWNS.size()])
		f.net_session = session
		entry["fighter_id"] = f.id
		net.send_to(session, {"type": "welcome", "id": f.id})
		_banner(entry.name + " entrou na sala!", Color(0.7, 1, 0.7))
		_broadcast_state(true)
	else:
		net.send_to(session, {"type": "lobby", "players": lobby_players, "started": false})
		_lobby_broadcast()
		lobby_status.text = "%s entrou! Pode começar quando quiser." % entry.name
	sound.play("ki")

func _guest_welcome(msg: Dictionary) -> void:
	var fid = int(msg.get("id", 0))
	if fid > 0 and player == null:
		# placeholder até o primeiro snapshot criar os lutadores
		player = Fighter.new()
		player.id = fid
		player.pname = _player_name()
		player.beam_color = sel_color
		player.hair_style = sel_hair
	join_deadline = 0.0

# ---------------- entrada ----------------
func _unhandled_input(ev: InputEvent) -> void:
	if state != "play": return
	var vp = get_viewport_rect().size
	if ev is InputEventScreenTouch:
		if ev.pressed and ev.position.x < vp.x * 0.45 and ev.position.y > vp.y * 0.35 and not joy_active:
			joy_active = true; joy_id = ev.index; joy_base = ev.position; joy_vec = Vector2.ZERO
			joy_strong_dir = Vector2.ZERO
		elif not ev.pressed and ev.index == joy_id:
			if joy_strong_dir != Vector2.ZERO:
				last_joy_release = {"vec": joy_strong_dir, "at": time}
			joy_active = false; joy_vec = Vector2.ZERO; joy_strong_dir = Vector2.ZERO
	elif ev is InputEventScreenDrag and joy_active and ev.index == joy_id:
		joy_vec = (ev.position - joy_base) / 70.0
		if joy_vec.length() > 1.0: joy_vec = joy_vec.normalized()
		if joy_vec.length() > 0.85:
			var dir = joy_vec.normalized()
			if joy_strong_dir == Vector2.ZERO:
				# empurrão forte de novo p/ o mesmo lado = voo rápido
				var last: Vector2 = last_joy_release.vec
				if last != Vector2.ZERO and time - float(last_joy_release.at) < 0.38 \
						and dir.dot(last) > 0.72 and player != null and player.flying:
					_start_dash(player, dir)
			joy_strong_dir = dir
		elif joy_vec.length() < 0.4:
			joy_strong_dir = Vector2.ZERO

func _start_dash(f: Fighter, dir: Vector2) -> void:
	if f == null or not f.flying or f.ki <= 0.0: return
	f.dash_t = 0.45
	f.dash_dir = dir
	if f == player:
		_float_text(f.pos + Vector2(0, -130), "VOO RÁPIDO!", Color(1, 0.95, 0.6))

func _key_dir_tap(dir: Vector2) -> void:
	if player == null or not player.flying: return
	if last_dir_tap.dir == dir and time - float(last_dir_tap.at) < 0.38:
		_start_dash(player, dir)
		last_dir_tap = {"dir": Vector2.ZERO, "at": -99.0}
	else:
		last_dir_tap = {"dir": dir, "at": time}

func _player_input() -> Dictionary:
	if test_input != null:
		return test_input
	var mv = Vector2.ZERO
	var analog = false
	var kd = Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT): kd.x -= 1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT): kd.x += 1
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP): kd.y -= 1
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN): kd.y += 1
	if kd != Vector2.ZERO:
		mv = kd.normalized()
		var dir4 = Vector2(signf(kd.x), 0) if absf(kd.x) >= absf(kd.y) else Vector2(0, signf(kd.y))
		if not bool(touch_flags.get("_kd_" + str(dir4), false)):
			_key_dir_tap(dir4)
		touch_flags["_kd_" + str(dir4)] = true
	else:
		for k in touch_flags.keys():
			if str(k).begins_with("_kd_"): touch_flags[k] = false
	if mv == Vector2.ZERO and joy_active and joy_vec.length() > 0.12:
		mv = joy_vec
		analog = true
	return {"move": mv, "analog": analog, "run": Input.is_key_pressed(KEY_SHIFT),
		"punch": bool(touch_flags.get("punch", false)) or Input.is_key_pressed(KEY_J),
		"beam": bool(touch_flags.get("beam", false)) or Input.is_key_pressed(KEY_K),
		"ki": bool(touch_flags.get("ki", false)) or Input.is_key_pressed(KEY_L),
		"guard": bool(touch_flags.get("guard", false)) or Input.is_key_pressed(KEY_H),
		"trans": bool(touch_flags.get("trans", false)) or Input.is_key_pressed(KEY_T),
		"fly": bool(touch_flags.get("fly", false)) or Input.is_key_pressed(KEY_F)}

func _blank_input() -> Dictionary:
	return {"move": Vector2.ZERO, "analog": false, "run": false, "punch": false,
		"beam": false, "ki": false, "guard": false, "trans": false, "fly": false}

func _edges(f: Fighter, inp: Dictionary) -> Dictionary:
	# deriva pressed/released dos flags segurados (igual p/ local, bots e rede)
	var out = inp.duplicate()
	for k in ["punch", "beam", "ki", "guard", "trans", "fly"]:
		var now = bool(inp.get(k, false))
		var was = bool(f.prev_flags.get(k, false))
		out[k + "_pressed"] = now and not was
		out[k + "_released"] = was and not now
		f.prev_flags[k] = now
	f.cur_input = out
	return out

# ---------------- laço principal ----------------
func _process(delta: float) -> void:
	time += delta
	if not ready_done:
		loading_t += delta
		if loading_label != null:
			loading_label.text = "CARREGANDO" + ".".repeat(1 + int(loading_t * 2.4) % 3)
		if shot_name == "loading" and loading_t > 0.9:
			var img = get_viewport().get_texture().get_image()
			img.save_png("user://shot-loading.png")
			print("[shot] salvo loading ", img.get_size())
			get_tree().quit(0)
		return
	delta = minf(delta, 0.05)
	if autotest:
		autotest_t += delta
		_autotest_step(delta)
	if kbtest:
		kb_t += delta
		_kbtest_step(delta)
	if kitest:
		ki_t += delta
		_kitest_step(delta)
	if planettest:
		planettest_t += delta
		_planettest_step(delta)
	if boomtest:
		boom_t += delta
		_boomtest_step(delta)
	if beamtest:
		beam_t += delta
		_beamtest_step(delta)
	if watertest:
		_watertest_step(delta)
	if boom_fx != null:
		boom_fx.t += delta
		if boom_fx.t > boom_fx.dur:
			boom_fx = null
	if cine != null:
		cine.t += delta
		if not cine.boomed and cine.t >= 1.15:
			cine.boomed = true
			sound.play("boom", 0.0); sound.play("thunder", -2.0)
			shake = maxf(shake, 16.0)
		if player != null:
			player.cine_t = maxf(0.0, player.cine_t - delta)
		if cine.t >= cine.dur or state != "play":
			_end_cinematic()
		elif cine_view != null:
			cine_view.queue_redraw()
	if coop_test != "":
		_coop_test_step(delta)
	if shot_name != "":
		shot_t += delta
		_shot_step(delta)
	if banner_t > 0.0:
		banner_t -= delta
		if banner_t <= 0.0:
			banner_label.text = ""
			hint_label.text = ""
	flash_a = maxf(0.0, flash_a - delta * 2.2)
	shake = maxf(0.0, shake - delta * 26.0)
	vanish_cd = maxf(0.0, vanish_cd - delta)
	# convidado esperando na sala: timeout de conexão
	if net_mode == "guest" and state == "lobby" and join_deadline > 0.0 and time > join_deadline:
		join_deadline = 0.0
		lobby_status.text = "Não consegui entrar. Confira o código — seu amigo precisa criar a sala primeiro (e estar com o jogo aberto)."
	if state == "play":
		if net_mode == "guest":
			_guest_update(delta)
		else:
			_host_update(delta)
		_update_hud()
	if over_show_t > 0.0:
		over_show_t -= delta
		if over_show_t <= 0.0 and state == "over":
			over_panel.visible = true
	_update_trans_fx(delta)
	_update_explosions(delta)
	_update_particles(delta)
	_update_water(delta)
	for b in bolts: b.t -= delta
	for i in range(bolts.size() - 1, -1, -1):
		if bolts[i].t <= 0.0:
			bolts.remove_at(i)
	queue_redraw()
	if minimap != null and minimap.visible: minimap.queue_redraw()
	for flag in action_btns:
		var btn: ActionButton = action_btns[flag]
		var want_active = player != null and ((flag == "fly" and player.flying) or
			(flag == "guard" and player.guarding))
		if btn.active != want_active:
			btn.active = want_active
			btn.queue_redraw()

func _host_update(delta: float) -> void:
	day_t = fmod(day_t + delta / 240.0, 1.0)
	_update_weather(delta)
	_update_planet(delta)
	var pin = _player_input()
	for f in fighters.duplicate():
		if not fighters.has(f): continue
		var inp: Dictionary
		if f == player:
			inp = pin
		elif f.is_bot:
			inp = _bot_input(f, delta)
		else:
			inp = _remote_input(f)
		_update_fighter(f, _edges(f, inp), delta)
	_update_beams(delta)
	_check_clashes(delta)
	_update_vanish(delta)
	_update_projectiles(delta)
	_update_dummy(delta)
	_camera_follow(delta)
	if net_mode == "host" and net != null:
		snap_timer -= delta
		if snap_timer <= 0.0:
			snap_timer = 0.05
			_broadcast_state(false)

func _remote_input(f: Fighter) -> Dictionary:
	var r: Dictionary = f.remote_input
	var mv_arr: Array = r.get("move", [0, 0])
	return {"move": Vector2(float(mv_arr[0]), float(mv_arr[1])) if mv_arr.size() >= 2 else Vector2.ZERO,
		"analog": bool(r.get("analog", false)), "run": bool(r.get("run", false)),
		"punch": bool(r.get("punch", false)), "beam": bool(r.get("beam", false)),
		"ki": bool(r.get("ki", false)), "guard": bool(r.get("guard", false)),
		"trans": bool(r.get("trans", false)), "fly": bool(r.get("fly", false))}

func _guest_update(delta: float) -> void:
	# manda o input pro host; o mundo vem nos snapshots
	input_timer -= delta
	if input_timer <= 0.0 and net != null:
		input_timer = 1.0 / 30.0
		var inp = _player_input()
		net.send_to_host({"type": "input", "input": {
			"move": [inp.move.x, inp.move.y], "analog": inp.analog, "run": inp.run,
			"punch": inp.punch, "beam": inp.beam, "ki": inp.ki, "guard": inp.guard,
			"trans": inp.trans, "fly": inp.fly}})
	# interpolação suave entre snapshots
	for f in fighters:
		if f.has_tx:
			f.pos = f.pos.lerp(f.tx_pos, minf(1.0, delta * 14.0))
			if f.pos.distance_to(f.tx_pos) > 420.0:
				f.pos = f.tx_pos
		f.walk_phase += delta * f.speed_cur * 0.052
		f.punch_anim_t = maxf(0.0, f.punch_anim_t - delta)
		f.hurt_t = maxf(0.0, f.hurt_t - delta)
	_update_dummy(delta)
	_update_planet(delta) # convidado: tremor/cinzas/relógio locais (host manda eventos)
	_camera_follow(delta)
	if last_snapshot_at > 0.0 and time - last_snapshot_at > 12.0 and state == "play":
		last_snapshot_at = -99.0
		_banner("Conexão com a sala caiu.", Color(1, 0.7, 0.55), "Voltando ao início…")
		await get_tree().create_timer(2.6).timeout
		if net_mode == "guest":
			_leave_to_menu()

func _camera_follow(delta: float) -> void:
	if shot_name in ["formas-grade", "poses", "estilos", "rastro-agua", "cabelos"]:
		return # foto em grade: câmera fixa onde o palco colocou
	var target = cam.position
	if vanish != null and player != null and (vanish.a == player or vanish.b == player):
		target = vanish.pos
	elif player != null:
		target = player.pos
	cam.position = cam.position.lerp(target, minf(1.0, delta * 6.0))
	var zoom_target = 0.9
	if player != null and player.trans_t > 0.0 and player.trans_first:
		zoom_target = 0.9 + sin(_trans_progress(player) * PI) * 0.24
	var nz = lerpf(cam.zoom.x, zoom_target, minf(1.0, delta * 2.2))
	cam.zoom = Vector2(nz, nz)
	cam.offset = Vector2(rng.randf_range(-shake, shake), rng.randf_range(-shake, shake)) if shake > 0.1 else Vector2.ZERO

func _update_hud() -> void:
	if player == null: return
	pname_label.text = player.pname
	pform_label.text = D.FORM_SHORT[player.form]
	hp_fill.size.x = 242.0 * clampf(player.hp / maxf(player.max_hp, 1.0), 0.0, 1.0)
	hp_txt.text = "HP %d/%d" % [maxi(0, int(player.hp)), int(player.max_hp)]
	ki_fill.size.x = 242.0 * clampf(player.ki / 100.0, 0.0, 1.0)
	ki_txt.text = "KI %d" % int(player.ki)
	var pct = int(round(player.power_pct() * 100.0))
	bp_label.text = "PODER %d  (%d%%)" % [int(player.eff()), pct]
	if player.form < 11:
		var nxt = player.form + 1
		next_form_label.text = "Próxima: %s (%d)" % [D.FORM_SHORT[nxt], D.UNLOCK[nxt]] \
			if player.unlocked < nxt else "Toque TRANSFORMAR: %s" % D.FORM_SHORT[nxt]
	else:
		next_form_label.text = "Forma máxima!"
	var hh = int(day_t * 24.0); var mm = int(fmod(day_t * 24.0, 1.0) * 60.0)
	var wname: String = {"sun":"☀ Ensolarado","cloudy":"☁ Nublado","rain":"🌧 Chuva","storm":"⛈ Tempestade"}[weather]
	clock_label.text = "%02d:%02d · %s%s" % [hh, mm, wname, " · 🌋 LAVA" if planet_stage == 1 else ""]
	if planet_stage == 2:
		clock_label.text = "🌋 O PLANETA EXPLODE EM 0:%02d" % maxi(0, int(ceil(planet_t)))
	if net_mode == "solo":
		room_label.text = "Solo · você + %d bots" % fighters.filter(func(f): return f.is_bot).size()
	else:
		room_label.text = "Sala %s · %d/4 jogadores" % [room_code,
			fighters.filter(func(f): return not f.is_bot).size()]
	# carga do poder
	if player.beam_charge >= 0.0:
		charge_wrap.visible = true
		charge_fill.size.x = 336.0 * player.beam_charge
		charge_label.text = "CARREGANDO PODER %d%%" % int(player.beam_charge * 100.0)
	else:
		charge_wrap.visible = false
	_update_clash_bar()

func _update_clash_bar() -> void:
	var cl = null
	for c in clashes:
		if player != null and (c.sides[0].has(player) or c.sides[1].has(player)):
			cl = c
			break
	if cl == null and not clashes.is_empty():
		cl = clashes[0]
	if cl == null:
		clash_bar.visible = false
		return
	clash_bar.visible = true
	var names_a = " + ".join(cl.sides[0].map(func(f): return f.pname))
	var names_b = " + ".join(cl.sides[1].map(func(f): return f.pname))
	clash_names_a.text = names_a
	clash_names_b.text = names_b
	if not cl.sides[0].is_empty():
		clash_names_a.add_theme_color_override("font_color",
			Color.html(D.BEAM_HEX[cl.sides[0][0].beam_color]).lightened(0.4))
		clash_fill_a.color = Color.html(D.BEAM_HEX[cl.sides[0][0].beam_color])
	if not cl.sides[1].is_empty():
		clash_names_b.add_theme_color_override("font_color",
			Color.html(D.BEAM_HEX[cl.sides[1][0].beam_color]).lightened(0.4))
		clash_fill_b.color = Color.html(D.BEAM_HEX[cl.sides[1][0].beam_color])
	var w = 596.0 * clampf(cl.t, 0.0, 1.0)
	clash_fill_a.size.x = maxf(0.0, w - 2)
	clash_fill_b.position.x = 2 + w
	clash_fill_b.size.x = maxf(0.0, 596.0 - w - 2)

func _update_weather(delta: float) -> void:
	weather_t -= delta
	if weather_t <= 0.0:
		weather_t = rng.randf_range(35.0, 70.0)
		weather = ["sun","sun","cloudy","rain","storm"][rng.randi_range(0,4)]
	if weather == "storm" or weather == "rain":
		bolt_t -= delta
		if bolt_t <= 0.0:
			bolt_t = rng.randf_range(1.8, 3.2) if weather == "storm" else rng.randf_range(6.0, 12.0)
			if player != null:
				var p = player.pos + Vector2(rng.randf_range(-520,520), rng.randf_range(-360,360))
				_strike_bolt(p, Color(0.85, 0.9, 1.0), true)

func _strike_bolt(p: Vector2, col: Color, scorch: bool) -> void:
	bolts.append({"pos": p, "t": 0.22, "col": col, "seed": rng.randf() * 100.0})
	flash_a = maxf(flash_a, 0.35); flash_col = col
	sound.play("thunder", -10.0)
	if scorch and net_mode != "guest":
		if _lake_at(p, 10):
			_disturb_water(p, 1.6, rng.randf() * TAU)
		else:
			_add_decal(p, D.SC_BURNT, rng.randf_range(90,150))
			for pr in props:
				if not pr.dead and pr.tree and pr.pos.distance_to(p) < 70.0:
					pr.burn = 4.0
		_spawn_particles(p, 14, Color(1,0.6,0.2), 160.0, 0.7)

func _doom_progress() -> float:
	if planet_stage == 2: return clampf(1.0 - planet_t / 60.0, 0.0, 1.0)
	return 1.0 if planet_stage >= 3 else 0.0

func _doom_anchor() -> Vector2:
	var alive = fighters.filter(func(f): return not f.dead)
	if alive.is_empty(): return cam.position
	return alive[rng.randi_range(0, alive.size() - 1)].pos

func _apply_lava_stage() -> void:
	for i in props.size():
		var pr: Dictionary = props[i]
		if not pr.dead:
			pr.dead = true; pr.burn = 0.0
			decals.append({"pos": pr.pos,
				"kind": D.SC_STUMP if pr.tree else D.SC_RUBBLE,
				"s": pr.s * 0.55, "rot": rng.randf() * TAU})

func _start_doom() -> void:
	planet_stage = 2; planet_t = 60.0
	doom_blast_t = 0.9; doom_crack_t = 0.35; doom_bolt_t = 5.0
	doom_rumble_t = 1.2; doom_msg_stage = 0; doom_count_stage = 6
	doom_ash_acc = 0.0; doom_blasts_total = 0; doom_cracks_total = 0
	_banner("🌋 O PLANETA ESTÁ MORRENDO!", Color(1, 0.44, 0.25),
		"Explosão total em 60 segundos — lutem até o fim!")
	flash_a = maxf(flash_a, 0.8); flash_col = Color(1, 0.55, 0.3); shake = 16.0
	sound.play("boom", 0.0); sound.play("thunder", -2.0)
	_push_event({"k": "doomstart"})

func _final_explosion() -> void:
	if planet_stage >= 3: return
	planet_stage = 3; planet_t = 0.0; planet_pending_t = 0.0
	flash_a = 1.0; flash_col = Color(1, 0.96, 0.88); shake = 30.0
	sound.play("boom", 0.0); sound.play("thunder", -1.0)
	for i in 26: # explosões gigantes escalonadas pela tela (igual ao HTML)
		var ex = cam.position + Vector2(rng.randf_range(-900,900), rng.randf_range(-560,560))
		explosions.append({"pos": ex, "r": rng.randf_range(120, 300),
			"t": 0.0, "life": rng.randf_range(0.9, 1.6),
			"seed": rng.randf() * 100.0, "delay": i * 0.07})
	_spawn_particles(cam.position, 60, Color(1,0.7,0.3), 700.0, 1.6, -200.0)
	for f in fighters:
		f.dead = true; f.respawn_t = 9999.0; f.beam = null; f.guarding = false
	beams.clear(); clashes.clear(); vanish = null; projectiles.clear()
	state = "over"
	hud.visible = false
	over_panel.visible = false
	over_show_t = 2.8 # segura o espetáculo, depois mostra as opções
	_banner("💥 O PLANETA EXPLODIU!", Color(1, 0.68, 0.57),
		"Todo mundo morreu. Fim de jogo.")
	_push_event({"k": "planetfinal"})
	if net_mode == "host":
		_broadcast_state(true)

func _spawn_doom_blast_visual(pos: Vector2, r: float) -> void:
	explosions.append({"pos": pos, "r": r, "t": 0.0,
		"life": rng.randf_range(0.75, 1.25), "seed": rng.randf() * 100.0, "delay": 0.0})
	if explosions.size() > 40: explosions.pop_front()
	# pedaços do chão voando + fumaça (tetos p/ não travar o celular)
	_spawn_particles(pos, mini(22, 8 + int(r / 9.0)), Color(1,0.55,0.18), 520.0, 1.2, -320.0)
	_spawn_particles(pos + Vector2(0,-10), 8, Color(0.25,0.2,0.18,0.8), 150.0, 1.6, -160.0)
	if pos.distance_to(cam.position) < 1000.0:
		shake = maxf(shake, 4.0 + r / 16.0)
	sound.play("boom", -4.0)

func _update_explosions(delta: float) -> void:
	for e in explosions:
		if e.delay > 0.0:
			e.delay -= delta
		else:
			e.t += delta
	explosions = explosions.filter(func(e): return e.t < e.life)

func _update_planet(delta: float) -> void:
	var authority = net_mode != "guest"
	if authority and planet_pending_t > 0.0:
		planet_pending_t -= delta
		shake = maxf(shake, 6.0)
		if planet_pending_t <= 0.0:
			if planet_stage == 0:
				planet_stage = 1
				_apply_lava_stage()
				_banner("🌋 O PLANETA FOI DESTRUÍDO!", Color(1, 0.5, 0.25),
					"O mapa virou pedra e lava! Todo mundo volta mais forte.")
				flash_a = 0.9; flash_col = Color(1, 0.6, 0.3); shake = 20.0
				sound.play("boom", 0.0)
				_push_event({"k": "banner", "txt": "🌋 O PLANETA FOI DESTRUÍDO!", "c": "#ff8040"})
				for f in fighters:
					if not f.dead: _kill(f, null)
			elif planet_stage == 1:
				_start_doom()
	if planet_stage != 2:
		return
	# ---- morte do planeta: 60s de destruição lenta (igual ao HTML) ----
	planet_t = maxf(0.0, planet_t - delta)
	var t = 60.0 - planet_t
	var prog = clampf(t / 60.0, 0.0, 1.0)
	shake = maxf(shake, (1.1 + prog * 6.2) * (0.75 + 0.25 * sin(time * 11.0)))
	# cinzas e brasas caindo perto da câmera (visual local, com teto)
	doom_ash_acc += delta * (5.0 + prog * 30.0)
	while doom_ash_acc >= 1.0:
		doom_ash_acc -= 1.0
		if particles.size() >= 560: break
		particles.append({"pos": cam.position + Vector2(rng.randf_range(-780,780), rng.randf_range(-540,280)),
			"vel": Vector2(rng.randf_range(-32,32), rng.randf_range(55,150) * (0.7 + prog)),
			"t": 0.0, "life": rng.randf_range(2.2, 4.0),
			"col": Color(1,0.7,0) if rng.randf() < 0.3 else Color(0.6,0.56,0.52),
			"s": rng.randf_range(1.6, 3.6), "ash": true})
	if not authority:
		return # convidado: host manda explosões/rachaduras/fim; snapshot corrige o relógio
	# avisos por fase
	var msgs = [[15.0, "⚠️ As rachaduras estão se espalhando pelo planeta…"],
		[30.0, "🌋 A lava está subindo! O chão está se partindo!"],
		[45.0, "💥 O planeta está se despedaçando!"],
		[52.0, "☠️ Faltam poucos segundos para a explosão total!"]]
	while doom_msg_stage < msgs.size() and t >= msgs[doom_msg_stage][0]:
		var m: String = msgs[doom_msg_stage][1]
		doom_msg_stage += 1
		_banner(m, Color(1, 0.62, 0.4))
		_push_event({"k": "banner", "txt": m, "c": "#ff9e66"})
		sound.play("boom", -6.0)
	var remain = int(ceil(planet_t))
	if remain <= 5 and remain >= 1 and doom_count_stage > remain:
		doom_count_stage = remain
		_banner(str(remain), Color(1, 0.44, 0.25), "para a explosão total do planeta!")
		_push_event({"k": "banner", "txt": str(remain), "c": "#ff7043",
			"hint": "para a explosão total do planeta!"})
		sound.play("thunder", -4.0)
	# explosões pelo mapa, cada vez maiores e mais frequentes
	doom_blast_t -= delta
	if doom_blast_t <= 0.0:
		doom_blast_t = lerpf(2.1, 0.38, prog) * rng.randf_range(0.7, 1.25)
		var a = _doom_anchor()
		var near = rng.randf() < 0.78
		var pos = Vector2(
			clampf(a.x + rng.randf_range(-1,1) * (rng.randf_range(120,720) if near else rng.randf_range(0,2200)), 70, D.WORLD.x - 70),
			clampf(a.y + rng.randf_range(-1,1) * (rng.randf_range(90,500) if near else rng.randf_range(0,1500)), 70, D.WORLD.y - 70))
		var r = rng.randf_range(55, 95) + prog * rng.randf_range(120, 230)
		doom_blasts_total += 1
		_spawn_doom_blast_visual(pos, r)
		_push_event({"k": "doomblast", "x": int(pos.x), "y": int(pos.y), "r": int(r)})
		_destroy_props(pos, r * 0.72)
		if rng.randf() < 0.55 and not _lake_at(pos, 10):
			_add_decal(pos, D.SC_CRATER, r * 1.7)
	# rachaduras de lava se espalhando pelo chão
	doom_crack_t -= delta
	if doom_crack_t <= 0.0:
		doom_crack_t = lerpf(1.5, 0.45, prog) * rng.randf_range(0.7, 1.3)
		var a2 = _doom_anchor()
		var x = clampf(a2.x + rng.randf_range(-650,650), 60, D.WORLD.x - 60)
		var y = clampf(a2.y + rng.randf_range(-430,430), 60, D.WORLD.y - 60)
		var ang = rng.randf() * TAU
		var pts = PackedVector2Array([Vector2(x, y)])
		var segs = 5 + rng.randi_range(0, 4) + int(prog * 4.0)
		for i in segs:
			ang += rng.randf_range(-0.9, 0.9)
			var len = rng.randf_range(45, 115) * (0.7 + prog * 0.8)
			x = clampf(x + cos(ang) * len, 40, D.WORLD.x - 40)
			y = clampf(y + sin(ang) * len * 0.68, 40, D.WORLD.y - 40)
			pts.append(Vector2(x, y))
		var w = 7.0 + prog * 13.0
		doom_cracks.append({"pts": pts, "w": w})
		if doom_cracks.size() > 90: doom_cracks.pop_front()
		doom_cracks_total += 1
		var pts_arr: Array = []
		for q in pts: pts_arr.append([int(q.x), int(q.y)])
		_push_event({"k": "doomcrack", "pts": pts_arr, "w": int(w)})
	# raios vermelhos, mais frequentes no fim
	doom_bolt_t -= delta
	if doom_bolt_t <= 0.0:
		doom_bolt_t = lerpf(7.0, 2.2, prog) * rng.randf_range(0.7, 1.3)
		var a3 = _doom_anchor()
		var bp = Vector2(clampf(a3.x + rng.randf_range(-620,620), 60, D.WORLD.x - 60),
			clampf(a3.y + rng.randf_range(-400,400), 60, D.WORLD.y - 60))
		_strike_bolt(bp, Color(1,0.45,0.3), true)
		_push_event({"k": "doombolt", "x": int(bp.x), "y": int(bp.y)})
	# estrondos graves de fundo
	doom_rumble_t -= delta
	if doom_rumble_t <= 0.0:
		doom_rumble_t = lerpf(4.5, 1.6, prog)
		sound.play("boom", -10.0 + prog * 5.0)
		shake = maxf(shake, 3.0 + prog * 5.0)
	if planet_t <= 0.0 and state == "play":
		_final_explosion()

func _planet_roll(a: Fighter, b: Fighter) -> void:
	if shot_name != "": return
	# 30% em choque entre Blue+ (ou poder equivalente), igual ao HTML
	if planet_stage >= 2 or planet_pending_t > 0.0: return
	var strong = func(f: Fighter) -> bool: return f.form >= 7 or f.eff() >= 65000.0
	if not (strong.call(a) and strong.call(b)): return
	if rng.randf() > 0.30: return
	planet_pending_t = rng.randf_range(1.5, 2.6)
	_banner("⚠️ O PLANETA ESTÁ TREMENDO…", Color(1, 0.67, 0.56))
	_push_event({"k": "banner", "txt": "⚠️ O PLANETA ESTÁ TREMENDO…", "c": "#ffab91"})

# ---------------- lutador ----------------
func _update_fighter(f: Fighter, inp: Dictionary, delta: float) -> void:
	if f.dead:
		f.respawn_t -= delta
		if f.respawn_t <= 0.0 and planet_stage < 3:
			_respawn(f)
		return
	if f.vanish:
		return # a luta intensa controla os dois
	f.hurt_t = maxf(0.0, f.hurt_t - delta)
	f.stun_t = maxf(0.0, f.stun_t - delta)
	f.down_t = maxf(0.0, f.down_t - delta)
	f.hurt_pose_t = maxf(0.0, f.hurt_pose_t - delta)
	f.cine_t = maxf(0.0, f.cine_t - delta)
	_update_crash(f, delta)
	# feixe soltou quem arrastava com carga alta: arremessa pelo mapa
	if f.drag_t > 0.0 and time - f.drag_t > 0.16:
		var dcharge = f.drag_charge
		var dangle = f.drag_angle
		var dratio = f.drag_ratio
		f.drag_t = -9.0
		var sp = f.knock.length()
		if dcharge >= 0.66 and sp > 430.0 and f.crash_t <= 0.0 and not f.dead:
			var speed = minf(2650.0, maxf(sp * 1.35, 950.0 + dcharge * 1350.0 * dratio))
			_launch_body(f, Vector2.from_angle(dangle) * speed,
				0.9 + dcharge * 1.5, 0.8 + dcharge * 1.05)
			_spawn_particles(f.pos + Vector2(0,-42), 16, Color.WHITE, 300.0, 0.45)
	f.punch_cd = maxf(0.0, f.punch_cd - delta)
	f.punch_anim_t = maxf(0.0, f.punch_anim_t - delta)
	f.guard_hit_t = maxf(0.0, f.guard_hit_t - delta)
	# decaimento bem lento (0,45%/s, igual HTML): o overcharge relaxa
	# até 100% e PARA aí; só o poder abaixo de 100% relaxa até o piso
	# de 62%. Segurando CARREGAR KI não decai.
	var floor_bp = f.bp_base if f.bp_cur >= f.bp_base else f.bp_base * 0.62
	if f.bp_cur > floor_bp and not f.charging_ki and not f.powering:
		f.bp_cur = maxf(floor_bp, f.bp_cur - f.bp_base * 0.0045 * delta)
	# dreno de manutenção da forma (igual HTML) — mas não enquanto segura
	# CARREGAR KI: era isso que derrubava o Ki p/ baixo de 100 a cada
	# frame e impedia o overcharge transformado (só funcionava na base)
	if f.form > 0 and not f.charging_ki and not f.powering:
		f.ki = maxf(0.0, f.ki - D.FORM_DRAIN[f.form] * delta)
	# regen passiva de Ki (igual HTML; faltava no app e o Ki transformado
	# só caía): no chão compensa o dreno até o Blue
	if f.beam == null and f.beam_charge < 0.0 and not f.guarding:
		f.ki = minf(100.0, f.ki + (1.2 if f.flying else 4.5) * delta)
	if time - f.last_hurt_at > 6.0 and f.hp < f.max_hp:
		f.hp = minf(f.max_hp, f.hp + f.max_hp * 0.017 * delta)
	# transformação em curso: invulnerável, parado
	if f.trans_t > 0.0:
		f.trans_t -= delta
		f.vel = Vector2.ZERO
		f.speed_cur = 0.0
		if rng.randf() < delta * 14.0:
			_spawn_particles(f.pos + Vector2(rng.randf_range(-40,40), rng.randf_range(-10,30)), 3,
				Color.html(D.FORM_HEX[f.trans_to]), 260.0, 0.6)
		if f.trans_t <= 0.0:
			f.form = f.trans_to
			f.sync_max_hp(true)
			var was_first = f.trans_first
			f.trans_first = false
			flash_a = maxf(flash_a, 0.75 if was_first else 0.45)
			flash_col = Color.html(D.FORM_HEX[f.form])
			shake = maxf(shake, 13.0 if was_first else 7.0)
			_spawn_particles(f.pos, 90 if was_first else 42,
				Color.html(D.FORM_HEX[f.form]), 520.0 if was_first else 380.0, 1.2)
			_add_decal(f.pos, D.SC_BURNT, 230.0 if was_first else 150.0)
			if was_first:
				sound.play("boom", -3.0)
				_destroy_props(f.pos, 240.0)
			if f == player: _banner(D.FORM_NAMES[f.form] + "!", Color.html(D.FORM_HEX[f.form]))
		return
	var busy = f.beam != null or f.beam_charge >= 0.0 or f.charging_ki or f.powering
	var helpless = f.stun_t > 0.0 or f.down_t > 0.0 or f.crash_t > 0.0
	# ---- voar ----
	if inp.fly_pressed and not helpless:
		f.flying = not f.flying
		f.dash_t = 0.0
		_spawn_particles(f.pos, 10, Color(1,1,1,0.8), 140.0, 0.5)
	f.z = clampf(f.z + (delta * 3.2 if f.flying else -delta * 3.2), 0.0, 1.0)
	if f.flying and not f.charging_ki and not f.powering:
		f.ki = maxf(0.0, f.ki - 0.8 * delta)
	# ---- defesa (antes do movimento: defendendo anda devagar) ----
	f.guarding = bool(inp.guard) and f.ki > 0.0 and f.beam == null and f.beam_charge < 0.0 and not helpless
	if f.guarding:
		f.guard_t += delta
		f.charging_ki = false
	else:
		f.guard_t = 0.0
	# ---- movimento (velocidades do HTML) ----
	var mv: Vector2 = inp.move
	var m = mv.length()
	f.moving = m > 0.12 and not busy and not helpless and time - f.drag_t > 0.16
	f.run = false
	f.speed_cur = 0.0
	if f.moving:
		var bonus = 1.0 + minf(f.form, 7) * 0.06 + maxf(0.0, f.form - 7) * 0.035 \
			+ minf(0.16, f.eff() / 70000.0)
		var speed: float
		if bool(inp.get("analog", false)):
			var mm = clampf(m, 0.0, 1.0)
			speed = (250.0 * mm if mm < 0.85 else 212.0 + (mm - 0.85) * 1550.0) if f.flying \
				else (225.0 * mm if mm < 0.85 else 191.0 + (mm - 0.85) * 860.0)
		else:
			speed = (445.0 * clampf(m, 0.75, 1.0) if bool(inp.run) else 215.0 * clampf(m, 0.0, 1.0)) if f.flying \
				else (308.0 * clampf(m, 0.75, 1.0) if bool(inp.run) else 175.0 * clampf(m, 0.0, 1.0))
		speed *= bonus
		# voo rápido (toque duplo): mantém enquanto segue na direção
		if f.dash_t > 0.0 and f.flying and f.ki > 0.0:
			if mv.normalized().dot(f.dash_dir) < 0.35:
				f.dash_t = 0.0
			else:
				f.dash_dir = mv.normalized()
				f.dash_t = maxf(f.dash_t - delta, 0.3)
				f.ki = maxf(0.0, f.ki - 5.0 * delta)
				speed = maxf(speed * 1.62, 700.0 * bonus * clampf(m, 0.68, 1.0))
				if rng.randf() < delta * 30.0:
					_spawn_particles(f.pos + Vector2(0, -46 - f.z * 46), 2,
						Color.html(D.FORM_HEX[f.form]), 120.0, 0.4)
		else:
			f.dash_t = 0.0
		if f.punch_hold_t > 0.25: speed *= 0.32
		if f.guarding: speed *= 0.34
		f.speed_cur = speed
		f.run = speed > (262.0 if f.flying else 208.0) * bonus
		f.vel = mv.normalized() * speed
		if f.beam == null and f.beam_charge < 0.0:
			f.face = mv.normalized()
		f.walk_phase += delta * speed * 0.052
	else:
		f.vel = Vector2.ZERO
		f.dash_t = 0.0
		if f.guarding and m > 0.08:
			f.face = mv.normalized()
	f.pos += (f.vel + f.knock) * delta
	# atrito igual ao HTML: arremessado (crash) o atrito é baixíssimo e a
	# viagem é longa; normal freia rápido
	var damp = pow(0.30, delta) if f.crash_t > 0.0 else pow(0.0018, delta)
	f.knock *= damp
	if f.knock.length() < 4.0: f.knock = Vector2.ZERO
	var bx = clampf(f.pos.x, 36.0, D.WORLD.x - 36.0)
	var by = clampf(f.pos.y, 44.0, D.WORLD.y - 30.0)
	if bx != f.pos.x or by != f.pos.y:
		var hit_dir = Vector2(signf(f.pos.x - bx), signf(f.pos.y - by))
		var impact_speed = absf(f.knock.dot(hit_dir.normalized())) if hit_dir != Vector2.ZERO else 0.0
		if f.crash_t > 0.0 and impact_speed > 950.0 and time - f.boom_at > 2.5:
			# ARREMESSADO MUITO FORTE contra a montanha do limite: BOOMMM!
			_mountain_boom(f, Vector2(bx, by), hit_dir.normalized(), impact_speed)
		elif f.crash_t > 0.0 and f.knock.length() > 480.0:
			f.crash_t = minf(f.crash_t, 0.04) # bateu fraco: só para e cai
	f.pos.x = bx; f.pos.y = by
	_collide(f, delta)
	# corpo arrastando abre valeta e quebra o cenário / abre a água
	if not f.flying and f.knock.length() > 330.0:
		if _lake_at(f.pos + Vector2(0, 4), 4):
			if time - f.water_at > 0.08:
				f.water_at = time
				_disturb_water(f.pos + Vector2(0, 6), 0.45 + f.knock.length() / 1500.0, f.knock.angle())
			f.has_drag_mark = false
		else:
			_destroy_props(f.pos + Vector2(0, 4), 30.0 + f.crash_power * 15.0)
			if not f.has_drag_mark or f.pos.distance_to(f.drag_mark) > 18.0:
				_add_decal(f.pos + Vector2(0, 4), D.SC_BURNT,
					(20.0 + f.crash_power * 13.0) * 2.6 if f.crash_t > 0.0 else 68.0)
				f.drag_mark = f.pos; f.has_drag_mark = true
			if rng.randf() < 0.85:
				_spawn_particles(f.pos, 3, Color(0.62,0.5,0.38), 190.0, 0.8, -60.0)
	else:
		f.has_drag_mark = false
	# aura forte perto do lago abre a água
	if (_aura_on(f) or f.charging_ki or f.powering) and planet_stage == 0 and time - f.water_at > 0.15 \
			and _lake_at(f.pos + Vector2(0, 10), 46):
		f.water_at = time
		_disturb_water(f.pos + Vector2(0, 10), 0.85, rng.randf() * TAU)
	# VOO sobre a água parte a superfície (rastro de espuma atrás);
	# voo rápido e aura forte abrem ainda mais. Andando no lago, splash.
	if planet_stage == 0 and time - f.water_at > 0.11 and _lake_at(f.pos + Vector2(0, 8), 26):
		if f.flying and f.speed_cur > 60.0:
			f.water_at = time
			var fstr = 0.65 + f.speed_cur / 620.0 + (0.55 if f.dash_t > 0.0 else 0.0) \
				+ (0.35 if _aura_on(f) else 0.0)
			_disturb_water(f.pos + Vector2(0, 10) - f.face * 26.0, fstr, f.face.angle())
		elif not f.flying and f.moving:
			f.water_at = time
			_disturb_water(f.pos + Vector2(0, 10), 0.5, f.face.angle())
	# ---- CARREGAR KI em duas fases no mesmo segurar (igual HTML) ----
	# 1) Ki abaixo de 100%: enche a barra azul (+34/s) e recupera HP;
	# 2) Ki cheio (tolerância de 0,5, igual HTML): continuando a segurar,
	#    o excedente AUMENTA o poder atual até 125% da forma atual —
	#    qualquer forma, até a base — com o Ki mantido em 100%.
	var hold_charge = bool(inp.ki) and f.beam == null and f.beam_charge < 0.0 \
		and not f.guarding and not helpless
	f.powering = hold_charge and f.ki >= 99.5
	f.charging_ki = hold_charge and not f.powering
	if f.charging_ki:
		f.ki = minf(100.0, f.ki + 34.0 * delta)
		f.hp = minf(f.max_hp, f.hp + f.max_hp * 0.012 * delta)
	if f.powering:
		f.ki = 100.0 # o excedente vira poder; o Ki fica cheio enquanto segurar
		f.hp = minf(f.max_hp, f.hp + f.max_hp * 0.012 * delta)
		var before = f.bp_cur
		f.bp_cur = minf(f.bp_base * 1.25, f.bp_cur + f.bp_base * 0.55 * delta)
		if f.bp_cur > before:
			var u = f.check_unlock()
			if u > 0 and f == player:
				_banner("Nova forma: " + D.FORM_SHORT[u] + "!", Color.html(D.FORM_HEX[u]))
		if before <= f.bp_base and f.bp_cur > f.bp_base and f == player:
			_banner("ACIMA DE 100%!", Color.html(D.FORM_HEX[f.form]))
	if hold_charge:
		if rng.randf() < delta * 16.0:
			_spawn_particles(f.pos + Vector2(rng.randf_range(-34,34), 26), 2,
				Color.html(D.FORM_HEX[f.form]), 60.0, 0.7, -240.0)
	# ---- transformar: toque sobe, segurar 0,7s volta à base ----
	if inp.trans_pressed:
		f.trans_hold = 0.0; f.trans_consumed = false
	if inp.trans and not f.trans_consumed:
		f.trans_hold += delta
		if f.trans_hold >= 0.7 and f.form > 0:
			f.trans_consumed = true
			_start_transform(f, 0)
	if inp.trans_released and not f.trans_consumed and f.trans_hold < 0.7 and not helpless:
		_try_transform_up(f)
	# ---- soco: toque rápido / segurar carrega ----
	if inp.punch_pressed and f.punch_cd <= 0.0 and f.beam == null and f.beam_charge < 0.0 \
			and not f.guarding and not helpless:
		f.punch_hold_t = 0.0
	if f.punch_hold_t >= 0.0:
		if inp.punch:
			f.punch_hold_t += delta
			if f.punch_hold_t > 0.25 and f.ki > 0.0:
				f.ki = maxf(0.0, f.ki - 7.0 * delta)
				if rng.randf() < delta * 18.0:
					_spawn_particles(f.pos + f.face * 40.0 + Vector2(0, -50), 2,
						Color(1, 0.85, 0.4), 90.0, 0.4)
		else:
			var held = f.punch_hold_t
			f.punch_hold_t = -1.0
			_do_punch(f, clampf((held - 0.22) / 0.9, 0.0, 1.0))
	# ---- poder: segurar carrega, soltar dispara ----
	if inp.beam_pressed and f.beam == null and f.beam_charge < 0.0 and not f.guarding \
			and not helpless and f.ki > 4.0:
		f.beam_charge = 0.0
		sound.play("charge", -12.0)
	if f.beam_charge >= 0.0:
		if inp.beam and f.ki > 0.0:
			f.beam_charge = minf(1.0, f.beam_charge + delta / 1.15)
			f.ki = maxf(0.0, f.ki - 3.2 * delta)
			if m > 0.1: # mirar carregando pesa conforme a carga
				var want = mv.angle()
				var cur = f.face.angle()
				var turn = (2.0 - 1.45 * f.beam_charge) * delta
				f.face = Vector2.from_angle(cur + clampf(angle_difference(cur, want), -turn, turn))
		else:
			_fire_beam(f, maxf(f.beam_charge, 0.08))
			f.beam_charge = -1.0

# Arremessado (igual ao HTML launchBody): sai voando em arco, arrastando e
# destruindo o chão, cai em nuvem de poeira abrindo cratera (ou splash no
# lago) e fica caído sem controle até levantar.
func _launch_body(v: Fighter, vel: Vector2, power: float, dur: float = -1.0) -> void:
	if v.dead or v.trans_t > 0.0 or v.cine_t > 0.0: return # transformando/cinemática: nem arremessa
	var sp = vel.length()
	if sp > 4200.0: vel *= 4200.0 / sp
	if planet_stage >= 3:
		v.flying = true; v.z = 1.0
	else:
		v.flying = false; v.z = 0.0
	v.knock = vel
	v.vel = Vector2.ZERO
	v.crash_power = power
	v.crash_dur = dur if dur > 0.0 else 0.62 + power * 0.42
	v.crash_t = v.crash_dur
	v.hurt_pose_t = maxf(v.hurt_pose_t, v.crash_dur + 0.25)
	v.stun_t = maxf(v.stun_t, v.crash_dur + 0.2)
	v.beam_charge = -1.0; v.punch_hold_t = -1.0; v.drag_t = -9.0
	v.guarding = false; v.charging_ki = false; v.powering = false
	if v.beam != null and v.beam.clash != null: _end_beam(v)

func _update_crash(f: Fighter, delta: float) -> void:
	if f.crash_t <= 0.0: return
	f.crash_t -= delta
	var prog = clampf(1.0 - maxf(f.crash_t, 0.0) / maxf(f.crash_dur, 0.01), 0.0, 1.0)
	var air_h = sin(prog * PI)
	if planet_stage < 3 and air_h < 0.55 and not _lake_at(f.pos + Vector2(0,4), 2) \
			and rng.randf() < 0.9:
		_spawn_particles(f.pos + Vector2(rng.randf_range(-16,16), rng.randf_range(-4,9)),
			2, Color(0.66,0.55,0.42), 120.0, 0.9, -50.0)
	if f.knock.length() > 720.0 and rng.randf() < 0.8:
		_spawn_particles(f.pos + Vector2(rng.randf_range(-24,24), -air_h * 60.0 - rng.randf_range(6,66)),
			2, Color(1,1,1,0.8), 200.0, 0.28)
	if f.crash_t > 0.0: return
	f.crash_t = 0.0; f.crash_dur = 0.0
	if planet_stage >= 3: # espaço: sem chão, só perde o fôlego flutuando
		f.down_t = maxf(f.down_t, 0.8); f.stun_t = maxf(f.stun_t, 0.8)
		f.knock *= 0.3; f.flying = true; f.z = 1.0
		return
	if _lake_at(f.pos + Vector2(0,4), 2): # caiu no lago: splash gigante
		_disturb_water(f.pos + Vector2(0,6), 1.25, f.knock.angle())
		_spawn_particles(f.pos + Vector2(0,6), 30, Color(0.85,0.95,1), 380.0, 0.8, -260.0)
		f.down_t = maxf(f.down_t, 1.15); f.stun_t = maxf(f.stun_t, 1.15)
		f.knock *= 0.18
		shake = maxf(shake, 6.0 + f.crash_power * 2.0)
		sound.play("boom", -10.0)
		return
	var rx = 66.0 + f.crash_power * 36.0
	_add_decal(f.pos + Vector2(0,6), D.SC_CRATER, rx * 2.0)
	_destroy_props(f.pos + Vector2(0,6), rx * 0.8)
	_spawn_particles(f.pos, int(14 + f.crash_power * 7), Color(0.62,0.5,0.38), 300.0, 1.2, -140.0)
	_spawn_particles(f.pos, 18, Color(0.54,0.36,0.2), 360.0, 0.9, -260.0)
	f.down_t = maxf(f.down_t, 1.3 + f.crash_power * 0.32)
	f.stun_t = maxf(f.stun_t, 1.3 + f.crash_power * 0.32)
	f.knock *= 0.12
	shake = maxf(shake, 8.0 + f.crash_power * 3.2)
	sound.play("boom", -7.0)
	_push_event({"k": "boom", "x": int(f.pos.x), "y": int(f.pos.y), "r": int(rx)})

func _collide(f: Fighter, delta: float = 0.016) -> void:
	if f.flying or planet_stage >= 3: return
	if f.crash_t > 0.0: return # lançado voa por cima do lago quebrando o caminho
	# lago: não atravessa andando (a margem empurra de volta)
	for l in lakes:
		var d: Vector2 = (f.pos - l.pos) / (l.rad - Vector2(6, 6))
		var dd = d.length_squared()
		if dd < 1.0 and dd > 0.0001:
			var s = 1.0 / sqrt(dd)
			var target = l.pos + d * s * (l.rad - Vector2(6, 6))
			if f.down_t > 0.0: # caído no lago: água empurra pra margem
				var to_t = target - f.pos
				var step = minf(to_t.length(), 300.0 * delta)
				if to_t.length() > 0.1: f.pos += to_t.normalized() * step
			else:
				f.pos = target
	# boneco de treino sólido
	var dd2 = f.pos.distance_to(dummy.pos)
	if dd2 < 25.0 and dd2 > 0.1:
		f.pos = dummy.pos + (f.pos - dummy.pos).normalized() * 25.0

func _try_transform_up(f: Fighter) -> void:
	if f.trans_t > 0.0 or f.dead: return
	var nxt = f.form + 1
	if nxt <= f.unlocked:
		_start_transform(f, nxt)
	elif f == player:
		_banner("Poder insuficiente p/ " + D.FORM_SHORT[mini(nxt, 11)] +
			" (" + str(D.UNLOCK[mini(nxt,11)]) + ")", Color(1,0.75,0.6))

func _start_transform(f: Fighter, to: int) -> void:
	f.trans_to = to
	var first = not f.seen_forms.has(to) and to > 0
	f.seen_forms[to] = true
	f.trans_first = first
	# PRIMEIRA vez na forma = evento épico estilo anime (céu escurece,
	# tempestade, raios, chão rachando, pedras levitando, grito longo);
	# repetições continuam rápidas (~1,15s)
	f.trans_dur = minf(4.4 + to * 0.22, 6.2) if first else 1.15
	if to == 0:
		f.trans_dur = 0.7
		f.trans_first = false
	f.trans_t = f.trans_dur
	f.trans_fx_t = 0.0; f.trans_bolt_t = 0.0; f.trans_rock_t = 0.0
	f.trans_peak_done = false
	if f.beam != null: _end_beam(f)
	f.beam_charge = -1.0; f.punch_hold_t = -1.0
	sound.play("scream" if first else "trans", -3.0)
	shake = maxf(shake, 5.0)
	if first and net_mode != "guest":
		# chão rachando ao redor (permanente, sincroniza por decal)
		for i in 6:
			var a = TAU * i / 6.0 + rng.randf_range(-0.3, 0.3)
			_add_decal(f.pos + Vector2(cos(a), sin(a) * 0.6) * rng.randf_range(60, 150),
				D.SC_BURNT, rng.randf_range(110, 180))
		_destroy_props(f.pos, 190.0)
	if f == player or f.pos.distance_to(cam.position) < 700.0:
		_banner(("INVULNERÁVEL · " if first else "") + D.FORM_NAMES[to] + "!",
			Color.html(D.FORM_HEX[to]),
			"A primeira vez é sempre a mais forte…" if first else "")
	_push_event({"k": "snd", "snd": "scream" if first else "trans"})

func _trans_progress(f: Fighter) -> float:
	if f.trans_t <= 0.0 or f.trans_dur <= 0.0: return 0.0
	return clampf(1.0 - f.trans_t / f.trans_dur, 0.0, 1.0)

func _update_trans_fx(delta: float) -> void:
	var dark_target = 0.0
	for f in fighters:
		if f.dead or f.trans_t <= 0.0 or not f.trans_first: continue
		var prog = _trans_progress(f)
		var col = Color.html(D.FORM_HEX[f.trans_to])
		var near_cam = f.pos.distance_to(cam.position) < 900.0
		if near_cam:
			dark_target = maxf(dark_target, sin(minf(prog * 1.15, 1.0) * PI * 0.5))
			shake = maxf(shake, prog * prog * 10.0) # tremor crescente
		f.trans_fx_t += delta
		# raios caindo ao redor, cada vez mais frequentes
		f.trans_bolt_t -= delta
		if f.trans_bolt_t <= 0.0:
			f.trans_bolt_t = lerpf(0.85, 0.22, prog) * rng.randf_range(0.7, 1.3)
			var bp2 = f.pos + Vector2(rng.randf_range(-380, 380), rng.randf_range(-240, 240))
			_strike_bolt(bp2, col.lerp(Color.WHITE, 0.45), true)
		# pedras e poeira levitando na aura
		f.trans_rock_t -= delta
		if f.trans_rock_t <= 0.0:
			f.trans_rock_t = 0.06
			particles.append({"pos": f.pos + Vector2(rng.randf_range(-130, 130), rng.randf_range(-6, 26)),
				"vel": Vector2(rng.randf_range(-24, 24), rng.randf_range(-190, -70) * (0.5 + prog)),
				"t": 0.0, "life": rng.randf_range(0.7, 1.4),
				"col": Color(0.55, 0.46, 0.36, 0.95), "s": rng.randf_range(3.0, 8.0)})
			_spawn_particles(f.pos + Vector2(rng.randf_range(-90, 90), 18), 2, col,
				120.0, 0.7, -320.0)
		# PICO: flash, onda de choque, nome gigante (cabelo muda aqui)
		if prog >= 0.82 and not f.trans_peak_done:
			f.trans_peak_done = true
			flash_a = maxf(flash_a, 0.85); flash_col = col.lerp(Color.WHITE, 0.6)
			shake = maxf(shake, 15.0)
			sound.play("boom", -2.0)
			_spawn_particles(f.pos + Vector2(0, -50), 70, col, 560.0, 1.1)
			_spawn_particles(f.pos + Vector2(0, -50), 30, Color.WHITE, 380.0, 0.8)
			for i in 5:
				_strike_bolt(f.pos + Vector2(rng.randf_range(-300, 300),
					rng.randf_range(-190, 190)), col.lerp(Color.WHITE, 0.5), true)
			if f == player or near_cam:
				_banner(D.FORM_NAMES[f.trans_to] + "!!!", col,
					f.pname + " alcançou uma nova forma!")
	trans_dark = lerpf(trans_dark, dark_target, minf(1.0, delta * 2.4))

# Arremessado muito forte contra a montanha do limite do mapa:
# impacto no pedregulho com rachaduras, poeira e dano extra no mundo.
# Se a vítima é um jogador humano, na tela DELA roda uma CINEMÁTICA
# anime (cutscene com letterbox, personagem grande voando de costas,
# impacto no pedregulho, BOOMMM) — os outros só veem o impacto no
# mundo. Bot não tem cinemática. Sincroniza no Coop por evento.
func _mountain_boom(f: Fighter, at: Vector2, dir: Vector2, speed: float) -> void:
	f.boom_at = time
	boom_count += 1
	var frac = clampf((speed - 950.0) / 2600.0, 0.0, 1.0)
	var impact = at + dir * 60.0 + Vector2(0, -50)
	f.crash_t = 0.0; f.crash_dur = 0.0
	if not f.is_bot:
		# humano: fica caído/invulnerável durante a cinemática inteira
		f.cine_t = 3.4
		f.down_t = maxf(f.down_t, 3.4)
		f.stun_t = maxf(f.stun_t, 3.4)
	else:
		f.down_t = maxf(f.down_t, 1.5 + frac * 0.7)
		f.stun_t = maxf(f.stun_t, 1.2)
	f.knock = -dir * 260.0 # ricocheteia pra dentro do mapa
	f.vel = Vector2.ZERO
	# dano extra proporcional, sem matar injustamente quem estava cheio
	var extra = f.max_hp * (0.04 + frac * 0.10)
	if f.hp > extra + 1.0:
		f.hp -= extra
	else:
		f.hp = maxf(1.0, f.hp - extra * 0.5)
	f.hurt_t = 0.4
	f.last_hurt_at = time
	# mundo: explosão de poeira, pedaços de pedra, cratera na base
	_spawn_particles(impact, 70, Color(0.72, 0.62, 0.48), 620.0, 1.2, -160.0)
	_spawn_particles(impact, 36, Color(0.45, 0.38, 0.3), 460.0, 1.5, -320.0)
	_spawn_particles(impact, 24, Color(1, 0.85, 0.55), 380.0, 0.7)
	_add_decal(at + dir * 26.0, D.SC_CRATER, 240.0 + frac * 180.0)
	_destroy_props(at, 150.0)
	sound.play("boom", 0.0)
	flash_a = maxf(flash_a, 0.4); flash_col = Color(1, 0.85, 0.6)
	boom_fx = {"t": 0.0, "dur": 1.7, "pos": impact, "dir": dir, "frac": frac}
	if f == player:
		shake = maxf(shake, 18.0)
		_start_cinematic(f, dir, frac)
	elif at.distance_to(cam.position) < 900.0:
		shake = maxf(shake, 9.0)
		_banner("BOOMMM! " + f.pname + " bateu na montanha!", Color(1, 0.78, 0.4))
	_push_event({"k": "boomrock", "id": f.id, "x": int(at.x), "y": int(at.y),
		"dx": snappedf(dir.x, 0.01), "dy": snappedf(dir.y, 0.01),
		"speed": int(speed)})
	print("[boom] ", f.pname, " velocidade=", int(speed), " extra=", int(extra))

# ---------------- CINEMÁTICA do pedregulho (só na tela da vítima) ----------------
# Cutscene bem anime (~3,2s): letterbox, HUD some, o personagem DELE
# grande na tela voando de costas girando em câmera lenta com linhas de
# velocidade, fundo de montanhas passando, impacto no pedregulho gigante
# com freeze frame, rachaduras, BOOMMM e ele caído no buraco da pedra.
# Os outros jogadores NÃO veem isto — só o impacto no mundo.
func _start_cinematic(f: Fighter, dir: Vector2, frac: float) -> void:
	if cine != null or cine_view == null: return
	var sx = 1.0
	if absf(dir.x) >= 0.3:
		sx = signf(dir.x)
	elif f.face.x < 0.0:
		sx = -1.0
	cine = {"t": 0.0, "dur": 3.2, "form": f.form, "color": f.beam_color,
		"hair": f.hair_style, "pname": f.pname, "sx": sx, "frac": frac,
		"seed": rng.randi(), "boomed": false}
	cine_count += 1
	hud.visible = false
	cine_view.visible = true
	cine_view.queue_redraw()
	sound.play("repel", -6.0) # assobio do voo
	print("[cine] cinemática do pedregulho iniciada p/ ", f.pname)

func _end_cinematic() -> void:
	if cine == null: return
	cine = null
	cine_done += 1
	if cine_view != null: cine_view.visible = false
	if hud != null and state == "play": hud.visible = true
	print("[cine] cinemática terminou, de volta ao jogo")

func _draw_cinematic(ci: Control) -> void:
	if cine == null: return
	var W = ci.size.x; var H = ci.size.y
	if W < 10.0 or H < 10.0: return
	var t: float = cine.t
	var sx: float = cine.sx
	var form: int = cine.form
	var form_col = Color.html(D.FORM_HEX[form]) if form > 0 else Color(0.75, 0.85, 1.0)
	# tremor de tela no impacto
	var shake_amp = 0.0
	if t >= 1.15 and t < 1.85:
		shake_amp = 16.0 * (1.0 - (t - 1.15) / 0.7)
	var O = Vector2(sin(t * 97.0) * shake_amp, cos(t * 83.0) * shake_amp * 0.7)
	ci.draw_set_transform(O, 0, Vector2.ONE)
	# ---- céu em degradê (bandas) + sol ----
	var sky_top = Color(0.13, 0.30, 0.62)
	var sky_mid = Color(0.42, 0.66, 0.92)
	var sky_low = Color(0.99, 0.79, 0.52)
	for i in 28:
		var k = float(i) / 27.0
		var col = sky_top.lerp(sky_mid, k * 1.6) if k < 0.62 \
			else sky_mid.lerp(sky_low, (k - 0.62) / 0.38)
		ci.draw_rect(Rect2(-30, H * 0.82 * k - 2, W + 60, H * 0.82 / 27.0 + 3), col)
	var sun = Vector2(W * (0.5 - sx * 0.34), H * 0.20)
	ci.draw_circle(sun, H * 0.16, Color(1, 0.9, 0.6, 0.20))
	ci.draw_circle(sun, H * 0.075, Color(1, 0.95, 0.78, 0.9))
	# ---- montanhas distantes em parallax (passando rápido) ----
	for layer in 2:
		var base_y = H * (0.66 + layer * 0.10)
		var peak_h = H * (0.30 - layer * 0.07)
		var speed = 240.0 + layer * 260.0
		var off = fmod(-sx * t * speed, 420.0)
		var col = Color(0.30, 0.42, 0.60, 0.85) if layer == 0 \
			else Color(0.20, 0.34, 0.30, 0.95)
		var pts = PackedVector2Array()
		pts.append(Vector2(-460 + off, base_y))
		var mx = -460.0 + off
		var mi = 0
		while mx < W + 460.0:
			pts.append(Vector2(mx + 130, base_y - peak_h * (0.65 + 0.35 * sin(mi * 2.3 + layer * 5.0))))
			pts.append(Vector2(mx + 270, base_y - peak_h * 0.38))
			pts.append(Vector2(mx + 420, base_y))
			mx += 420.0; mi += 1
		pts.append(Vector2(W + 460, H * 0.84))
		pts.append(Vector2(-460, H * 0.84))
		ci.draw_colored_polygon(pts, col)
	# ---- nuvens riscando ----
	var crng = RandomNumberGenerator.new(); crng.seed = 777
	for i in 9:
		var cy = H * crng.randf_range(0.10, 0.42)
		var cw = crng.randf_range(130, 320)
		var cx = fmod(crng.randf_range(0, W + 600) - sx * t * 1050.0, W + 600.0)
		if cx < -300: cx += W + 600.0
		_ellipse_on(ci, Vector2(cx, cy), Vector2(cw * 0.42, H * 0.016),
			Color(1, 1, 1, 0.38))
		_ellipse_on(ci, Vector2(cx - sx * cw * 0.30, cy + 5),
			Vector2(cw * 0.24, H * 0.011), Color(1, 1, 1, 0.26))
	# ---- chão rolando ----
	ci.draw_rect(Rect2(-30, H * 0.80, W + 60, H * 0.22), Color(0.16, 0.38, 0.16))
	ci.draw_rect(Rect2(-30, H * 0.80, W + 60, 6), Color(0.35, 0.62, 0.28))
	var goff = fmod(-sx * t * 1500.0, 180.0)
	var gx = -200.0 + goff
	while gx < W + 200.0:
		ci.draw_line(Vector2(gx, H * 0.86), Vector2(gx - sx * 70, H * 0.86),
			Color(0.10, 0.26, 0.11, 0.8), 5.0)
		ci.draw_line(Vector2(gx + 60, H * 0.93), Vector2(gx + 60 - sx * 110, H * 0.93),
			Color(0.10, 0.26, 0.11, 0.6), 6.0)
		gx += 180.0
	# ---- pedregulho gigante (aproxima durante o voo) ----
	var approach = clampf((t - 0.15) / 1.0, 0.0, 1.0)
	approach = approach * approach * (3.0 - 2.0 * approach) # smoothstep
	var rock_final_x = W * (0.84 if sx > 0 else 0.16)
	var rock_x = lerpf(W * (1.22 if sx > 0 else -0.22), rock_final_x, approach)
	var rock_c = Vector2(rock_x, H * 0.50)
	var rock_s = H * 1.28
	_ellipse_on(ci, Vector2(rock_c.x, H * 0.83), Vector2(rock_s * 0.42, H * 0.05),
		Color(0.05, 0.10, 0.05, 0.55))
	ci.draw_texture_rect_region(tex["scenery"],
		Rect2(rock_c - Vector2(rock_s, rock_s * 1.12) / 2, Vector2(rock_s, rock_s * 1.12)),
		_cell(D.SC_BIGROCK, 6), Color(0.92, 0.90, 0.95))
	# pedras menores na base
	for i in 3:
		var px = rock_c.x - sx * rock_s * (0.30 + i * 0.13)
		var ps = H * (0.30 - i * 0.06)
		ci.draw_texture_rect_region(tex["scenery"],
			Rect2(Vector2(px, H * 0.80) - Vector2(ps, ps) / 2, Vector2(ps, ps)),
			_cell(D.SC_SMALLROCK, 6), Color(0.85, 0.83, 0.88))
	var impact = Vector2(rock_c.x - sx * rock_s * 0.30, H * 0.50)
	# ---- personagem: posição/rotação por fase ----
	var csize = H * 0.50
	var center: Vector2
	var tilt: float
	var frame = D.FR_HURT
	if t < 1.15:
		# voando de costas girando em câmera lenta rumo às pedras
		var k = t / 1.15
		var ease = k * k * 0.55 + k * 0.45 # acelera no fim
		var start_x = W * (0.24 if sx > 0 else 0.76)
		center = Vector2(lerpf(start_x, impact.x - sx * csize * 0.24, ease),
			H * 0.56 - sin(k * PI) * H * 0.05 + k * H * 0.01)
		tilt = sx * (-0.55 + ease * 1.95) # girando de costas
	elif t < 2.0:
		# FREEZE no impacto: prensado de costas no pedregulho
		center = impact + Vector2(-sx * csize * 0.24, csize * 0.16)
		tilt = sx * 1.42
	else:
		# escorrega e fica caído no buraco da pedra
		var k2 = clampf((t - 2.0) / 0.85, 0.0, 1.0)
		k2 = k2 * k2 * (3.0 - 2.0 * k2)
		center = Vector2(lerpf(impact.x - sx * csize * 0.24,
				impact.x - sx * csize * 0.44, k2),
			lerpf(impact.y + csize * 0.16, H * 0.83, k2))
		tilt = sx * lerpf(1.42, 0.12, k2)
		if t >= 2.35: frame = D.FR_DOWN
	# buraco na pedra (depois do impacto, cresce)
	if t >= 1.15:
		var hk = clampf((t - 1.15) / 0.5, 0.0, 1.0)
		_ellipse_on(ci, impact + Vector2(sx * csize * 0.10, csize * 0.12),
			Vector2(csize * 0.15 * hk, csize * 0.21 * hk), Color(0.16, 0.12, 0.09, 0.82))
		_ellipse_on(ci, impact + Vector2(sx * csize * 0.10, csize * 0.12),
			Vector2(csize * 0.09 * hk, csize * 0.13 * hk), Color(0.05, 0.04, 0.03, 0.90))
	# linhas de velocidade (voo) / linhas radiais (impacto)
	if t < 1.15:
		var lrng = RandomNumberGenerator.new(); lrng.seed = 31337
		for i in 42:
			var ly = lrng.randf_range(H * 0.13, H * 0.80)
			var llen = lrng.randf_range(90, 340)
			var lx = fmod(lrng.randf_range(0, W + 500) - sx * t * 2600.0, W + 500.0)
			if lx < -250: lx += W + 500.0
			var near = clampf(1.0 - absf(ly - center.y) / (H * 0.42), 0.15, 1.0)
			ci.draw_line(Vector2(lx, ly), Vector2(lx - sx * llen, ly),
				Color(1, 1, 1, 0.34 * near), 2.6)
		# rastro de aura atrás dele (riscos, sem discos)
		for i in 7:
			var by = center.y - csize * (0.55 - i * 0.13)
			var bx = center.x - sx * csize * 0.26
			ci.draw_line(Vector2(bx, by),
				Vector2(bx - sx * csize * (0.55 - i * 0.05), by + sin(t * 9 + i) * 8),
				Color(form_col, 0.42 - i * 0.05), 5.0)
	if t >= 1.15 and t < 1.55:
		var rk = 1.0 - (t - 1.15) / 0.4
		for i in 26:
			var a = TAU * float(i) / 26.0 + 0.12
			var p0 = impact + Vector2(cos(a), sin(a)) * csize * 0.34
			var p1 = impact + Vector2(cos(a), sin(a)) * csize * (0.34 + 0.55 * rk)
			ci.draw_line(p0, p1, Color(1, 0.92, 0.70, 0.85 * rk), 4.0)
	# aura da forma atrás do personagem
	if form > 0:
		var af = int(t * 11.0) % 4
		var aw = csize * 0.92; var ah = csize * 1.22
		var a_alpha = 0.62 if t < 1.15 else maxf(0.0, 0.62 - (t - 1.15) * 0.55)
		if a_alpha > 0.02:
			ci.draw_set_transform(O + center + Vector2(0, -csize * 0.30).rotated(tilt),
				tilt, Vector2.ONE)
			var amod = form_col.lerp(Color.WHITE, 0.45)
			amod.a = a_alpha
			ci.draw_texture_rect_region(tex["aura-%d" % form],
				Rect2(-aw / 2, -ah * 0.82, aw, ah), Rect2(af * 256, 0, 256, 256),
				amod)
		ci.draw_set_transform(O, 0, Vector2.ONE)
	# O PERSONAGEM DELE, grande, em camadas (corpo+cabelo da forma atual)
	var cmod = Color(1.6, 1.5, 1.4) if t >= 1.15 and t < 1.30 else Color.WHITE
	_draw_warrior_on(ci, center + O, csize, frame, form, cine.color, cine.hair,
		sx < 0, tilt, cmod)
	# rachaduras se espalhando pela pedra a partir do corpo
	if t >= 1.15:
		var ck = clampf((t - 1.15) / 0.85, 0.0, 1.0)
		var krng = RandomNumberGenerator.new(); krng.seed = int(cine.seed)
		for i in 13:
			var a = krng.randf() * TAU
			var pts = PackedVector2Array()
			var pp = impact
			pts.append(pp)
			for j in 6:
				a += krng.randf_range(-0.5, 0.5)
				pp += Vector2(cos(a), sin(a)) * (12.0 + ck * 30.0) * krng.randf_range(0.6, 1.2)
				pts.append(pp)
			ci.draw_polyline(pts, Color(0.07, 0.05, 0.04, 0.92), 3.6)
			ci.draw_polyline(pts, Color(1, 0.72, 0.38, 0.45 * (1.0 - ck)), 2.0)
		# pedaços de pedra voando + poeira
		var drng = RandomNumberGenerator.new(); drng.seed = int(cine.seed) + 99
		var dt = t - 1.15
		for i in 38:
			var va = drng.randf_range(-2.6, -0.5) if sx > 0 else drng.randf_range(-2.6, -0.5) + PI
			var vsp = drng.randf_range(260, 780)
			var dp = impact + Vector2(cos(va), sin(va)) * vsp * dt \
				+ Vector2(0, 900.0 * dt * dt * 0.5)
			if dp.y > H * 0.84: dp.y = H * 0.84
			var ds = drng.randf_range(7, 26) * (1.0 - clampf(dt / 1.8, 0.0, 0.5))
			ci.draw_set_transform(dp, dt * drng.randf_range(2.0, 6.0), Vector2.ONE)
			ci.draw_colored_polygon(PackedVector2Array([Vector2(-ds, 0),
				Vector2(0, -ds * 0.8), Vector2(ds, 0), Vector2(ds * 0.4, ds * 0.7),
				Vector2(-ds * 0.5, ds * 0.6)]), Color(0.48, 0.42, 0.36, 0.95))
			ci.draw_set_transform(O, 0, Vector2.ONE)
		for i in 24:
			var da = drng.randf() * TAU
			var drad = (40.0 + clampf(dt, 0.0, 1.6) * 300.0) * drng.randf_range(0.35, 1.0)
			var dp2 = impact + Vector2(cos(da) * drad - sx * dt * 60.0,
				sin(da) * drad * 0.62 + dt * 46.0)
			ci.draw_circle(dp2, drng.randf_range(16, 40) * (0.6 + clampf(dt, 0.0, 1.4) * 0.55),
				Color(0.80, 0.70, 0.54, 0.22 * (1.0 - clampf(dt / 1.9, 0.0, 1.0))))
	# flash do impacto
	if t >= 1.15 and t < 1.42:
		ci.draw_rect(Rect2(-30, -30, W + 60, H + 60),
			Color(1, 0.96, 0.88, 0.75 * (1.0 - (t - 1.15) / 0.27)))
	ci.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	# ---- BOOMMM! estilo anime ----
	if t >= 1.22 and t < 2.45:
		var bk = clampf((t - 1.22) / 0.28, 0.0, 1.0)
		var pop = 1.0 + sin(bk * PI) * 0.45
		var balpha = 1.0 if t < 2.10 else 1.0 - (t - 2.10) / 0.35
		var fsize = int(H * 0.21 * pop)
		var txt = "BOOMMM!"
		var tw = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
		var tp = Vector2(W * 0.5, H * 0.30)
		ci.draw_set_transform(tp, -0.055, Vector2.ONE)
		for off in [Vector2(-5, 5), Vector2(5, 5), Vector2(-5, -5), Vector2(5, -5), Vector2(0, 7)]:
			ci.draw_string(font, Vector2(-tw / 2, 0) + off, txt,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.30, 0.05, 0.0, 0.95 * balpha))
		ci.draw_string(font, Vector2(-tw / 2, 0), txt,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(1, 0.62, 0.10, balpha))
		ci.draw_string(font, Vector2(-tw / 2, -fsize * 0.06), txt,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(1, 0.88, 0.35, 0.55 * balpha))
		ci.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	# ---- letterbox de cinema + legenda ----
	var bar_in = clampf(t / 0.30, 0.0, 1.0)
	var bar_out = clampf((t - 2.95) / 0.25, 0.0, 1.0)
	var bar_h = H * 0.115 * bar_in * (1.0 - bar_out)
	ci.draw_rect(Rect2(0, 0, W, bar_h), Color.BLACK)
	ci.draw_rect(Rect2(0, H - bar_h, W, bar_h), Color.BLACK)
	if t >= 1.35 and bar_h > H * 0.05:
		var cap = cine.pname + " foi jogado no pedregulho da montanha!"
		var cap_a = clampf((t - 1.35) / 0.3, 0.0, 1.0) * (1.0 - bar_out)
		ci.draw_string(font, Vector2(0, H - bar_h * 0.34), cap,
			HORIZONTAL_ALIGNMENT_CENTER, W, int(H * 0.038),
			Color(1, 0.92, 0.75, cap_a))
	# fade de entrada/saída (volta ao jogo sozinha, sem travar)
	var fade = 0.0
	if t < 0.18: fade = 0.65 * (1.0 - t / 0.18)
	elif t > 2.95: fade = clampf((t - 2.95) / 0.25, 0.0, 1.0)
	if fade > 0.0:
		ci.draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, fade))

func _same_height(a: Fighter, b: Fighter) -> bool:
	return a.flying == b.flying

# Balanceamento soco x poder (revalidado 2026-12-22, feedback do João:
# golpes físicos pareciam mais fortes que os poderes conforme escalava).
# Dano normalizado pelo HP máximo da forma de quem ataca -> a proporção
# é a MESMA em qualquer estágio (base ou Ultra Ego), e a diferença de
# poder continua entrando pelo fator de razão em cada acerto.
# Entre iguais: soco rápido 5,5% do HP (~18 hits), soco carregado
# máximo 21% (~4,8 hits), feixe máximo 15,5%/s (1,5s de exposição já
# passa do soco carregado; 4s cheios = 62%, nunca mata igual de 1 hit).
func _dmg_scale(f: Fighter) -> float:
	return f.max_hp * sqrt(clampf(f.power_pct(), 0.62, 1.25))

func _punch_damage(f: Fighter, charge: float) -> float:
	return _dmg_scale(f) * (0.055 + pow(charge, 1.15) * 0.155)

func _do_punch(f: Fighter, charge: float) -> void:
	f.punch_cd = 0.34 if charge <= 0.0 else 0.65
	f.punch_anim_t = 0.22
	f.punch_side = -f.punch_side
	sound.play("punch", -12.0)
	var reach = 92.0 + charge * 40.0
	var hit_any = false
	if f.pos.distance_to(dummy.pos) < reach + 30.0 and not f.flying:
		_hit_dummy(f, charge)
		hit_any = true
	for o in fighters.duplicate():
		if o == f or o.dead or o.vanish or not _same_height(f, o): continue
		var to: Vector2 = o.pos - f.pos
		if to.length() > reach: continue
		if to.normalized().dot(f.face) < 0.25 and to.length() > 46.0: continue
		hit_any = true
		var dmg = _punch_damage(f, charge)
		dmg *= clampf(pow(f.eff() / maxf(o.eff(), 1.0), 0.22), 0.38, 1.6)
		if o.trans_t > 0.0:
			_spawn_particles(o.pos, 8, Color.html(D.FORM_HEX[o.trans_to]), 220.0, 0.5)
			continue
		if o.guarding and o.ki > 0.0:
			o.ki = maxf(0.0, o.ki - dmg * 0.55)
			o.knock += f.face * (180.0 + charge * 420.0)
			f.knock -= f.face * (90.0 + charge * 160.0)
			o.guard_hit_t = 0.22
			_spawn_particles(o.pos - f.face * 24.0, 12, Color(0.6,0.85,1), 260.0, 0.45)
			sound.play("hit", -10.0)
			_gain_bp(o, dmg * 0.35)
			continue
		var to_dir = to.normalized() if to.length() > 4.0 else f.face
		var ratio = clampf(sqrt(f.eff() / maxf(o.eff(), 1.0)), 0.5, 2.3)
		if charge >= 0.32:
			# bem carregado: sai VOANDO pelo mapa (números do HTML) —
			# distância escala forte com poder/forma de quem bate
			_damage(o, dmg, f, Vector2.ZERO, false)
			if not o.dead:
				var ps_a = D.power_scale(f.eff())
				var speed = (560.0 + pow(charge, 2.1) * 1750.0) * 1.25 \
					* pow(ps_a, 0.65) * clampf(ratio, 0.6, 1.7)
				_launch_body(o, to_dir * speed,
					0.65 + charge * 1.25 + ps_a * 0.5,
					0.6 + charge * 0.8 + ps_a * 0.3)
				if charge > 0.45 and not o.flying:
					_destroy_props(o.pos + Vector2(0,4), 34.0 + charge * 40.0)
			if f == player or o == player: shake = maxf(shake, 4.0 + charge * 9.0)
		elif charge > 0.0:
			var kb = (380.0 + charge * 720.0) * ratio
			_damage(o, dmg, f, to_dir * kb, false)
			o.stun_t = maxf(o.stun_t, 0.3)
			o.hurt_pose_t = maxf(o.hurt_pose_t, 0.4)
		else:
			# soco rápido: knockback curto + breve perda de controle
			var kb2 = 330.0 * clampf(ratio, 0.55, 2.5)
			_damage(o, dmg, f, to_dir * kb2, false)
			o.stun_t = maxf(o.stun_t, 0.18)
		_spawn_particles(o.pos, 10 + int(charge * 18), Color(1,0.85,0.5), 300.0, 0.5)
		# corpo a corpo pode estourar a LUTA INTENSA
		if charge <= 0.0 and not o.dead:
			_maybe_start_vanish(f, o)
	if not hit_any and charge > 0.4:
		_spawn_particles(f.pos + f.face * 60.0, 8, Color(1,1,1,0.7), 200.0, 0.4)

func _hit_dummy(f: Fighter, charge: float) -> void:
	dummy.hits += 1
	dummy.lean_v += (2.2 + charge * 5.0) * (1.0 if f.face.x >= 0 else -1.0)
	dummy.flash = 0.18
	var dmg = _punch_damage(f, charge)
	_gain_bp(f, dmg * 0.45)
	_float_text(dummy.pos + Vector2(0,-120), "+poder", Color(1,0.9,0.4))
	sound.play("hit", -10.0)
	_spawn_particles(dummy.pos + Vector2(0,-40), 10, Color(1,0.8,0.4), 240.0, 0.5)

func _gain_bp(f: Fighter, amount: float) -> void:
	var factor = 1400.0 / (1400.0 + f.bp_base * 0.55)
	var g = amount * factor
	f.bp_base += g
	f.bp_cur += g * 0.62
	f.sync_max_hp(false)
	var u = f.check_unlock()
	if u > 0 and f == player:
		_banner("Nova forma: " + D.FORM_SHORT[u] + "!", Color.html(D.FORM_HEX[u]))

func _damage(v: Fighter, amount: float, attacker, knock: Vector2, big: bool) -> void:
	if v.dead or v.trans_t > 0.0 or v.cine_t > 0.0: return # cinemática: invulnerável
	v.hp -= amount
	v.hurt_t = 0.25
	v.last_hurt_at = time
	v.knock += knock
	if big: v.stun_t = maxf(v.stun_t, 0.55)
	_gain_bp(v, amount * 0.85)
	sound.play("hit", -11.0)
	if v.hp <= 0.0:
		_kill(v, attacker)

func _kill(v: Fighter, attacker) -> void:
	v.dead = true; v.respawn_t = 3.2
	if v.beam != null: _end_beam(v)
	v.beam_charge = -1.0; v.trans_t = 0.0; v.guarding = false; v.pushing = false
	v.crash_t = 0.0; v.crash_dur = 0.0; v.down_t = 0.0; v.drag_t = -9.0; v.knock = Vector2.ZERO
	_explode(v.pos, 130.0, null, 0.0)
	v.bp_base += maxf(150.0, v.bp_base * 0.05) # zenkai: volta mais forte
	v.sync_max_hp(false)
	v.check_unlock()
	if attacker != null and attacker is Fighter:
		_gain_bp(attacker, 25.0)
		_push_event({"k": "feed", "msg": "%s derrotou %s!" % [attacker.pname, v.pname]})
		if attacker == player: _banner("Você derrubou " + v.pname + "!", Color(0.6,1,0.6))
	if v == player: _banner("Você caiu! Voltando mais forte...", Color(1,0.6,0.5))

func _respawn(f: Fighter) -> void:
	# volta na FORMA BASE (igual ao HTML), mantendo o poder acumulado
	f.dead = false
	f.form = 0
	f.trans_t = 0.0
	f.bp_cur = round(f.bp_base * 0.62)
	f.sync_max_hp(false)
	f.hp = f.max_hp; f.ki = 100.0
	f.flying = false; f.z = 0.0
	f.guarding = false; f.pushing = false; f.vanish = false; f.vanish_hidden = false
	f.crash_t = 0.0; f.crash_dur = 0.0; f.down_t = 0.0; f.stun_t = 0.0; f.drag_t = -9.0
	f.pos = SPAWNS[rng.randi_range(0, SPAWNS.size() - 1)] + Vector2(rng.randf_range(-50,50), rng.randf_range(-50,50))
	f.vel = Vector2.ZERO; f.knock = Vector2.ZERO
	_spawn_particles(f.pos, 22, Color.html(D.BEAM_HEX[f.beam_color]), 200.0, 0.8)
	sound.play("ki", -8.0)

# ---------------- poder / feixe ----------------
func _hand_pos(f: Fighter) -> Vector2:
	return f.pos + f.face * 30.0 + Vector2(0, -46.0 - f.z * 46.0) + Vector2(0, f.face.y * 10.0)

func _fire_beam(f: Fighter, charge: float) -> void:
	var ps = D.power_scale(f.eff())
	var b = {"owner": f, "angle": f.face.angle(), "charge": charge, "ps": ps,
		"len": 26.0, "max_len": (880.0 + charge * 1160.0) * (0.88 + 0.24 * ps),
		"speed": (505.0 + charge * 300.0) * (0.9 + 0.18 * ps),
		"t_left": 1.7 + charge * 2.3, "clash": null, "side": 0,
		"trail_t": 0.0, "water_t": 0.0, "turn_vel": 0.0, "dead": false,
		"blocked_by": null, "guard_t": 0.0,
		"trail_pos": _hand_pos(f) + Vector2(0, 46.0 + f.z * 46.0)}
	f.beam = b
	beams.append(b)
	sound.play("beam", -6.0)
	shake = maxf(shake, 2.0 + charge * 4.0)

func _beam_head(b: Dictionary) -> Vector2:
	var o: Fighter = b.owner
	if b.clash != null:
		return b.clash.pos
	return _hand_pos(o) + Vector2.from_angle(b.angle) * b.len

func _beam_width(b: Dictionary) -> float:
	return 5.0 + pow(b.charge, 1.1) * 46.0 * b.ps

func _beam_dps(f: Fighter, charge: float) -> float:
	# o poder é a arma mais devastadora: carga máxima = 15,5% do HP/s
	return _dmg_scale(f) * (0.010 + pow(charge, 1.3) * 0.145)

func _end_beam(f: Fighter) -> void:
	if f.beam == null: return
	var b: Dictionary = f.beam
	b.dead = true
	if b.clash != null:
		b.clash.sides[b.side].erase(f)
		b.clash = null
	f.beam = null
	f.pushing = false

func _seg_point_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab = b - a
	var t = clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1.0), 0.0, 1.0)
	return p.distance_to(a + ab * t)

func _update_beams(delta: float) -> void:
	for b in beams.duplicate():
		if b.dead: continue
		var o: Fighter = b.owner
		if o.dead or o.trans_t > 0.0 or o.vanish:
			_end_beam(o)
			continue
		var origin = _hand_pos(o)
		var dir = Vector2.from_angle(b.angle)
		if b.clash == null:
			b.t_left -= delta
			o.ki = maxf(0.0, o.ki - (2.0 + b.charge * 5.5) * delta)
			# mirar com o feixe fora é LENTO e pesado: o personagem sente
			# o peso do poder (regra do João; em 2026-12-22 ele achou a
			# movimentação rápida demais no app, então ficou ainda mais
			# pesada que o HTML: fraco ~20 graus no 1o segundo, máximo
			# Blue ~6 graus, com arrasto/inércia, tremor, poeira e recuo)
			var mv: Vector2 = o.cur_input.get("move", Vector2.ZERO)
			var weight = clampf(b.charge * 0.62 + clampf((b.ps - 0.35) / 2.3, 0.0, 1.0) * 0.38, 0.0, 1.0)
			var max_turn = lerpf(0.50, 0.19, weight)
			var steer_diff = 0.0
			if mv.length() > 0.35:
				steer_diff = angle_difference(b.angle, mv.angle())
				var want_vel = clampf(steer_diff * 1.55, -max_turn, max_turn)
				b.turn_vel = lerpf(b.turn_vel, want_vel, 1.0 - exp(-delta * (3.5 - weight * 1.5)))
			else:
				b.turn_vel = lerpf(b.turn_vel, 0.0, 1.0 - exp(-delta * 4.2))
			b.angle += b.turn_vel * delta
			o.face = Vector2.from_angle(b.angle)
			dir = Vector2.from_angle(b.angle)
			o.pos -= dir * (3.0 + weight * 15.0) * delta # recuo
			if mv.length() > 0.35 and absf(steer_diff) > 0.14:
				# esforço de mover o poder: poeira nos pés + tremida
				if not o.flying and rng.randf() < delta * (7.0 + weight * 13.0):
					_spawn_particles(o.pos - dir * 16.0 + Vector2(rng.randf_range(-12, 12), 3),
						2, Color(0.72, 0.62, 0.48, 0.8), 90.0, 0.65, -40.0)
				if o == player:
					shake = maxf(shake, 1.1 + weight * 2.4)
			# defensor no caminho: o feixe PARA nele
			var blocker: Fighter = null
			var block_t = INF
			for v in fighters:
				if v == o or v.dead or v.vanish or not v.guarding or v.ki <= 0.0: continue
				if not _same_height(o, v): continue
				if v.beam != null and v.beam.clash != null: continue
				var vp = v.pos + Vector2(0, -42.0 - v.z * 46.0)
				var proj = (vp - origin).dot(dir)
				var lat = absf((vp - origin).cross(dir))
				if proj > 12.0 and proj < b.max_len and lat < 20.0 + _beam_width(b) * 0.55 and proj < block_t:
					blocker = v; block_t = proj
			var dummy_proj = -1.0
			var dummy_lat = 1e9
			var dc = dummy.pos + Vector2(0, -58)
			dummy_proj = (dc - origin).dot(dir)
			dummy_lat = absf((dc - origin).cross(dir))
			var dummy_blocking = blocker == null and not o.flying and dummy_proj > 10.0 \
				and dummy_proj < b.max_len and dummy_lat < 24.0 + _beam_width(b) * 0.5 \
				and b.len >= dummy_proj - 34.0
			if blocker != null and b.len >= block_t - 30.0:
				if b.blocked_by != blocker:
					b.blocked_by = blocker; b.guard_t = 0.0
				b.guard_t += delta
				b.len = maxf(24.0, block_t - 26.0)
				_beam_blocked(b, blocker, delta)
				if b.dead: continue
			elif dummy_blocking:
				b.blocked_by = null; b.guard_t = 0.0
				b.len = maxf(24.0, dummy_proj - 26.0)
				if rng.randf() < delta * 6.0:
					_hit_dummy(o, b.charge)
				_spawn_particles(dc - dir * 18.0, 3, Color.html(D.BEAM_HEX[o.beam_color]), 300.0, 0.4)
			else:
				b.blocked_by = null; b.guard_t = 0.0
				b.len = minf(b.max_len, b.len + b.speed * delta)
			if b.t_left <= 0.0 or o.ki <= 0.0:
				_end_beam(o)
				continue
		var head = _beam_head(b)
		# RASTRO estilo anime: sulco escavado seguindo o feixe, largura
		# proporcional à espessura do poder (fino = risco estreito;
		# máximo Blue+ = vala larga), poeira e pedaços voando
		b.trail_t -= delta
		if b.trail_t <= 0.0 and planet_stage < 2 and b.blocked_by == null:
			b.trail_t = 0.07
			var ground = head + Vector2(0, 46.0 + o.z * 46.0)
			if not o.flying or b.charge > 0.55:
				var tw = clampf(_beam_width(b) * 1.35, 15.0, 195.0)
				var from: Vector2 = b.get("trail_pos", ground)
				if from.distance_to(ground) > 16.0:
					_add_trench(from, ground, tw)
					# poeira, terra e faíscas voando onde o feixe rasga
					var npart = clampi(int(tw / 14.0), 2, 12)
					_spawn_particles(ground, npart, Color(0.62, 0.48, 0.33),
						240.0 + tw * 2.2, 0.9, -260.0)
					_spawn_particles(ground, maxi(1, npart / 2),
						Color(0.45, 0.40, 0.36), 340.0 + tw * 2.6, 1.0, -420.0)
					_spawn_particles(ground, maxi(1, npart / 2),
						Color(1, 0.62, 0.18), 300.0, 0.45, -160.0)
					var samples = clampi(int(from.distance_to(ground) / 90.0), 1, 4)
					for si in samples + 1:
						_destroy_props(from.lerp(ground, float(si) / float(samples)),
							16.0 + tw * 0.55)
				b.trail_pos = ground
		b.water_t -= delta
		if b.water_t <= 0.0 and planet_stage == 0 and b.blocked_by == null:
			b.water_t = 0.07
			var lift = 46.0 + o.z * 46.0
			var wstr = 0.8 + b.charge * 1.25 * minf(b.ps, 2.2)
			var disturbed = 0
			var steps = clampi(int(head.distance_to(origin) / 110.0), 1, 12)
			for i in range(0, steps + 1):
				var sp = origin.lerp(head, float(i) / float(steps)) + Vector2(0, lift)
				if _lake_at(sp, 14):
					_disturb_water(sp, wstr, b.angle)
					disturbed += 1
					if disturbed >= 3: break
			if disturbed > 0:
				_spawn_particles(head + Vector2(0, lift), 8, Color(0.85, 0.95, 1), 300.0, 0.7, -240.0)
		if rng.randf() < delta * 40.0:
			var p2 = origin + dir * rng.randf_range(0.0, b.len)
			_spawn_particles(p2, 2, Color.html(D.BEAM_HEX[o.beam_color]), 120.0, 0.45)
		if b.clash != null: continue
		# acertou alguém (que não esteja defendendo — esse para o feixe)
		for v in fighters.duplicate():
			if v == o or v.dead or v.vanish or not _same_height(o, v): continue
			if v.guarding and v.ki > 0.0: continue
			if v.beam != null and v.beam.clash != null: continue
			var vp2 = v.pos + Vector2(0, -42.0 - v.z * 46.0)
			if _seg_point_dist(vp2, origin, head) < 12.0 + _beam_width(b) * 0.55:
				_beam_hit(b, v, delta)
	beams = beams.filter(func(b): return not b.dead)

func _beam_blocked(b: Dictionary, v: Fighter, delta: float) -> void:
	var o: Fighter = b.owner
	var dir = Vector2.from_angle(b.angle)
	v.face = -dir
	v.guard_hit_t = 0.22
	var ratio = clampf(pow(o.eff() / maxf(v.eff(), 1.0), 0.22), 0.38, 1.6)
	v.ki = maxf(0.0, v.ki - (5.5 + b.charge * 13.5) * ratio * delta)
	var push_sp = (42.0 + b.charge * 80.0) * clampf(ratio, 0.6, 1.7)
	v.pos += dir * push_sp * delta
	var contact = _beam_head(b)
	_spawn_particles(contact, 5, Color(0.65,0.9,1), 320.0, 0.4)
	_gain_bp(v, _beam_dps(o, b.charge) * delta * 0.4)
	if rng.randf() < delta * 3.2:
		_spawn_particles(contact, 3, Color(0.65,1,0.92), 200.0, 0.45)
	# REPELIR: poder TOTAL transformado >= 2,25x (regra do João)
	if v.eff() >= o.eff() * 2.25 and b.guard_t >= 0.38:
		_repel(b, v)
		return
	if v.ki <= 0.0:
		v.guarding = false
		b.blocked_by = null; b.guard_t = 0.0
		_banner(v.pname + ": defesa quebrada!", Color(1,0.7,0.5))
		_push_event({"k": "banner", "txt": v.pname + ": defesa quebrada!", "c": "#ffb380"})

func _beam_hit(b: Dictionary, v: Fighter, delta: float) -> void:
	var o: Fighter = b.owner
	var dir = Vector2.from_angle(b.angle)
	var vp = v.pos + Vector2(0, -42.0 - v.z * 46.0)
	if v.trans_t > 0.0:
		_spawn_particles(vp, 4, Color.html(D.FORM_HEX[v.trans_to]), 260.0, 0.4)
		return
	var ratio = clampf(sqrt(o.eff() / maxf(v.eff(), 1.0)), 0.45, 2.1)
	# impacto inicial do feixe (igual ao HTML, a cada 0,45s de contato)
	if time - float(b.get("hit_cd_" + str(v.id), -9.0)) > 0.45:
		b["hit_cd_" + str(v.id)] = time
		v.knock += dir * (240.0 + b.charge * 780.0) * ratio
		_spawn_particles(vp, 14, Color.html(D.BEAM_HEX[o.beam_color]), 340.0, 0.45)
		if b.charge > 0.55 and (v == player or o == player):
			shake = maxf(shake, 3.5 + b.charge * 4.5)
	# energia de impacto: arrasta o alvo junto, destruindo o chão; quem está
	# sendo arrastado não anda (hurt pose) mas pode carregar e responder
	v.hurt_pose_t = maxf(v.hurt_pose_t, 0.3)
	v.drag_t = time; v.drag_charge = b.charge
	v.drag_angle = b.angle; v.drag_ratio = ratio
	var accel = (1050.0 + pow(b.charge, 1.45) * 3900.0) * ratio
	var along = v.knock.dot(dir)
	var cap = (430.0 + b.charge * 760.0) * minf(ratio, 1.6)
	if along < cap:
		v.knock += dir * accel * delta
	var lat = v.knock.cross(dir)
	v.knock -= Vector2(-dir.y, dir.x) * lat * minf(1.0, delta * 7.0)
	var dps = _beam_dps(o, b.charge) * clampf(pow(o.eff()/maxf(v.eff(),1.0), 0.22), 0.38, 1.6)
	_damage(v, dps * delta, o, Vector2.ZERO, false)
	_spawn_particles(vp, 5, Color.html(D.BEAM_HEX[o.beam_color]), 320.0, 0.45)
	shake = maxf(shake, 1.6 + b.charge * 2.6)

func _repel(b: Dictionary, v: Fighter) -> void:
	var o: Fighter = b.owner
	var charge: float = b.charge
	var color: int = o.beam_color
	_end_beam(o)
	var dir = Vector2.from_angle(b.angle + rng.randf_range(-0.7, 0.7))
	projectiles.append({"pos": v.pos + Vector2(0,-60), "vel": dir * 840.0,
		"color": color, "power": charge, "owner": v, "t": 0.0, "flying": v.flying})
	print("[repel] ", v.pname, " eff=", int(v.eff()), " x atacante eff=", int(o.eff()))
	_banner(v.pname + " REPELIU o poder!", Color(0.7, 0.95, 1))
	_push_event({"k": "banner", "txt": v.pname + " REPELIU o poder!", "c": "#b3f2ff"})
	sound.play("repel", -4.0)
	flash_a = maxf(flash_a, 0.4); flash_col = Color(0.7,0.9,1)
	_spawn_particles(v.pos + Vector2(0,-50), 30, Color(0.7,0.9,1), 420.0, 0.7)

func _update_projectiles(delta: float) -> void:
	for p in projectiles:
		p.t += delta
		p.pos += p.vel * delta
		_spawn_particles(p.pos, 2, Color.html(D.BEAM_HEX[p.color]), 60.0, 0.4)
		if _lake_at(p.pos + Vector2(0, 46), 10) and rng.randf() < delta * 10.0:
			_disturb_water(p.pos + Vector2(0, 46), 1.45, p.vel.angle())
		var boom = p.t > 2.6 or p.pos.x < 40 or p.pos.y < 40 \
			or p.pos.x > D.WORLD.x-40 or p.pos.y > D.WORLD.y-40
		if not boom:
			for v in fighters:
				if v.dead or v == p.owner or v.flying != p.flying or v.vanish: continue
				if v.pos.distance_to(p.pos + Vector2(0,46)) < 56.0:
					_damage(v, _dmg_scale(p.owner) * (0.10 + p.power * 0.14), p.owner, Vector2.ZERO, true)
					if not v.dead:
						_launch_body(v, p.vel.normalized() * (900.0 + p.power * 700.0),
							1.0 + p.power, 0.85 + p.power * 0.6)
					boom = true; break
		if boom:
			p.dead = true
			_explode(p.pos + Vector2(0,46), 170.0 + p.power * 160.0, p.owner,
				_dmg_scale(p.owner) * (0.07 + p.power * 0.10) if p.owner != null else 60.0)
	projectiles = projectiles.filter(func(p): return not p.get("dead", false))

func _explode(pos: Vector2, radius: float, attacker, dmg: float) -> void:
	sound.play("boom", -6.0)
	shake = maxf(shake, clampf(radius * 0.045, 3.0, 16.0))
	flash_a = maxf(flash_a, 0.35); flash_col = Color(1, 0.8, 0.55)
	_spawn_particles(pos, 46, Color(1,0.65,0.25), 520.0, 1.0)
	_spawn_particles(pos, 24, Color(0.35,0.3,0.28), 300.0, 1.3)
	if _lake_at(pos, 10):
		_disturb_water(pos, 2.0, rng.randf() * TAU)
	else:
		_add_decal(pos, D.SC_CRATER, radius * 2.1)
	_destroy_props(pos, radius * 0.85)
	_push_event({"k": "boom", "x": int(pos.x), "y": int(pos.y), "r": int(radius)})
	if dmg > 0.0:
		for v in fighters:
			if v.dead or v.flying or v.vanish: continue
			var d = v.pos.distance_to(pos)
			if d < radius:
				_damage(v, dmg * (1.0 - d / radius * 0.6), attacker, Vector2.ZERO, true)
				if not v.dead and d > 1.0:
					_launch_body(v, (v.pos - pos).normalized() * 980.0, 1.1, 0.9)

# ---------------- choque de poderes (igual ao HTML) ----------------
func _clash_force(cl: Dictionary, side: int) -> float:
	var total = 0.0
	for e in cl.sides[side]:
		if e.dead or e.beam == null: continue
		if e.ki <= 0.0:
			total += e.eff() * 0.015
			continue
		var push = 1.9 if bool(e.cur_input.get("beam", false)) else 0.65
		var ki_f = 0.45 + 0.55 * minf(1.0, e.ki / 45.0)
		var charge_f = 0.28 + pow(e.beam.charge, 1.35) * 2.9
		total += e.eff() * charge_f * push * ki_f
	return total

func _start_clash(a: Fighter, b: Fighter) -> void:
	var oa = _hand_pos(a); var ob = _hand_pos(b)
	var mid = (_beam_head(a.beam) + _beam_head(b.beam)) * 0.5
	var ab = ob - oa
	var t = clampf((mid - oa).dot(ab) / maxf(ab.length_squared(), 1.0), 0.22, 0.78)
	var cl = {"id": next_clash_id, "sides": [[a], [b]], "flying": a.flying,
		"t": t, "pos": mid, "age": 0.0, "drift": 0.0, "drift_t": 0.0,
		"trail_t": 0.0, "water_t": 0.0}
	next_clash_id += 1
	clashes.append(cl)
	a.beam.clash = cl; a.beam.side = 0
	b.beam.clash = cl; b.beam.side = 1
	_banner("⚡ CHOQUE DE PODERES!", Color(0.75, 0.92, 1),
		"%s × %s — segure PODER pra empurrar!" % [a.pname, b.pname])
	_push_event({"k": "banner", "txt": "⚡ CHOQUE DE PODERES!",
		"hint": "%s × %s — segure PODER!" % [a.pname, b.pname], "c": "#bfeaff"})
	sound.play("beam", -3.0)
	shake = maxf(shake, 10.0)
	flash_a = maxf(flash_a, 0.4); flash_col = Color(0.8, 0.92, 1)
	_planet_roll(a, b)

func _join_clash(e: Fighter, cl: Dictionary) -> void:
	var a0: Fighter = cl.sides[0][0] if not cl.sides[0].is_empty() else null
	var b0: Fighter = cl.sides[1][0] if not cl.sides[1].is_empty() else null
	if a0 == null or b0 == null: return
	var side = 0 if e.pos.distance_squared_to(a0.pos) <= e.pos.distance_squared_to(b0.pos) else 1
	cl.sides[side].append(e)
	e.beam.clash = cl; e.beam.side = side
	_banner(e.pname + " entrou ajudando " + cl.sides[side][0].pname + "!", Color(0.75,0.92,1))

func _resolve_clash(cl: Dictionary, win_side: int) -> void:
	var winners: Array = cl.sides[win_side].filter(func(e): return not e.dead and e.beam != null)
	var losers: Array = cl.sides[1 - win_side].filter(func(e): return not e.dead and e.beam != null)
	clashes.erase(cl)
	var win_charge = 0.4
	var win_power = 1000.0
	for w in winners:
		win_charge = maxf(win_charge, w.beam.charge)
		win_power = maxf(win_power, w.eff())
	for loser in losers:
		_end_beam(loser)
		var dd = maxf(loser.pos.distance_to(cl.pos), 1.0)
		var dmg = (winners[0].max_hp if not winners.is_empty() else loser.max_hp) * (0.10 + win_charge * 0.16)
		_damage(loser, dmg, winners[0] if not winners.is_empty() else null, Vector2.ZERO, true)
		if not loser.dead:
			_launch_body(loser, (loser.pos - cl.pos) / dd * (850.0 + win_charge * 1650.0),
				1.1 + win_charge * 1.4, 0.9 + win_charge * 0.9)
		_explode(loser.pos + Vector2(0, -40), 150.0, null, 0.0)
	for w in winners:
		w.beam.clash = null
		w.beam.t_left = clampf(w.beam.t_left, 0.5, 0.6)
		w.pushing = false
	var win_names = " + ".join(winners.map(func(e): return e.pname))
	_banner(win_names + " venceu o choque!", Color(1, 0.95, 0.7))
	_push_event({"k": "banner", "txt": win_names + " venceu o choque!", "c": "#fff2b3"})
	sound.play("boom", -4.0)
	shake = maxf(shake, 12.0)

func _check_clashes(delta: float) -> void:
	# novos choques / aliados entrando
	var beaming = fighters.filter(func(e): return e.beam != null and not e.dead and not e.vanish)
	for e in beaming:
		if e.beam == null or e.beam.clash != null: continue
		var head = _beam_head(e.beam)
		var dir = Vector2.from_angle(e.beam.angle)
		var joined = false
		for cl in clashes:
			if cl.flying != e.flying: continue
			var to_clash: Vector2 = cl.pos - (e.pos + Vector2(0, -46 - e.z * 46))
			if dir.dot(to_clash.normalized()) < 0.15: continue
			if head.distance_to(cl.pos) < 96.0:
				_join_clash(e, cl); joined = true; break
			for side in [0, 1]:
				for m in cl.sides[side]:
					if _seg_point_dist(head, _hand_pos(m), cl.pos) < 52.0:
						_join_clash(e, cl); joined = true; break
				if joined: break
			if joined: break
		if joined: continue
		for other in beaming:
			if other == e or other.beam == null or other.beam.clash != null: continue
			if not _same_height(e, other): continue
			var odir = Vector2.from_angle(other.beam.angle)
			if dir.dot(odir) > -0.25: continue # precisam estar opostos
			var o_head = _beam_head(other.beam)
			var heads_meet = head.distance_to(o_head) < 96.0 + (e.beam.charge + other.beam.charge) * 34.0
			var head_hits = _seg_point_dist(head, _hand_pos(other), o_head) < 46.0 + e.beam.charge * 22.0
			var other_hits = _seg_point_dist(o_head, _hand_pos(e), head) < 46.0 + other.beam.charge * 22.0
			if heads_meet or head_hits or other_hits:
				_start_clash(e, other)
				break
	# disputas em andamento
	for cl in clashes.duplicate():
		var side_a: Array = cl.sides[0].filter(func(e): return not e.dead and e.beam != null)
		var side_b: Array = cl.sides[1].filter(func(e): return not e.dead and e.beam != null)
		cl.sides[0] = side_a; cl.sides[1] = side_b
		if side_a.is_empty() and side_b.is_empty():
			clashes.erase(cl); continue
		if side_a.is_empty():
			_resolve_clash(cl, 1); continue
		if side_b.is_empty():
			_resolve_clash(cl, 0); continue
		cl.age += delta
		var anchor_a = _hand_pos(side_a[0])
		var anchor_b = _hand_pos(side_b[0])
		var fa = _clash_force(cl, 0)
		var fb = _clash_force(cl, 1)
		var escalation = 1.0 + cl.age * 0.05 + maxf(0.0, cl.age - 8.0) * 0.22
		cl.drift_t -= delta
		if cl.drift_t <= 0.0:
			cl.drift_t = rng.randf_range(0.7, 1.3)
			cl.drift = rng.randf_range(-0.008, 0.008) * (1.0 + cl.age * 0.12)
		var sway = sin(cl.age * 1.9 + cl.id * 3.0) * 0.005 * (1.0 + cl.age * 0.1)
		var vel = clampf(log(maxf(fa, 1.0) / maxf(fb, 1.0)), -2.3, 2.3) * 0.085 * escalation
		cl.t += (vel + sway + cl.drift) * delta
		cl.pos = anchor_a.lerp(anchor_b, clampf(cl.t, 0.0, 1.0))
		for members in [side_a, side_b]:
			for e in members:
				var to_c: Vector2 = cl.pos - (e.pos + Vector2(0, -46 - e.z * 46))
				e.face = to_c.normalized()
				e.beam.angle = to_c.angle()
				e.beam.len = _hand_pos(e).distance_to(cl.pos)
				e.knock = Vector2.ZERO
				e.pushing = bool(e.cur_input.get("beam", false)) and e.ki > 0.0
				var drain = 1.2 + e.beam.charge * 1.4 \
					+ (3.4 if bool(e.cur_input.get("beam", false)) else 0.0) + cl.age * 0.21
				e.ki = maxf(0.0, e.ki - drain * delta)
		_spawn_particles(cl.pos, 6, Color(1,0.95,0.75), 460.0, 0.5)
		if rng.randf() < delta * 2.6:
			bolts.append({"pos": cl.pos + Vector2(rng.randf_range(-70,70), rng.randf_range(30,90)),
				"t": 0.16, "col": Color(0.88,0.95,1), "seed": rng.randf()*100.0})
		shake = maxf(shake, 4.2 + cl.age * 0.35)
		# o centro do choque destrói o mapa sem parar
		var max_charge = 0.0
		for e in side_a + side_b:
			max_charge = maxf(max_charge, e.beam.charge)
		var crater_r = minf(175.0, 58.0 + max_charge * 72.0 + cl.age * 3.4) \
			* (0.68 if cl.flying else 1.0)
		cl.trail_t -= delta
		if cl.trail_t <= 0.0:
			cl.trail_t = 0.16
			_add_decal(cl.pos + Vector2(0, 46), D.SC_BURNT, crater_r * 1.55)
			_destroy_props(cl.pos + Vector2(0, 46), crater_r)
			_spawn_particles(cl.pos + Vector2(0, 46), 6, Color(0.6,0.45,0.3), 320.0, 0.9, -200.0)
		cl.water_t -= delta
		if cl.water_t <= 0.0 and _lake_at(cl.pos + Vector2(0, 46), 16):
			cl.water_t = 0.13
			_disturb_water(cl.pos + Vector2(0, 46), 1.7, (anchor_b - anchor_a).angle())
		var a_dead = side_a.all(func(e): return e.ki <= 0.0)
		var b_dead = side_b.all(func(e): return e.ki <= 0.0)
		if cl.t >= 0.94:
			_resolve_clash(cl, 0)
		elif cl.t <= 0.06:
			_resolve_clash(cl, 1)
		elif a_dead and b_dead:
			_resolve_clash(cl, 0 if cl.t >= 0.5 else 1)
		elif cl.age > 28.0:
			_resolve_clash(cl, 0 if fa >= fb else 1)

# ---------------- luta intensa (choque de socos) ----------------
func _maybe_start_vanish(a: Fighter, b: Fighter) -> void:
	if vanish != null or vanish_cd > 0.0: return
	if a.dead or b.dead or a.vanish or b.vanish: return
	if a.beam != null or b.beam != null or a.trans_t > 0.0 or b.trans_t > 0.0: return
	if not _same_height(a, b): return
	if a.ki <= 6.0 or b.ki <= 6.0: return
	if not clashes.is_empty(): return
	if a.punch_chain_id == b.id and time - a.punch_chain_at < 4.5:
		a.punch_chain_n += 1
	else:
		a.punch_chain_id = b.id; a.punch_chain_n = 1
	a.punch_chain_at = time
	if a.punch_chain_n < 2: return
	# chance alta e crescente: no 4º soco seguido é garantido (João precisa
	# conseguir fazer acontecer jogando contra bot)
	var ratio = absf(log(maxf(a.eff(), 1.0) / maxf(b.eff(), 1.0)))
	var similarity = 1.0 - minf(1.0, ratio / 1.6)
	var chance = (0.42 if a.punch_chain_n >= 3 else 0.18) + similarity * 0.4
	if a.punch_chain_n < 4 and rng.randf() > chance: return
	a.punch_chain_n = 0
	vanish = {"a": a, "b": b, "balance": 0.0, "age": 0.0, "step_t": 0.0, "hide_t": 0.0,
		"pos": (a.pos + b.pos) / 2.0, "flying": a.flying}
	for e in [a, b]:
		e.vanish = true; e.vanish_hidden = true
		e.beam_charge = -1.0; e.punch_hold_t = -1.0; e.knock = Vector2.ZERO
	_banner("LUTA INTENSA!", Color(1, 0.8, 0.5),
		"%s × %s — segure SOCO p/ injetar Ki!" % [a.pname, b.pname])
	_push_event({"k": "banner", "txt": "LUTA INTENSA!",
		"hint": "%s × %s — segure SOCO!" % [a.pname, b.pname], "c": "#ffcc80"})
	sound.play("repel", -5.0)
	shake = maxf(shake, 7.0)

func _vanish_force(e: Fighter) -> float:
	if e.ki <= 0.0: return e.eff() * 0.015
	var hold = 1.9 if bool(e.cur_input.get("punch", false)) else 0.65
	var ki_f = 0.45 + 0.55 * minf(1.0, e.ki / 45.0)
	return e.eff() * hold * ki_f

func _resolve_vanish(winner: Fighter, loser: Fighter, ki_ended: bool) -> void:
	var px = clampf(vanish.pos.x, 120.0, D.WORLD.x - 120.0)
	var py = clampf(vanish.pos.y, 150.0, D.WORLD.y - 120.0)
	var bal = absf(vanish.balance)
	var was_flying: bool = vanish.flying
	vanish = null
	vanish_cd = 6.0
	for e in [winner, loser]:
		e.vanish = false; e.vanish_hidden = false; e.pushing = false
		e.punch_hold_t = -1.0
	var ang = rng.randf() * TAU
	var dir = Vector2.from_angle(ang)
	winner.pos = Vector2(px, py) - Vector2(dir.x * 54.0, dir.y * 34.0)
	winner.face = dir
	winner.flying = was_flying
	winner.knock = Vector2.ZERO
	loser.pos = Vector2(px, py)
	loser.face = -dir
	loser.flying = was_flying
	_add_decal(Vector2(px, py + 6), D.SC_CRATER, 120.0 + bal * 80.0)
	_destroy_props(Vector2(px, py + 6), 66.0 + bal * 40.0)
	if _lake_at(Vector2(px, py + 6)):
		_disturb_water(Vector2(px, py + 6), 1.5, ang)
	_explode(Vector2(px, py - 40), 150.0, null, 0.0)
	var dmg = _dmg_scale(winner) * (0.09 + bal * 0.07)
	_damage(loser, dmg, winner, Vector2.ZERO, true)
	if not loser.dead:
		_launch_body(loser, dir * (1380.0 + bal * 520.0), 1.2 + bal * 0.8, 1.0 + bal * 0.5)
	_banner(winner.pname + " venceu a disputa de socos!", Color(1, 0.85, 0.55),
		"O Ki de %s acabou!" % loser.pname if ki_ended else "")
	_push_event({"k": "banner", "txt": winner.pname + " venceu a disputa de socos!", "c": "#ffd98c"})
	shake = maxf(shake, 11.0)

func _update_vanish(delta: float) -> void:
	if vanish == null: return
	var a: Fighter = vanish.a
	var b: Fighter = vanish.b
	if a.dead or b.dead or not fighters.has(a) or not fighters.has(b):
		for e in [a, b]:
			e.vanish = false; e.vanish_hidden = false; e.pushing = false
		vanish = null
		return
	vanish.age += delta
	vanish.step_t -= delta
	vanish.hide_t -= delta
	for e in [a, b]:
		e.pushing = bool(e.cur_input.get("punch", false)) and e.ki > 0.0
		var drain = 1.7 + (4.4 if bool(e.cur_input.get("punch", false)) else 0.0) + vanish.age * 0.3
		e.ki = maxf(0.0, e.ki - drain * delta)
	var fa = _vanish_force(a)
	var fb = _vanish_force(b)
	var escalation = 1.0 + vanish.age * 0.05 + maxf(0.0, vanish.age - 7.0) * 0.22
	var vel = clampf(log(maxf(fa, 1.0) / maxf(fb, 1.0)), -2.3, 2.3) * 0.15 * escalation
	vanish.balance = clampf(vanish.balance + vel * delta, -1.0, 1.0)
	if a.ki <= 0.0 or b.ki <= 0.0:
		if a.ki <= 0.0 and b.ki <= 0.0:
			var aw = vanish.balance > 0.0 if vanish.balance != 0.0 else a.eff() >= b.eff()
			_resolve_vanish(a if aw else b, b if aw else a, true)
		else:
			_resolve_vanish(b if a.ki <= 0.0 else a, a if a.ki <= 0.0 else b, true)
		return
	if vanish.balance >= 1.0:
		_resolve_vanish(a, b, false); return
	if vanish.balance <= -1.0:
		_resolve_vanish(b, a, false); return
	if vanish.age > 30.0:
		_resolve_vanish(a if vanish.balance >= 0.0 else b,
			b if vanish.balance >= 0.0 else a, false)
		return
	if vanish.hide_t <= 0.0 and vanish.step_t > 0.0:
		a.vanish_hidden = true; b.vanish_hidden = true
	if vanish.step_t > 0.0: return
	# novo embate num ponto aleatório perto do anterior
	vanish.step_t = rng.randf_range(0.34, 0.5)
	vanish.hide_t = 0.19
	var px: float = vanish.pos.x
	var py: float = vanish.pos.y
	for tries in 8:
		px = clampf(vanish.pos.x + rng.randf_range(-980, 980), 130.0, D.WORLD.x - 130.0)
		py = clampf(vanish.pos.y + rng.randf_range(-700, 700), 160.0, D.WORLD.y - 130.0)
		if not _lake_at(Vector2(px, py)):
			break
	vanish.pos = Vector2(px, py)
	var ang = rng.randf() * TAU
	var dir = Vector2.from_angle(ang)
	# afterimages onde estavam
	for e in [a, b]:
		ghosts.append({"pos": e.pos, "face": e.face, "form": e.form, "color": e.beam_color,
			"hair": e.hair_style, "flying": e.flying, "z": e.z, "t": 0.0})
	a.pos = Vector2(px - dir.x * 31.0, py - dir.y * 20.0); a.face = dir
	b.pos = Vector2(px + dir.x * 31.0, py + dir.y * 20.0); b.face = -dir
	for e in [a, b]:
		e.vanish_hidden = false
		e.punch_anim_t = 0.2
		e.flying = vanish.flying
		e.z = 1.0 if vanish.flying else e.z
	var iy = py - 44.0 - (46.0 if vanish.flying else 0.0)
	var bal = absf(vanish.balance)
	_spawn_particles(Vector2(px, iy), 16 + int(bal * 14), Color(1, 0.9, 0.6), 420.0, 0.45)
	sound.play("punch", -7.0)
	# cada shock do teleporte destrói o mapa onde reaparecem
	var shock_r = (48.0 + minf(72.0, sqrt(a.eff() + b.eff()) * 0.55) + bal * 38.0 \
		+ vanish.age * 2.4) * (0.7 if vanish.flying else 1.0)
	_add_decal(Vector2(px, py + 6), D.SC_BURNT, shock_r * 1.6)
	_destroy_props(Vector2(px, py + 6), shock_r)
	_spawn_particles(Vector2(px, py + 6), 10, Color(0.6,0.45,0.3), 320.0, 0.9, -220.0)
	if _lake_at(Vector2(px, py + 6)):
		_disturb_water(Vector2(px, py + 6), 1.4, ang)
	if Vector2(px, py).distance_to(cam.position) < 820.0:
		shake = maxf(shake, 5.0 + bal * 3.0)
	# quem está perdendo apanha a cada embate (sem morrer no meio)
	var leader = a if vanish.balance >= 0.0 else b
	var trailer = b if leader == a else a
	var chip = trailer.max_hp * (0.0075 + bal * 0.009) * rng.randf_range(0.85, 1.15)
	if trailer.trans_t <= 0.0:
		trailer.hp = maxf(1.0, trailer.hp - chip)
		trailer.hurt_t = 0.2
		_gain_bp(trailer, rng.randf_range(3.0, 7.0) + sqrt(leader.eff()) * 0.04 + bal * 7.0)
	if rng.randf() < 0.4 and leader.trans_t <= 0.0:
		leader.hp = maxf(1.0, leader.hp - chip * 0.45)
		_gain_bp(leader, 3.0)

# ---------------- água / destruição / partículas ----------------
func _disturb_water(pos: Vector2, strg: float, ang: float) -> void:
	if planet_stage != 0: return
	# reação FORTE (feedback do João: não estava percebendo): abertura
	# grande, espuma grossa, spray alto e volta em ~3-5s.
	# Performance: abertura nova em cima de uma recente FUNDE com ela
	# (renova a existente) — feixe contínuo no lago criava dezenas de
	# aberturas sobrepostas por segundo e o jogo engasgava.
	for i in range(water_fx.size() - 1, -1, -1):
		var w = water_fx[i]
		if w.t < 1.4 and w.pos.distance_squared_to(pos) < 130.0 * 130.0:
			w.t = 0.0
			w.str = maxf(w.str, strg)
			w.r = maxf(w.r, 30.0 + minf(strg, 1.6) * 52.0)
			w.life = maxf(w.life, 3.1 + strg * 1.7)
			_water_spray(pos, strg, 6)
			return
	water_fx.append({"pos": pos, "ang": ang, "str": strg,
		"r": 30.0 + minf(strg, 1.6) * 52.0, "t": 0.0, "life": 3.1 + strg * 1.7})
	while water_fx.size() > 80:
		water_fx.pop_front()
	_water_spray(pos, strg, 14)
	# Coop: no máximo ~11 eventos de água/s (não inundar a rede)
	if time - water_event_at > 0.09:
		water_event_at = time
		_push_event({"k": "water", "x": int(pos.x), "y": int(pos.y),
			"str": snappedf(clampf(strg, 0.1, 2.4), 0.01), "ang": snappedf(ang, 0.01)})

func _water_spray(pos: Vector2, strg: float, n: int) -> void:
	if particles.size() > 430: n = mini(n, 4)
	for i in n:
		particles.append({"pos": pos + Vector2(rng.randf_range(-46,46), rng.randf_range(-16,16)),
			"vel": Vector2(rng.randf_range(-120,120), rng.randf_range(-460,-190) * (0.7 + strg * 0.35)),
			"t": 0.0, "life": rng.randf_range(0.4, 0.85),
			"col": Color(0.92, 0.98, 1, 0.95), "s": rng.randf_range(3.0, 7.0)})

func _update_water(delta: float) -> void:
	for i in range(water_fx.size() - 1, -1, -1):
		water_fx[i].t += delta
		if water_fx[i].t >= water_fx[i].life:
			water_fx.remove_at(i)

# Rastro do poder no chão, estilo anime: sulco profundo escavado na
# terra seguindo o feixe, bordas levantadas de terra/pedra quebrada,
# interior escuro fumegante com brasa esfriando. Permanente e
# sincronizado no Coop (decal kind 99, segmento com largura/comprimento).
func _add_trench(a: Vector2, bpos: Vector2, width: float) -> void:
	var seg = bpos - a
	var seg_len = seg.length()
	if seg_len < 14.0: return
	var mid = (a + bpos) / 2.0
	var ang = seg.angle()
	var seed = rng.randi()
	decals.append({"pos": mid, "kind": 99, "s": width, "rot": ang,
		"len": seg_len + width * 0.9, "born": time, "seed": seed})
	while decals.size() > 1200:
		decals.pop_front()
	_push_event({"k": "decal", "x": int(mid.x), "y": int(mid.y), "kind": 99,
		"s": int(width), "rot": snappedf(ang, 0.001),
		"len": int(seg_len + width * 0.9), "seed": seed})

func _draw_trench(d: Dictionary) -> void:
	var Wd: float = d.s
	var L: float = d.get("len", Wd * 2.0)
	var age = time - float(d.get("born", time))
	# Sulco em stamp pré-renderizado (terra, bordas, fundo, brasas
	# frias): 1 desenho por segmento em vez de ~70 — segmentos se
	# acumulam com feixe contínuo e pesavam junto com a água.
	# Espelha pela paridade da seed pra não repetir igual.
	var flip = -1.0 if int(d.get("seed", 0)) % 2 == 0 else 1.0
	draw_set_transform(d.pos, d.rot, Vector2(1.0, flip))
	draw_texture_rect(tex["trench-stamp"], Rect2(-L / 2, -Wd * 0.95, L, Wd * 1.9),
		false, Color(1, 1, 1, 0.97))
	# brasa/lava quente no fundo, esfriando (só enquanto quente)
	var heat = clampf(1.0 - age / 16.0, 0.0, 1.0)
	if heat > 0.03:
		var r = RandomNumberGenerator.new(); r.seed = int(d.get("seed", 12345))
		var flick = 0.75 + 0.25 * sin(time * 7.0 + fmod(float(d.get("seed", 0)), 17.0))
		for i in clampi(int(L / 80.0), 2, 6):
			var ex2 = r.randf_range(-L / 2, L / 2)
			var ey2 = r.randf_range(-Wd * 0.30, Wd * 0.30)
			var es2 = r.randf_range(Wd * 0.035, Wd * 0.10)
			draw_circle(Vector2(ex2, ey2), es2 * 1.5,
				Color(1, 0.36, 0.08, 0.12 * heat * flick))
			draw_circle(Vector2(ex2, ey2), es2 * 0.7,
				Color(1, 0.78, 0.35, 0.9 * heat * flick))
	# fumaça subindo enquanto está quente
	if age < 7.0:
		var r2 = RandomNumberGenerator.new(); r2.seed = int(d.get("seed", 999)) + 7
		var smoke_a = 0.20 * (1.0 - age / 7.0)
		for i in clampi(int(L / 110.0), 1, 4):
			var sx2 = r2.randf_range(-L / 2, L / 2)
			var rise = fmod(age * 26.0 + r2.randf_range(0, 40), 64.0)
			draw_circle(Vector2(sx2, -rise - Wd * 0.2),
				Wd * r2.randf_range(0.16, 0.30) * (0.6 + rise / 64.0),
				Color(0.32, 0.30, 0.30, smoke_a * (1.0 - rise / 80.0)))
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _add_decal(pos: Vector2, kind: int, s: float) -> void:
	var rot = rng.randf() * TAU
	decals.append({"pos": pos, "kind": kind, "s": s, "rot": rot})
	while decals.size() > 900:
		decals.pop_front()
	_push_event({"k": "decal", "x": int(pos.x), "y": int(pos.y), "kind": kind,
		"s": int(s), "rot": snappedf(rot, 0.01)})

func _destroy_props(pos: Vector2, radius: float) -> void:
	for i in props.size():
		var p: Dictionary = props[i]
		if p.dead: continue
		if p.pos.distance_to(pos) < radius + p.s * 0.22:
			p.dead = true
			decals.append({"pos": p.pos, "kind": D.SC_STUMP if p.tree else D.SC_RUBBLE,
				"s": p.s * 0.55, "rot": rng.randf()*TAU})
			_push_event({"k": "prop", "i": i})
			_spawn_particles(p.pos + Vector2(0,-30), 12, Color(0.4,0.3,0.18), 260.0, 0.8)

func _spawn_particles(pos: Vector2, n: int, col: Color, speed: float, life: float, vy := 0.0) -> void:
	if particles.size() > 450: return
	for i in n:
		var a = rng.randf() * TAU
		particles.append({"pos": pos,
			"vel": Vector2.from_angle(a) * rng.randf_range(speed*0.25, speed) + Vector2(0, vy),
			"t": 0.0, "life": life * rng.randf_range(0.6, 1.25), "col": col,
			"s": rng.randf_range(2.5, 6.5)})

func _float_text(pos: Vector2, txt: String, col: Color) -> void:
	floaters.append({"pos": pos, "txt": txt, "col": col, "t": 0.0})

func _update_particles(delta: float) -> void:
	for p in particles:
		p.t += delta; p.pos += p.vel * delta
		if not p.get("ash", false):
			p.vel *= (1.0 - delta * 2.4)
			p.vel.y += 260.0 * delta # gravidade dos pedaços voando
	for i in range(particles.size() - 1, -1, -1):
		if particles[i].t >= particles[i].life:
			particles.remove_at(i)
	for f in floaters:
		f.t += delta; f.pos.y -= 42.0 * delta
	for i in range(floaters.size() - 1, -1, -1):
		if floaters[i].t >= 1.1:
			floaters.remove_at(i)
	for g in ghosts:
		g.t += delta
	for i in range(ghosts.size() - 1, -1, -1):
		if ghosts[i].t >= 0.32:
			ghosts.remove_at(i)
	if net_mode != "guest":
		for i in props.size():
			var pr: Dictionary = props[i]
			if pr.burn > 0.0 and not pr.dead:
				pr.burn -= delta
				if rng.randf() < delta * 20.0:
					_spawn_particles(pr.pos + Vector2(rng.randf_range(-26,26), -pr.s*0.55),
						3, Color(1,0.5,0.15), 90.0, 0.7, -160.0)
				if pr.burn <= 0.0:
					pr.dead = true
					decals.append({"pos": pr.pos, "kind": D.SC_STUMP, "s": pr.s*0.5, "rot": 0.0})
					_push_event({"k": "prop", "i": i})

func _update_dummy(delta: float) -> void:
	dummy.flash = maxf(0.0, dummy.flash - delta)
	if net_mode == "guest": return
	var acc = -dummy.lean * 26.0 - dummy.lean_v * 3.2
	dummy.lean_v += acc * delta
	dummy.lean = clampf(dummy.lean + dummy.lean_v * delta, -0.55, 0.55)

func _push_event(ev: Dictionary) -> void:
	if net_mode == "host":
		event_queue.append(ev)
		while event_queue.size() > 220:
			event_queue.pop_front()

# ---------------- bots ----------------
func _bot_input(f: Fighter, delta: float) -> Dictionary:
	var inp = _blank_input()
	if shot_name != "":
		inp.beam = shot_name == "clash"
		inp.punch = shot_name == "intense"
		return inp
	if f.dead: return inp
	# na luta intensa: segura SOCO em rajadas
	if f.vanish:
		f.ai_t -= delta
		if f.ai_t <= 0.0:
			f.ai_t = rng.randf_range(0.8, 1.7)
			f.ai_want["push_hard"] = rng.randf() < 0.66
		var losing = vanish != null and ((vanish.a == f and vanish.balance < -0.15) \
			or (vanish.b == f and vanish.balance > 0.15))
		inp.punch = f.ki > 6.0 and (bool(f.ai_want.get("push_hard", false)) or losing or f.ki > 62.0)
		return inp
	var target: Fighter = null
	var best = 1e18
	for o in fighters:
		if o == f or o.dead or o.vanish: continue
		var d = f.pos.distance_squared_to(o.pos)
		if d < best: best = d; target = o
	if target == null: return inp
	var to: Vector2 = target.pos - f.pos
	var dist = to.length()
	var dir = to.normalized()
	f.ai_t -= delta
	if f.ai_t <= 0.0:
		f.ai_t = rng.randf_range(0.3, 0.7)
		f.ai_want = {
			"guard": rng.randf() < 0.45,
			"beam": dist > 300.0 and dist < 1250.0 and f.ki > 35.0 and rng.randf() < 0.55,
			"charge_ki": f.ki < 30.0 or (f.power_pct() < 0.92 and rng.randf() < 0.45),
			"dummy": f.bp_base < 2200.0 and rng.randf() < 0.3,
			"strafe": rng.randf_range(-1.0, 1.0),
			"push_hard": rng.randf() < 0.62}
	if f.form < f.unlocked and f.ki > 30.0 and rng.randf() < delta * 0.9:
		inp.trans = true
		return inp
	# no choque de poderes: segura PODER em rajadas
	if f.beam != null and f.beam.clash != null:
		inp.beam = f.ki > 6.0 and (bool(f.ai_want.get("push_hard", true)) or f.ki > 60.0)
		inp.move = dir * 0.01
		return inp
	if f.beam != null:
		inp.beam = true
		inp.move = dir
		return inp
	# defender de feixe vindo
	var incoming = false
	for b in beams:
		if b.owner != f and not b.dead and b.clash == null and b.owner.flying == f.flying:
			var head = _beam_head(b)
			if head.distance_to(f.pos) < 360.0 \
					and Vector2.from_angle(b.angle).dot((f.pos - head).normalized()) > 0.65:
				incoming = true
	if incoming and bool(f.ai_want.get("guard", false)) and f.ki > 12.0:
		inp.guard = true
		inp.move = dir
		return inp
	if target.flying != f.flying and rng.randf() < delta * 1.4:
		inp.fly = true
	elif dist > 900.0 and not f.flying and rng.randf() < delta * 0.7:
		inp.fly = true
	if bool(f.ai_want.get("charge_ki", false)) and dist > 280.0:
		inp.ki = true
		return inp
	if bool(f.ai_want.get("dummy", false)) and dist > 420.0 and not f.flying:
		var dd: Vector2 = dummy.pos - f.pos
		if dd.length() > 84.0:
			inp.move = dd.normalized()
			inp.run = dd.length() > 380.0
		else:
			inp.move = dd.normalized() * 0.01
			inp.punch = f.punch_cd <= 0.0 and rng.randf() < 0.7
		return inp
	# poder à distância (segura p/ carregar, solta p/ disparar)
	if f.beam_charge >= 0.0:
		inp.move = dir * 0.01
		inp.beam = f.beam_charge < float(f.ai_want.get("beam_target", 0.7))
		return inp
	if bool(f.ai_want.get("beam", false)) and f.ki > 30.0 and target.flying == f.flying:
		f.ai_want["beam_target"] = rng.randf_range(0.45, 0.98)
		inp.beam = true
		inp.move = dir * 0.01
		return inp
	# aproximação + soco (toques rápidos encadeiam e podem virar luta intensa)
	if f.punch_hold_t >= 0.0:
		inp.punch = time < float(f.ai_want.get("punch_hold_until", 0.0))
		inp.move = dir * 0.01
		return inp
	var strafe = Vector2(-dir.y, dir.x) * float(f.ai_want.get("strafe", 0.0)) * 0.4
	if dist > 86.0:
		inp.move = (dir + strafe).normalized()
		inp.run = dist > 340.0
	else:
		inp.move = dir * 0.01
		if f.punch_cd <= 0.0 and target.flying == f.flying:
			if rng.randf() < 0.18:
				inp.punch = true
				f.ai_want["punch_hold_until"] = time + rng.randf_range(0.55, 1.15)
			else:
				# toque rápido: um frame segurando, depois solta
				inp.punch = rng.randf() < 0.85
	return inp

# ---------------- snapshot (host -> convidados) ----------------
func _snapshot_fighter(f: Fighter) -> Dictionary:
	var beam_d = null
	if f.beam != null:
		beam_d = {"angle": snappedf(f.beam.angle, 0.001), "len": int(f.beam.len),
			"charge": snappedf(f.beam.charge, 0.01), "ps": snappedf(f.beam.ps, 0.01),
			"clash": f.beam.clash != null}
	return {"id": f.id, "name": f.pname, "bot": f.is_bot,
		"x": int(f.pos.x), "y": int(f.pos.y), "fx": snappedf(f.face.x, 0.01),
		"fy": snappedf(f.face.y, 0.01), "flying": f.flying, "z": snappedf(f.z, 0.01),
		"hp": int(f.hp), "max_hp": int(f.max_hp), "ki": int(f.ki),
		"bp_base": int(f.bp_base), "bp_cur": int(f.bp_cur), "form": f.form,
		"unlocked": f.unlocked, "dead": f.dead, "respawn_t": snappedf(f.respawn_t, 0.1),
		"color": f.beam_color, "hair": f.hair_style,
		"beam": beam_d, "beam_charge": snappedf(f.beam_charge, 0.01),
		"charging_ki": f.charging_ki, "powering": f.powering, "guarding": f.guarding,
		"punch_anim": snappedf(f.punch_anim_t, 0.01), "hurt": snappedf(f.hurt_t, 0.01),
		"moving": f.moving, "run": f.run, "speed": int(f.speed_cur),
		"trans_t": snappedf(f.trans_t, 0.01), "trans_to": f.trans_to,
		"trans_first": f.trans_first, "trans_dur": snappedf(f.trans_dur, 0.01),
		"pushing": f.pushing, "vanish": f.vanish, "vanish_hidden": f.vanish_hidden,
		"crash_t": snappedf(f.crash_t, 0.01), "crash_dur": snappedf(f.crash_dur, 0.01),
		"down_t": snappedf(f.down_t, 0.01), "hurt_pose": snappedf(f.hurt_pose_t, 0.01),
		"kx": int(f.knock.x), "ky": int(f.knock.y)}

func _broadcast_state(force: bool) -> void:
	if net_mode != "host" or net == null: return
	var clash_d = null
	if not clashes.is_empty():
		var cl: Dictionary = clashes[0]
		clash_d = {"x": int(cl.pos.x), "y": int(cl.pos.y), "t": snappedf(cl.t, 0.001),
			"a": cl.sides[0].map(func(e): return e.id),
			"b": cl.sides[1].map(func(e): return e.id)}
	var vanish_d = null
	if vanish != null:
		vanish_d = {"a": vanish.a.id, "b": vanish.b.id,
			"x": int(vanish.pos.x), "y": int(vanish.pos.y),
			"bal": snappedf(vanish.balance, 0.001)}
	var msg = {"type": "state",
		"fighters": fighters.map(_snapshot_fighter),
		"clash": clash_d, "vanish": vanish_d,
		"projectiles": projectiles.map(func(p): return {
			"x": int(p.pos.x), "y": int(p.pos.y), "vx": int(p.vel.x), "vy": int(p.vel.y),
			"color": p.color, "power": snappedf(p.power, 0.01), "flying": p.flying}),
		"dummy": {"lean": snappedf(dummy.lean, 0.001), "hits": dummy.hits},
		"planet": [planet_stage, snappedf(planet_t, 0.1)],
		"day": snappedf(day_t, 0.0001), "weather": weather,
		"events": event_queue}
	event_queue = []
	net.broadcast(msg)

func _apply_snapshot(msg: Dictionary) -> void:
	last_snapshot_at = time
	var seen = {}
	for sf in msg.get("fighters", []):
		var fid = int(sf.id)
		seen[fid] = true
		var f: Fighter = null
		for e in fighters:
			if e.id == fid:
				f = e
				break
		if f == null:
			f = Fighter.new()
			f.id = fid
			f.pos = Vector2(sf.x, sf.y)
			fighters.append(f)
		f.pname = sf.name; f.is_bot = bool(sf.bot)
		f.tx_pos = Vector2(sf.x, sf.y)
		if not f.has_tx:
			f.pos = f.tx_pos
			f.has_tx = true
		f.face = Vector2(sf.fx, sf.fy)
		if f.face == Vector2.ZERO: f.face = Vector2(0, 1)
		f.flying = bool(sf.flying); f.z = float(sf.z)
		f.hp = float(sf.hp); f.max_hp = float(sf.max_hp); f.ki = float(sf.ki)
		f.bp_base = float(sf.bp_base); f.bp_cur = float(sf.bp_cur)
		f.form = int(sf.form); f.unlocked = int(sf.unlocked)
		f.dead = bool(sf.dead); f.respawn_t = float(sf.respawn_t)
		f.beam_color = int(sf.color); f.hair_style = int(sf.hair)
		f.beam_charge = float(sf.beam_charge)
		f.charging_ki = bool(sf.charging_ki); f.powering = bool(sf.get("powering", false))
		f.guarding = bool(sf.guarding)
		f.punch_anim_t = float(sf.punch_anim); f.hurt_t = float(sf.hurt)
		f.moving = bool(sf.moving); f.run = bool(sf.run); f.speed_cur = float(sf.speed)
		var prev_trans_t = f.trans_t
		f.trans_t = float(sf.trans_t); f.trans_to = int(sf.trans_to)
		f.trans_first = bool(sf.get("trans_first", false))
		f.trans_dur = float(sf.get("trans_dur", 1.15))
		if prev_trans_t <= 0.0 and f.trans_t > 0.0 and f.trans_first:
			f.trans_fx_t = 0.0; f.trans_bolt_t = 0.0; f.trans_rock_t = 0.0
			f.trans_peak_done = false
			sound.play("scream", -3.0)
		f.pushing = bool(sf.pushing)
		f.vanish = bool(sf.vanish); f.vanish_hidden = bool(sf.vanish_hidden)
		f.crash_t = float(sf.get("crash_t", 0.0)); f.crash_dur = float(sf.get("crash_dur", 0.0))
		f.down_t = float(sf.get("down_t", 0.0)); f.hurt_pose_t = float(sf.get("hurt_pose", 0.0))
		f.knock = Vector2(float(sf.get("kx", 0)), float(sf.get("ky", 0)))
		if sf.beam != null:
			f.beam = {"owner": f, "angle": float(sf.beam.angle), "len": float(sf.beam.len),
				"charge": float(sf.beam.charge), "ps": float(sf.beam.ps),
				"clash": "remote" if bool(sf.beam.clash) else null, "dead": false}
		else:
			f.beam = null
		if player != null and f.id == player.id:
			player = f
	fighters = fighters.filter(func(e): return seen.has(e.id))
	beams = []
	for f in fighters:
		if f.beam != null:
			beams.append(f.beam)
	# choque
	clashes = []
	if msg.get("clash") != null:
		var sc: Dictionary = msg.clash
		var by_id = {}
		for f in fighters: by_id[f.id] = f
		var side_a: Array = []
		var side_b: Array = []
		for fid in sc.a:
			if by_id.has(int(fid)): side_a.append(by_id[int(fid)])
		for fid in sc.b:
			if by_id.has(int(fid)): side_b.append(by_id[int(fid)])
		var cl = {"id": 1, "sides": [side_a, side_b], "t": float(sc.t),
			"pos": Vector2(sc.x, sc.y), "age": 0.0, "flying": false}
		clashes.append(cl)
		for f in side_a + side_b:
			if f.beam != null:
				f.beam.clash = cl
	# luta intensa
	if msg.get("vanish") != null:
		var sv: Dictionary = msg.vanish
		var va: Fighter = null
		var vb: Fighter = null
		for f in fighters:
			if f.id == int(sv.a): va = f
			if f.id == int(sv.b): vb = f
		if va != null and vb != null:
			if vanish == null or vanish.pos.distance_to(Vector2(sv.x, sv.y)) > 60.0:
				for e in [va, vb]:
					ghosts.append({"pos": e.pos, "face": e.face, "form": e.form,
						"color": e.beam_color, "hair": e.hair_style,
						"flying": e.flying, "z": e.z, "t": 0.0})
				_spawn_particles(Vector2(sv.x, sv.y - 44), 14, Color(1,0.9,0.6), 420.0, 0.45)
				sound.play("punch", -8.0)
			vanish = {"a": va, "b": vb, "pos": Vector2(sv.x, sv.y),
				"balance": float(sv.bal), "age": 0.0, "flying": va.flying}
	else:
		vanish = null
	projectiles = []
	for sp in msg.get("projectiles", []):
		projectiles.append({"pos": Vector2(sp.x, sp.y), "vel": Vector2(sp.vx, sp.vy),
			"color": int(sp.color), "power": float(sp.power), "owner": null,
			"t": 0.0, "flying": bool(sp.flying)})
	if msg.get("dummy") != null:
		dummy.lean = lerpf(dummy.lean, float(msg.dummy.lean), 0.65)
		dummy.hits = int(msg.dummy.hits)
	var planet: Array = msg.get("planet", [0, 0])
	var prev_stage = planet_stage
	planet_stage = int(planet[0])
	planet_t = float(planet[1])
	if planet_stage >= 1 and prev_stage == 0:
		_apply_lava_stage()
	if planet_stage == 2 and prev_stage != 2:
		doom_msg_stage = 0; doom_count_stage = 6; doom_ash_acc = 0.0
		_banner("🌋 O PLANETA ESTÁ MORRENDO!", Color(1, 0.44, 0.25),
			"Explosão total em 60 segundos — lutem até o fim!")
		flash_a = maxf(flash_a, 0.8); flash_col = Color(1, 0.55, 0.3); shake = 16.0
	day_t = float(msg.get("day", day_t))
	weather = str(msg.get("weather", weather))
	for ev in msg.get("events", []):
		_apply_event(ev)
	if state == "lobby":
		game_started = true
		_enter_game()
		_banner("LUTEM!", Color(1,0.9,0.4), "Boneco de treino no centro do mapa!")
	if planet_stage >= 3 and state == "play":
		_final_explosion()

func _apply_event(ev: Dictionary) -> void:
	match str(ev.get("k", "")):
		"decal":
			decals.append({"pos": Vector2(ev.x, ev.y), "kind": int(ev.kind),
				"s": float(ev.s), "rot": float(ev.rot),
				"len": float(ev.get("len", 0.0)), "born": time,
				"seed": int(ev.get("seed", 12345))})
			if decals.size() > 1200:
				decals = decals.slice(decals.size() - 1200)
		"prop":
			var i = int(ev.i)
			if i >= 0 and i < props.size() and not props[i].dead:
				props[i].dead = true
				decals.append({"pos": props[i].pos,
					"kind": D.SC_STUMP if props[i].tree else D.SC_RUBBLE,
					"s": props[i].s * 0.55, "rot": 0.0})
		"water":
			_disturb_water(Vector2(ev.x, ev.y), float(ev.str), float(ev.ang))
		"boom":
			_spawn_particles(Vector2(ev.x, ev.y), 40, Color(1,0.65,0.25), 520.0, 1.0)
			sound.play("boom", -7.0)
			shake = maxf(shake, 6.0)
		"banner":
			_banner(str(ev.get("txt", "")), Color.html(str(ev.get("c", "#ffe27a"))),
				str(ev.get("hint", "")))
		"feed":
			_float_text(cam.position + Vector2(0, -240), str(ev.get("msg", "")), Color(1,1,1))
		"snd":
			sound.play(str(ev.get("snd", "hit")), -8.0)
		"doomstart":
			if planet_stage != 2:
				planet_stage = 2; planet_t = 60.0
				doom_ash_acc = 0.0
			_banner("🌋 O PLANETA ESTÁ MORRENDO!", Color(1, 0.44, 0.25),
				"Explosão total em 60 segundos — lutem até o fim!")
			flash_a = maxf(flash_a, 0.8); flash_col = Color(1, 0.55, 0.3); shake = 16.0
			sound.play("boom", 0.0)
		"doomblast":
			_spawn_doom_blast_visual(Vector2(ev.x, ev.y), float(ev.get("r", 90)))
		"doomcrack":
			var pts = PackedVector2Array()
			for q in ev.get("pts", []):
				pts.append(Vector2(float(q[0]), float(q[1])))
			if pts.size() > 1:
				doom_cracks.append({"pts": pts, "w": float(ev.get("w", 9))})
				if doom_cracks.size() > 90: doom_cracks.pop_front()
		"doombolt":
			_strike_bolt(Vector2(ev.x, ev.y), Color(1,0.45,0.3), false)
		"boomrock":
			var bat = Vector2(ev.x, ev.y)
			var bdir = Vector2(float(ev.dx), float(ev.dy))
			_spawn_particles(bat + bdir * 60.0 + Vector2(0, -50), 70,
				Color(0.72, 0.62, 0.48), 620.0, 1.2, -160.0)
			_spawn_particles(bat + bdir * 60.0 + Vector2(0, -50), 30,
				Color(0.45, 0.38, 0.3), 460.0, 1.5, -320.0)
			decals.append({"pos": bat + bdir * 26.0, "kind": D.SC_CRATER,
				"s": 300.0, "rot": 0.0})
			sound.play("boom", 0.0)
			boom_fx = {"t": 0.0, "dur": 1.7,
				"pos": bat + bdir * 60.0 + Vector2(0, -50), "dir": bdir,
				"frac": clampf((float(ev.speed) - 950.0) / 2600.0, 0.0, 1.0)}
			if player != null and int(ev.id) == player.id:
				# a cinemática roda na tela do convidado arremessado
				shake = maxf(shake, 18.0)
				player.cine_t = 3.4
				_start_cinematic(player, bdir,
					clampf((float(ev.speed) - 950.0) / 2600.0, 0.0, 1.0))
			elif bat.distance_to(cam.position) < 900.0:
				shake = maxf(shake, 9.0)
				_banner("BOOMMM!", Color(1, 0.78, 0.4))
		"planetfinal", "gameover":
			if state == "play":
				_final_explosion()

# ---------------- desenho ----------------
func _cell(idx: int, cols: int) -> Rect2:
	return Rect2((idx % cols) * 256, (idx / cols) * 256, 256, 256)

func _draw_cell(sheet: String, idx: int, cols: int, center: Vector2, size: Vector2,
		mod := Color.WHITE, rot := 0.0) -> void:
	if rot != 0.0:
		draw_set_transform(center, rot, Vector2.ONE)
		draw_texture_rect_region(tex[sheet], Rect2(-size/2, size), _cell(idx, cols), mod)
		draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	else:
		draw_texture_rect_region(tex[sheet], Rect2(center - size/2, size), _cell(idx, cols), mod)

func _ellipse(center: Vector2, rad: Vector2, col: Color) -> void:
	draw_set_transform(center, 0, Vector2(rad.x, rad.y))
	draw_circle(Vector2.ZERO, 1.0, col)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _ellipse_rot(center: Vector2, rad: Vector2, col: Color, rot: float) -> void:
	var pts = PackedVector2Array()
	for i in 33:
		var a = TAU * i / 32.0
		pts.append(center + Vector2(cos(a) * rad.x, sin(a) * rad.y).rotated(rot))
	draw_colored_polygon(pts, col)

func _ellipse_arc_rot(center: Vector2, rad: Vector2, a0: float, a1: float,
		col: Color, width: float, rot: float) -> void:
	var pts = PackedVector2Array()
	for i in 25:
		var a = lerpf(a0, a1, float(i) / 24.0)
		pts.append(center + Vector2(cos(a) * rad.x, sin(a) * rad.y).rotated(rot))
	draw_polyline(pts, col, width)

func _ellipse_arc(center: Vector2, rad: Vector2, a0: float, a1: float, col: Color, width: float) -> void:
	var pts = PackedVector2Array()
	for i in 25:
		var a = lerpf(a0, a1, float(i) / 24.0)
		pts.append(center + Vector2(cos(a) * rad.x, sin(a) * rad.y))
	draw_polyline(pts, col, width)

func _view_rect() -> Rect2:
	var vp = get_viewport_rect().size / cam.zoom.x
	return Rect2(cam.position - vp/2 - Vector2(90,90), vp + Vector2(180,180))

func _draw() -> void:
	if not ready_done: return
	var view = _view_rect()
	# chão
	var gt: Texture2D = tex["cracked-tile"] if planet_stage >= 1 else tex["grass-tile"]
	var doom_p = _doom_progress()
	var gmod = Color(0.5,0.36,0.33).lerp(Color(0.16,0.10,0.10), doom_p) \
		if planet_stage >= 1 else Color.WHITE
	if planet_stage >= 3:
		draw_rect(view, Color(0.02,0.035,0.09)) # cenário preto: só o espaço atrás
		var sr = RandomNumberGenerator.new(); sr.seed = 4242
		for i in 220:
			var sp = Vector2(sr.randf_range(0, D.WORLD.x), sr.randf_range(0, D.WORLD.y))
			if view.has_point(sp):
				var tw = 0.5 + 0.5 * sin(time * 2.0 + i * 1.7)
				draw_circle(sp, sr.randf_range(1.0, 2.6), Color(1,1,1,0.35 + 0.55 * tw))
	var gx0 = int(maxf(0.0, view.position.x) / 512.0)
	var gy0 = int(maxf(0.0, view.position.y) / 512.0)
	var gx1 = int(minf(D.WORLD.x, view.end.x) / 512.0) + 1
	var gy1 = int(minf(D.WORLD.y, view.end.y) / 512.0) + 1
	if planet_stage < 3:
		for gy in range(gy0, gy1):
			for gx in range(gx0, gx1):
				draw_texture_rect(gt, Rect2(gx*512, gy*512, 513, 513), false, gmod)
	_draw_mountains(view, false)
	# destruição permanente NO CHÃO, sob a água: sulco do feixe,
	# crateras e queimados ficam submersos onde há lago (feedback do
	# João: o rastro estava desenhado por cima da água)
	for d in decals:
		if view.grow(380).has_point(d.pos):
			if d.kind == 99:
				_draw_trench(d)
			elif d.kind == D.SC_CRATER or d.kind == D.SC_BURNT:
				var st: Texture2D = tex["crater-stamp"] if d.kind == D.SC_CRATER else tex["burnt-stamp"]
				draw_set_transform(d.pos, d.rot, Vector2.ONE)
				draw_texture_rect(st, Rect2(-d.s/2, -d.s*0.41, d.s, d.s*0.82), false, Color(1,1,1,0.95))
				draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
			else:
				_draw_cell("scenery", d.kind, 6, d.pos, Vector2(d.s, d.s*0.82), Color(1,1,1,0.92), d.rot)
	# lagos (ou lava) + água reagindo, por cima da destruição do chão
	for l in lakes:
		if view.grow(560).has_point(l.pos):
			_draw_lake(l, view)
	# rachaduras de lava se espalhando (morte do planeta)
	for ci in doom_cracks.size():
		var c = doom_cracks[ci]
		var glow = 0.75 + 0.25 * sin(time * 3.2 + ci * 1.7)
		draw_polyline(c.pts, Color(0.08,0.03,0.02,0.85), c.w * 1.15)
		draw_polyline(c.pts, Color(1,0.34,0.13,0.55 * glow), c.w * 0.62)
		draw_polyline(c.pts, Color(1,0.84,0.31,0.85 * glow), maxf(1.4, c.w * 0.24))
	if planet_stage < 3:
		_draw_dummy()
	# sombras + anéis
	for f in fighters:
		if f.dead or f.vanish_hidden: continue
		var sc = 1.0 - f.z * 0.35
		_ellipse(f.pos + Vector2(0,4), Vector2(32*sc, 10*sc), Color(0,0,0,0.32 - f.z*0.12))
		draw_arc(f.pos + Vector2(0,4), 28.0, 0, TAU, 28, Color.html(D.BEAM_HEX[f.beam_color]), 3.0)
	# afterimages da luta intensa
	for g in ghosts:
		_draw_ghost(g)
	# props + lutadores ordenados por Y
	var drawables: Array = []
	for p in props:
		if not p.dead and view.grow(320).has_point(p.pos):
			drawables.append([p.pos.y, 0, p])
	for f in fighters:
		if not f.dead and not f.vanish_hidden:
			drawables.append([f.pos.y, 1, f])
	drawables.sort_custom(func(a, b): return a[0] < b[0])
	for it in drawables:
		if it[1] == 0:
			var p: Dictionary = it[2]
			var hgt: float = p.s * (1.55 if p.tree else 0.95)
			var mod = Color(0.35,0.25,0.22) if p.burn > 0.0 else Color.WHITE
			_draw_cell("scenery", p.kind, 6, p.pos + Vector2(0, -hgt*0.32), Vector2(p.s, hgt), mod)
		else:
			_draw_fighter(it[2])
	# feixes, choque, bolas repelidas
	_draw_mountains(view, true) # cordilheira do sul na frente
	for b in beams:
		_draw_beam(b)
	for p in projectiles:
		var s2 = 92.0 + p.power * 90.0
		_draw_cell("power-%d" % p.color, 3, 5, p.pos - p.vel.normalized()*46.0,
			Vector2(s2*0.8, s2*0.8), Color(1,1,1,0.8), p.vel.angle())
		_draw_cell("power-%d" % p.color, 2, 5, p.pos, Vector2(s2, s2), Color.WHITE, time * 6.0)
		draw_circle(p.pos, s2 * 0.18, Color(1,1,1,0.95))
	for p in particles:
		var col: Color = p.col
		col.a *= 1.0 - p.t / p.life
		draw_circle(p.pos, p.s, col)
	_draw_explosions()
	for f in floaters:
		draw_string(font, f.pos, f.txt, HORIZONTAL_ALIGNMENT_CENTER, 200, 20, f.col)
	# raios
	for b in bolts:
		var pts = PackedVector2Array()
		var top: Vector2 = b.pos + Vector2(sin(b.seed)*90.0, -560.0)
		for i in 9:
			var t = float(i) / 8.0
			pts.append(top.lerp(b.pos, t) + Vector2(sin(b.seed + i*2.7) * 34.0 * (1.0-t), 0))
		draw_polyline(pts, Color(b.col, 0.55), 7.0)
		draw_polyline(pts, Color(1,1,1,0.95), 2.6)
	_draw_atmosphere(view)
	_draw_boom_fx(view)
	# joystick (na tela, convertido p/ mundo)
	if joy_active and state == "play":
		var vp = get_viewport_rect().size
		var base: Vector2 = cam.position + (joy_base - vp/2) / cam.zoom.x
		var knob: Vector2 = base + joy_vec * 58.0 / cam.zoom.x
		draw_circle(base, 68.0 / cam.zoom.x, Color(1,1,1,0.10))
		draw_arc(base, 68.0 / cam.zoom.x, 0, TAU, 36, Color(1,1,1,0.4), 2.0)
		draw_circle(knob, 30.0 / cam.zoom.x, Color(1,1,1,0.45))

# Cordilheira cercando o mapa jogável (limite visível, sem parede
# invisível): pedregulhos grandes do scenery aprovado em duas fileiras.
func _draw_mountains(view: Rect2, south: bool) -> void:
	if planet_stage >= 3: return
	var r = RandomNumberGenerator.new()
	var spots: Array = []
	var x = -260.0
	while x < D.WORLD.x + 260.0:
		spots.append(Vector2(x, -150.0))
		spots.append(Vector2(x + 170.0, -330.0))
		spots.append(Vector2(x, D.WORLD.y + 170.0))
		spots.append(Vector2(x + 170.0, D.WORLD.y + 350.0))
		x += 340.0
	var y = -60.0
	while y < D.WORLD.y + 60.0:
		spots.append(Vector2(-170.0, y))
		spots.append(Vector2(-360.0, y + 170.0))
		spots.append(Vector2(D.WORLD.x + 170.0, y))
		spots.append(Vector2(D.WORLD.x + 360.0, y + 170.0))
		y += 340.0
	for sp in spots:
		var is_south = sp.y > D.WORLD.y
		if is_south != south: continue
		if not view.grow(520).has_point(sp): continue
		r.seed = int(sp.x * 7.0 + sp.y * 13.0)
		var sz = r.randf_range(430.0, 640.0)
		var shade = 0.72 + r.randf() * 0.28
		if planet_stage >= 1: shade *= 0.55
		# base escura + pedregulho + neve/brilho no topo
		_ellipse(sp + Vector2(0, sz * 0.30), Vector2(sz * 0.52, sz * 0.16),
			Color(0.1, 0.12, 0.1, 0.5))
		_draw_cell("scenery", D.SC_BIGROCK, 6, sp, Vector2(sz, sz * 1.12),
			Color(shade, shade * 0.97, shade * 1.04))
		if r.randf() < 0.6:
			_draw_cell("scenery", D.SC_PINE, 6,
				sp + Vector2(r.randf_range(-90, 90), sz * 0.24),
				Vector2(120, 190), Color(shade, shade, shade))

# Impacto no mundo (o que os OUTROS veem): rachaduras na pedra e
# poeira expandindo. A cinemática anime é overlay separado, só na
# tela da vítima (_draw_cinematic).
func _draw_boom_fx(view: Rect2) -> void:
	if boom_fx == null: return
	var k = clampf(boom_fx.t / boom_fx.dur, 0.0, 1.0)
	var cr = RandomNumberGenerator.new(); cr.seed = 4242
	for i in 14:
		var a = cr.randf() * TAU
		var pts = PackedVector2Array()
		var pp = boom_fx.pos
		pts.append(pp)
		for j in 5:
			a += cr.randf_range(-0.45, 0.45)
			pp += Vector2(cos(a), sin(a) * 0.75) * (20.0 + k * 36.0)
			pts.append(pp)
		draw_polyline(pts, Color(0.08, 0.06, 0.05, 0.9 * (1.0 - k * 0.5)), 4.5)
		draw_polyline(pts, Color(1, 0.75, 0.4, 0.5 * (1.0 - k)), 1.8)
	for i in 22:
		var da = cr.randf() * TAU
		var drad = (30.0 + k * 340.0) * cr.randf_range(0.4, 1.0)
		var dp = boom_fx.pos + Vector2(cos(da), sin(da) * 0.7) * drad
		draw_circle(dp, cr.randf_range(16, 44) * (0.5 + k),
			Color(0.78, 0.68, 0.52, 0.34 * (1.0 - k)))

func _draw_explosions() -> void:
	for e in explosions:
		if e.delay > 0.0: continue
		var k = clampf(e.t / e.life, 0.0, 1.0)
		var grow = sin(minf(k * 1.35, 1.0) * PI * 0.5)
		var r: float = e.r * (0.35 + 0.85 * grow)
		var fade = 1.0 - k * k
		var pos: Vector2 = e.pos
		# fumaça escura atrás, bola de fogo em camadas, núcleo branco, anel
		_draw_cell("power-2", 4, 5, pos + Vector2(0,-r*0.25), Vector2(r*2.3, r*2.3),
			Color(0.16,0.12,0.12,0.45 * fade), e.seed + e.t * 0.7)
		draw_circle(pos + Vector2(0,-r*0.18), r * 0.80, Color(0.85,0.25,0.05,0.38 * fade))
		draw_circle(pos + Vector2(0,-r*0.30), r * 0.72, Color(1,0.48,0.08,0.75 * fade))
		draw_circle(pos + Vector2(0,-r*0.42), r * 0.50, Color(1,0.72,0.16,0.9 * fade))
		_draw_cell("power-1", 4, 5, pos + Vector2(0,-r*0.35), Vector2(r*1.9, r*2.05),
			Color(1,1,1,0.85 * fade), e.seed - e.t * 1.6)
		draw_circle(pos + Vector2(0,-r*0.48), r * 0.30, Color(1,0.94,0.72,0.95 * fade))
		draw_circle(pos + Vector2(0,-r*0.52), r * 0.16, Color(1,1,1,0.98 * fade))
		var ring_r = r * (0.45 + k * 1.05)
		draw_arc(pos, ring_r, 0, TAU, 40, Color(1,0.67,0.25,0.7 * fade), 5.0)

func _draw_lake(l: Dictionary, view: Rect2) -> void:
	var pos: Vector2 = l.pos
	var rad: Vector2 = l.rad
	if planet_stage >= 1:
		var grow = 1.0 + _doom_progress() * 0.45 # lava subindo nos 60s
		var pulse = 0.9 + sin(time * 2.4 + pos.x * 0.01) * 0.1
		_ellipse(pos, (rad + Vector2(30,22)) * grow, Color(0.12,0.06,0.05))
		_ellipse(pos, rad * grow, Color(1,0.42,0.08,0.95) * pulse)
		_ellipse(pos + Vector2(-rad.x*0.25,-rad.y*0.3), rad*0.55*grow, Color(1,0.78,0.22,0.55))
		_ellipse(pos + Vector2(rad.x*0.3,rad.y*0.25), rad*0.34*grow, Color(1,0.88,0.4,0.5))
		return
	_ellipse(pos, rad + Vector2(34,25), Color(0.85,0.75,0.5))
	_ellipse(pos, rad + Vector2(16,12), Color(0.72,0.6,0.4))
	_ellipse(pos, rad, Color(0.16,0.46,0.85,0.94))
	_ellipse(pos + Vector2(-rad.x*0.22,-rad.y*0.28), rad*0.62, Color(0.42,0.72,1,0.38))
	_ellipse_arc(pos, rad - Vector2(3,3), 0, TAU, Color(1,1,1,0.65), 3.0)
	# ondinhas animadas (posições em cache, geradas 1x por lago)
	if not l.has("waves"):
		var r = RandomNumberGenerator.new()
		r.seed = int(pos.x)
		var waves = []
		for i in 22:
			var x = pos.x - rad.x + r.randf() * rad.x * 2.0
			var y = pos.y - rad.y + r.randf() * rad.y * 2.0
			if _lake_at(Vector2(x, y), -30):
				waves.append([x, y, 13.0 + r.randf() * 15.0])
		l["waves"] = waves
	for i in l.waves.size():
		var wv = l.waves[i]
		var off = sin(time * 1.6 + i * 1.7) * 7.0
		draw_arc(Vector2(wv[0] + off, wv[1]), wv[2],
			PI * 1.12, PI * 1.72, 10, Color(1,1,1,0.45), 2.4)
	# água ABRINDO onde o poder/corpo passou — e voltando devagar.
	# Stamp pré-renderizado (fundo+terra+espuma) + anéis de ondulação:
	# 3 desenhos por abertura em vez de ~25 (era a causa do lag).
	for w in water_fx:
		if (w.pos - pos).length() > rad.x + 220.0:
			continue
		if not view.grow(300).has_point(w.pos):
			continue
		var age: float = w.t / w.life
		var env = minf(1.0, w.t * 7.0) * pow(1.0 - age, 1.2)
		if env <= 0.01: continue
		var rr: float = w.r * (1.0 - age * 0.6)
		draw_set_transform(w.pos, w.ang, Vector2.ONE)
		draw_texture_rect(tex["water-stamp"],
			Rect2(-rr * 1.6, -rr * 0.58, rr * 3.2, rr * 1.16),
			false, Color(1, 1, 1, env))
		for i in 2:
			var wr = minf(rr * (0.9 + age * 1.5 + i * 0.55), 240.0)
			draw_texture_rect(tex["ripple-stamp"],
				Rect2(-wr * 1.7, -wr * 0.88, wr * 3.4, wr * 1.76),
				false, Color(1, 1, 1, (1.0 - age) * 0.55 / (i + 1) * env))
		draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _draw_atmosphere(view: Rect2) -> void:
	if trans_dark > 0.01:
		draw_rect(view, Color(0.03, 0.04, 0.12, trans_dark * 0.68))
		# nuvens de tempestade girando sobre quem está transformando
		for f in fighters:
			if f.dead or f.trans_t <= 0.0 or not f.trans_first: continue
			var ecol2 = Color.html(D.FORM_HEX[f.trans_to])
			for i in 26:
				var ca = i * 0.55 + time * (0.35 + _trans_progress(f) * 0.8)
				var crad = 90.0 + i * 26.0
				var cp = f.pos + Vector2(cos(ca) * crad * 1.45,
					-255.0 + sin(ca) * crad * 0.30)
				_ellipse(cp, Vector2(105.0 - i * 1.8, 21.0),
					Color(0.05, 0.06, 0.13, 0.30 * trans_dark))
	var night = clampf(sin((day_t - 0.72) * TAU) * -1.6 + 0.25, 0.0, 0.52)
	if day_t > 0.62 and day_t < 0.86:
		draw_rect(view, Color(0.16,0.2,0.45, night))
	var dusk = clampf(1.0 - absf(day_t - 0.74) * 9.0, 0.0, 1.0) * 0.16
	if dusk > 0.01: draw_rect(view, Color(1,0.45,0.15, dusk))
	if weather == "cloudy" or weather == "rain" or weather == "storm":
		draw_rect(view, Color(0.25,0.3,0.4, 0.14 if weather == "cloudy" else 0.22))
	if weather == "rain" or weather == "storm":
		var n = 130 if weather == "storm" else 80
		for i in n:
			var x = view.position.x + fmod(i * 173.3 + time * 620.0, view.size.x)
			var y = view.position.y + fmod(i * 291.7 + time * 980.0, view.size.y)
			draw_line(Vector2(x,y), Vector2(x-7,y+26), Color(0.75,0.85,1,0.5), 1.6)
	if planet_stage >= 1:
		var doom_p = _doom_progress()
		draw_rect(view, Color(0.5,0.12,0.03,0.10 + doom_p * 0.10))
		if doom_p > 0.0: # céu escurecendo / cenário preto atrás + brilho da lava
			draw_rect(view, Color(0.05,0.02,0.10, doom_p * 0.58))
			for i in 12:
				var fr = float(i) / 12.0
				var a = (0.10 + doom_p * 0.34) * (1.0 - fr) * (1.0 - fr)
				var y0 = view.end.y - view.size.y * 0.68 * fr
				draw_rect(Rect2(view.position.x, y0 - view.size.y * 0.06,
					view.size.x, view.size.y * 0.06), Color(1,0.24,0, a))
	if flash_a > 0.01:
		var c = flash_col; c.a = flash_a * 0.75
		draw_rect(view, c)

func _draw_dummy() -> void:
	var p: Vector2 = dummy.pos
	_ellipse(p + Vector2(0,6), Vector2(46,14), Color(0,0,0,0.3))
	draw_set_transform(p, dummy.lean, Vector2.ONE)
	draw_rect(Rect2(-7,-118,14,118), Color(0.42,0.28,0.16))
	draw_rect(Rect2(-52,-104,104,15), Color(0.5,0.34,0.2))
	var mod = Color(1.6,1.2,0.7) if dummy.flash > 0.0 else Color.WHITE
	draw_circle(Vector2(0,-66), 37.0, Color(0.85,0.72,0.45) * mod)
	draw_arc(Vector2(0,-66), 37.0, 0, TAU, 32, Color(0.4,0.26,0.14), 4.0)
	draw_arc(Vector2(0,-66), 24.0, 0, TAU, 28, Color(0.8,0.25,0.2), 5.0)
	draw_circle(Vector2(0,-66), 10.0, Color(0.85,0.2,0.18) * mod)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	draw_string(font, p + Vector2(-70,-140), "TREINO", HORIZONTAL_ALIGNMENT_CENTER, 140, 19, Color(1,0.9,0.45))

func _fighter_frame(f: Fighter) -> int:
	if f.trans_t > 0.0 or f.charging_ki or f.powering: return D.FR_POWERUP
	if f.down_t > 0.0: return D.FR_DOWN # caído no chão
	if f.crash_t > 0.0 or f.hurt_pose_t > 0.0: return D.FR_HURT # jogado pra trás
	if f.hurt_t > 0.08: return D.FR_HURT
	if f.beam != null or f.beam_charge >= 0.0:
		if absf(f.face.y) >= absf(f.face.x):
			return int(D.FR_BEAM_F) if f.face.y > 0 else D.FR_BEAM_B
		return D.FR_BEAM_S
	if f.guarding: return D.FR_CHARGE
	if f.punch_anim_t > 0.0:
		return int(D.FR_PUNCH_S) if absf(f.face.x) >= absf(f.face.y) else int(D.FR_BEAM_F)
	var side = absf(f.face.x) > absf(f.face.y)
	if f.flying:
		if side:
			if f.moving and f.run: return int(D.FR_FLY_S[int(time * 9.0) % 3])
			return int(D.FR_HOVER)
		return int(D.FR_FLY_F) if f.face.y > 0 else int(D.FR_FLY_B)
	if f.moving:
		if side: return int(D.FR_RUN_S[int(f.walk_phase) % 6])
		var g = D.FR_WALK_F if f.face.y > 0 else D.FR_WALK_B
		return int(g[int(f.walk_phase) % 4])
	if side: return D.FR_IDLE_S
	return D.FR_IDLE_F if f.face.y > 0 else D.FR_IDLE_B

func _aura_on(f: Fighter) -> bool:
	return f.trans_t > 0.0 or f.charging_ki or f.powering or f.power_pct() > 1.0 or f.guarding \
		or (f.flying and f.run and f.moving) or f.beam_charge > 0.55 or f.pushing

func _draw_ghost(g: Dictionary) -> void:
	var alpha = 0.4 * (1.0 - g.t / 0.32)
	var center: Vector2 = g.pos + Vector2(0, -g.z * 46.0)
	var flip: bool = g.face.x < -0.15
	_draw_warrior_on(self, center, 118.0, D.FR_PUNCH_S, g.form, g.color,
		g.hair, flip, 0.0, Color(1,1,1,alpha))

# Guerreiro em camadas, fiel ao drawWarrior do HTML: juba/rabo atrás ->
# base da cabeça -> corpo/roupa -> cabelo no estilo e cor da forma ->
# mechas do estilo -> rosto Ultra Ego. Cabelo é camada separada.
func _hair_color_name(form: int) -> String:
	var k: String = D.FORM_HAIR[form]
	return "black" if k == "" else k

func _ellipse_on(ci: CanvasItem, center: Vector2, rad: Vector2, col: Color, rot := 0.0) -> void:
	var pts = PackedVector2Array()
	for i in 33:
		var a = TAU * i / 32.0
		pts.append(center + Vector2(cos(a) * rad.x, sin(a) * rad.y).rotated(rot))
	ci.draw_colored_polygon(pts, col)

func _draw_head_cap(ci: CanvasItem, style: Array, color_name: String,
		head: Array, ay: float, size: float, dir: String, mod: Color) -> void:
	var head_cx = (head[0] + head[2]/2.0 - 0.5) * size
	var top = (head[1] + head[3] * float(style[11]) - ay) * size
	var bot_f = (0.98 if dir == "B" else 1.04) if style[6] == "skin" else 1.30
	var bot = (head[1] + head[3] * bot_f - ay) * size
	var rx = head[2] * size * float(style[10])
	var ry = maxf(2.0, (bot - top) / 2.0)
	var cy = (top + bot) / 2.0
	var base: Color = Color8(242,199,155) if style[6] == "skin" else D.HAIR_RGB[color_name]
	var shade: Color = Color8(255,219,182) if style[6] == "skin" else base.lightened(0.28)
	_ellipse_on(ci, Vector2(head_cx, cy), Vector2(rx, ry), base * mod)
	_ellipse_on(ci, Vector2(head_cx - rx*0.28, cy - ry*0.38),
		Vector2(rx*0.52, ry*0.42), shade * mod, -0.4)

func _draw_hair_lock(ci: CanvasItem, x: float, y: float, w: float, len: float,
		angle: float, color_name: String, size: float, mod: Color) -> void:
	var base: Color = D.HAIR_RGB[color_name]
	var light: Color = Color8(205,224,248) if color_name == "uisign" else base.lightened(0.30)
	var dark: Color = base.darkened(0.55)
	ci.draw_set_transform(Vector2(x, y), angle, Vector2.ONE)
	# mecha afunilando pra ponta, em faixas de cor (luz -> base -> sombra)
	var bands = [[0.0, 0.35, light], [0.35, 0.72, base], [0.72, 1.0, dark]]
	for b in bands:
		var y0: float = b[0] * len; var y1: float = b[1] * len
		var w0 = w * (0.5 - 0.16 * b[0]); var w1 = w * (0.5 - 0.42 * b[1])
		var pts = PackedVector2Array([Vector2(-w0, y0), Vector2(w0, y0),
			Vector2(w1, y1), Vector2(0, y1 + len * 0.10), Vector2(-w1, y1)])
		ci.draw_colored_polygon(pts, b[2] * mod)
	var hl = Color(light, 0.65) * mod
	ci.draw_polyline(PackedVector2Array([Vector2(-w*0.16, len*0.14),
		Vector2(-w*0.10, len*0.48), Vector2(0, len*0.76)]), hl, maxf(1.0, w * 0.15))

func _draw_hair_extras(ci: CanvasItem, style: Array, color_name: String,
		head: Array, ay: float, size: float, dir: String, frame: int, mod: Color) -> void:
	if (frame >= 20 and frame <= 22) or frame == 30: return
	var hw = head[2] * size; var hh = head[3] * size
	var cx = (head[0] + head[2]/2.0 - 0.5) * size
	var top = (head[1] - ay) * size
	var L = func(dx: float, dy: float, w: float, len: float, ang: float) -> void:
		_draw_hair_lock(ci, cx + dx*hw, top + dy*hh, w*hw, len*hh, ang, color_name, size, mod)
	match str(style[5]):
		"flame": # entrada em V na testa
			if dir == "F": L.call(0, 0.30, 0.30, 0.78, 0)
		"messy":
			if dir == "F":
				L.call(0.08, 0.50, 0.24, 0.68, 0.10); L.call(-0.30, 0.58, 0.20, 0.42, -0.28)
			elif dir == "S": L.call(0.34, 0.50, 0.22, 0.55, 0.16)
			else: L.call(0, 0.55, 0.34, 0.70, 0)
		"smooth": # cortinas lisas + repartido no meio
			if dir == "F":
				L.call(-0.31, 0.30, 0.28, 1.34, -0.08); L.call(0.31, 0.30, 0.28, 1.34, 0.08)
				var tri = PackedVector2Array([Vector2(cx - hw*0.09, top + hh*0.44),
					Vector2(cx + hw*0.09, top + hh*0.44), Vector2(cx, top + hh*0.80)])
				ci.draw_colored_polygon(tri, Color8(242,199,155) * mod)
			elif dir == "S":
				L.call(-0.30, 0.36, 0.28, 1.36, -0.10); L.call(0.30, 0.42, 0.20, 0.95, 0.10)
			else:
				L.call(-0.33, 0.36, 0.28, 1.40, -0.06); L.call(0.33, 0.36, 0.28, 1.40, 0.06)
				L.call(0, 0.32, 0.34, 1.52, 0)
		"wild":
			if dir == "S":
				L.call(-0.40, 0.42, 0.30, 1.40, -0.26); L.call(0.33, 0.46, 0.24, 1.00, 0.22)
			else:
				L.call(-0.43, 0.32, 0.30, 1.50, -0.24); L.call(0.43, 0.32, 0.30, 1.50, 0.24)
				L.call(-0.42, 0.14, 0.22, 0.78, 2.55); L.call(0.42, 0.14, 0.22, 0.78, -2.55)
		"swept":
			if dir != "B":
				L.call(-0.04 if dir == "S" else 0.12, 0.10, 0.19, 0.80, 2.75 if dir == "S" else -2.72)

func _draw_ego_face(ci: CanvasItem, head: Array, ay: float, size: float,
		dir: String, mod: Color) -> void:
	if dir == "B": return
	var hw = head[2] * size; var hh = head[3] * size
	var cx = (head[0] + head[2]/2.0 - 0.5) * size
	var top = (head[1] - ay) * size
	var eye = func(ex: float, ey: float) -> void:
		_ellipse_on(ci, Vector2(ex, ey), Vector2(hw*0.088, hh*0.058), Color.WHITE * mod)
		ci.draw_circle(Vector2(ex, ey), hw*0.054, Color8(192,38,211) * mod)
		ci.draw_circle(Vector2(ex, ey), hw*0.027, Color8(26,5,31) * mod)
	if dir == "F":
		_ellipse_on(ci, Vector2(cx, top + hh*0.50), Vector2(hw*0.35, hh*0.135), Color8(238,189,143) * mod)
		eye.call(cx - hw*0.17, top + hh*0.66)
		eye.call(cx + hw*0.17, top + hh*0.66)
	else:
		_ellipse_on(ci, Vector2(cx + hw*0.12, top + hh*0.50), Vector2(hw*0.25, hh*0.13), Color8(238,189,143) * mod)
		eye.call(cx + hw*0.18, top + hh*0.66)

func _draw_warrior_on(ci: CanvasItem, center: Vector2, size: float, frame: int,
		form: int, beam_color: int, hair_style: int, flip: bool, tilt: float,
		mod: Color) -> void:
	var ay = D.frame_ay(frame)
	var head: Array = D.FRAME_HEAD[frame]
	var dir: String = D.FRAME_DIR[frame]
	var style: Array = D.HAIR_STYLES[clampi(hair_style, 0, 8)]
	var color_name = _hair_color_name(form)
	var head_cx = (head[0] + head[2]/2.0 - 0.5) * size
	var head_top = (head[1] - ay) * size
	var lying = frame >= 20 and frame <= 22
	ci.draw_set_transform(center, tilt, Vector2(-1,1) if flip else Vector2.ONE)
	# juba SSJ3/SSJ4 ou rabo de cavalo, atrás do corpo
	var mane = {}
	if form == 4 or form == 5:
		var cell = (1 if dir == "B" else 2 if dir == "S" else 0) if form == 4 \
			else (4 if dir == "B" else 3)
		var hurt_frame = frame == 29 or frame == 30
		var mh = size * (0.56 if hurt_frame else 0.60 if lying else 0.74) * float(style[8])
		var mw = size * (0.56 if hurt_frame else 0.60 if lying else 0.74) \
			* (0.60 if dir == "S" and form == 5 else 0.74 if dir == "S" else 0.98) \
			* float(style[7])
		var sheet = "hair-long-warp" # juba com arco levantado (ver _make_warp_mane)
		var rot = -1.25 if lying else 1.35 if frame == 30 else -0.38 if dir == "S" else 0.0
		# de perfil a juba flui ATRÁS da cabeça/corpo (igual ao HTML):
		# âncora recuada pra trás, senão cobre rosto e tronco
		var back_off = -size * 0.13 if dir == "S" and not hurt_frame else 0.0
		var mane_anchor = center + Vector2(head_cx + back_off, head_top + size * 0.04).rotated(tilt)
		if flip: mane_anchor.x = center.x - (mane_anchor.x - center.x)
		mane = {"cell": cell, "mw": mw, "mh": mh, "sheet": sheet,
			"rot": rot, "anchor": mane_anchor}
		ci.draw_set_transform(mane_anchor, -(tilt + rot) if flip else tilt + rot,
			Vector2(-1,1) if flip else Vector2.ONE)
		ci.draw_texture_rect_region(tex[sheet], Rect2(-mw/2, -mh*0.16, mw, mh),
			Rect2(cell*256, 0, 256, 256), mod)
		ci.draw_set_transform(center, tilt, Vector2(-1,1) if flip else Vector2.ONE)
	elif style[5] == "pony":
		var cell2 = (1 if dir == "B" else 2 if dir == "S" else 0) if color_name == "gold" \
			else (4 if dir == "B" else 3)
		var sheet2 = "hair-long" if color_name == "black" or color_name == "gold" \
			else "hair-long-" + color_name
		var w = size * (0.27 if dir == "B" else 0.26)
		var h = size * (0.62 if dir == "B" else 0.58)
		var off = Vector2(-size*0.17 if dir == "S" else size*0.155 if dir == "F" else 0.0,
			size*0.13 if dir == "F" else size*0.09 if dir == "S" else size*0.06)
		var rot2 = -1.15 if lying else 1.25 if frame == 30 else -0.10 if dir == "S" else 0.07 if dir == "F" else 0.0
		var anchor = center + (Vector2(head_cx, head_top) + off).rotated(tilt)
		if flip: anchor.x = center.x - (anchor.x - center.x)
		ci.draw_set_transform(anchor, -(tilt + rot2) if flip else tilt + rot2,
			Vector2(-1,1) if flip else Vector2.ONE)
		ci.draw_texture_rect_region(tex[sheet2], Rect2(-w/2, 0, w, h),
			Rect2(cell2*256, 0, 256, 256), mod)
		_ellipse_on(ci, Vector2(0, size*0.055), Vector2(w*0.20, size*0.022),
			Color.html(D.BEAM_HEX[beam_color]) * mod)
		ci.draw_set_transform(center, tilt, Vector2(-1,1) if flip else Vector2.ONE)
	# SSJ3/SSJ4: cúpula de PELE (testa), não da cor do cabelo — a cúpula
	# dourada/preta aparecia como um segundo cabelo por cima da juba
	# (feedback do João, 2026-12-22).
	if form == 4 or form == 5:
		var skin_style = style.duplicate()
		skin_style[6] = "skin"
		skin_style[11] = 0.58 # testa fina: a juba cobre o resto
		_draw_head_cap(ci, skin_style, color_name, head, ay, size, dir, mod)
	else:
		_draw_head_cap(ci, style, color_name, head, ay, size, dir, mod)
	var body_sheet = "body-%d-ssj4" % beam_color if form == 5 else "body-%d" % beam_color
	ci.draw_texture_rect_region(tex[body_sheet], Rect2(-size/2, -size*ay, size, size),
		_cell(frame, 8), mod)
	# SSJ3/SSJ4: a juba longa atrás É o cabelo — não desenhar o cabelo
	# normal nem as mechas do estilo por cima, senão vira um cabelo
	# atrás do outro (feedback do João, 2026-12-22).
	if (form == 4 or form == 5) and dir != "S" and frame != 29 and frame != 30:
		# de frente/costas/caído: a MESMA juba na frente do corpo (mechas
		# sobre os ombros / cabelo nas costas, arco abrindo na testa):
		# posição idêntica à de trás, sem duplicar. De PERFIL não: a cópia
		# da frente cobria rosto e tronco (feedback do João, 2026-12-22);
		# de lado a juba fica só atrás e o topo da cabeça é o cabelo
		# normal de perfil, como no HTML (cai pro desenho abaixo).
		ci.draw_set_transform(mane.anchor, -(tilt + mane.rot) if flip else tilt + mane.rot,
			Vector2(-1,1) if flip else Vector2.ONE)
		ci.draw_texture_rect_region(tex[mane.sheet],
			Rect2(-mane.mw/2, -mane.mh*0.16, mane.mw, mane.mh),
			Rect2(mane.cell*256, 0, 256, 256), mod)
		ci.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
		return
	# cabelo: escala em torno da base da cabeça (âncora do HTML)
	var sx: float = style[3] if dir == "S" else style[1]
	var sy: float = style[4] if dir == "S" else style[2]
	sy *= 1.07 if form == 3 else 1.06 if form == 1 else 1.0
	if form == 11: sy *= 1.26; sx *= 0.97
	var anchor2 = Vector2(head_cx, (head[1] + head[3] - ay) * size + float(style[9]) * size)
	var hr = Rect2(-size/2, -size*ay, size, size)
	var scaled = Rect2(anchor2 + (hr.position - anchor2) * Vector2(sx, sy),
		hr.size * Vector2(sx, sy))
	if style[5] == "swept": # arrepiado inclinado (shear do HTML)
		var shear = 0.24 if dir == "S" else -0.30
		scaled.position.x += shear * (anchor2.y - scaled.position.y) * 0.55
	var hsheet = "hair" if color_name == "black" else "hair-" + color_name
	if style[5] in ["smooth", "pony", "buzz"]:
		hsheet += "-dome-" + str(style[5])
	ci.draw_texture_rect_region(tex[hsheet], scaled, _cell(frame, 8), mod)
	_draw_hair_extras(ci, style, color_name, head, ay, size, dir, frame, mod)
	if form == 11:
		_draw_ego_face(ci, head, ay, size, dir, mod)
	ci.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _draw_fighter(f: Fighter) -> void:
	var frame = _fighter_frame(f)
	var size = 118.0 # mesmo tamanho do HTML (guerreiro ~92px)
	var ay = D.frame_ay(frame)
	var center = f.pos + Vector2(0, -f.z * 46.0)
	var crash_tilt = 0.0
	if f.crash_t > 0.0:
		var prog = clampf(1.0 - f.crash_t / maxf(f.crash_dur, 0.01), 0.0, 1.0)
		center.y -= sin(prog * PI) * 62.0 # arco do arremesso
		# girando de costas enquanto voa/arrasta (sprite muda de verdade)
		crash_tilt = sin(prog * PI * 2.2 + f.id) * 0.85
	# sombra no chão enquanto voa/arremessado
	if f.z > 0.05 or f.crash_t > 0.0:
		draw_circle(f.pos + Vector2(0, 4), 26.0, Color(0,0,0,0.28))
	if f.crash_t <= 0.0 and time - f.drag_t <= 0.16:
		crash_tilt = 0.55 # sendo arrastado pelo feixe: corpo inclinado pra trás
	var flip = f.face.x < -0.15 and absf(f.face.x) >= absf(f.face.y)
	if f.crash_t > 0.0 or f.hurt_pose_t > 0.0:
		flip = f.knock.x > 0.0 # de costas pra direção do voo, igual ao HTML
	# na 1ª transformação o cabelo só muda NO PICO (antes: forma antiga
	# gritando com a aura da nova forma crescendo)
	var draw_form = f.form
	var epic = f.trans_t > 0.0 and f.trans_first
	var eprog = _trans_progress(f) if epic else 0.0
	if epic and eprog >= 0.82:
		draw_form = f.trans_to
	if epic:
		var ecol = Color.html(D.FORM_HEX[f.trans_to])
		# ondas de aura expandindo + coluna de energia
		for i in 3:
			var ph = fmod(time * (0.55 + eprog * 0.9) + i / 3.0, 1.0)
			var rr3 = 46.0 + ph * (150.0 + eprog * 190.0)
			_ellipse_arc(f.pos + Vector2(0, 6), Vector2(rr3, rr3 * 0.36), 0, TAU,
				Color(ecol, (1.0 - ph) * 0.75), 4.5)
		var col_w = 60.0 + eprog * 130.0
		draw_rect(Rect2(center.x - col_w/2, center.y - 560, col_w, 560),
			Color(ecol, 0.05 + eprog * 0.10))
		# pedras levitando em órbita ao redor
		var rrng = RandomNumberGenerator.new(); rrng.seed = f.id * 977 + 13
		for i in 16:
			var ra = rrng.randf() * TAU + time * (0.5 + eprog * 1.6) * (1.0 if i % 2 == 0 else -0.7)
			var rrad = rrng.randf_range(70, 190) * (0.6 + eprog * 0.7)
			var rp = f.pos + Vector2(cos(ra) * rrad, sin(ra) * rrad * 0.4
				- eprog * rrng.randf_range(30, 190) - 10)
			var rs = rrng.randf_range(5, 15)
			draw_colored_polygon(PackedVector2Array([rp + Vector2(-rs, 0),
				rp + Vector2(0, -rs * 0.8), rp + Vector2(rs, 0),
				rp + Vector2(rs * 0.4, rs * 0.7), rp + Vector2(-rs * 0.5, rs * 0.6)]),
				Color(0.42, 0.35, 0.28, 0.95))
	if _aura_on(f):
		var akey = "aura-12" if (f.charging_ki and f.ki < 100.0) else "aura-%d" % draw_form
		if epic and eprog < 0.82:
			akey = "aura-%d" % f.trans_to # aura nova já explodindo
		var af = int(time * 11.0 + f.id) % 4
		var aw = 144.0 + (26.0 if f.trans_t > 0.0 else 0.0) + (eprog * 120.0 if epic else 0.0)
		var ah = 188.0 + (40.0 if f.trans_t > 0.0 else 0.0) + (eprog * 170.0 if epic else 0.0)
		var amod = Color(1,1,1,0.88)
		if epic:
			amod = Color.html(D.FORM_HEX[f.trans_to]).lerp(Color.WHITE, 0.35)
			amod.a = 0.92
		var aura_rot = crash_tilt
		if frame >= 20 and frame <= 22:
			aura_rot += 1.30 if flip else -1.30 # chama deitada pra trás
		var aura_anchor = center + Vector2(0, -ah * 0.32).rotated(aura_rot)
		draw_set_transform(aura_anchor, aura_rot, Vector2.ONE)
		draw_texture_rect_region(tex[akey], Rect2(-aw/2, -ah*0.50, aw, ah),
			Rect2(af*256, 0, 256, 256), amod)
		draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	var mod = Color(1.35,1.1,1.1) if f.hurt_t > 0.05 else Color.WHITE
	if epic:
		var glow = 1.0 + eprog * 0.55
		mod = Color(glow, glow, glow)
	_draw_warrior_on(self, center, size, frame, draw_form, f.beam_color,
		f.hair_style, flip, crash_tilt, mod)
	# esfera de carga nas mãos
	if f.beam_charge >= 0.0:
		var ps = D.power_scale(f.eff())
		var s = (26.0 + f.beam_charge * 74.0) * (0.45 + ps * 0.4)
		_draw_cell("power-%d" % f.beam_color, 2, 5, _hand_pos(f), Vector2(s, s),
			Color(1,1,1,0.95), time * 3.0)
		draw_circle(_hand_pos(f), s * 0.16, Color(1,1,1,0.95))
	# escudo de defesa
	if f.guarding:
		var sc2 = center + Vector2(0, -50)
		draw_circle(sc2, 50.0, Color(0.5,0.8,1,0.13))
		draw_arc(sc2, 50.0, 0, TAU, 36, Color(0.6,0.88,1,0.75), 4.0)
		if f.guard_hit_t > 0.0:
			draw_arc(sc2, 56.0, 0, TAU, 36, Color(0.65,1,0.92,0.9), 5.0)
	# nome + mini barras
	var ny = center.y - size * ay - 24.0
	var label = f.pname + ("  ▲" if f.flying else "")
	draw_string(font, Vector2(center.x - 79, ny + 1), label,
		HORIZONTAL_ALIGNMENT_CENTER, 160, 16, Color(0,0,0,0.75))
	draw_string(font, Vector2(center.x - 80, ny), label,
		HORIZONTAL_ALIGNMENT_CENTER, 160, 16,
		Color(1,0.89,0.48) if f == player else Color.html(D.FORM_HEX[f.form]) if f.form > 0 else Color.WHITE)
	if f.trans_t > 0.0:
		draw_string(font, Vector2(center.x - 80, ny - 16), "INVULNERÁVEL",
			HORIZONTAL_ALIGNMENT_CENTER, 160, 12, Color.html(D.FORM_HEX[f.trans_to]))
	draw_rect(Rect2(center.x-24, ny+4, 48, 6), Color(0,0,0,0.55))
	var hp_pct = clampf(f.hp/f.max_hp, 0, 1)
	draw_rect(Rect2(center.x-23, ny+5, 46 * hp_pct, 4),
		Color(0.4,0.73,0.42) if hp_pct > 0.35 else Color(0.94,0.33,0.31))
	if f.charging_ki or f.powering or f.pushing or f.trans_t > 0.0:
		draw_rect(Rect2(center.x-24, ny+11, 48, 6), Color(0,0,0,0.55))
		draw_rect(Rect2(center.x-23, ny+12, 46 * clampf(f.ki/100.0,0,1), 4),
			Color(0.41,0.94,0.68) if (f.charging_ki or f.powering) else Color(0.16,0.78,1))
	if f.dead:
		draw_string(font, Vector2(center.x - 40, center.y - 30), str(int(ceil(f.respawn_t))),
			HORIZONTAL_ALIGNMENT_CENTER, 80, 30, Color.WHITE)

# Feixe igual à referência/HTML: núcleo branco fino brilhante, glow
# colorido em camadas, segmentos de energia fluindo, ANÉIS ELÍPTICOS
# viajando em sequência, bola de energia na ponta. (Efeito desenhado,
# como no HTML; personagem/cabelo/aura continuam dos tilesheets.)
func _draw_beam(b: Dictionary) -> void:
	if b.dead: return
	var o: Fighter = b.owner
	var origin = _hand_pos(o)
	var end = _beam_head(b)
	var col = Color.html(D.BEAM_HEX[o.beam_color])
	var charge: float = b.charge
	var w_base = _beam_width(b)
	var delta_v = end - origin
	var len = maxf(delta_v.length(), 1.0)
	var dir = delta_v / len
	var perp = Vector2(-dir.y, dir.x)
	var ang = dir.angle()
	var pulse = 1.0 + sin(time * 38.0 + o.id * 7.0) * 0.12 + sin(time * 61.0 + o.id * 3.0) * 0.06
	var clashing: bool = b.clash != null
	# caminho levemente ondulado
	var path = func(amp: float) -> PackedVector2Array:
		var pts = PackedVector2Array()
		var steps = maxi(2, int(len / 30.0))
		for i in steps + 1:
			var d = len * float(i) / steps
			var off = sin(d * 0.045 - time * 34.0 + o.id * 5.0) * amp \
				* minf(1.0, d / 90.0) * minf(1.0, (len - d) / 60.0 + 0.25)
			pts.append(origin + dir * d + perp * off)
		return pts
	# glow colorido em camadas (sem borda dura) + corpo + núcleo
	for i in 6:
		var c = col
		c.a = 0.045 + i * 0.055
		draw_polyline(path.call(w_base * (0.16 - i * 0.018)), c, w_base * (3.05 - i * 0.4) * pulse)
	var body_col = col; body_col.a = 0.92
	draw_polyline(path.call(w_base * 0.07), body_col, w_base * 1.08 * pulse)
	draw_polyline(path.call(w_base * 0.04), Color(1,1,1,0.98), w_base * 0.42 * pulse)
	# segmentos de energia (sprite) fluindo
	var sheet = "power-%d" % o.beam_color
	var seg_len = 230.0
	var seg_h = w_base * 3.4 * pulse
	var off = fmod(time * 640.0 + o.id * 61.0, seg_len)
	var idx = 0
	var d = -off
	while d < len:
		var cpos = origin + dir * (d + seg_len / 2.0)
		var fade = clampf(minf(d + seg_len, len - d) / 90.0 + 0.25, 0.0, 1.0)
		if fade > 0.02 and d + seg_len > 0.0:
			draw_set_transform(cpos, ang, Vector2(1, -1) if idx % 2 == 1 else Vector2.ONE)
			draw_texture_rect_region(tex[sheet],
				Rect2(-seg_len * 0.53, -seg_h / 2, seg_len * 1.06, seg_h),
				Rect2(0, 0, 512, 256), Color(1,1,1,0.36 * fade))
			draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
		d += seg_len
		idx += 1
	# fio de luz central + filetes laterais
	draw_polyline(path.call(0.0), Color(1,1,1,0.98), maxf(1.6, w_base * 0.17 * pulse))
	var ring_col = col.lightened(0.55); ring_col.a = 0.85
	draw_polyline(path.call(w_base * 0.3), ring_col, maxf(1.0, w_base * 0.07))
	draw_polyline(path.call(-w_base * 0.3), ring_col, maxf(1.0, w_base * 0.07))
	# ANÉIS GRANDES viajando em sequência
	var spacing = maxf(76.0, (28.0 + charge * 92.0 * b.ps) * 0.45)
	var ring_h = (28.0 + charge * 92.0 * b.ps) * (1.12 if clashing else 1.0)
	var rd = fmod(time * 920.0 + o.id * 47.0, spacing)
	while rd < len + spacing * 0.4:
		var fade2 = clampf(minf(rd / 64.0 + 0.25, (len - rd) / 56.0 + 0.3), 0.0, 1.0)
		if fade2 > 0.02:
			var rp = origin + dir * rd
			var h = ring_h * (1.0 + sin(time * 20.0 + rd * 0.07) * 0.07)
			var halo = col.lightened(0.5); halo.a = 0.26 * fade2
			draw_set_transform(rp, ang, Vector2.ONE)
			_ellipse_arc(Vector2.ZERO, Vector2(h * 0.23, h * 0.5), 0, TAU, halo, 7.0 + charge * 6.0)
			draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
			_draw_cell(sheet, 3, 5, rp, Vector2(h * 0.78, h), Color(1,1,1,0.82 * fade2), ang)
		rd += spacing
	# núcleo branco por cima dos anéis: o raio fica contínuo e legível
	draw_polyline(path.call(w_base * 0.03), Color(1,1,1,0.9), w_base * 0.3 * pulse)
	# clarões nas pontas
	_flare(origin, col, w_base * (1.12 + sin(time * 30.0) * 0.14))
	_draw_cell(sheet, 2, 5, origin, Vector2(w_base * 0.95, w_base * 0.95),
		Color(1,1,1,0.6), time * 2.4 + o.id)
	_flare(end, col, w_base * (1.5 if clashing else 1.45) * (1.0 + sin(time * 34.0 + o.id) * 0.16))
	if not clashing:
		# BOLA DE ENERGIA na ponta, liderando o feixe
		var hr = clampf(w_base * 1.5, 17.0, 66.0) * (1.0 + sin(time * 26.0 + o.id * 5.0) * 0.09)
		_draw_cell(sheet, 4, 5, end, Vector2(hr * 3.1, hr * 3.4), Color(1,1,1,0.5), time * 3.1 + o.id * 2)
		_draw_cell(sheet, 2, 5, end, Vector2(hr * 2.15, hr * 2.15), Color(1,1,1,0.97), -time * 3.4 + o.id)
		draw_circle(end, hr * 0.42, Color(1,1,1,0.95))
		for i in 3:
			var a0 = time * (5.0 + i * 1.7) + i * 2.1 + o.id
			draw_arc(end, hr * (1.16 + i * 0.17), a0, a0 + 1.9, 20,
				Color(1,1,1,0.95), 2.4 + charge * 2.0)
	elif beams.find(b) == beams.find_custom(func(x): return x.clash != null):
		# ponto de choque: explosão branca pulsante + raios (uma vez só)
		var boom_r = minf(96.0, 42.0 + charge * 82.0 * b.ps) * (1.0 + sin(time * 23.0 + o.id * 4.0) * 0.13)
		_draw_cell(sheet, 4, 5, end, Vector2(boom_r * 2, boom_r * 2.2),
			Color(1,1,1,0.62), time * 1.9 + o.id * 2.4)
		_draw_cell(sheet, 2, 5, end, Vector2(boom_r * 1.05, boom_r * 1.05),
			Color(1,1,1,0.9), -time * 2.8 + o.id)
		_flare(end, col, boom_r * 0.92)
		var rr = boom_r * 1.25
		for i in 12:
			var a = time * 2.6 + i / 12.0 * TAU
			var rl = rr * (0.75 + absf(sin(time * 17.0 + i * 2.3)) * 0.9)
			var lc = col.lightened(0.55) if i % 2 == 0 else Color(1,1,1,0.95)
			draw_polyline(PackedVector2Array([
				end + Vector2(cos(a), sin(a)) * rr * 0.2,
				end + Vector2(cos(a + 0.14), sin(a + 0.14)) * rl * 0.62,
				end + Vector2(cos(a), sin(a)) * rl]), lc, 2.8)

func _flare(pos: Vector2, col: Color, r: float) -> void:
	for i in 4:
		var c = col
		c.a = 0.16
		draw_circle(pos, r * (1.0 - i * 0.22), c)
	draw_circle(pos, r * 0.3, Color(1,1,1,0.85))

# ---------------- testes / previews ----------------
func _autotest_step(delta: float) -> void:
	if autotest_t < 0.5: return
	if player == null:
		_start_solo()
		player.bp_base = 26000.0; player.bp_cur = 26000.0
		player.check_unlock()
		return
	# dirige o jogador: anda, soca, carrega ki, transforma, voa, feixe, defesa
	var inp = _blank_input()
	var phase = int(autotest_t) % 9
	if player.beam != null and player.beam.clash != null:
		inp.beam = player.ki > 10.0
	elif player.vanish:
		inp.punch = player.ki > 10.0
	else:
		match phase:
			0: inp.move = Vector2(0.8, 0.4).normalized(); inp.run = true
			1: inp.punch = fmod(autotest_t, 0.5) < 0.25
			2: inp.ki = true
			3: inp.trans = fmod(autotest_t, 0.6) < 0.3
			4: inp.fly = fmod(autotest_t, 1.0) < 0.5
			5: inp.move = Vector2(1, 0.1).normalized()
			6: inp.beam = fmod(autotest_t, 2.2) < 1.5; inp.move = Vector2(1, 0.1).normalized()
			7: inp.guard = true
			8: inp.move = Vector2(-0.6, 0.8).normalized(); inp.run = true
	test_input = inp
	# força um choque de poderes no meio do teste
	if autotest_t > 7.0 and not autotest_clash_forced:
		autotest_clash_forced = true
		var bot = fighters[1]
		player.pos = Vector2(2200, 1700); bot.pos = Vector2(2700, 1700)
		player.face = Vector2(1, 0); bot.face = Vector2(-1, 0)
		player.ki = 100.0; bot.ki = 100.0
		player.form = 8; player.sync_max_hp(false); player.hp = player.max_hp
		bot.bp_base = 9000.0; bot.bp_cur = 9000.0; bot.check_unlock()
		bot.form = 8; bot.sync_max_hp(false); bot.hp = bot.max_hp
		if player.beam == null: _fire_beam(player, 0.9)
		if bot.beam == null: _fire_beam(bot, 0.9)
		print("[autotest] choque forçado")
	# força luta intensa
	if autotest_t > 12.0 and not autotest_vanish_forced and clashes.is_empty() and vanish == null:
		var bot = fighters[2]
		if player.beam != null: _end_beam(player)
		if bot.beam != null: _end_beam(bot)
		player.dead = false; bot.dead = false
		player.trans_t = 0.0; bot.trans_t = 0.0
		player.flying = false; bot.flying = false
		player.ki = 100.0; bot.ki = 100.0
		player.pos = Vector2(2350, 1750); bot.pos = Vector2(2420, 1750)
		player.face = Vector2(1, 0); bot.face = Vector2(-1, 0)
		vanish_cd = 0.0
		player.punch_chain_id = bot.id; player.punch_chain_n = 3
		player.punch_chain_at = time
		_maybe_start_vanish(player, bot)
		if vanish != null:
			autotest_vanish_forced = true
			print("[autotest] luta intensa forçada: true")
	if autotest_t > 20.0:
		var bot = fighters[3]
		bot.form = 8; bot.dead = true; bot.respawn_t = 0.01
		_respawn(bot)
		_disturb_water(Vector2(2400, 400), 0.9, 0.0)
		print("[autotest] lutadores=", fighters.size(), " decals=", decals.size(),
			" water=", water_fx.size(), " form=", player.form,
			" respawn_form=", bot.form, " (esperado 0) OK")
		get_tree().quit(0)

# Teste de performance do efeito na água (feedback do João 2026-12-22:
# lag ao soltar poder na água). Fase 0: parado na margem do lago.
# Fase 1: feixe máximo contínuo atravessando o lago por 10s.
func _watertest_step(delta: float) -> void:
	if player == null: return
	var now = Time.get_ticks_usec()
	if water_last_usec > 0:
		water_t2 += (now - water_last_usec) / 1000000.0
		if water_t2 > 0.5:
			water_frames.append((now - water_last_usec) / 1000.0)
			water_draw_calls += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	water_last_usec = now
	test_input = _blank_input()
	if water_stage == 0 and water_t2 > 0.1 and player.form != 7:
		for i in [1, 2, 3]:
			fighters[i].dead = true; fighters[i].respawn_t = 999.0
			fighters[i].pos = Vector2(300, 300)
		player.bp_base = 8000.0; player.bp_cur = 8000.0
		player.form = 7; player.unlocked = 7; player.check_unlock()
		player.sync_max_hp(false); player.hp = player.max_hp
		player.pos = Vector2(1980, 400); player.face = Vector2(1, 0)
		player.flying = false; player.z = 0.0; player.ki = 100.0
		cam.position = player.pos
	if water_stage == 0 and water_t2 >= 3.0:
		_water_report("parado na margem")
		water_stage = 1; water_t2 = 0.0
		water_frames.clear(); water_draw_calls = 0.0
		_fire_beam(player, 1.0)
	elif water_stage == 1:
		player.ki = 100.0
		player.pos = Vector2(1980, 400); player.face = Vector2(1, 0)
		if player.beam == null:
			_fire_beam(player, 1.0)
		if water_t2 >= 10.0:
			_water_report("feixe continuo no lago")
			print("[watertest] water_fx=", water_fx.size(),
				" particles=", particles.size(), " decals=", decals.size(), " OK")
			get_tree().quit(0)

func _water_report(label: String) -> void:
	if water_frames.is_empty(): return
	var sorted = water_frames.duplicate(); sorted.sort()
	var sum = 0.0
	for v in sorted: sum += v
	var avg = sum / sorted.size()
	var p95 = sorted[int(sorted.size() * 0.95)]
	print("[watertest] ", label, ": frames=", sorted.size(),
		" avg_ms=", snappedf(avg, 0.01), " p95_ms=", snappedf(p95, 0.01),
		" max_ms=", snappedf(sorted[-1], 0.01),
		" fps=", snappedf(1000.0 / avg, 0.1),
		" draw_calls_avg=", snappedf(water_draw_calls / sorted.size(), 0.1))

# Teste medido de knockback/queda/repelida (feedback do João 2026-12-22)
func _kb_setup(atk_form: int, atk_bp: float, vic_form: int, vic_bp: float) -> void:
	var vic = fighters[1]
	for i in [2, 3]:
		fighters[i].dead = true; fighters[i].respawn_t = 999.0
		fighters[i].pos = Vector2(300, 300)
	for f in [player, vic]:
		if f.beam != null: _end_beam(f)
		f.dead = false; f.flying = false; f.z = 0.0
		f.crash_t = 0.0; f.down_t = 0.0; f.stun_t = 0.0; f.drag_t = -9.0
		f.knock = Vector2.ZERO; f.vel = Vector2.ZERO; f.guarding = false
		f.ki = 100.0; f.trans_t = 0.0; f.vanish = false
	player.bp_base = atk_bp; player.bp_cur = atk_bp; player.form = atk_form
	player.unlocked = atk_form; player.check_unlock(); player.sync_max_hp(false); player.hp = player.max_hp
	vic.bp_base = vic_bp; vic.bp_cur = vic_bp; vic.form = vic_form
	vic.unlocked = vic_form; vic.check_unlock(); vic.sync_max_hp(false); vic.hp = vic.max_hp
	player.pos = Vector2(1200, 1700); player.face = Vector2(1, 0)
	vic.pos = Vector2(1260, 1700); vic.face = Vector2(-1, 0)
	kb_start = vic.pos; kb_max_x = vic.pos.x; kb_no_control = true
	test_input = _blank_input()

func _kb_track() -> void:
	var vic = fighters[1]
	kb_max_x = maxf(kb_max_x, vic.pos.x)
	if (vic.crash_t > 0.0 or vic.down_t > 0.0) and (vic.moving or vic.vel.length() > 1.0):
		kb_no_control = false

func _kbtest_step(_delta: float) -> void:
	if player == null: return
	var vic = fighters[1]
	_kb_track()
	match kb_stage:
		0: # soco carregado máximo, base x base (iguais)
			if kb_t > 0.3:
				_kb_setup(0, 1000.0, 0, 1000.0)
				_do_punch(player, 1.0)
				print("[kbtest] soco max base: crash=", vic.crash_t > 0.0)
				kb_stage = 1; kb_t = 0.0
		1:
			if kb_t > 3.2:
				kb_results["punch_base"] = int(kb_max_x - kb_start.x)
				kb_results["no_control"] = kb_no_control
				kb_results["down_seen"] = vic.down_t > 0.0 or kb_t > 0.0
				print("[kbtest] distancia base=", kb_results.punch_base,
					" sem_controle=", kb_no_control, " down_t=", vic.down_t)
				_kb_setup(2, 2200.0, 2, 2200.0) # SSJ1 x SSJ1
				_do_punch(player, 1.0)
				kb_stage = 2; kb_t = 0.0
		2:
			if kb_t > 3.6:
				kb_results["punch_ssj1"] = int(kb_max_x - kb_start.x)
				print("[kbtest] distancia SSJ1=", kb_results.punch_ssj1)
				_kb_setup(7, 8000.0, 7, 8000.0) # Blue x Blue
				_do_punch(player, 1.0)
				kb_stage = 3; kb_t = 0.0
		3:
			if kb_t > 4.2:
				kb_results["punch_blue"] = int(kb_max_x - kb_start.x)
				print("[kbtest] distancia Blue=", kb_results.punch_blue)
				# feixe arrastando: vítima a 520px, carga 0.9
				_kb_setup(0, 1000.0, 0, 1000.0)
				vic.pos = Vector2(1720, 1700); kb_start = vic.pos; kb_max_x = vic.pos.x
				_fire_beam(player, 0.9)
				kb_stage = 4; kb_t = 0.0
		4:
			if kb_t > 1.6:
				kb_results["beam_drag"] = int(kb_max_x - kb_start.x)
				kb_results["beam_victim_hurt_pose"] = vic.hurt_pose_t > 0.0 or vic.crash_t > 0.0
				print("[kbtest] feixe arrastou=", kb_results.beam_drag,
					" vitima_pos=", vic.pos, " crash=", vic.crash_t)
				if player.beam != null: _end_beam(player)
				kb_stage = 5; kb_t = 0.0
		5: # feixe soltou -> arremesso + queda
			if kb_t > 2.6:
				kb_results["beam_throw_total"] = int(kb_max_x - kb_start.x)
				print("[kbtest] feixe total c/ arremesso=", kb_results.beam_throw_total,
					" down_t=", vic.down_t)
				# REPELIDA: defensor Blue (jogador) x atacante base (bot)
				_kb_setup(7, 8000.0, 0, 1000.0)
				player.pos = Vector2(1900, 1700); player.face = Vector2(-1, 0)
				vic.pos = Vector2(1450, 1700); vic.face = Vector2(1, 0)
				projectiles.clear()
				test_input = _blank_input(); test_input.guard = true
				_fire_beam(vic, 0.8)
				kb_stage = 6; kb_t = 0.0
		6:
			test_input = _blank_input(); test_input.guard = true
			if kb_t > 2.2:
				kb_results["repel_blue_vs_base"] = projectiles.size() > 0 and vic.beam == null
				print("[kbtest] repelida Blue x base: projeteis=", projectiles.size(),
					" feixe_atacante=", vic.beam != null)
				# iguais: só segura gastando Ki, sem repelir
				_kb_setup(0, 1000.0, 0, 1000.0)
				player.pos = Vector2(1900, 1700); player.face = Vector2(-1, 0)
				vic.pos = Vector2(1450, 1700); vic.face = Vector2(1, 0)
				projectiles.clear()
				_fire_beam(vic, 0.8)
				kb_stage = 7; kb_t = 0.0
		7:
			test_input = _blank_input(); test_input.guard = true
			if kb_t > 2.2:
				kb_results["repel_equal"] = projectiles.size() > 0
				kb_results["guard_ki"] = int(player.ki)
				kb_results["guard_hp_full"] = player.hp >= player.max_hp - 1.0
				print("[kbtest] iguais: projeteis=", projectiles.size(),
					" ki_defensor=", player.ki, " hp=", player.hp, "/", player.max_hp)
				var ok = kb_results.punch_base > 700 and kb_results.punch_ssj1 > kb_results.punch_base \
					and kb_results.punch_blue > kb_results.punch_ssj1 \
					and kb_results.no_control and kb_results.beam_drag > 250 \
					and kb_results.repel_blue_vs_base and not kb_results.repel_equal \
					and kb_results.guard_hp_full
				print("[kbtest] RESULTADOS ", kb_results, " OK=", ok)
				get_tree().quit(0 if ok else 1)

# Teste medido do CARREGAR KI (feedback do João 2026-12-22): transformado
# (Blue) e na base, segurar a partir de Ki baixo até 125%, soltar e
# confirmar decaimento lento parando em 100% (não 62%).
func _ki_setup(form: int, bp: float) -> void:
	for i in range(1, fighters.size()):
		fighters[i].dead = true; fighters[i].respawn_t = 999.0
		fighters[i].pos = Vector2(300, 300)
	player.dead = false; player.flying = false; player.z = 0.0
	player.crash_t = 0.0; player.down_t = 0.0; player.stun_t = 0.0
	player.beam = null; player.beam_charge = -1.0; player.guarding = false
	player.bp_base = bp; player.bp_cur = round(bp * 0.62); player.form = form
	player.unlocked = form; player.check_unlock(); player.sync_max_hp(false)
	player.hp = player.max_hp; player.ki = 20.0
	player.pos = Vector2(2400, 1700); player.face = Vector2(0, 1)
	test_input = _blank_input(); test_input.ki = true
	ki_t = 0.0

func _ki_decay_sim() -> Array:
	# solta o botão e simula 70s de decaimento chamando o update real
	test_input = _blank_input()
	var inp = _edges(player, _blank_input())
	for i in 10: _update_fighter(player, inp, 1.0)
	var pct_10s = player.power_pct()
	for i in 60: _update_fighter(player, inp, 1.0)
	var pct_70s = player.power_pct()
	for i in 200: _update_fighter(player, inp, 1.0)
	return [pct_10s, pct_70s, player.power_pct()]

func _kitest_step(_delta: float) -> void:
	if player == null: return
	match ki_stage:
		0:
			if ki_t > 0.3:
				_ki_setup(7, 8000.0) # Blue, Ki 20, poder 62%
				print("[kitest] Blue: ki=", player.ki, " pct=", player.power_pct())
				ki_stage = 1
		1:
			test_input = _blank_input(); test_input.ki = true
			if player.power_pct() >= 1.249 or ki_t > 10.0:
				ki_results["blue_pct"] = snappedf(player.power_pct(), 0.001)
				ki_results["blue_ki"] = int(player.ki)
				ki_results["blue_tempo"] = snappedf(ki_t, 0.1)
				ki_results["blue_aura"] = _aura_on(player)
				print("[kitest] Blue segurando: pct=", ki_results.blue_pct,
					" ki=", ki_results.blue_ki, " tempo=", ki_results.blue_tempo,
					"s aura=", ki_results.blue_aura)
				var dec = _ki_decay_sim()
				ki_results["blue_decay_10s"] = snappedf(dec[0], 0.001)
				ki_results["blue_decay_70s"] = snappedf(dec[1], 0.001)
				ki_results["blue_decay_final"] = snappedf(dec[2], 0.001)
				print("[kitest] Blue soltando: 10s=", ki_results.blue_decay_10s,
					" 70s=", ki_results.blue_decay_70s,
					" final=", ki_results.blue_decay_final)
				_ki_setup(0, 1000.0) # base, Ki 20, poder 62%
				ki_stage = 2
		2:
			test_input = _blank_input(); test_input.ki = true
			if player.power_pct() >= 1.249 or ki_t > 10.0:
				ki_results["base_pct"] = snappedf(player.power_pct(), 0.001)
				ki_results["base_ki"] = int(player.ki)
				ki_results["base_tempo"] = snappedf(ki_t, 0.1)
				ki_results["base_aura"] = _aura_on(player)
				print("[kitest] Base segurando: pct=", ki_results.base_pct,
					" ki=", ki_results.base_ki, " tempo=", ki_results.base_tempo,
					"s aura=", ki_results.base_aura)
				var dec = _ki_decay_sim()
				ki_results["base_decay_10s"] = snappedf(dec[0], 0.001)
				ki_results["base_decay_final"] = snappedf(dec[2], 0.001)
				print("[kitest] Base soltando: 10s=", ki_results.base_decay_10s,
					" final=", ki_results.base_decay_final)
				var ok = ki_results.blue_pct >= 1.249 and ki_results.base_pct >= 1.249 \
					and ki_results.blue_ki >= 99 and ki_results.base_ki >= 99 \
					and ki_results.blue_aura and ki_results.base_aura \
					and ki_results.blue_decay_10s < 1.25 and ki_results.blue_decay_10s > 1.15 \
					and absf(ki_results.blue_decay_final - 1.0) < 0.001 \
					and absf(ki_results.base_decay_final - 1.0) < 0.001
				print("[kitest] RESULTADOS ", ki_results, " OK=", ok)
				get_tree().quit(0 if ok else 1)

# Teste medido da morte do planeta: força a 2ª destruição e simula os
# 60s chamando o update real (acelerado), medindo explosões/rachaduras,
# escurecimento, explosão total sem respawn e tela de fim.
func _planettest_step(_delta: float) -> void:
	if player == null: return
	match planettest_stage:
		0:
			if planettest_t > 0.3:
				planet_stage = 1
				for f in fighters:
					f.dead = false; f.hp = f.max_hp; f.respawn_t = 0.0
				planet_pending_t = 0.01
				planettest_stage = 1
		1:
			if planet_stage == 2:
				planettest_start_t = planettest_t
				print("[planettest] doom comecou planet_t=", planet_t)
				planettest_stage = 2
		2:
			# acelera: 0,25s de jogo por frame chamando o update real
			for i in 15:
				if planet_stage != 2: break
				_update_planet(1.0/60.0)
			var elapsed = 60.0 - planet_t
			for mark in [10, 35, 58]:
				if elapsed >= mark and not planettest_blasts_at.has(mark):
					planettest_blasts_at[mark] = doom_blasts_total
					print("[planettest] t=", mark, "s explosoes=", doom_blasts_total,
						" rachaduras=", doom_cracks_total,
						" progresso=", snappedf(_doom_progress(), 0.01),
						" vivos=", fighters.filter(func(f): return not f.dead).size())
			if planet_stage >= 3:
				var all_dead = fighters.all(func(f): return f.dead and f.respawn_t > 900.0)
				print("[planettest] explosao total: stage=", planet_stage,
					" todos_mortos_sem_respawn=", all_dead,
					" explosoes_total=", doom_blasts_total,
					" rachaduras_total=", doom_cracks_total,
					" blasts_10_35_58=", planettest_blasts_at,
					" estado=", state, " painel_em=", snappedf(over_show_t, 0.1))
				planettest_stage = 3
				planettest_t = 0.0
		3:
			if planettest_t > 3.2:
				var ok = planet_stage >= 3 and state == "over" and over_panel.visible \
					and doom_blasts_total >= 45 and doom_cracks_total >= 40 \
					and fighters.all(func(f): return f.dead and f.respawn_t > 900.0)
				print("[planettest] RESULTADO OK=", ok, " painel_visivel=", over_panel.visible)
				get_tree().quit(0 if ok else 1)

func _coop_test_start() -> void:
	name_edit.text = "Host Teste" if coop_test == "host" else "Convidado"
	sel_color = 3 if coop_test == "host" else 4
	sel_hair = 1 if coop_test == "host" else 2
	preview.queue_redraw()
	if coop_test == "host":
		_on_create_room("TESTE")
	else:
		code_edit.text = "TESTE"
		_on_join_room()

func _coop_test_step(delta: float) -> void:
	coop_test_t += delta
	if coop_test == "host":
		# começa quando o convidado entrar no lobby
		if state == "lobby" and lobby_players.size() >= 2 and not coop_test_logged:
			coop_test_logged = true
			print("[coop] host: convidado entrou no lobby: ",
				lobby_players[1].name, " — começando")
			_host_start_game()
			# empodera o convidado p/ ele poder transformar no teste
			for f in fighters:
				if f.id == 2:
					f.bp_base = 26000.0; f.bp_cur = 26000.0; f.check_unlock()
			player.pos = Vector2(2200, 1700)
		if state == "play" and coop_test_t > 14.0:
			var guest_f: Fighter = null
			for f in fighters:
				if f.id == 2: guest_f = f
			if guest_f != null:
				print("[coop] host vê convidado: pos=", guest_f.pos,
					" form=", guest_f.form, " nome=", guest_f.pname)
				if guest_f.form >= 1:
					print("[coop] host OK")
					get_tree().quit(0)
				elif coop_test_t > 30.0:
					print("[coop] host FALHOU: convidado não transformou")
					get_tree().quit(1)
		if coop_test_t > 45.0:
			print("[coop] host TIMEOUT state=", state)
			get_tree().quit(1)
	else:
		if state == "play" and player != null:
			# anda pra direita e transforma (input real, igual ao jogador)
			var inp = _blank_input()
			inp.move = Vector2(1, 0.2).normalized()
			inp.run = true
			if coop_test_t > 4.0 and player.form < 1:
				inp.trans = fmod(coop_test_t, 0.8) < 0.4
			test_input = inp
			if player.form >= 1 and not coop_test_logged:
				coop_test_logged = true
				print("[coop] convidado transformou (form=", player.form,
					"), pos=", player.pos, " nome=", player.pname)
			if player.form >= 1 and coop_test_t > 10.0:
				print("[coop] convidado OK")
				get_tree().quit(0)
		if coop_test_t > 45.0:
			print("[coop] convidado TIMEOUT state=", state)
			get_tree().quit(1)

# Mede a mira pesada do poder disparado: graus girados no 1o segundo
# segurando direção perpendicular (fraco x máximo Blue) — régua do HTML:
# fraco ~24 graus, máximo em forma alta ~8 graus.
func _beamtest_setup(form: int, bp: float, charge: float) -> void:
	for i in range(1, 4):
		fighters[i].dead = true; fighters[i].respawn_t = 999.0
		fighters[i].pos = Vector2(300, 300)
	if player.beam != null: _end_beam(player)
	player.dead = false; player.flying = false; player.z = 0.0
	player.crash_t = 0.0; player.down_t = 0.0; player.stun_t = 0.0
	player.cine_t = 0.0; player.trans_t = 0.0; player.guarding = false
	player.form = form; player.bp_base = bp; player.bp_cur = bp
	player.check_unlock(); player.sync_max_hp(false)
	player.hp = player.max_hp; player.ki = 100.0
	player.pos = Vector2(2400, 1700); player.face = Vector2(1, 0)
	_fire_beam(player, charge)
	player.beam.t_left = 30.0
	beam_a0 = player.beam.angle
	var inp = _blank_input()
	inp.move = Vector2(0, -1) # perpendicular: tenta girar 90 graus
	test_input = inp

func _beamtest_step(_delta: float) -> void:
	if player != null:
		player.ki = 100.0
		if player.beam != null: player.beam.t_left = 30.0
	if beam_stage == 0 and beam_t > 0.5:
		beam_stage = 1; beam_t = 0.0
		_beamtest_setup(0, 1000.0, 0.08)
		print("[beamtest] feixe FRACO (base, carga 0.08), girando p/ norte")
	elif beam_stage == 1 and beam_t >= 1.0:
		beam_results["fraco"] = absf(rad_to_deg(angle_difference(beam_a0, player.beam.angle)))
		print("[beamtest] fraco: ", snappedf(beam_results.fraco, 0.1),
			" graus no 1o segundo (HTML ~24)")
		beam_stage = 2; beam_t = 0.0
		_beamtest_setup(7, 8000.0, 1.0)
		print("[beamtest] feixe MAXIMO Blue (carga 1.0), girando p/ norte")
	elif beam_stage == 2 and beam_t >= 1.0:
		beam_results["blue"] = absf(rad_to_deg(angle_difference(beam_a0, player.beam.angle)))
		var ok = beam_results.fraco > 12.0 and beam_results.fraco < 30.0 \
			and beam_results.blue > 3.0 and beam_results.blue < 14.0 \
			and beam_results.blue < beam_results.fraco * 0.55
		print("[beamtest] blue maximo: ", snappedf(beam_results.blue, 0.1),
			" graus no 1o segundo (HTML ~8) ", "OK" if ok else "FALHOU")
		get_tree().quit(0 if ok else 1)

func _boomtest_step(_delta: float) -> void:
	if boom_stage == 0 and boom_t > 0.5:
		boom_stage = 1
		player.pos = Vector2(D.WORLD.x - 700.0, 1600)
		player.face = Vector2(1, 0)
		_launch_body(player, Vector2(2400, 0), 2.2, 1.6)
		print("[boomtest] arremesso FORTE contra a montanha")
	elif boom_stage == 1 and boom_t > 1.6:
		print("[boomtest] forte: boom_count=", boom_count,
			" cine_count=", cine_count, " cine_ativa=", cine != null,
			" hud_oculto=", not hud.visible, " (esperado 1/1/true/true)")
		boom_stage = 2
	elif boom_stage == 2 and boom_t > 4.6:
		print("[boomtest] pos-cine: cine=", cine, " cine_done=", cine_done,
			" hud_visivel=", hud.visible, " (esperado null/1/true)")
		boom_stage = 3
		player.dead = false; player.hp = player.max_hp
		player.cine_t = 0.0; player.down_t = 0.0; player.stun_t = 0.0
		player.pos = Vector2(D.WORLD.x - 700.0, 1600)
		player.boom_at = -99.0
		_launch_body(player, Vector2(620, 0), 0.7, 1.2)
		print("[boomtest] arremesso FRACO contra a montanha")
	elif boom_stage == 3 and boom_t > 7.2:
		var ok = boom_count == 1 and cine_count == 1 and cine_done == 1 and cine == null
		print("[boomtest] fraco: boom_count=", boom_count,
			" cine_count=", cine_count, " (esperado 1/1) ",
			"OK" if ok else "FALHOU")
		get_tree().quit(0 if ok else 1)

func _shot_stage() -> void:
	match shot_name:
		"menu":
			pass
		"cabelo1", "cabelo2":
			name_edit.text = "Joao"
			# troca o cabelo pelo caminho real dos botões ◀ ▶
			for i in (4 if shot_name == "cabelo1" else 8): _on_hair(1)
		"lobby":
			name_edit.text = "Joao"
			_on_create_room("K7X2P")
			lobby_players.append({"session": "demo", "name": "Amigo", "color": 4, "hair": 2})
			_update_lobby_ui("Passe o código pro seu amigo entrar!")
		"hud", "beam", "clash", "intense", "water", "knockback", "explosao1", "explosao2", "explosao3", "cabelos", "transformacao", "montanhas", "boom", "cinematica1", "cinematica2", "cinematica3", "rastro", "formas-grade", "poses", "estilos", "rastro-agua":
			name_edit.text = "Joao"
			_start_solo()
			player.bp_base = 9000.0; player.bp_cur = 9000.0; player.check_unlock()
			player.form = 8; player.sync_max_hp(false); player.hp = player.max_hp; player.ki = 92.0
			player.pos = Vector2(2240, 1680)
			player.face = Vector2(1, 0.15).normalized()
			fighters[1].pos = Vector2(2780, 1740)
			fighters[1].face = Vector2(-1, 0)
			fighters[2].pos = Vector2(1980, 1980)
			fighters[3].pos = Vector2(2520, 2060)
			for i in range(1, 4):
				fighters[i].form = 8
				fighters[i].bp_base = 9000.0; fighters[i].bp_cur = 9000.0
				fighters[i].check_unlock(); fighters[i].sync_max_hp(false)
				fighters[i].hp = fighters[i].max_hp; fighters[i].ki = 100.0
			if shot_name == "beam":
				player.pos = Vector2(2050, 1700)
				player.face = Vector2(1, 0.06).normalized()
				_fire_beam(player, 0.8)
				player.beam.len = 800.0
				fighters[1].pos = Vector2(3350, 1830)
				fighters[2].pos = Vector2(2400, 2050)
			elif shot_name == "clash":
				player.pos = Vector2(2050, 1700); fighters[1].pos = Vector2(2900, 1700)
				player.face = Vector2(1, 0); fighters[1].face = Vector2(-1, 0)
				_fire_beam(player, 0.9); player.beam.len = 430.0
				_fire_beam(fighters[1], 0.9); fighters[1].beam.len = 430.0
			elif shot_name == "intense":
				player.pos = Vector2(2380, 1700); fighters[1].pos = Vector2(2450, 1700)
				player.face = Vector2(1, 0); fighters[1].face = Vector2(-1, 0)
				player.ki = 100.0; fighters[1].ki = 100.0
				vanish_cd = 0.0
				player.punch_chain_id = fighters[1].id; player.punch_chain_n = 3
				player.punch_chain_at = time
				_maybe_start_vanish(player, fighters[1])
			elif shot_name == "knockback":
				player.pos = Vector2(1900, 1700)
				player.face = Vector2(1, 0)
				fighters[1].pos = Vector2(2050, 1700)
				fighters[1].face = Vector2(-1, 0)
				fighters[2].pos = Vector2(1500, 2100)
				fighters[3].pos = Vector2(2600, 2150)
				player.punch_anim_t = 0.25
				_launch_body(fighters[1], Vector2(1950, 40), 1.9, 1.7)
			elif shot_name.begins_with("explosao"):
				var target_t = {"explosao1": 10.0, "explosao2": 35.0, "explosao3": 58.0}[shot_name]
				planet_stage = 1
				_apply_lava_stage()
				_start_doom()
				player.pos = Vector2(2400, 1750); player.face = Vector2(1, 0.1).normalized()
				fighters[1].pos = Vector2(2750, 1650); fighters[1].face = Vector2(-1, 0)
				fighters[2].pos = Vector2(2100, 2050)
				fighters[3].pos = Vector2(2650, 2050)
				cam.position = player.pos
				# avança a sequência pelo update real até o momento da foto
				var steps = int(target_t * 20.0)
				for i in steps:
					_update_planet(0.05)
					_update_explosions(0.05)
					_update_particles(0.05)
				# garante explosões visíveis no quadro
				_spawn_doom_blast_visual(player.pos + Vector2(330, -120), 150.0 + target_t * 2.2)
				_spawn_doom_blast_visual(player.pos + Vector2(-420, 90), 120.0 + target_t * 1.8)
				_spawn_doom_blast_visual(player.pos + Vector2(80, 260), 100.0 + target_t * 1.5)
				for i in 14:
					_update_explosions(1.0/60.0)
					_update_particles(1.0/60.0)
				print("[shot] ", shot_name, " planet_t=", planet_t,
					" explosoes=", doom_blasts_total, " rachaduras=", doom_cracks_total)
			elif shot_name == "cabelos":
				# base, SSJ1, SSJ3, SSJ4 parados (frente) + voando (lado) embaixo
				var forms = [0, 2, 4, 5]
				for i in 4:
					var f = fighters[i]
					f.form = forms[i]; f.unlocked = forms[i]
					f.bp_base = 26000.0; f.bp_cur = 26000.0; f.check_unlock()
					f.sync_max_hp(false); f.hp = f.max_hp; f.ki = 100.0
					f.hair_style = 0; f.beam_color = i
					f.pos = Vector2(1980 + i * 230, 1560)
					f.face = Vector2(0, 1); f.flying = false; f.z = 0.0
					f.pname = D.FORM_SHORT[forms[i]]
				cam.position = Vector2(2325, 1820); cam.zoom = Vector2(0.85, 0.85)
				props = props.filter(func(pr): return absf(pr.pos.x - 2325) > 620 or absf(pr.pos.y - 1820) > 480)
				hud.visible = false
				for f in fighters: f.vanish = true # congela p/ foto (desenho normal)
			elif shot_name == "water":
				player.pos = Vector2(1900, 400)
				player.face = Vector2(1, 0.02).normalized()
				cam.position = Vector2(2380, 450)
				fighters[1].pos = Vector2(2900, 420)
				_fire_beam(player, 0.55)
				player.beam.len = 1000.0
				# bot voando baixo sobre o lago, partindo a água
				fighters[2].pos = Vector2(2140, 545)
				fighters[2].face = Vector2(1, 0)
				fighters[2].flying = true; fighters[2].z = 1.0
				fighters[2].speed_cur = 640.0; fighters[2].moving = true
				for i in 10:
					_disturb_water(Vector2(2080 + i * 88, 404 + sin(i * 2.0) * 14),
						1.55, 0.0)
				for i in 6:
					_disturb_water(Vector2(1980 + i * 80, 528 + sin(i * 1.7) * 10),
						1.25, 0.0)
			elif shot_name == "montanhas":
				player.pos = Vector2(430, 430)
				player.face = Vector2(-0.6, -0.6).normalized()
				fighters[1].pos = Vector2(760, 560)
				cam.position = Vector2(330, 330)
			elif shot_name == "boom" or shot_name.begins_with("cinematica"):
				if cine_form_override >= 0:
					player.form = cine_form_override
					player.bp_base = 26000.0; player.bp_cur = 26000.0
					player.check_unlock(); player.sync_max_hp(false)
					player.hp = player.max_hp; player.ki = 100.0
				player.pos = Vector2(D.WORLD.x - 520.0, 1600)
				player.face = Vector2(1, 0)
				fighters[1].pos = Vector2(D.WORLD.x - 980.0, 1450)
				cam.position = Vector2(D.WORLD.x - 420.0, 1600)
				_launch_body(player, Vector2(2600, -60), 2.4, 1.7)
			elif shot_name == "rastro":
				# poder máximo Blue sobre a grama: sulco escavado atrás
				player.form = 7; player.bp_base = 8000.0; player.bp_cur = 8000.0
				player.check_unlock(); player.sync_max_hp(false)
				player.hp = player.max_hp; player.ki = 100.0
				player.pos = Vector2(1550, 1700)
				player.face = Vector2(1, 0)
				fighters[1].pos = Vector2(4200, 600)
				fighters[2].pos = Vector2(500, 2700)
				fighters[3].pos = Vector2(4200, 2700)
				cam.position = player.pos
				_fire_beam(player, 1.0)
	
			elif shot_name == "formas-grade" or shot_name == "poses" or shot_name == "estilos":
				# varredura de cabelos: grade de formas/poses/estilos congelada
				hud.visible = false
				props = props.filter(func(pr): return pr.pos.y < 700 or pr.pos.y > 2500)
				decals.clear()
				for f in fighters: f.pos = Vector2(300, 300); f.vanish = true
				var mk = func(nm: String, form: int, hair: int, pos: Vector2,
						face: Vector2, flying: bool) -> Fighter:
					var f = _spawn(nm, true, 26000.0, 0, hair, pos)
					f.form = form; f.unlocked = form; f.check_unlock()
					f.sync_max_hp(false); f.hp = f.max_hp; f.ki = 100.0
					f.face = face; f.flying = flying; f.z = 1.0 if flying else 0.0
					f.vanish = true
					return f
				if shot_name == "formas-grade":
					for form in 12:
						var x = 1000.0 + form * 255.0
						mk.call(D.FORM_SHORT[form], form, 0, Vector2(x, 1280), Vector2(0, 1), false)
						mk.call(D.FORM_SHORT[form], form, 0, Vector2(x, 1620), Vector2(1, 0), true)
						mk.call(D.FORM_SHORT[form], form, 0, Vector2(x, 1960), Vector2(0, -1), false)
					cam.position = Vector2(2400, 1620); cam.zoom = Vector2(0.31, 0.31)
				elif shot_name == "estilos":
					for st in 9:
						var x = 1300.0 + st * 275.0
						mk.call(D.HAIR_STYLES[st][0], 2, st, Vector2(x, 1300), Vector2(0, 1), false)
						mk.call(D.HAIR_STYLES[st][0], 2, st, Vector2(x, 1640), Vector2(1, 0), true)
						mk.call(D.HAIR_STYLES[st][0], 4, st, Vector2(x, 1980), Vector2(0, 1), false)
					cam.position = Vector2(2400, 1640); cam.zoom = Vector2(0.31, 0.31)
				else: # poses: SSJ3, SSJ4, Ultra Ego em 10 poses
					var pose_names = ["parado", "costas", "correndo", "voando", "soco",
						"poder", "defesa", "ki", "caido", "queda"]
					var rows = [4, 5, 11]
					for r in 3:
						for c in 10:
							var x = 1150.0 + c * 275.0
							var y = 1250.0 + r * 360.0
							var f = mk.call(pose_names[c], rows[r], 0,
								Vector2(x, y), Vector2(0, 1), false)
							match c:
								1: f.face = Vector2(0, -1)
								2: f.face = Vector2(1, 0); f.moving = true; f.run = true; f.walk_phase = 2.0
								3: f.face = Vector2(1, 0); f.flying = true; f.z = 1.0; f.moving = true; f.run = true
								4: f.face = Vector2(1, 0); f.punch_anim_t = 0.2
								5: f.face = Vector2(1, 0); f.beam_charge = 0.6
								6: f.face = Vector2(1, 0); f.guarding = true
								7: f.charging_ki = true
								8: f.down_t = 1.0
								9: f.crash_t = 0.8; f.crash_dur = 1.7; f.hurt_pose_t = 0.5; f.knock = Vector2(900, 0)
					cam.position = Vector2(2380, 1610); cam.zoom = Vector2(0.31, 0.31)
			elif shot_name == "rastro-agua":
				# feixe máximo cruzando o lago: sulco submerso sob a água
				player.form = 7; player.bp_base = 8000.0; player.bp_cur = 8000.0
				player.check_unlock(); player.sync_max_hp(false)
				player.hp = player.max_hp; player.ki = 100.0
				player.pos = Vector2(1650, 430)
				player.face = Vector2(1, 0)
				fighters[1].pos = Vector2(4200, 600)
				fighters[2].pos = Vector2(500, 2700)
				fighters[3].pos = Vector2(4200, 2700)
				cam.position = Vector2(2350, 450)
				_fire_beam(player, 1.0)
			elif shot_name == "transformacao":
				# primeira transformação SSJ1 no auge do espetáculo
				player.bp_base = 4000.0; player.bp_cur = 4000.0
				player.check_unlock()
				player.form = 1; player.seen_forms = {1: true}
				player.sync_max_hp(false); player.hp = player.max_hp
				player.pos = Vector2(2400, 1750)
				player.face = Vector2(0, 1)
				fighters[1].pos = Vector2(2750, 1650)
				fighters[2].pos = Vector2(2080, 1980)
				fighters[3].pos = Vector2(2680, 2050)
				cam.position = player.pos
				_start_transform(player, 2)

func _shot_step(delta: float) -> void:
	if shot_name == "cabelos":
		cam.position = Vector2(2325, 1840); cam.zoom = Vector2(0.78, 0.78)
	if shot_name == "cabelos" and shot_t > 0.1 and fighters.size() == 4:
		var forms2 = [0, 2, 4, 5]
		for i in 4:
			var f = _spawn(D.FORM_SHORT[forms2[i]] + " voando", true, 26000.0, i, 0,
				Vector2(1980 + i * 230, 1840))
			f.form = forms2[i]; f.unlocked = forms2[i]; f.check_unlock()
			f.sync_max_hp(false); f.hp = f.max_hp; f.ki = 100.0
			f.face = Vector2(1, 0); f.flying = true; f.z = 1.0; f.moving = false; f.run = false
			f.vanish = true
		for i in 4:
			var f2 = _spawn(D.FORM_SHORT[forms2[i]] + " costas", true, 26000.0, i, 0,
				Vector2(1980 + i * 230, 2120))
			f2.form = forms2[i]; f2.unlocked = forms2[i]; f2.check_unlock()
			f2.sync_max_hp(false); f2.hp = f2.max_hp; f2.ki = 100.0
			f2.face = Vector2(0, -1); f2.flying = false; f2.z = 0.0
			f2.vanish = true

	if shot_name in ["formas-grade", "poses", "estilos"]:
		cam.zoom = Vector2(0.31, 0.31)
	if shot_name == "rastro-agua" and player != null:
		test_input = _blank_input(); test_input.beam = true
		player.ki = 100.0
		if player.beam != null and shot_t > 1.5:
			_end_beam(player)
		cam.position = Vector2(2350, 450)
	if shot_name == "clash" and shot_t > 0.4 and player != null:
		# segura PODER dos dois lados p/ o choque durar na foto
		test_input = _blank_input(); test_input.beam = true
		player.ki = 100.0; fighters[1].ki = 100.0
	if shot_name == "intense" and player != null:
		test_input = _blank_input(); test_input.punch = true
		if vanish != null:
			fighters[1].ki = 100.0; player.ki = 100.0
			vanish.step_t = 99.0; vanish.hide_t = 99.0
			player.vanish_hidden = false; fighters[1].vanish_hidden = false
			player.punch_anim_t = 0.2; fighters[1].punch_anim_t = 0.2
	if shot_name == "rastro" and player != null:
		test_input = _blank_input(); test_input.beam = true
		player.ki = 100.0
		if player.beam != null and shot_t > 1.35:
			_end_beam(player) # feixe acaba: foto mostra o sulco escavado
		cam.position = Vector2(2050, 1720)
	if shot_name == "beam" and player != null and player.beam != null:
		test_input = _blank_input(); test_input.beam = true
		player.beam.t_left = 3.0; player.ki = 100.0
	if shot_name == "water" and player != null and player.beam != null:
		test_input = _blank_input(); test_input.beam = true
		player.beam.t_left = 3.0; player.ki = 100.0
		fighters[2].pos.x += delta * 300.0
		fighters[2].speed_cur = 640.0
	if shot_name == "boom" and boom_fx != null:
		boom_fx.t = 0.42 # segura no auge p/ foto
		cam.position = Vector2(D.WORLD.x - 420.0, 1600)
	if shot_name.begins_with("cinematica") and cine != null:
		# segura a cinemática no momento da foto: 1=voando de costas,
		# 2=impacto/rachaduras/BOOMMM, 3=caído no buraco da pedra
		cine.t = {"cinematica1": 0.68, "cinematica2": 1.62,
			"cinematica3": 2.62}[shot_name]
		cine.boomed = true
		if cine_view != null: cine_view.queue_redraw()
	if shot_name == "montanhas":
		cam.position = Vector2(330, 330)
	if shot_name == "transformacao" and player != null:
		# segura a sequência perto do pico p/ foto (raios/pedras/escuro)
		player.trans_t = player.trans_dur * 0.12
		cam.position = player.pos
	if shot_name == "knockback" and player != null:
		player.pos = fighters[1].pos + Vector2(-760, 30)
		cam.position = fighters[1].pos + Vector2(180, 0) # vítima + rastro no quadro
		player.punch_anim_t = 0.25
	if shot_name == "knockback" and shot_t > 0.62:
		var img2 = get_viewport().get_texture().get_image()
		img2.save_png("user://shot-knockback.png")
		print("[shot] salvo knockback ", img2.get_size())
		get_tree().quit(0)
		return
	if shot_t > (0.35 if shot_name.begins_with("explosao") else 0.8 if shot_name == "cabelos" else 2.1 if shot_name == "rastro" else 2.3 if shot_name == "rastro-agua" else 1.6):
		var img = get_viewport().get_texture().get_image()
		var path = "user://shot-%s.png" % shot_name
		img.save_png(path)
		print("[shot] salvo em ", ProjectSettings.globalize_path(path), " ", img.get_size())
		get_tree().quit(0)
