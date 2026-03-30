class_name RoomDoor
extends Interactable

## Label shown above the door (e.g. "Library", "Gym")
@export var door_label: String = "Room"
## If true, door starts open (no blocker). Use for return doors or pre-opened doors.
@export var starts_open: bool = false
## Seconds to wait after player leaves before auto-closing.
@export var close_delay: float = 1.5

var is_open: bool = false
var _close_timer: float = -1.0
var _player_inside: bool = false

func _ready() -> void:
	super._ready()
	is_open = starts_open
	_update_prompt()
	_update_door_visual()

func _process(delta: float) -> void:
	if _close_timer > 0.0:
		_close_timer -= delta
		if _close_timer <= 0.0:
			_close_timer = -1.0
			_close_door()

# Override Interactable — trigger on W/Up instead of E
func _unhandled_input(event: InputEvent) -> void:
	if player_in_range and event.is_action_pressed("move_up"):
		if not is_open:
			_open_door()

func _open_door() -> void:
	is_open = true
	_player_inside = true
	_close_timer = -1.0  # Cancel any pending close
	_update_prompt()
	_update_door_visual()
	AudioManager.play_door_open()
	GameManager.show_message("Opened " + door_label)

func _close_door() -> void:
	if _player_inside:
		# Player still near door — don't close yet, retry shortly
		_close_timer = 0.5
		return
	is_open = false
	_update_prompt()
	_update_door_visual()

# Override base class body tracking to also manage auto-close
func _on_body_entered(body: Node2D) -> void:
	super._on_body_entered(body)
	if body.is_in_group("player"):
		_player_inside = true
		_close_timer = -1.0  # Cancel close while player is here

func _on_body_exited(body: Node2D) -> void:
	super._on_body_exited(body)
	if body.is_in_group("player"):
		_player_inside = false
		if is_open and not starts_open:
			_close_timer = close_delay  # Start countdown to close

func _update_prompt() -> void:
	var label: Label = get_node_or_null("PromptLabel") as Label
	if label:
		if is_open:
			label.text = door_label
			label.visible = false
		else:
			label.text = "[W] Open"
			label.visible = player_in_range

func _update_door_visual() -> void:
	# Fade/hide the door visual
	var door_node: CanvasItem = get_node_or_null("DoorSprite") as CanvasItem
	if door_node:
		door_node.visible = not is_open
	# Also hide door frame
	var frame_node: CanvasItem = get_node_or_null("DoorFrame") as CanvasItem
	if frame_node:
		frame_node.visible = not is_open
	# Toggle collision blocker — this is the key mechanic
	# When closed: blocker collision is enabled, player can't walk through
	# When open: blocker collision disabled, player walks through freely
	var blocker: StaticBody2D = get_node_or_null("DoorBlocker") as StaticBody2D
	if blocker:
		blocker.set_deferred("process_mode", Node.PROCESS_MODE_DISABLED if is_open else Node.PROCESS_MODE_INHERIT)
		var blocker_shape: CollisionShape2D = blocker.get_node_or_null("BlockerShape") as CollisionShape2D
		if blocker_shape:
			blocker_shape.set_deferred("disabled", is_open)
