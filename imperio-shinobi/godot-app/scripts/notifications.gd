extends Node
## Notificações LOCAIS agendadas (autoload "Notif").
##
## Como funciona: toda vez que o app busca o estado (get_state), ele agenda
## no Android (AlarmManager, via plugin ShinobiNotifications) um aviso para
## cada evento futuro já conhecido:
##   - conclusão de construção (data.buildQ[].end)
##   - conclusão de treino (data.trainQ: next + (left-1)*per)
##   - chegada das próprias tropas (marches[].arrive_ms)
##   - chegada de ataque/apoio incoming já visível (incoming[].arrive_ms)
## Os alarmes sobrevivem ao app fechado e a reboot (BootReceiver reagenda).
##
## Limite honesto: ataque lançado DEPOIS da última abertura do app não tem
## como ser agendado localmente — isso exige push real (FCM). A estrutura
## para plugar está em fcm/ e no README. Enquanto isso, abrir o app (ou ele
## atualizar em segundo plano aberto) agenda o aviso do incoming visível.
##
## Fora do Android (desktop/editor) tudo vira no-op silencioso.

const BUILDING_NAMES := {
	"main": "Torre do Hokage", "monument": "Monumento do Hokage",
	"barracks": "Quartel Shinobi", "wood": "Bosque",
	"clay": "Poço de Argila", "iron": "Mina de Ferro",
	"farm": "Fazenda", "warehouse": "Armazém", "wall": "Muralha",
	"academia": "Academia Ninja", "hideout": "Esconderijo",
	"hospital": "Hospital Shinobi", "market": "Mercado",
}

var _plugin: Object = null
var _scheduled_ids: Array[int] = []

func _ready() -> void:
	if Engine.has_singleton("ShinobiNotifications"):
		_plugin = Engine.get_singleton("ShinobiNotifications")

func available() -> bool:
	return _plugin != null

## Pede a permissão de notificações do Android 13+ (POST_NOTIFICATIONS).
## Sem ela o Android simplesmente não mostra os avisos.
func request_permission() -> void:
	if OS.get_name() == "Android":
		OS.request_permission("android.permission.POST_NOTIFICATIONS")

func are_enabled() -> bool:
	if _plugin and _plugin.has_method("areNotificationsEnabled"):
		return bool(_plugin.call("areNotificationsEnabled"))
	return false

## Token FCM, quando o Firebase for plugado (ver fcm/). Hoje retorna "".
func fcm_token() -> String:
	if _plugin and _plugin.has_method("getFcmToken"):
		return str(_plugin.call("getFcmToken"))
	return ""

func cancel_all() -> void:
	if _plugin:
		_plugin.call("cancelAll")
	_scheduled_ids.clear()

## Reagenda tudo a partir do estado atual. Chamar após cada get_state.
## server_offset_ms: relógio do servidor menos relógio do aparelho; os
## horários do estado estão no relógio do servidor, o alarme usa o do
## aparelho — por isso converte (at_ms - offset).
func schedule_from_state(state: Dictionary, server_offset_ms: int) -> int:
	if _plugin == null:
		return 0
	var events := build_events(state)
	# Cancela o que não existe mais e agenda/atualiza o resto. O plugin
	# substitui alarme com o mesmo id, então reagendar é idempotente.
	var new_ids: Array[int] = []
	for e in events:
		new_ids.append(int(e["id"]))
	for old_id in _scheduled_ids:
		if old_id not in new_ids:
			_plugin.call("cancel", old_id)
	var now_local := int(Time.get_unix_time_from_system() * 1000.0)
	var count := 0
	for e in events:
		var at_local := int(e["at_ms"]) - server_offset_ms
		if at_local <= now_local + 1000:
			continue
		_plugin.call("schedule", int(e["id"]), str(e["title"]),
			str(e["body"]), at_local)
		count += 1
	_scheduled_ids = new_ids
	return count

## Monta a lista de eventos futuros conhecidos. Separado do agendamento
## para poder ser testado fora do Android.
func build_events(state: Dictionary) -> Array:
	var events: Array = []
	var villages: Array = state.get("villages", [])
	for v in villages:
		if not (v is Dictionary):
			continue
		var vname := str(v.get("name", "Aldeia"))
		var data: Dictionary = v.get("data", {})
		var levels: Dictionary = data.get("b", {})
		var build_q: Array = data.get("buildQ", [])
		for i in build_q.size():
			var q: Dictionary = build_q[i]
			var b := str(q.get("b", ""))
			var dest := int(levels.get(b, 0)) + 1
			for j in i:
				if str((build_q[j] as Dictionary).get("b", "")) == b:
					dest += 1
			events.append({
				"id": _id("build|%s|%s|%d" % [str(v.get("id", "")), b, int(q.get("end", 0))]),
				"title": "Construção concluída",
				"body": "%s nível %d pronto em %s." % [
					BUILDING_NAMES.get(b, b), dest, vname],
				"at_ms": int(q.get("end", 0)),
			})
		for q_v in data.get("trainQ", []):
			var q: Dictionary = q_v
			var left := int(q.get("left", 0))
			if left <= 0:
				continue
			# next = próximo pronto; per = segundos por unidade.
			var finish := int(q.get("next", 0)) \
				+ int(round(float(left - 1) * float(q.get("per", 0)) * 1000.0))
			events.append({
				"id": _id("train|%s|%s|%d" % [str(v.get("id", "")),
					str(q.get("unit", "")), finish]),
				"title": "Treino concluído",
				"body": "%s × %d prontos em %s." % [
					_unit_name(str(q.get("unit", ""))), left, vname],
				"at_ms": finish,
			})
	for m_v in state.get("marches", []):
		var m: Dictionary = m_v
		var kind := str(m.get("kind", ""))
		var title := "Tropas chegaram"
		var body := ""
		match kind:
			"attack":
				title = "Ataque chegou ao alvo"
				body = "Suas tropas chegaram em %s (%d|%d)." % [
					str(m.get("to_name", "?")), int(m.get("to_x", 0)),
					int(m.get("to_y", 0))]
			"return":
				title = "Tropas de volta"
				body = "Suas tropas voltaram para %s." % str(m.get("to_name", "?"))
			"support":
				title = "Apoio chegou"
				body = "Seu apoio chegou em %s (%d|%d)." % [
					str(m.get("to_name", "?")), int(m.get("to_x", 0)),
					int(m.get("to_y", 0))]
			_:
				body = "Marcha chegou em %s (%d|%d)." % [
					str(m.get("to_name", "?")), int(m.get("to_x", 0)),
					int(m.get("to_y", 0))]
		events.append({
			"id": _id("march|%s" % str(m.get("id", ""))),
			"title": title, "body": body,
			"at_ms": int(m.get("arrive_ms", 0)),
		})
	for m_v in state.get("incoming", []):
		var m: Dictionary = m_v
		var atk := str(m.get("kind", "")) == "attack"
		events.append({
			"id": _id("incoming|%s" % str(m.get("id", ""))),
			"title": "Ataque inimigo chegou!" if atk else "Apoio a caminho chegou",
			"body": "%s (%d|%d) → %s (%d|%d). Abra o app para ver o relatório." % [
				str(m.get("from_name", "?")), int(m.get("from_x", 0)),
				int(m.get("from_y", 0)), str(m.get("to_name", "?")),
				int(m.get("to_x", 0)), int(m.get("to_y", 0))],
			"at_ms": int(m.get("arrive_ms", 0)),
		})
	return events

func _unit_name(unit: String) -> String:
	if unit == "genin":
		return "Genin"
	if unit.begins_with("chunin"):
		return "Chunin"
	if unit.begins_with("jonin"):
		return "Jonin"
	if unit.begins_with("anbu"):
		return "ANBU"
	if unit.begins_with("emissario"):
		return "Emissário"
	return unit.capitalize()

func _id(key: String) -> int:
	# Id estável e positivo a partir da chave do evento.
	return absi(key.hash()) % 2000000000 + 1
