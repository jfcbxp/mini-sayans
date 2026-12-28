extends Node
## Cliente Supabase do Império Shinobi (autoload "Api").
## Mesmos endpoints do cliente web (online/index.html):
##   POST /auth/v1/token?grant_type=password|refresh_token
##   POST /auth/v1/signup, POST /auth/v1/recover
##   POST /rest/v1/rpc/<nome>   (get_state, map_around, build, train, ...)
## A chave publishable é pública por desenho; quem protege é RLS + RPC.
## NUNCA colocar service_role/secret no APK: qualquer um extrai do arquivo.
## A sessão (access+refresh token) fica em user://session.json, como o
## localStorage do cliente web. Senha nunca é guardada.

const SUPABASE_URL := "https://fbzobfajundbmebxzdwg.supabase.co"
const PUBLISHABLE_KEY := "sb_publishable_76MwT7pSoJlTc8tDZqst6Q_7l2f6hIo"
const SESSION_PATH := "user://session.json"

var access_token := ""
var refresh_token := ""
var user_email := ""
## Diferença relógio servidor - relógio aparelho (ms), vinda do get_state.
var server_offset_ms := 0

signal session_changed

func _ready() -> void:
	_load_session()

func now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0) + server_offset_ms

func is_logged_in() -> bool:
	return access_token != ""

# ---------------------------------------------------------------- sessão
func _load_session() -> void:
	if not FileAccess.file_exists(SESSION_PATH):
		return
	var f := FileAccess.open(SESSION_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		access_token = str(parsed.get("access_token", ""))
		refresh_token = str(parsed.get("refresh_token", ""))
		user_email = str(parsed.get("email", ""))

func _save_session() -> void:
	var f := FileAccess.open(SESSION_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({
			"access_token": access_token,
			"refresh_token": refresh_token,
			"email": user_email,
		}))

func _apply_auth_response(j: Dictionary, email: String = "") -> void:
	access_token = str(j.get("access_token", ""))
	refresh_token = str(j.get("refresh_token", refresh_token))
	if email != "":
		user_email = email
	elif j.get("user") is Dictionary:
		user_email = str((j["user"] as Dictionary).get("email", user_email))
	_save_session()
	session_changed.emit()

func logout() -> void:
	access_token = ""
	refresh_token = ""
	user_email = ""
	if FileAccess.file_exists(SESSION_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SESSION_PATH))
	session_changed.emit()

# ---------------------------------------------------------------- HTTP base
## Retorna {"ok": bool, "code": int, "data": Variant, "error": String}
func _post(path: String, body: Dictionary, auth: bool = true) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = 20.0
	add_child(http)
	var headers := PackedStringArray([
		"apikey: " + PUBLISHABLE_KEY,
		"Content-Type: application/json",
	])
	if auth and access_token != "":
		headers.append("Authorization: Bearer " + access_token)
	var err := http.request(SUPABASE_URL + path, headers,
		HTTPClient.METHOD_POST, JSON.stringify(body))
	if err != OK:
		http.queue_free()
		return {"ok": false, "code": 0, "data": null,
			"error": "Sem conexão com o servidor."}
	var res: Array = await http.request_completed
	http.queue_free()
	var code: int = res[1]
	var text := (res[3] as PackedByteArray).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text) if text != "" else null
	if code < 200 or code >= 300:
		var msg := "Erro %d" % code
		if parsed is Dictionary:
			msg = str(parsed.get("message",
				parsed.get("msg",
				parsed.get("error_description",
				parsed.get("error", msg)))))
		return {"ok": false, "code": code, "data": parsed, "error": msg}
	return {"ok": true, "code": code, "data": parsed, "error": ""}

func _refresh() -> bool:
	if refresh_token == "":
		return false
	var r := await _post("/auth/v1/token?grant_type=refresh_token",
		{"refresh_token": refresh_token}, false)
	if r["ok"] and r["data"] is Dictionary:
		_apply_auth_response(r["data"])
		return access_token != ""
	return false

# ---------------------------------------------------------------- Auth
func sign_in(email: String, password: String) -> Dictionary:
	var r := await _post("/auth/v1/token?grant_type=password",
		{"email": email.strip_edges(), "password": password}, false)
	if r["ok"] and r["data"] is Dictionary:
		_apply_auth_response(r["data"], email.strip_edges())
	return r

func sign_up(email: String, password: String) -> Dictionary:
	var r := await _post("/auth/v1/signup",
		{"email": email.strip_edges(), "password": password}, false)
	# Se o Supabase devolver sessão direto (confirmação de e-mail desligada),
	# já guarda; senão o jogador confirma o e-mail e entra pela aba Entrar.
	if r["ok"] and r["data"] is Dictionary \
			and str((r["data"] as Dictionary).get("access_token", "")) != "":
		_apply_auth_response(r["data"], email.strip_edges())
	return r

func recover_password(email: String) -> Dictionary:
	return await _post("/auth/v1/recover", {
		"email": email.strip_edges(),
		"redirect_to": "https://jfcbxp.github.io/mini-sayans/imperio-shinobi/",
	}, false)

# ---------------------------------------------------------------- RPC
## Igual ao callRpc do web: se o token expirou, renova e tenta 1 vez.
func call_rpc(fn: String, args: Dictionary = {}) -> Dictionary:
	if access_token == "":
		return {"ok": false, "code": 401, "data": null,
			"error": "não autenticado"}
	var r := await _post("/rest/v1/rpc/" + fn, args)
	if not r["ok"] and (r["code"] == 401 or "jwt" in str(r["error"]).to_lower()):
		if await _refresh():
			r = await _post("/rest/v1/rpc/" + fn, args)
	return r

func get_state() -> Dictionary:
	var r := await call_rpc("get_state")
	if r["ok"] and r["data"] is Dictionary:
		var st: Dictionary = r["data"]
		if st.has("serverTime"):
			server_offset_ms = int(st["serverTime"]) \
				- int(Time.get_unix_time_from_system() * 1000.0)
	return r

func map_around(x: int, y: int) -> Dictionary:
	return await call_rpc("map_around", {"p_x": x, "p_y": y})

func register_with_invite(player_name: String, invite_code: String) -> Dictionary:
	return await call_rpc("register_with_invite",
		{"p_name": player_name, "p_invite": invite_code})

func build(village_id: int, building: String) -> Dictionary:
	return await call_rpc("build", {"p_village": village_id, "p_building": building})

func train(village_id: int, unit: String, qty: int) -> Dictionary:
	return await call_rpc("train",
		{"p_village": village_id, "p_unit": unit, "p_qty": qty})

## Pronto para o push real (FCM): quando a migração em fcm/push_migration.sql
## for aplicada no Supabase e o app tiver token FCM, registra o token do
## aparelho. Hoje a RPC não existe no servidor — a chamada falha em silêncio
## (quem chama ignora o erro). Ver README, seção Push.
func register_push_token(token: String, platform: String = "android") -> Dictionary:
	if token == "":
		return {"ok": false, "code": 0, "data": null, "error": "sem token"}
	return await call_rpc("register_push_token",
		{"p_token": token, "p_platform": platform})
