extends Control
## Visão pintada da aldeia — mesma composição do cliente web
## (drawVillageArt): base estágio 1 + recortes com borda suave da
## pintura do estágio de cada prédio + muralha + atlas pintados
## (academia/esconderijo/mercado/hospital/monumento) + andaime na obra.
## Arte extraída dos data URI do index.html (assets/*.png).

const VREG := {
	"main": [37, 13, 26, 40], "barracks": [18, 3, 25, 29],
	"iron": [56, 6, 41, 34], "wood": [74, 35, 25, 32],
	"clay": [13, 33, 26, 30], "farm": [2, 44, 23, 29],
	"warehouse": [57, 51, 30, 36],
}
const BPOS := {
	"main": [50, 38], "monument": [63, 61], "barracks": [30, 20],
	"wood": [85, 55], "clay": [27, 52], "iron": [87, 28],
	"farm": [16, 63], "warehouse": [72, 68], "wall": [42, 88],
	"academia": [38, 74], "hideout": [57, 81], "hospital": [20, 82],
	"market": [68, 84],
}

var levels: Dictionary = {}
var build_q: Array = []
var _stages: Array[Texture2D] = []
var _atlas := {}
var _andaime: Texture2D
var _feather_cache := {}

func _init() -> void:
	custom_minimum_size = Vector2(0, 430)
	mouse_filter = MOUSE_FILTER_IGNORE
	for i in 4:
		_stages.append(load("res://assets/village_stage%d.png" % i))
	for n in ["hospital", "academia", "mercado", "esconderijo", "monumento"]:
		_atlas[n] = load("res://assets/%s.png" % n)
	_andaime = load("res://assets/andaime.png")

func set_village(p_levels: Dictionary, p_build_q: Array) -> void:
	levels = p_levels
	build_q = p_build_q
	queue_redraw()

static func v_stage(key: String, lvl: int) -> int:
	if key == "wall":
		return 0 if lvl <= 0 else 1 if lvl <= 5 else 2 if lvl <= 14 else 3
	return 0 if lvl <= 1 else 1 if lvl <= 9 else 2 if lvl <= 19 else 3

## Recorte com alpha esmaecido nas bordas (equivale ao blur+destination-in
## do canvas web). Cacheado por estágio+região+flip.
func _feathered(stage: int, r: Array, wall: bool, flip: bool) -> Texture2D:
	var key := "%d|%s|%s|%s" % [stage, str(r), wall, flip]
	if _feather_cache.has(key):
		return _feather_cache[key]
	var img := _stages[stage].get_image()
	var iw := img.get_width()
	var ih := img.get_height()
	var sx := 0 if flip else int(r[0] / 100.0 * iw)
	var rect := Rect2i(sx, int(r[1] / 100.0 * ih),
		int(r[2] / 100.0 * iw), int(r[3] / 100.0 * ih))
	var crop := img.get_region(rect)
	if flip:
		crop.flip_x()
	crop.convert(Image.FORMAT_RGBA8)
	var w := crop.get_width()
	var h := crop.get_height()
	# margem de esmaecimento ~10px na escala 1000x625 do web
	var fx := 0.0 if wall else w * 0.06
	var fy := 0.0 if wall else h * 0.06
	for y in h:
		var ay := 1.0
		if fy > 0.0:
			ay = clampf(minf(y, h - 1 - y) / fy, 0.0, 1.0)
		for x in w:
			var ax := 1.0
			if fx > 0.0:
				ax = clampf(minf(x, w - 1 - x) / fx, 0.0, 1.0)
			var a := minf(ax, ay)
			if a < 1.0:
				var c := crop.get_pixel(x, y)
				c.a *= a * a * (3.0 - 2.0 * a)
				crop.set_pixel(x, y, c)
	var tex := ImageTexture.create_from_image(crop)
	_feather_cache[key] = tex
	return tex

func _region(stage: int, r: Array, wall: bool = false,
		flip: bool = false) -> void:
	var tex := _feathered(stage, r, wall, flip)
	draw_texture_rect(tex, Rect2(r[0] / 100.0 * size.x,
		r[1] / 100.0 * size.y, r[2] / 100.0 * size.x,
		r[3] / 100.0 * size.y), false)

func _atlas_building(name: String, st: int, widths: Array,
		cx_pct: float, base_y_pct: float, cells: int = 4) -> void:
	var tex: Texture2D = _atlas[name]
	var cell_w := tex.get_width() / float(cells)
	var w := float(widths[st]) * size.x / 1000.0
	var h := w * tex.get_height() / cell_w
	var cx := cx_pct / 100.0 * size.x
	var base_y := base_y_pct * size.y
	# sombra elíptica
	var pts := PackedVector2Array()
	for i in 24:
		var a := TAU * i / 24.0
		pts.append(Vector2(cx + cos(a) * w * 0.42,
			base_y - 4 + sin(a) * w * 0.10))
	draw_colored_polygon(pts, Color(0, 0, 0, 0.30))
	draw_texture_rect_region(tex,
		Rect2(cx - w / 2, base_y - h, w, h),
		Rect2(st * cell_w, 0, cell_w, tex.get_height()))

func _draw() -> void:
	if size.x < 10 or _stages.is_empty():
		return
	# proporção da pintura 1000x625 dentro da largura disponível
	draw_texture_rect(_stages[1], Rect2(Vector2.ZERO, size), false)
	var ws := v_stage("wall", int(levels.get("wall", 0)))
	_region(ws, [0, 0, 100, 16], true)
	for k in ["farm", "clay", "barracks", "iron", "wood", "warehouse",
			"main"]:
		_region(v_stage(k, int(levels.get(k, 0))), VREG[k])
	_region(ws, [0, 0, 11, 100], true)
	_region(ws, [0, 72, 100, 28], true)
	_region(ws, [89, 0, 11, 100], true, ws >= 2)
	var lvl := int(levels.get("academia", 0))
	if lvl > 0:
		_atlas_building("academia",
			0 if lvl <= 4 else 1 if lvl <= 9 else 2 if lvl <= 14 else 3,
			[140, 175, 212, 248], BPOS["academia"][0] + 1, 0.885)
	lvl = int(levels.get("hideout", 0))
	if lvl > 0:
		_atlas_building("esconderijo",
			0 if lvl <= 2 else 1 if lvl <= 5 else 2 if lvl <= 8 else 3,
			[104, 134, 164, 194], BPOS["hideout"][0] - 1, 0.895)
	lvl = int(levels.get("market", 0))
	if lvl > 0:
		_atlas_building("mercado",
			0 if lvl <= 5 else 1 if lvl <= 12 else 2 if lvl <= 19 else 3,
			[128, 168, 208, 248], BPOS["market"][0] + 3, 0.96)
	lvl = int(levels.get("hospital", 0))
	if lvl > 0:
		_atlas_building("hospital",
			0 if lvl <= 4 else 1 if lvl <= 9 else 2 if lvl <= 14 else 3,
			[126, 152, 184, 214], BPOS["hospital"][0] + 1, 0.905)
	_atlas_building("monumento", 1 if int(levels.get("monument", 0)) >= 1
		else 0, [168, 168], BPOS["monument"][0], 0.665, 2)
	# andaime na obra em andamento (primeiro da fila)
	if not build_q.is_empty():
		var q: Dictionary = build_q[0]
		var b := str(q.get("b", ""))
		if BPOS.has(b):
			var x: float = BPOS[b][0] / 100.0 * size.x
			var y: float = BPOS[b][1] / 100.0 * size.y
			var sw := (240.0 if b == "main" else 280.0 if b == "wall"
				else 170.0 if b == "monument" else 200.0) * size.x / 1000.0
			var sh := sw * 0.55
			draw_texture_rect(_andaime,
				Rect2(x - sw / 2, y - sh + 46 * size.y / 625.0, sw, sh),
				false)
