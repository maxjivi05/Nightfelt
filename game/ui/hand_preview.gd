class_name HandPreview
extends Control

const SAMPLES := {
	"blackbird": [56, 13, 9, 4, 27, 20, 37, 33, 55, 46],
	"spades": [51, 47, 40, 12, 7, 24, 16, 37, 34, 28],
	"hearts": [51, 49, 41, 12, 5, 23, 15, 38, 35, 27],
	"euchre": [48, 9, 12, 7, 22, 25, 38, 34],
	"rummy": [51, 41, 42, 43, 5, 18, 31, 24, 12, 27],
	"shanghai": [52, 51, 44, 5, 18, 31, 24, 11, 37, 8]}
const TRUMP := {"blackbird": 1, "spades": 3, "euchre": 3}

var _kind := ""
var _ids: Array = []


func _init() -> void:
	custom_minimum_size.y = 170
	mouse_filter = MOUSE_FILTER_IGNORE


func show_hand(kind: String, want: Dictionary) -> void:
	_kind = kind
	_ids = Games.arrange(kind, SAMPLES[kind], TRUMP.get(kind, -1), want)
	queue_redraw()


func _draw() -> void:
	var card := Vector2(104, 150)
	var step := minf(card.x + 6, (size.x - card.x) / maxf(_ids.size() - 1, 1))
	var font := Kit.font(false, 700)
	var face := Kit.box(Color("f3ecdd"), 14, Color("b9ae98"), 2, Vector2.ZERO)
	for i in _ids.size():
		var id: int = _ids[i]
		var s := Games.suit(_kind, id)
		var at := Vector2(i * step, 10)
		draw_style_box(face, Rect2(at, card))
		var ink := Color("22262e")
		if s < 4:
			ink = Games.suit_color(_kind, s).darkened(0.25) if _kind == "blackbird" or s in [1, 2] else ink
			draw_texture_rect(Games.suit_icon(_kind, s), Rect2(at + Vector2(12, 74), Vector2(48, 48)), false, ink)
		elif _kind == "blackbird":
			draw_texture_rect(load("res://icons/feather.png"), Rect2(at + Vector2(12, 40), Vector2(56, 56)), false, ink)
		else:
			draw_texture_rect(load("res://icons/crown.png"), Rect2(at + Vector2(12, 40), Vector2(56, 56)), false, ink)
		if s < 4:
			draw_string(font, at + Vector2(12, 56), _name(id), HORIZONTAL_ALIGNMENT_LEFT, -1, 46, ink)


func _name(id: int) -> String:
	if _kind == "blackbird":
		return str(id % 14 + 1)
	var n := id % 54 % 13 + 2
	return {11: "J", 12: "Q", 13: "K", 14: "A"}.get(n, str(n))
