class_name Interactable
extends Area2D

signal interacted(body: Node2D)

@export var prompt_text: String = "Press E to interact"

var player_in_range: bool = false
var _player_ref: Node2D = null

func _ready() -> void:
	add_to_group("interactables")
	collision_layer = 8
	collision_mask = 2
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)

func _unhandled_input(event: InputEvent) -> void:
	if player_in_range and event.is_action_pressed("interact"):
		_do_interact()

func _do_interact() -> void:
	if _player_ref:
		interacted.emit(_player_ref)

func _on_body_entered(body: Node2D) -> void:
	if body.is_in_group("player"):
		player_in_range = true
		_player_ref = body
		_show_prompt(true)

func _on_body_exited(body: Node2D) -> void:
	if body.is_in_group("player"):
		player_in_range = false
		_player_ref = null
		_show_prompt(false)

func _show_prompt(visible_flag: bool) -> void:
	var label: Label = get_node_or_null("PromptLabel") as Label
	if label:
		label.visible = visible_flag
