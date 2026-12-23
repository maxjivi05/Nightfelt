class_name NameForm
extends VBoxContainer

signal done


func _ready() -> void:
	add_theme_constant_override("separation", 20)
	add_child(Kit.label(tr("Nickname"), 34, Kit.IVORY, false, 600))
	var name_field := Kit.field("", Online.NICK)
	add_child(name_field)
	var go := Kit.button(tr("Continue"), true)
	go.disabled = true
	add_child(go)
	var send := func():
		var nick := name_field.text.strip_edges()
		if nick == "" or go.disabled:
			return
		go.disabled = true
		var why: String = await Online.sign_up(nick)
		if why == "":
			done.emit()
			return
		go.disabled = false
		Kit.toast(Online.explain(why))
	name_field.text_changed.connect(func(text): go.disabled = text.strip_edges() == "")
	name_field.text_submitted.connect(func(_text): send.call())
	go.pressed.connect(send)
