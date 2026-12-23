class_name MSNet
extends Node
# Coop online do Mini Sayans (Godot):
#  - Transporte principal: WebRTC P2P (plugin webrtc-native) com
#    sinalização pela nuvem pública do PeerJS (wss://0.peerjs.com),
#    igual à versão HTML (prefixo próprio: mini-sayans-godot-v1-).
#  - Fallback automático: relay MQTT público (broker EMQX, WSS) se o
#    datachannel WebRTC não abrir em ~6s (NAT fechado etc.). O host
#    escuta nos dois transportes ao mesmo tempo.
# Mensagens são dicionários JSON. O host é autoritativo.
signal peer_message(session: String, msg: Dictionary)
signal peer_gone(session: String)
signal signaling_open
signal id_taken
signal host_not_found_signal
signal transport_ready(kind: String)

const PREFIX := "mini-sayans-godot-v1-"
const DEFAULT_SIG := "wss://0.peerjs.com/peerjs"
const DEFAULT_MQTT := "wss://broker.emqx.io:8084/mqtt"

var mode = "" # host | guest
var code = ""
var session = "" # id de sessão do convidado (uuid curto)
var sig_base = DEFAULT_SIG
var mqtt_url = DEFAULT_MQTT
var welcomed = false
var guest_transport = "" # rtc | mqtt (convidado: transporte em uso)
var closed = false

var _ws = WebSocketPeer.new()
var _ws_open = false
var _heartbeat_t = 0.0
var _my_peer_id = ""
var _host_peer_id = ""
# host: session -> {transport, pc, dc, peer_id}; guest: uma conexão só
var _peers = {}
var _guest_pc: WebRTCPeerConnection = null
var _guest_dc: WebRTCDataChannel = null
var _guest_offer_sent = false
var _join_t = 0.0
var _mqtt_hello_sent = false
# MQTT
var _mqtt = WebSocketPeer.new()
var _mqtt_state = 0 # 0 off, 1 ws conectando, 2 mqtt conectando, 3 pronto
var _mqtt_buf = PackedByteArray()
var _mqtt_ping_t = 0.0
var _mqtt_topic = ""
var _rng = RandomNumberGenerator.new()

func _ready() -> void:
	_rng.randomize()

func start_host(p_code: String, p_sig := DEFAULT_SIG, p_mqtt := DEFAULT_MQTT) -> void:
	mode = "host"; code = p_code.to_upper(); sig_base = p_sig; mqtt_url = p_mqtt
	_my_peer_id = PREFIX + code.to_lower()
	_connect_signaling()
	_connect_mqtt()

func start_join(p_code: String, p_sig := DEFAULT_SIG, p_mqtt := DEFAULT_MQTT) -> void:
	mode = "guest"; code = p_code.to_upper(); sig_base = p_sig; mqtt_url = p_mqtt
	session = "g%d" % _rng.randi_range(100000, 999999999)
	_my_peer_id = PREFIX + "guest-" + session
	_host_peer_id = PREFIX + code.to_lower()
	_join_t = 0.0
	_connect_signaling()
	_connect_mqtt()

func shutdown() -> void:
	closed = true
	if mode == "guest" and welcomed:
		send_to_host({"type": "bye"})
	_ws.close()
	_mqtt.close()
	for s in _peers:
		var p: Dictionary = _peers[s]
		if p.get("dc") != null: p.dc.close()
		if p.get("pc") != null: p.pc.close()
	_peers.clear()
	if _guest_dc != null: _guest_dc.close()
	if _guest_pc != null: _guest_pc.close()
	mode = ""

# ---------- envio ----------
func send_to(p_session: String, msg: Dictionary) -> void:
	# host -> convidado
	var p: Dictionary = _peers.get(p_session, {})
	if p.is_empty(): return
	if p.transport == "rtc" and p.dc != null and p.dc.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
		p.dc.put_packet(JSON.stringify(msg).to_utf8_buffer())
	elif p.transport == "mqtt":
		_mqtt_publish({"dst": p_session, "src": "host", "msg": msg})

func broadcast(msg: Dictionary) -> void:
	for s in _peers.keys():
		send_to(s, msg)

func send_to_host(msg: Dictionary) -> void:
	# convidado -> host pelo transporte ativo
	if guest_transport == "rtc" and _guest_dc != null and _guest_dc.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
		_guest_dc.put_packet(JSON.stringify(msg).to_utf8_buffer())
	elif _mqtt_state == 3:
		_mqtt_publish({"dst": "host", "src": session, "msg": msg})

func mark_welcomed(kind: String) -> void:
	welcomed = true
	guest_transport = kind
	transport_ready.emit(kind)

# ---------- sinalização PeerJS ----------
func _connect_signaling() -> void:
	var token = str(_rng.randi_range(1, 999999999))
	var url = "%s?key=peerjs&id=%s&token=%s&version=1.5.4" % [sig_base, _my_peer_id, token]
	_ws = WebSocketPeer.new()
	_ws_open = false
	_ws.connect_to_url(url)

func _sig_send(msg: Dictionary) -> void:
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(msg))

func _make_pc() -> WebRTCPeerConnection:
	var pc = WebRTCPeerConnection.new()
	pc.initialize({"iceServers": [
		{"urls": ["stun:stun.l.google.com:19302"]},
		{"urls": ["turn:0.peerjs.com:3478"], "username": "peerjs", "credential": "peerjsp"}]})
	return pc

func _guest_start_webrtc() -> void:
	if _guest_offer_sent: return
	_guest_offer_sent = true
	_guest_pc = _make_pc()
	_guest_dc = _guest_pc.create_data_channel("data", {"id": 1, "negotiated": true})
	_guest_pc.session_description_created.connect(func(type: String, sdp: String) -> void:
		_guest_pc.set_local_description(type, sdp)
		_sig_send({"type": "OFFER", "dst": _host_peer_id, "payload": {
			"sdp": {"type": type, "sdp": sdp}, "type": "data",
			"connectionId": "dc_ms", "label": "dc_ms", "reliable": true,
			"serialization": "json", "metadata": null, "browser": "Godot"}}))
	_guest_pc.ice_candidate_created.connect(func(media: String, index: int, cand: String) -> void:
		_sig_send({"type": "CANDIDATE", "dst": _host_peer_id, "payload": {
			"candidate": {"candidate": cand, "sdpMid": media, "sdpMLineIndex": index},
			"type": "data", "connectionId": "dc_ms"}}))
	_guest_pc.create_offer()

func _host_accept_offer(src: String, payload: Dictionary) -> void:
	var pc = _make_pc()
	var dc = pc.create_data_channel("data", {"id": 1, "negotiated": true})
	# sessão provisória = peer id; vira session no hello
	_peers[src] = {"transport": "rtc", "pc": pc, "dc": dc, "peer_id": src, "session": ""}
	pc.session_description_created.connect(func(type: String, sdp: String) -> void:
		pc.set_local_description(type, sdp)
		_sig_send({"type": "ANSWER", "dst": src, "payload": {
			"sdp": {"type": type, "sdp": sdp}, "type": "data", "connectionId": "dc_ms"}}))
	pc.ice_candidate_created.connect(func(media: String, index: int, cand: String) -> void:
		_sig_send({"type": "CANDIDATE", "dst": src, "payload": {
			"candidate": {"candidate": cand, "sdpMid": media, "sdpMLineIndex": index},
			"type": "data", "connectionId": "dc_ms"}}))
	var sdp: Dictionary = payload.get("sdp", {})
	pc.set_remote_description(str(sdp.get("type", "offer")), str(sdp.get("sdp", "")))

func _on_sig_msg(msg: Dictionary) -> void:
	var ty = str(msg.get("type", ""))
	match ty:
		"OPEN":
			_ws_open = true
			signaling_open.emit()
			if mode == "guest":
				_guest_start_webrtc()
		"ID-TAKEN":
			if mode == "host":
				id_taken.emit()
		"EXPIRE":
			if mode == "guest" and not welcomed:
				host_not_found_signal.emit()
				_send_mqtt_hello() # tenta já pelo relay
		"OFFER":
			if mode == "host":
				_host_accept_offer(str(msg.get("src", "")), msg.get("payload", {}))
		"ANSWER":
			if mode == "guest" and _guest_pc != null:
				var sdp: Dictionary = msg.get("payload", {}).get("sdp", {})
				_guest_pc.set_remote_description(str(sdp.get("type", "answer")), str(sdp.get("sdp", "")))
		"CANDIDATE":
			var c: Dictionary = msg.get("payload", {}).get("candidate", {})
			var media = str(c.get("sdpMid", "0"))
			var idx = int(c.get("sdpMLineIndex", 0))
			var cand = str(c.get("candidate", ""))
			if mode == "guest" and _guest_pc != null:
				_guest_pc.add_ice_candidate(media, idx, cand)
			elif mode == "host":
				var p: Dictionary = _peers.get(str(msg.get("src", "")), {})
				if not p.is_empty() and p.pc != null:
					p.pc.add_ice_candidate(media, idx, cand)

# ---------- MQTT (relay fallback) ----------
func _connect_mqtt() -> void:
	_mqtt_topic = "mini-sayans-godot-v1/%s/room" % code.to_lower()
	_mqtt = WebSocketPeer.new()
	_mqtt_state = 1
	_mqtt_buf.clear()
	_mqtt.supported_protocols = PackedStringArray(["mqtt"])
	_mqtt.connect_to_url(mqtt_url)

func _mqtt_enc_len(n: int) -> PackedByteArray:
	var out = PackedByteArray()
	while true:
		var b = n % 128
		n /= 128
		if n > 0: b |= 0x80
		out.append(b)
		if n == 0: break
	return out

func _mqtt_enc_str(s: String) -> PackedByteArray:
	var b = s.to_utf8_buffer()
	var out = PackedByteArray()
	out.append((b.size() >> 8) & 0xff)
	out.append(b.size() & 0xff)
	out.append_array(b)
	return out

func _mqtt_packet(ptype: int, payload: PackedByteArray) -> PackedByteArray:
	var out = PackedByteArray([ptype])
	out.append_array(_mqtt_enc_len(payload.size()))
	out.append_array(payload)
	return out

func _mqtt_send_connect() -> void:
	var cid = "ms-%s-%d" % [mode, _rng.randi_range(1, 999999999)]
	var vh = _mqtt_enc_str("MQTT")
	vh.append_array(PackedByteArray([4, 0x02, 0, 60])) # MQTT 3.1.1, clean, keepalive 60
	vh.append_array(_mqtt_enc_str(cid))
	_mqtt.put_packet(_mqtt_packet(0x10, vh))
	_mqtt_state = 2

func _mqtt_subscribe() -> void:
	var payload = PackedByteArray([0, 1])
	payload.append_array(_mqtt_enc_str(_mqtt_topic))
	payload.append(0)
	_mqtt.put_packet(_mqtt_packet(0x82, payload))

func _mqtt_publish(envelope: Dictionary) -> void:
	if _mqtt_state != 3: return
	var payload = _mqtt_enc_str(_mqtt_topic)
	payload.append_array(JSON.stringify(envelope).to_utf8_buffer())
	_mqtt.put_packet(_mqtt_packet(0x30, payload))

func _mqtt_parse() -> void:
	while _mqtt_buf.size() >= 2:
		# remaining length (varint)
		var mult = 1
		var rlen = 0
		var pos = 1
		var ok = false
		while pos < _mqtt_buf.size() and pos <= 5:
			var b = _mqtt_buf[pos]
			rlen += (b & 0x7f) * mult
			mult *= 128
			pos += 1
			if b & 0x80 == 0:
				ok = true
				break
		if not ok or _mqtt_buf.size() < pos + rlen:
			return
		var ptype = _mqtt_buf[0] & 0xf0
		var body = _mqtt_buf.slice(pos, pos + rlen)
		_mqtt_buf = _mqtt_buf.slice(pos + rlen)
		match ptype:
			0x20: # CONNACK
				if body.size() >= 2 and body[1] == 0:
					_mqtt_state = 3
					_mqtt_subscribe()
					if mode == "guest" and _join_t > 6.0 and not welcomed:
						_send_mqtt_hello()
			0x30: # PUBLISH
				if body.size() < 2: continue
				var tlen = (body[0] << 8) | body[1]
				if body.size() < 2 + tlen: continue
				var payload = body.slice(2 + tlen).get_string_from_utf8()
				var env = JSON.parse_string(payload)
				if env is Dictionary:
					_on_mqtt_envelope(env)

func _on_mqtt_envelope(env: Dictionary) -> void:
	var dst = str(env.get("dst", ""))
	var src = str(env.get("src", ""))
	var msg: Dictionary = env.get("msg", {})
	if mode == "host":
		if dst != "host" or src == "host" or src == "": return
		if not _peers.has(src):
			_peers[src] = {"transport": "mqtt", "pc": null, "dc": null, "peer_id": "", "session": src}
		peer_message.emit(src, msg)
	else:
		if dst != session and dst != "all": return
		if src != "host": return
		if not welcomed:
			mark_welcomed("mqtt")
		peer_message.emit("host", msg)

func _send_mqtt_hello() -> void:
	if mode != "guest" or welcomed or _mqtt_hello_sent: return
	if _mqtt_state != 3: return
	_mqtt_hello_sent = true
	# o hello em si é montado pelo main (nome/cor/cabelo); aqui só avisa
	peer_message.emit("__mqtt_ready__", {"type": "__mqtt_ready__"})

# ---------- laço ----------
func _process(delta: float) -> void:
	if closed or mode == "": return
	# sinalização
	_ws.poll()
	var ws_state = _ws.get_ready_state()
	if ws_state == WebSocketPeer.STATE_OPEN:
		_heartbeat_t -= delta
		if _heartbeat_t <= 0.0:
			_heartbeat_t = 5.0
			_sig_send({"type": "HEARTBEAT"})
		while _ws.get_available_packet_count() > 0:
			var msg = JSON.parse_string(_ws.get_packet().get_string_from_utf8())
			if msg is Dictionary:
				_on_sig_msg(msg)
	elif ws_state == WebSocketPeer.STATE_CLOSED and _ws_open:
		_ws_open = false
		if mode == "host":
			_connect_signaling() # tenta registrar o código de novo
	# MQTT
	_mqtt.poll()
	var ms = _mqtt.get_ready_state()
	if _mqtt_state == 1 and ms == WebSocketPeer.STATE_OPEN:
		_mqtt_send_connect()
	elif _mqtt_state >= 2 and ms == WebSocketPeer.STATE_OPEN:
		while _mqtt.get_available_packet_count() > 0:
			_mqtt_buf.append_array(_mqtt.get_packet())
		_mqtt_parse()
		_mqtt_ping_t -= delta
		if _mqtt_ping_t <= 0.0 and _mqtt_state == 3:
			_mqtt_ping_t = 20.0
			_mqtt.put_packet(PackedByteArray([0xc0, 0x00]))
	elif ms == WebSocketPeer.STATE_CLOSED and _mqtt_state > 0:
		_mqtt_state = 0
		# reconecta o relay (host precisa continuar alcançável)
		_connect_mqtt()
	# WebRTC convidado
	if mode == "guest":
		_join_t += delta
		if _guest_pc != null:
			_guest_pc.poll()
		if _guest_dc != null:
			_guest_dc.poll()
			if _guest_dc.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
				if not welcomed and guest_transport == "":
					guest_transport = "rtc"
					peer_message.emit("__rtc_open__", {"type": "__rtc_open__"})
				while _guest_dc.get_available_packet_count() > 0:
					var msg2 = JSON.parse_string(_guest_dc.get_packet().get_string_from_utf8())
					if msg2 is Dictionary:
						if not welcomed:
							mark_welcomed("rtc")
						peer_message.emit("host", msg2)
		if not welcomed and _join_t > 6.0:
			_send_mqtt_hello()
	# WebRTC host: canais dos convidados
	if mode == "host":
		var gone: Array = []
		for key in _peers.keys():
			var p: Dictionary = _peers[key]
			if p.transport != "rtc": continue
			if p.pc != null: p.pc.poll()
			if p.dc == null: continue
			p.dc.poll()
			var st: int = p.dc.get_ready_state()
			if st == WebRTCDataChannel.STATE_OPEN:
				while p.dc.get_available_packet_count() > 0:
					var msg3 = JSON.parse_string(p.dc.get_packet().get_string_from_utf8())
					if msg3 is Dictionary:
						# hello traz a session; reindexa o peer por ela
						var sess = str(msg3.get("session", ""))
						if sess != "" and key != sess:
							_peers[sess] = p
							p.session = sess
							_peers.erase(key)
							key = sess
						peer_message.emit(key, msg3)
			elif st == WebRTCDataChannel.STATE_CLOSED and str(p.get("session", "")) != "":
				gone.append(key)
		for key in gone:
			_peers.erase(key)
			peer_gone.emit(key)
