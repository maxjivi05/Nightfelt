class_name Wire
extends RefCounted

signal opened
signal told(message: Dictionary)
signal heard(bytes: PackedByteArray)
signal shut(code: int, was_live: bool)

const PING := 25_000
const SILENCE := 40_000
const DIAL := 12_000
const BUFFER := 1 << 21

var url := ""
var secret := ""
var live := false
var wanted := true
var _peer: WebSocketPeer
var _tries := 0
var _retry_at := 0
var _dialed := 0
var _heard := 0
var _pinged := 0


func _init(address: String, bearer: String) -> void:
	url = address
	secret = bearer


func gone() -> bool:
	return _peer == null and not wanted


func send(message: Dictionary) -> bool:
	return live and _peer.send_text(JSON.stringify(message)) == OK


func send_bytes(bytes: PackedByteArray) -> bool:
	return live and _peer.send(bytes, WebSocketPeer.WRITE_MODE_BINARY) == OK


func close() -> void:
	wanted = false
	if _peer:
		_peer.close(1000)


func nudge() -> void:
	var now := Time.get_ticks_msec()
	_tries = 0
	_retry_at = now
	if live:
		_peer.send_text("ping")
		_pinged = now
		_heard = now - SILENCE + 4000
	elif _peer and now - _dialed > 3000:
		_peer = null


func poll() -> void:
	var now := Time.get_ticks_msec()
	if _peer == null:
		if wanted and now >= _retry_at:
			_dial(now)
		return
	_peer.poll()
	if not live and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		live = true
		_tries = 0
		_heard = now
		_pinged = now
		opened.emit()
	while _peer and _peer.get_available_packet_count() > 0:
		var packet := _peer.get_packet()
		_heard = now
		if not _peer.was_string_packet():
			heard.emit(packet)
			continue
		var text := packet.get_string_from_utf8()
		if text == "pong":
			continue
		var message = JSON.parse_string(text)
		if message is Dictionary:
			told.emit(message)
	if _peer == null:
		return
	if _peer.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		_lost(_peer.get_close_code(), now)
	elif now - (_heard if live else _dialed) > (SILENCE if live else DIAL):
		_peer.close()
		_lost(-1, now)
	elif live and now - _pinged > PING:
		_pinged = now
		_peer.send_text("ping")


func _dial(now: int) -> void:
	_peer = WebSocketPeer.new()
	_peer.handshake_headers = PackedStringArray(["Authorization: Bearer " + secret])
	_peer.inbound_buffer_size = BUFFER
	_peer.max_queued_packets = 4096
	_dialed = now
	if _peer.connect_to_url(url) != OK:
		_lost(-1, now)


func _lost(code: int, now: int) -> void:
	var was := live
	_peer = null
	live = false
	if code == 1000 or (code >= 4000 and code <= 4003):
		wanted = false
	_retry_at = now + int(minf(30_000.0, 500.0 * pow(2.0, _tries)) * randf_range(0.7, 1.3))
	_tries += 1
	shut.emit(code, was)
