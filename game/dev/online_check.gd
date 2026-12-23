extends SceneTree


var failures := 0
var said: Array = []


func _init() -> void:
	_run.call_deferred()


func _expect(ok: bool, what: String) -> void:
	print("ok   " if ok else "FAIL ", what)
	if not ok:
		failures += 1


func _wire() -> RefCounted:
	var source := GDScript.new()
	source.source_code = "extends Wire\nvar out: Array\nfunc send(m: Dictionary) -> bool:\n\tif live:\n\t\tout.append(m)\n\treturn live\nfunc poll() -> void:\n\tpass\n"
	source.reload()
	var w: RefCounted = source.new("", "")
	w.out = said
	return w


func _state(blocked: Array) -> Dictionary:
	return {"t": "me", "me": {"id": "a", "nick": "Ada", "code": "C"}, "quiet": false, "friends": [], "asks": [], "blocked": blocked, "invites": []}


func _node(file: String) -> Node:
	var net: Node = load("res://net/online.gd").new()
	net.path = file
	return net


func _run() -> void:
	var file := "user://check_online.json"
	var real := ProjectSettings.globalize_path(file)
	var net := _node(file)
	net.me = {"id": "a", "secret": "s", "nick": "Ada", "code": "C"}
	_expect(net._save(), "an account is saved")
	var before := FileAccess.get_file_as_string(file)
	OS.execute("ln", ["-s", "/dev/full", real + ".tmp"])
	net.me.nick = "Changed"
	_expect(not net._save(), "a full disk is noticed")
	_expect(FileAccess.get_file_as_string(file) == before, "a full disk keeps the saved account")
	OS.execute("rm", [real + ".tmp"])
	net.me.nick = "Ada"

	net.block("x", true)
	net.block("y", true)
	net.block("y", false)
	_expect(net.is_blocked("x") and not net.is_blocked("y") and said.is_empty(), "blocks wait while offline")
	net.free()
	net = _node(file)
	net.me = JSON.parse_string(FileAccess.get_file_as_string(file))
	_expect(net.is_blocked("x"), "waiting blocks survive a restart")
	net._line = _wire()
	net._line.live = true
	net._on_me(_state([]))
	_expect(said == [{"t": "block", "id": "x"}], "the first block is sent on connect")
	net._on_me(_state([{"id": "x", "nick": "X", "code": "X"}]))
	_expect(said.size() == 2 and said[1] == {"t": "block", "id": "y"}, "the next block follows")
	net._on_me({"t": "error", "why": "unknown", "on": "block"})
	_expect(said.size() == 3 and said[2] == {"t": "unblock", "id": "y"}, "a refused block does not hold up the rest")
	net._on_me(_state([{"id": "x", "nick": "X", "code": "X"}]))
	_expect(not net.me.has("blocks") and not JSON.parse_string(FileAccess.get_file_as_string(file)).has("blocks"), "the queue empties")
	net._line = null
	net.free()
	DirAccess.remove_absolute(real)
	print("PASSED" if failures == 0 else "FAILED")
	quit(1 if failures else 0)
