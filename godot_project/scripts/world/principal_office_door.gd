class_name PrincipalOfficeDoor
extends Area2D

## Locked door on Floor 1 hallway (≈X=1280, Y=884).
## Step 2 of the "find_master_key" mission chain:
##   principal zombie killed → keycard dropped  ← CollectibleItem handles step 1 advance
##   player uses this door with keycard         ← this script handles step 2 advance
##   master key spawned inside                  ← CollectibleItem handles mission complete

signal unlocked

var _is_unlocked: bool = false
var _master_key_spawned: bool = false
var _player_in_range: bool = false
var _player_ref: Node2D = null
var _prompt_label: Label

func _ready() -> void:
	add_to_group("interactables")
	collision_layer = 8
	collision_mask = 2  # Player layer

	# Collision shape
	var cshape: CollisionShape2D = CollisionShape2D.new()
	var rect: RectangleShape2D = RectangleShape2D.new()
	rect.size = Vector2(48.0, 96.0)
	cshape.shape = rect
	add_child(cshape)

	# Door visual — a dark panel with a sign
	var door_visual: ColorRect = ColorRect.new()
	door_visual.size = Vector2(44.0, 80.0)
	door_visual.position = Vector2(-22.0, -80.0)
	door_visual.color = Color(0.22, 0.14, 0.08)  # dark wood
	add_child(door_visual)

	var sign_label: Label = Label.new()
	sign_label.text = "Principal's\nOffice"
	sign_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sign_label.position = Vector2(-22.0, -72.0)
	sign_label.size = Vector2(44.0, 30.0)
	sign_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	sign_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.6))
	sign_label.add_theme_font_size_override("font_size", 7)
	add_child(sign_label)

	# Prompt label
	_prompt_label = Label.new()
	_prompt_label.name = "PromptLabel"
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.position = Vector2(-80.0, -100.0)
	_prompt_label.size = Vector2(160.0, 16.0)
	_prompt_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_prompt_label.add_theme_font_size_override("font_size", 9)
	_prompt_label.visible = false
	add_child(_prompt_label)

	_update_prompt()

	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)

func _unhandled_input(event: InputEvent) -> void:
	if not _player_in_range:
		return
	if not event.is_action_pressed("interact"):
		return

	if not GameManager.has_item("keycard"):
		GameManager.show_message("The door is locked. You need the principal's keycard.", 3.0)
		return

	if not _is_unlocked:
		_unlock_door()
	elif not _master_key_spawned:
		# Re-entering: spawn key again if not already spawned
		_spawn_master_key()

func _unlock_door() -> void:
	_is_unlocked = true
	unlocked.emit()

	# Advance mission: step 1 → step 2 ("Get the master key from inside the office")
	MissionManager.advance_mission("find_master_key")
	GameManager.show_message("Unlocked the Principal's Office!", 3.0)
	AudioManager.play_door_open()

	# Change visual to show open door
	var door_visual: ColorRect = get_node_or_null("ColorRect") as ColorRect
	if door_visual:
		door_visual.color = Color(0.12, 0.08, 0.04, 0.4)  # faded/open

	_update_prompt()
	_spawn_master_key()

func _spawn_master_key() -> void:
	if _master_key_spawned:
		return
	_master_key_spawned = true

	var master_key: CollectibleItem = CollectibleItem.new()
	master_key.item_id = "master_key"
	master_key.item_name = "Master Key"
	master_key.mission_id = "find_master_key"
	master_key.mission_action = "complete"

	var cshape: CollisionShape2D = CollisionShape2D.new()
	var circle: CircleShape2D = CircleShape2D.new()
	circle.radius = 20.0
	cshape.shape = circle
	master_key.add_child(cshape)

	var visual: ColorRect = ColorRect.new()
	visual.size = Vector2(16.0, 10.0)
	visual.position = Vector2(-8.0, -10.0)
	visual.color = Color(0.8, 0.6, 0.1)  # dark gold
	master_key.add_child(visual)

	var plabel: Label = Label.new()
	plabel.name = "PromptLabel"
	plabel.text = "Press E — Master Key"
	plabel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plabel.position = Vector2(-60.0, -28.0)
	plabel.size = Vector2(120.0, 16.0)
	plabel.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	plabel.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	plabel.add_theme_font_size_override("font_size", 9)
	plabel.visible = false
	master_key.add_child(plabel)

	get_tree().current_scene.add_child(master_key)
	# Place the key slightly inside the office (to the left of the door)
	master_key.global_position = global_position + Vector2(-60.0, 0.0)
	GameManager.show_message("The master key is inside the office!", 3.0)

func _on_body_entered(body: Node2D) -> void:
	if body.is_in_group("player"):
		_player_in_range = true
		_player_ref = body
		_prompt_label.visible = true

func _on_body_exited(body: Node2D) -> void:
	if body.is_in_group("player"):
		_player_in_range = false
		_player_ref = null
		_prompt_label.visible = false

func _update_prompt() -> void:
	if _is_unlocked:
		_prompt_label.text = "[E] — Enter office"
		_prompt_label.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))
	else:
		_prompt_label.text = "[E] — Principal's Office (locked)"
		_prompt_label.add_theme_color_override("font_color", Color(1.0, 0.6, 0.3))
