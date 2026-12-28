extends Control
## Império Shinobi — app Android (cliente do mesmo mundo do jogo web).
## Telas: login/criar conta com convite → aldeia (recursos, prédios, filas,
## tropas) → mapa → marchas/incoming → relatórios. Tudo via RPC do Supabase;
## o servidor valida custo/requisito/tempo — aqui só exibimos e enviamos.
## A cada get_state, agenda as notificações locais (ver notifications.gd).
##
## Modo demonstração (só para screenshots/teste visual, dados fictícios,
## nenhuma chamada ao servidor): godot --path . -- --demo=village
## (--demo=login|village|map|marches; --shot=/caminho.png salva e sai.)

const PARCHMENT := Color(0.969, 0.929, 0.796)
const PARCHMENT_DARK := Color(0.914, 0.851, 0.729)
const BROWN := Color(0.478, 0.322, 0.188)
const BROWN_DARK := Color(0.329, 0.216, 0.110)
const INK := Color(0.180, 0.125, 0.063)
const GREY := Color(0.467, 0.427, 0.333)
const RED := Color(0.667, 0.0, 0.0)
const GREEN := Color(0.153, 0.388, 0.165)

const BUILDING_ORDER := ["main", "barracks", "wood", "clay", "iron", "farm",
	"warehouse", "wall", "market", "hideout", "hospital", "academia",
	"monument"]

var state: Dictionary = {}
var active_village_id := 0
var current_tab := "village"
var map_cx := 500
var map_cy := 500
var map_data: Dictionary = {}
var demo_mode := ""
var busy := false

var root_box: VBoxContainer
var toast_label: Label
var countdown_labels: Array[Label] = []

const GAME_URL := "https://jfcbxp.github.io/mini-sayans/imperio-shinobi/"

func _ready() -> void:
	# Rota híbrida (paridade total, decisão 2026-12-27): no Android o
	# app abre o PRÓPRIO cliente web em WebView retrato — tudo que tem
	# no web tem no app, igual (aldeia pintada, mapa, relatórios com
	# preview de batalha, clã, mercado, Hokage). A camada nativa agenda
	# as notificações locais a partir do estado da página.
	# As telas nativas abaixo ficam só para demo/screenshot no desktop.
	if OS.get_name() == "Android" \
			and Engine.has_singleton("ShinobiNotifications"):
		_build_shell()
		var title := _label("Império Shinobi", 52, BROWN_DARK)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		root_box.add_child(title)
		var sub := _label("Carregando o mundo…", 28, GREY)
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		root_box.add_child(sub)
		Notif.request_permission()
		Engine.get_singleton("ShinobiNotifications").call(
			"openGame", GAME_URL)
		return
	_build_shell()
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--demo="):
			demo_mode = a.trim_prefix("--demo=")
		if a.begins_with("--shot="):
			_take_screenshot(a.trim_prefix("--shot="))
	var tick := Timer.new()
	tick.wait_time = 1.0
	tick.timeout.connect(_on_tick)
	add_child(tick)
	tick.start()
	var refresh := Timer.new()
	refresh.wait_time = 30.0
	refresh.timeout.connect(func() -> void:
		if demo_mode == "" and Api.is_logged_in() and not state.is_empty():
			refresh_state())
	add_child(refresh)
	refresh.start()
	if demo_mode != "":
		_enter_demo()
	elif Api.is_logged_in():
		refresh_state()
	else:
		show_login()

func _take_screenshot(path: String) -> void:
	await get_tree().create_timer(1.2).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	get_tree().quit()

# ------------------------------------------------------------------ shell
func _build_shell() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.910, 0.847, 0.659)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	add_child(margin)
	root_box = VBoxContainer.new()
	root_box.add_theme_constant_override("separation", 10)
	margin.add_child(root_box)
	toast_label = _label("", 26, RED)
	toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	toast_label.visible = false

func _clear() -> void:
	countdown_labels.clear()
	for c in root_box.get_children():
		root_box.remove_child(c)
		c.queue_free()
	if toast_label.get_parent():
		toast_label.get_parent().remove_child(toast_label)
	toast_label.visible = false

func toast(msg: String, is_error: bool = true) -> void:
	toast_label.text = msg
	toast_label.add_theme_color_override("font_color",
		RED if is_error else GREEN)
	toast_label.visible = msg != ""
	if toast_label.get_parent() == null and root_box.get_child_count() > 0:
		root_box.add_child(toast_label)

func _label(text: String, size: int = 28, color: Color = INK) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

func _button(text: String, min_h: int = 64) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size.y = min_h
	b.add_theme_font_size_override("font_size", 27)
	b.add_theme_color_override("font_color", PARCHMENT)
	b.add_theme_color_override("font_hover_color", PARCHMENT)
	b.add_theme_color_override("font_pressed_color", PARCHMENT)
	b.add_theme_color_override("font_disabled_color", Color(0.8, 0.75, 0.65))
	var normal := StyleBoxFlat.new()
	normal.bg_color = BROWN
	normal.border_color = BROWN_DARK
	normal.set_border_width_all(2)
	normal.set_corner_radius_all(6)
	normal.content_margin_left = 16
	normal.content_margin_right = 16
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = BROWN_DARK
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.62, 0.55, 0.44)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", normal)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("disabled", disabled)
	return b

func _panel(title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PARCHMENT
	style.border_color = Color(0.541, 0.416, 0.231)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	panel.add_theme_stylebox_override("panel", style)
	root_box.add_child(panel)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 0)
	panel.add_child(outer)
	if title != "":
		var head := PanelContainer.new()
		var hs := StyleBoxFlat.new()
		hs.bg_color = BROWN_DARK
		hs.content_margin_left = 14
		hs.content_margin_right = 14
		hs.content_margin_top = 8
		hs.content_margin_bottom = 8
		head.add_theme_stylebox_override("panel", hs)
		var hl := _label(title, 27, PARCHMENT)
		head.add_child(hl)
		outer.add_child(head)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 14)
	m.add_child(body)
	outer.add_child(m)
	return body

func _scroll() -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root_box.add_child(sc)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 10)
	sc.add_child(box)
	return box

func _make_input(placeholder: String, secret: bool = false) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.secret = secret
	e.custom_minimum_size.y = 68
	e.add_theme_font_size_override("font_size", 29)
	e.add_theme_color_override("font_color", INK)
	e.add_theme_color_override("font_placeholder_color", GREY)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(1, 0.99, 0.94)
	style.border_color = Color(0.541, 0.416, 0.231)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 14
	style.content_margin_right = 14
	e.add_theme_stylebox_override("normal", style)
	e.add_theme_stylebox_override("focus", style)
	return e

func _row(parent: Container, texts: Array, sizes: Array = []) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	parent.add_child(h)
	for i in texts.size():
		var l := _label(str(texts[i]),
			int(sizes[i]) if i < sizes.size() else 27)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(l)
	return h

func _countdown_label(end_ms: int, prefix: String = "") -> Label:
	var l := _label("", 26, GREY)
	l.set_meta("end_ms", end_ms)
	l.set_meta("prefix", prefix)
	countdown_labels.append(l)
	_update_countdown(l)
	return l

func _update_countdown(l: Label) -> void:
	var end_ms := int(l.get_meta("end_ms"))
	var secs := int((end_ms - Api.now_ms()) / 1000)
	l.text = str(l.get_meta("prefix")) + (
		"pronto!" if secs <= 0 else format_dur(secs))

func _on_tick() -> void:
	for l in countdown_labels:
		if is_instance_valid(l):
			_update_countdown(l)

static func format_dur(secs: int) -> String:
	if secs < 0:
		secs = 0
	var d := secs / 86400
	var h := (secs % 86400) / 3600
	var m := (secs % 3600) / 60
	var s := secs % 60
	if d > 0:
		return "%dd %02d:%02d:%02d" % [d, h, m, s]
	return "%02d:%02d:%02d" % [h, m, s]

static func fmt_num(n: float) -> String:
	var v := int(n)
	var s := str(absi(v))
	var out := ""
	while s.length() > 3:
		out = "." + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if v < 0 else "") + s + out

# ------------------------------------------------------------------ login
func show_login(register: bool = false) -> void:
	_clear()
	var title := _label("Império Shinobi", 52, BROWN_DARK)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root_box.add_child(title)
	var sub := _label("Mundo 1 — fechado, só convidados", 26, GREY)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root_box.add_child(sub)
	var body := _panel("Criar conta com convite" if register else "Entrar")
	var name_edit: LineEdit = null
	var invite_edit: LineEdit = null
	if register:
		body.add_child(_label("Nome no jogo", 25, GREY))
		name_edit = _make_input("Ex.: Kaen")
		body.add_child(name_edit)
		body.add_child(_label("Código do dono ou convite de amigo", 25, GREY))
		invite_edit = _make_input("código recebido")
		body.add_child(invite_edit)
	body.add_child(_label("E-mail", 25, GREY))
	var email_edit := _make_input("seu@email.com")
	email_edit.text = Api.user_email
	body.add_child(email_edit)
	body.add_child(_label("Senha", 25, GREY))
	var pass_edit := _make_input("senha", true)
	body.add_child(pass_edit)
	var go := _button("Criar conta e entrar no mundo" if register
		else "Entrar no mundo", 76)
	body.add_child(go)
	go.pressed.connect(func() -> void:
		if busy:
			return
		busy = true
		go.disabled = true
		if register:
			await _do_register(name_edit.text.strip_edges(),
				invite_edit.text.strip_edges(),
				email_edit.text.strip_edges(), pass_edit.text)
		else:
			var r := await Api.sign_in(email_edit.text, pass_edit.text)
			if r["ok"]:
				Notif.request_permission()
				await refresh_state()
			else:
				toast(str(r["error"]))
		busy = false
		if is_instance_valid(go):
			go.disabled = false)
	var toggle := _button("Já tenho conta — Entrar" if register
		else "Criar conta com convite", 60)
	body.add_child(toggle)
	toggle.pressed.connect(func() -> void: show_login(not register))
	if not register:
		var forgot := _button("Esqueci minha senha", 56)
		body.add_child(forgot)
		forgot.pressed.connect(func() -> void:
			if email_edit.text.strip_edges() == "":
				toast("Informe seu e-mail acima para receber o link.")
				return
			await Api.recover_password(email_edit.text)
			toast("Se esse e-mail tiver conta, o link de recuperação foi "
				+ "enviado. Confira a caixa de entrada (e o spam).", false))
	var note := _label("Mesma conta do jogo web. A sessão fica guardada "
		+ "neste aparelho; a senha, não.", 24, GREY)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(note)
	root_box.add_child(toast_label)

func _do_register(player_name: String, invite: String,
		email: String, password: String) -> void:
	if player_name.length() < 2 or player_name.length() > 24:
		toast("Nome no jogo precisa de 2 a 24 caracteres.")
		return
	if invite == "":
		toast("Informe o código do dono ou o convite.")
		return
	var r := await Api.sign_up(email, password)
	if not r["ok"]:
		toast(str(r["error"]))
		return
	if not Api.is_logged_in():
		toast("Conta criada. Confirme o e-mail (se o Supabase pedir) e "
			+ "depois entre pela aba Entrar — o convite será pedido na "
			+ "entrada ao mundo.", false)
		show_login(false)
		return
	var jr := await Api.register_with_invite(player_name, invite)
	if not jr["ok"]:
		toast(str(jr["error"]))
		return
	Notif.request_permission()
	await refresh_state()

func show_join(error_msg: String) -> void:
	_clear()
	var body := _panel("Entrar no Mundo 1")
	var info := _label("Você está autenticado, mas ainda não tem aldeia "
		+ "neste mundo fechado.", 27)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(info)
	body.add_child(_label("Nome no jogo", 25, GREY))
	var name_edit := _make_input("Ex.: Kaen")
	body.add_child(name_edit)
	body.add_child(_label("Código do dono ou convite de amigo", 25, GREY))
	var invite_edit := _make_input("código recebido")
	body.add_child(invite_edit)
	var go := _button("Fundar minha aldeia", 76)
	body.add_child(go)
	go.pressed.connect(func() -> void:
		var r := await Api.register_with_invite(
			name_edit.text.strip_edges(), invite_edit.text.strip_edges())
		if r["ok"]:
			await refresh_state()
		else:
			toast(str(r["error"])))
	var out := _button("Sair", 60)
	body.add_child(out)
	out.pressed.connect(func() -> void:
		Api.logout()
		Notif.cancel_all()
		show_login())
	if error_msg != "":
		toast(error_msg)
	root_box.add_child(toast_label)

# ------------------------------------------------------------------ estado
func refresh_state() -> void:
	var r := await Api.get_state()
	if not r["ok"]:
		var msg := str(r["error"])
		if "não autenticado" in msg or r["code"] == 401:
			Api.logout()
			show_login()
		elif state.is_empty():
			# Autenticado mas fora do mundo (sem aldeia): pede nome+convite.
			show_join(msg)
		else:
			toast(msg)
		return
	state = r["data"]
	var villages: Array = state.get("villages", [])
	if villages.is_empty():
		show_join("Sua conta ainda não entrou no mundo.")
		return
	if not villages.any(func(v: Variant) -> bool:
			return int((v as Dictionary).get("id", 0)) == active_village_id):
		active_village_id = int((villages[0] as Dictionary).get("id", 0))
		var v0: Dictionary = villages[0]
		map_cx = int(v0.get("x", 500))
		map_cy = int(v0.get("y", 500))
	# Agenda/reagenda as notificações locais com o que já se sabe.
	Notif.schedule_from_state(state, Api.server_offset_ms)
	var token := Notif.fcm_token()
	if token != "":
		Api.register_push_token(token)  # ignora erro até a RPC existir
	show_main()

func village() -> Dictionary:
	for v in state.get("villages", []):
		if int((v as Dictionary).get("id", 0)) == active_village_id:
			return v
	var villages: Array = state.get("villages", [])
	return villages[0] if not villages.is_empty() else {}

# ------------------------------------------------------------------ principal
func show_main() -> void:
	_clear()
	var v := village()
	var data: Dictionary = v.get("data", {})
	# Cabeçalho: aldeia + recursos
	var head := _panel("")
	var villages: Array = state.get("villages", [])
	if villages.size() > 1:
		var opt := OptionButton.new()
		opt.custom_minimum_size.y = 64
		opt.add_theme_font_size_override("font_size", 29)
		for vv in villages:
			var d: Dictionary = vv
			opt.add_item("%s (%d|%d)" % [str(d.get("name", "?")),
				int(d.get("x", 0)), int(d.get("y", 0))],
				int(d.get("id", 0)))
		opt.selected = opt.get_item_index(active_village_id)
		opt.item_selected.connect(func(idx: int) -> void:
			active_village_id = opt.get_item_id(idx)
			var nv := village()
			map_cx = int(nv.get("x", 500))
			map_cy = int(nv.get("y", 500))
			show_main())
		head.add_child(opt)
	else:
		head.add_child(_label("%s (%d|%d)" % [str(v.get("name", "?")),
			int(v.get("x", 0)), int(v.get("y", 0))], 34, BROWN_DARK))
	var res: Array = data.get("res", [0, 0, 0])
	var pop: Dictionary = (state.get("population", {}) as Dictionary).get(
		str(active_village_id), {})
	var res_text := "Madeira %s   Argila %s   Ferro %s" % [
		fmt_num(float(res[0]) if res.size() > 0 else 0),
		fmt_num(float(res[1]) if res.size() > 1 else 0),
		fmt_num(float(res[2]) if res.size() > 2 else 0)]
	if not pop.is_empty():
		res_text += "   Pop. %d/%d" % [int(pop.get("used", 0)),
			int(pop.get("cap", 0))]
	var res_label := _label(res_text, 27)
	res_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(res_label)
	var incoming: Array = state.get("incoming", [])
	var attacks := incoming.filter(func(m: Variant) -> bool:
		return str((m as Dictionary).get("kind", "")) == "attack")
	if not attacks.is_empty():
		var warn := _label("Ataques a caminho: %d — veja em Marchas"
			% attacks.size(), 28, RED)
		head.add_child(warn)
	# Abas
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 8)
	root_box.add_child(tabs)
	for tab in [["village", "Aldeia"], ["map", "Mapa"],
			["marches", "Marchas"], ["reports", "Relatórios"]]:
		var b := _button(str(tab[1]), 62)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if current_tab == str(tab[0]):
			var sel := StyleBoxFlat.new()
			sel.bg_color = BROWN_DARK
			sel.border_color = Color(0.85, 0.65, 0.25)
			sel.set_border_width_all(3)
			sel.set_corner_radius_all(6)
			b.add_theme_stylebox_override("normal", sel)
			b.add_theme_stylebox_override("hover", sel)
		var key := str(tab[0])
		b.pressed.connect(func() -> void:
			current_tab = key
			if key == "map" and demo_mode == "":
				await _load_map()
			show_main())
		tabs.add_child(b)
	root_box.add_child(toast_label)
	match current_tab:
		"map":
			_show_map()
		"marches":
			_show_marches()
		"reports":
			_show_reports()
		_:
			_show_village()
	# Rodapé
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 8)
	root_box.add_child(foot)
	var upd := _button("Atualizar", 58)
	upd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	upd.pressed.connect(func() -> void:
		if demo_mode == "":
			await refresh_state())
	foot.add_child(upd)
	var out := _button("Sair (%s)" % str(state.get("me", "")), 58)
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out.pressed.connect(func() -> void:
		Api.logout()
		Notif.cancel_all()
		state = {}
		show_login())
	foot.add_child(out)

func _show_village() -> void:
	var scroll := _scroll()
	var v := village()
	var data: Dictionary = v.get("data", {})
	var levels: Dictionary = data.get("b", {})
	# Filas
	var build_q: Array = data.get("buildQ", [])
	var train_q: Array = data.get("trainQ", [])
	var saved_root := root_box
	root_box = scroll
	# Visão pintada da aldeia (mesma arte/composição do web)
	var art_body := _panel("Visão da aldeia")
	var art: Control = preload("res://scripts/village_art.gd").new()
	art.set_village(levels, build_q)
	art_body.add_child(art)
	var queue_body := _panel("Filas")
	if build_q.is_empty() and train_q.is_empty():
		queue_body.add_child(_label(
			"Nenhuma construção ou treino em andamento.", 26, GREY))
	for i in build_q.size():
		var q: Dictionary = build_q[i]
		var b := str(q.get("b", ""))
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		queue_body.add_child(h)
		var name_l := _label("%s → nível %d" % [
			Notif.BUILDING_NAMES.get(b, b), int(levels.get(b, 0)) + 1], 27)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(name_l)
		h.add_child(_countdown_label(int(q.get("end", 0)), "pronto em "))
		var cancel := _button("✕", 52)
		var idx := i
		cancel.pressed.connect(func() -> void:
			await _do_rpc("build_cancel",
				{"p_village": active_village_id, "p_index": idx}))
		h.add_child(cancel)
	for i in train_q.size():
		var q: Dictionary = train_q[i]
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		queue_body.add_child(h)
		var name_l := _label("%s × %d restantes" % [
			Notif._unit_name(str(q.get("unit", ""))),
			int(q.get("left", 0))], 27)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(name_l)
		h.add_child(_countdown_label(int(q.get("next", 0)), "próximo em "))
		var cancel := _button("✕", 52)
		var idx := i
		cancel.pressed.connect(func() -> void:
			await _do_rpc("train_cancel",
				{"p_village": active_village_id, "p_index": idx}))
		h.add_child(cancel)
	# Prédios
	var build_body := _panel("Prédios")
	for b in BUILDING_ORDER:
		var lvl := int(levels.get(b, 0))
		var queued := build_q.filter(func(q: Variant) -> bool:
			return str((q as Dictionary).get("b", "")) == b).size()
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		build_body.add_child(h)
		var name_l := _label("%s — nível %d%s" % [
			Notif.BUILDING_NAMES.get(b, b), lvl,
			" (+%d na fila)" % queued if queued > 0 else ""], 27)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(name_l)
		var up := _button("Construir" if lvl == 0 else "Melhorar", 56)
		var key: String = b
		up.pressed.connect(func() -> void:
			var r := await Api.build(active_village_id, key)
			if r["ok"]:
				toast("Obra iniciada.", false)
				await refresh_state()
			else:
				toast(str(r["error"])))
		h.add_child(up)
	# Tropas + treino rápido de Genin (promoções/elementos ficam no web por ora)
	var troops_body := _panel("Tropas em casa")
	var troops: Dictionary = data.get("troops", {})
	var any_troop := false
	for unit in troops.keys():
		var n := int(troops[unit])
		if n > 0:
			any_troop = true
			_row(troops_body, [Notif._unit_name(str(unit)), fmt_num(n)])
	if not any_troop:
		troops_body.add_child(_label("Nenhuma tropa em casa.", 26, GREY))
	var train_row := HBoxContainer.new()
	train_row.add_theme_constant_override("separation", 10)
	troops_body.add_child(train_row)
	var train_l := _label("Treinar Genin", 27)
	train_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	train_row.add_child(train_l)
	var qty := SpinBox.new()
	qty.min_value = 1
	qty.max_value = 1000
	qty.value = 10
	qty.custom_minimum_size = Vector2(150, 60)
	qty.add_theme_font_size_override("font_size", 28)
	train_row.add_child(qty)
	var train_b := _button("Recrutar", 60)
	train_b.pressed.connect(func() -> void:
		var r := await Api.train(active_village_id, "genin", int(qty.value))
		if r["ok"]:
			toast("Treino iniciado.", false)
			await refresh_state()
		else:
			toast(str(r["error"])))
	train_row.add_child(train_b)
	root_box = saved_root

func _do_rpc(fn: String, args: Dictionary) -> void:
	if demo_mode != "":
		return
	var r := await Api.call_rpc(fn, args)
	if r["ok"]:
		await refresh_state()
	else:
		toast(str(r["error"]))

# ------------------------------------------------------------------ mapa
func _load_map() -> void:
	var r := await Api.map_around(map_cx, map_cy)
	if r["ok"] and r["data"] is Dictionary:
		map_data = r["data"]
		if map_data.has("serverTime"):
			Api.server_offset_ms = int(map_data["serverTime"]) \
				- int(Time.get_unix_time_from_system() * 1000.0)
	else:
		toast(str(r["error"]))

func _show_map() -> void:
	var saved_root := root_box
	var scroll := _scroll()
	root_box = scroll
	var body := _panel("Mapa — centro %d|%d" % [map_cx, map_cy])
	root_box = saved_root
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 8)
	body.add_child(nav)
	for dir in [["◀", -5, 0], ["▲", 0, -4], ["▼", 0, 4], ["▶", 5, 0],
			["Minha aldeia", 0, 0]]:
		var b := _button(str(dir[0]), 58)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var dx := int(dir[1])
		var dy := int(dir[2])
		b.pressed.connect(func() -> void:
			if dx == 0 and dy == 0:
				var v := village()
				map_cx = int(v.get("x", 500))
				map_cy = int(v.get("y", 500))
			else:
				map_cx = clampi(map_cx + dx, 450, 549)
				map_cy = clampi(map_cy + dy, 450, 549)
			if demo_mode == "":
				await _load_map()
			show_main())
		nav.add_child(b)
	var info := _label("Toque numa aldeia para ver detalhes.", 25, GREY)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Grade 15x11 (mesma janela do map_around do servidor)
	var by_pos := {}
	for vv in map_data.get("villages", []):
		var d: Dictionary = vv
		by_pos["%d|%d" % [int(d.get("x", 0)), int(d.get("y", 0))]] = d
	var grid := GridContainer.new()
	grid.columns = 15
	grid.add_theme_constant_override("h_separation", 3)
	grid.add_theme_constant_override("v_separation", 3)
	body.add_child(grid)
	for y in range(map_cy - 5, map_cy + 6):
		for x in range(map_cx - 7, map_cx + 8):
			var cell := Button.new()
			cell.custom_minimum_size = Vector2(40, 52)
			cell.add_theme_font_size_override("font_size", 20)
			var style := StyleBoxFlat.new()
			style.set_corner_radius_all(4)
			style.border_color = Color(0.65, 0.55, 0.36)
			style.set_border_width_all(1)
			var d: Dictionary = by_pos.get("%d|%d" % [x, y], {})
			if d.is_empty():
				style.bg_color = Color(0.62, 0.72, 0.45)
				cell.text = ""
			else:
				var relation := str(d.get("relation", ""))
				if relation == "self":
					style.bg_color = Color(0.25, 0.55, 0.25)
					cell.text = "★"
				elif relation == "own_clan":
					style.bg_color = Color(0.30, 0.45, 0.75)
					cell.text = "⌂"
				elif d.get("owner") == null:
					style.bg_color = Color(0.72, 0.68, 0.60)
					cell.text = "⌂"
				else:
					style.bg_color = Color(0.75, 0.35, 0.28)
					cell.text = "⌂"
				cell.add_theme_color_override("font_color", Color.WHITE)
			cell.add_theme_stylebox_override("normal", style)
			cell.add_theme_stylebox_override("hover", style)
			cell.add_theme_stylebox_override("pressed", style)
			var cx := x
			var cy := y
			cell.pressed.connect(func() -> void:
				var dd: Dictionary = by_pos.get("%d|%d" % [cx, cy], {})
				if dd.is_empty():
					info.text = "%d|%d — campo vazio." % [cx, cy]
				else:
					info.text = "%s (%d|%d) — %s%s · %d pontos" % [
						str(dd.get("name", "?")), cx, cy,
						str(dd.get("owner")) if dd.get("owner") != null
							else "abandonada",
						" [%s]" % str(dd.get("clan_tag"))
							if dd.get("clan_tag") != null else "",
						int(dd.get("points", 0))])
			grid.add_child(cell)
	body.add_child(info)
	var legend := _label("★ sua aldeia · azul clã · cinza abandonada · "
		+ "vermelho outro jogador. Atacar/apoiar por ora no jogo web.",
		24, GREY)
	legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(legend)

# ------------------------------------------------------------------ marchas
func _show_marches() -> void:
	var saved_root := root_box
	var scroll := _scroll()
	root_box = scroll
	var inc_body := _panel("Incoming (ataques/apoios a caminho)")
	var incoming: Array = state.get("incoming", [])
	if incoming.is_empty():
		inc_body.add_child(_label("Nada a caminho das suas aldeias.",
			26, GREY))
	for m_v in incoming:
		var m: Dictionary = m_v
		var atk := str(m.get("kind", "")) == "attack"
		var title := _label("%s — %s" % [
			"Ataque inimigo" if atk else "Apoio a caminho",
			str(m.get("from_owner", "Jogador"))], 28,
			RED if atk else GREEN)
		inc_body.add_child(title)
		inc_body.add_child(_label("%s (%d|%d) → %s (%d|%d)" % [
			str(m.get("from_name", "?")), int(m.get("from_x", 0)),
			int(m.get("from_y", 0)), str(m.get("to_name", "?")),
			int(m.get("to_x", 0)), int(m.get("to_y", 0))], 25, GREY))
		inc_body.add_child(_countdown_label(
			int(m.get("arrive_ms", 0)), "chega em "))
	var my_body := _panel("Minhas marchas")
	var marches: Array = state.get("marches", [])
	if marches.is_empty():
		my_body.add_child(_label("Nenhuma marcha em andamento.", 26, GREY))
	for m_v in marches:
		var m: Dictionary = m_v
		var kind := str(m.get("kind", ""))
		var kind_name: String = {"attack": "Ataque", "support": "Apoio",
			"return": "↩ Retorno", "spy": "Espionagem"}.get(kind, kind)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		my_body.add_child(h)
		var l := _label("%s: %s → %s (%d|%d)" % [kind_name,
			str(m.get("from_name", "?")), str(m.get("to_name", "?")),
			int(m.get("to_x", 0)), int(m.get("to_y", 0))], 27)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		h.add_child(l)
		h.add_child(_countdown_label(int(m.get("arrive_ms", 0)), ""))
		if kind != "return":
			var cancel := _button("✕", 52)
			var mid := int(m.get("id", 0))
			cancel.pressed.connect(func() -> void:
				await _do_rpc("march_cancel", {"p_march": mid}))
			h.add_child(cancel)
	var note := _label("Com o app aberto/atualizado, a chegada de cada "
		+ "marcha e de incoming visível vira notificação local agendada. "
		+ "Ataque lançado com o app fechado exige push real (FCM) — "
		+ "ver README.", 24, GREY)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	my_body.add_child(note)
	root_box = saved_root

# ------------------------------------------------------------------ relatórios
func _show_reports() -> void:
	var saved_root := root_box
	var scroll := _scroll()
	root_box = scroll
	var body := _panel("Relatórios recentes")
	var reports: Array = state.get("reports", [])
	if reports.is_empty():
		body.add_child(_label("Nenhum relatório ainda.", 26, GREY))
	for r_v in reports:
		var r: Dictionary = r_v
		var when := Time.get_datetime_string_from_unix_time(
			int(r.get("at_ms", 0)) / 1000, true).replace("T", " ")
		var title := _label("%s%s" % ["" if bool(r.get("read", false))
			else "● ", str(r.get("title", "Relatório"))], 27,
			INK if bool(r.get("read", false)) else BROWN_DARK)
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(title)
		body.add_child(_label(when, 23, GREY))
		var text := _label(str(r.get("body", "")), 24, GREY)
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(text)
		var sep := HSeparator.new()
		body.add_child(sep)
	root_box = saved_root

# ------------------------------------------------------------------ demo
## Dados fictícios só para screenshot/teste visual. Nenhuma chamada ao
## servidor e nenhuma sessão é tocada.
func _enter_demo() -> void:
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	Api.server_offset_ms = 0
	state = {
		"serverTime": now, "me": "Kaen",
		"villages": [{
			"id": 1, "name": "Aldeia de Kaen", "x": 500, "y": 500,
			"data": {
				"b": {"main": 12, "barracks": 8, "wood": 14, "clay": 13,
					"iron": 11, "farm": 10, "warehouse": 12, "wall": 7,
					"market": 3, "hideout": 2, "hospital": 0,
					"academia": 0, "monument": 1},
				"res": [45230, 38910, 27140], "updated": now,
				"buildQ": [{"b": "barracks", "end": now + 42 * 60000}],
				"trainQ": [{"unit": "genin", "left": 18,
					"next": now + 3 * 60000, "per": 240}],
				"troops": {"genin": 240, "chunin_fogo": 35},
			}}],
		"population": {"1": {"used": 812, "cap": 1100}},
		"marches": [{"id": 9, "kind": "return",
			"from_name": "Aldeia abandonada", "to_name": "Aldeia de Kaen",
			"to_x": 500, "to_y": 500, "arrive_ms": now + 18 * 60000}],
		"incoming": [{"id": 7, "kind": "attack", "from_owner": "Rival",
			"from_name": "Aldeia de Rival", "from_x": 504, "from_y": 497,
			"to_name": "Aldeia de Kaen", "to_x": 500, "to_y": 500,
			"arrive_ms": now + 65 * 60000}],
		"reports": [{"title": "Ataque a Aldeia abandonada (502|501)",
			"at_ms": now - 3600000, "read": false,
			"body": "Vitória. Saque: 1.240 madeira, 980 argila, 760 ferro."}],
	}
	active_village_id = 1
	map_cx = 500
	map_cy = 500
	map_data = {"villages": [
		{"x": 500, "y": 500, "name": "Aldeia de Kaen", "owner": "Kaen",
			"relation": "self", "points": 1240},
		{"x": 502, "y": 501, "name": "Aldeia abandonada", "owner": null,
			"relation": null, "points": 35},
		{"x": 504, "y": 497, "name": "Aldeia de Rival", "owner": "Rival",
			"relation": null, "points": 980},
		{"x": 497, "y": 503, "name": "Aldeia de Amiga", "owner": "Amiga",
			"relation": "own_clan", "clan_tag": "SHN", "points": 860},
	]}
	match demo_mode:
		"login":
			show_login()
		"map":
			current_tab = "map"
			show_main()
		"marches":
			current_tab = "marches"
			show_main()
		_:
			current_tab = "village"
			show_main()
