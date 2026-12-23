class_name CreditsSheet
extends Sheet

const PARTS := [
	["Court cards", "Drawn from the English pattern court figures by Dmitry Fomin, released to the public domain (CC0). Recolored and gilded for this deck. Every other card, cover and icon was made for Nightfelt."],
	["Materials and light", "Walnut, velvet, leather and the room lighting are based on Poly Haven scans, released under CC0."],
	["Voice", "Voice chat uses the Opus codec by the Xiph.Org Foundation and contributors, under the BSD license."],
	["Type", "Bodoni Moda by the Bodoni Moda Project Authors and Hanken Grotesk by the Hanken Grotesk Project Authors, both under the SIL Open Font License 1.1."],
	["Notifications", "Invites on Android use the Firebase Cloud Messaging client by Google, under the Apache License 2.0."],
	["Engine", "Built with Godot Engine and godot-cpp, under the MIT license. Dice shadows use a ray test based on work by Inigo Quilez, under the MIT license."]]


func _init() -> void:
	super(tr("Credits"), 960)
	for part in PARTS:
		var c := Kit.column(10)
		c.add_child(Kit.label(tr(part[0]), 40, Kit.BRASS, false, 650))
		c.add_child(Kit.paragraph(tr(part[1]), 36, Kit.IVORY.darkened(0.12)))
		body.add_child(c)
	var licenses := Kit.button(tr("Open source licenses"))
	licenses.pressed.connect(func():
		licenses.queue_free()
		_licenses())
	body.add_child(licenses)


func _licenses() -> void:
	for file in ["BodoniModa-OFL.txt", "HankenGrotesk-OFL.txt", "Opus-BSD.txt"]:
		body.add_child(Kit.paragraph(FileAccess.get_file_as_string("res://fonts/" + file), 24))
	body.add_child(Kit.paragraph(Engine.get_license_text(), 24))
	for part in Engine.get_copyright_info():
		var lines: Array = part.parts.map(func(p): return "%s (%s)" % ["; ".join(p.copyright), p.license])
		body.add_child(Kit.paragraph("%s\n%s" % [part.name, "\n".join(lines)], 24))
	var texts := Engine.get_license_info()
	for name in texts:
		body.add_child(Kit.paragraph("%s\n\n%s" % [name, texts[name]], 24))
