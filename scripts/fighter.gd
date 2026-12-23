class_name Fighter
extends RefCounted
var id = 0
var pname = "Guerreiro"
var is_bot = false
var pos = Vector2.ZERO
var vel = Vector2.ZERO
var knock = Vector2.ZERO
var face = Vector2(0, 1)
var flying = false
var z = 0.0 # 0 chão, 1 voando (interpolado)
var hp = 300.0; var max_hp = 300.0
var ki = 100.0
var bp_base = 1000.0
var bp_cur = 620.0
var form = 0
var unlocked = 0
var beam_color = 0
var hair_style = 0
var dead = false
var respawn_t = 0.0
var hurt_t = 0.0
var stun_t = 0.0
# queda/arrasto (igual ao HTML): crash = arremessado voando/arrastando,
# down = caído no chão sem controle até levantar
var crash_t = 0.0
var crash_dur = 0.0
var crash_power = 0.0
var down_t = 0.0
var hurt_pose_t = 0.0
var drag_mark = Vector2.ZERO
var has_drag_mark = false
# feixe arrastando esta vítima (p/ arremessar quando solta, igual HTML)
var drag_t = -9.0
var drag_charge = 0.0
var drag_angle = 0.0
var drag_ratio = 1.0
var punch_cd = 0.0
var punch_anim_t = 0.0
var punch_side = 1
var punch_hold_t = -1.0 # >=0 segurando soco
var beam_charge = -1.0 # >=0 carregando poder
var beam = null # dicionário do feixe ativo
var charging_ki = false # fase 1: enchendo a barra de Ki
var powering = false # fase 2: Ki cheio, aumentando o poder até 125%
var guarding = false
var guard_t = 0.0
var guard_hit_t = 0.0
var trans_t = 0.0
var trans_to = 0
var trans_first = false # primeira vez nesta forma (evento épico)
var trans_dur = 1.0
var trans_fx_t = 0.0 # relógio local dos efeitos da 1ª transformação
var trans_bolt_t = 0.0
var trans_rock_t = 0.0
var trans_peak_done = false
var seen_forms = {}
var walk_phase = 0.0
var moving = false
var run = false
var speed_cur = 0.0
var last_hurt_at = -99.0
var gain_acc = 0.0
var ai_t = 0.0
var ai_target = null
var ai_move = Vector2.ZERO
var ai_want = {}
var fast_fly = false
var dash_t = 0.0
var dash_dir = Vector2.ZERO
# entrada (host autoritativo: bordas derivadas dos flags segurados)
var prev_flags = {}
var cur_input = {}
var trans_hold = 0.0
var trans_consumed = false
var pushing = false # segurando PODER no choque / SOCO na luta intensa
# luta intensa (choque de socos)
var punch_chain_id = -1
var punch_chain_n = 0
var punch_chain_at = -99.0
var vanish = false
var vanish_hidden = false
# água / rastro
var water_at = -9.0
var boom_at = -99.0 # último BOOM na montanha (cooldown)
var cine_t = 0.0 # cinemática do pedregulho: sem controle e invulnerável
# rede (coop)
var net_session = ""
var remote_input = {}
var tx_pos = Vector2.ZERO # alvo de interpolação (convidado)
var has_tx = false
func eff() -> float: return bp_cur * MSData.FORM_MULT[form]
func power_pct() -> float: return bp_cur / maxf(bp_base, 1.0)
func sync_max_hp(preserve_frac: bool) -> void:
	var nm = MSData.max_hp_for(bp_base, form)
	if nm == max_hp: return
	if preserve_frac and max_hp > 0.0: hp = clampf(hp * nm / max_hp, 0.0, nm)
	else: hp = minf(hp, nm)
	max_hp = nm
func check_unlock() -> int:
	var u = 0
	for i in MSData.UNLOCK.size():
		if bp_cur >= MSData.UNLOCK[i]: u = i
	var gained = u > unlocked
	unlocked = maxi(unlocked, u)
	return unlocked if gained else -1
