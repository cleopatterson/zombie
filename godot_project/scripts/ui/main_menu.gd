extends Control

@onready var start_button: Button = $VBox/StartButton
@onready var quit_button: Button = $VBox/QuitButton

var _loading_label: Label

func _ready() -> void:
	start_button.pressed.connect(_on_start_pressed)
	quit_button.pressed.connect(_on_quit_pressed)
	GameManager.change_state(GameManager.GameState.TITLE)
	AudioManager.play_menu_music()
	_setup_loading_label()

func _setup_loading_label() -> void:
	_loading_label = Label.new()
	_loading_label.text = "Generating scenario..."
	_loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_loading_label.add_theme_color_override("font_color", Color(0.8, 0.9, 1.0))
	_loading_label.add_theme_font_size_override("font_size", 14)
	_loading_label.set_anchors_preset(Control.PRESET_CENTER)
	_loading_label.position.y += 40.0
	_loading_label.visible = false
	add_child(_loading_label)

func _on_start_pressed() -> void:
	start_button.disabled = true
	quit_button.disabled = true
	AudioManager.stop_menu_music()
	GameManager.start_game()

	# If the scenario is already ready (cached from previous run, or already generated),
	# skip straight to the level.
	if GameMaster.has_scenario():
		_on_scenario_ready(GameMaster.current_scenario)
		return

	# Show loading UI while Claude (or fallback) generates the scenario.
	start_button.visible = false
	quit_button.visible = false
	_loading_label.visible = true
	_animate_loading_label()

	# Apply the scenario to the mission manager when ready, then load the level.
	GameMaster.scenario_ready.connect(_on_scenario_ready, CONNECT_ONE_SHOT)
	GameMaster.generate_scenario()

func _animate_loading_label() -> void:
	# Pulse the loading label alpha while waiting
	var tween: Tween = create_tween().set_loops()
	tween.tween_property(_loading_label, "modulate:a", 0.3, 0.7)
	tween.tween_property(_loading_label, "modulate:a", 1.0, 0.7)

func _on_scenario_ready(scenario: Dictionary) -> void:
	# Apply the scenario to the mission manager (hints update etc.)
	MissionManager.apply_scenario(scenario)
	# zombie_spawner in the level handles the rest (Harvey, backpack, principal, NPC prompts).
	SceneTransition.transition_to("res://scenes/levels/school_hallway.tscn")

func _on_quit_pressed() -> void:
	get_tree().quit()
