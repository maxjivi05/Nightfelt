class_name SeatSheet
extends Sheet


func _init() -> void:
	super(tr("Seats"), 900)


func _ready() -> void:
	super()
	body.add_child(SeatMap.new())
	var stand := Kit.button(tr("Stand up"))
	stand.pressed.connect(SeatMap.ask_to_stand)
	stand.visible = not Online.watching()
	footer.add_child(stand)
	var invite := Kit.button(tr("Invite friends"))
	invite.pressed.connect(func(): Kit.open(FriendsSheet.new()))
	footer.add_child(invite)
