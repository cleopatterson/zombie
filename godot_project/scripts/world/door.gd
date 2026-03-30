class_name Door
extends Interactable

@export var target_scene: String = ""
@export var requires_quest: String = ""  # Quest ID that must be completed to use this door
@export var locked_message: String = "The door won't budge..."

var _locked_label: Label

func _ready() -> void:
	super._ready()
	prompt_text = "Press E to enter"
	interacted.connect(_on_door_interacted)

	# Add a locked message label (hidden by default)
	_locked_label = Label.new()
	_locked_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_locked_label.position = Vector2(-80, -140)
	_locked_label.size = Vector2(160, 20)
	_locked_label.add_theme_color_override("font_color", Color(1, 0.4, 0.3))
	_locked_label.add_theme_font_size_override("font_size", 10)
	_locked_label.visible = false
	add_child(_locked_label)

func _on_door_interacted(body: Node2D) -> void:
	# Check escape requirements via MissionManager
	if requires_quest == "escape_school":
		if MissionManager.can_escape():
			_play_push_animation(body)
			QuestTracker.complete_quest("escape_school")
			GameManager.victory()
			return
		# Give specific feedback about what's missing
		if not GameManager.has_item("school_bag"):
			_show_locked_message_text("You need your school bag!")
		elif not GameManager.has_item("exit_cleared") and not GameManager.has_item("master_key"):
			_show_locked_message_text("The exit is barricaded! Find a way to open it.")
		return

	# Check quest gate
	if not requires_quest.is_empty() and not QuestTracker.is_completed(requires_quest):
		_show_locked_message()
		return

	if not target_scene.is_empty():
		await _play_push_animation(body)
		SceneTransition.transition_to(target_scene)

func _play_push_animation(body: Node2D) -> void:
	if body is PlayerController:
		var player: PlayerController = body as PlayerController
		var sprite: AnimatedSprite2D = player.sprite
		if sprite.sprite_frames.has_animation("push"):
			player.transition_active = true
			player.velocity = Vector2.ZERO
			sprite.play("push")
			await sprite.animation_finished
			player.transition_active = false

func _show_locked_message() -> void:
	_show_locked_message_text(locked_message)

func _show_locked_message_text(text: String) -> void:
	_locked_label.text = text
	_locked_label.visible = true
	_locked_label.modulate.a = 1.0
	var tween: Tween = create_tween()
	tween.tween_interval(2.0)
	tween.tween_property(_locked_label, "modulate:a", 0.0, 0.5)
	tween.tween_callback(func() -> void:
		_locked_label.visible = false
		_locked_label.modulate.a = 1.0
	)
