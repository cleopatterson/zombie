extends Control

@onready var title_label: Label = $Panel/VBox/TitleLabel
@onready var message_label: Label = $Panel/VBox/MessageLabel
@onready var grade_label: Label = $Panel/VBox/GradeLabel
@onready var title_rank_label: Label = $Panel/VBox/TitleRankLabel
@onready var badge_label: Label = $Panel/VBox/BadgeLabel
@onready var stats_container: VBoxContainer = $Panel/VBox/StatsContainer
@onready var retry_button: Button = $Panel/VBox/ButtonRow/RetryButton
@onready var menu_button: Button = $Panel/VBox/ButtonRow/MenuButton

const TYPE_NAMES: Dictionary = {
	GameConstants.ZombieType.SHAMBLER: "Shamblers",
	GameConstants.ZombieType.RUNNER: "Runners",
	GameConstants.ZombieType.STALKER: "Stalkers",
	GameConstants.ZombieType.BRUTE: "Brutes",
}

const LABEL_COLOR: Color = Color(0.75, 0.75, 0.8, 0.9)
const VALUE_COLOR: Color = Color(1.0, 0.85, 0.2)
const DIM_COLOR: Color = Color(0.5, 0.5, 0.55, 0.6)
const TOTAL_COLOR: Color = Color(0.3, 1.0, 0.5)

func _ready() -> void:
	visible = false
	retry_button.pressed.connect(_on_retry)
	menu_button.pressed.connect(_on_menu)
	GameManager.state_changed.connect(_on_state_changed)

func _on_state_changed(new_state: GameManager.GameState) -> void:
	match new_state:
		GameManager.GameState.GAME_OVER:
			title_label.text = "YOU DIED"
			title_label.add_theme_color_override("font_color", Color(1, 0.3, 0.3))
			message_label.text = "The zombies got you..."
			_build_stats(false)
			_request_narrative_summary()
			visible = true
		GameManager.GameState.VICTORY:
			_show_ending()
			_build_stats(true)
			_request_narrative_summary()
			visible = true
		_:
			visible = false

## Ask the CombatNarrator (Gemma 4) for a cinematic summary of the run.
## Falls back to a template if Ollama is unavailable. Replaces the default
## message_label once the response arrives.
func _request_narrative_summary() -> void:
	# Show a placeholder while Gemma 4 thinks
	CombatNarrator.generate_game_over_summary(func(text: String) -> void:
		if not is_instance_valid(self):
			return
		if text.is_empty():
			return
		message_label.text = text
		message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	)

func _show_ending() -> void:
	match GameManager.last_ending:
		GameManager.EndingType.GOOD:
			title_label.text = "YOU ESCAPED!"
			title_label.add_theme_color_override("font_color", Color(0.3, 1, 0.3))
			message_label.text = "You and Harvey made it out alive!"
		GameManager.EndingType.NEUTRAL:
			title_label.text = "YOU ESCAPED"
			title_label.add_theme_color_override("font_color", Color(1, 1, 0.5))
			message_label.text = "You made it out, but left Harvey behind..."
		GameManager.EndingType.BAD:
			title_label.text = "YOU ESCAPED..."
			title_label.add_theme_color_override("font_color", Color(1, 0.6, 0.3))
			message_label.text = "You made it out... but Harvey didn't."

func _build_stats(is_victory: bool) -> void:
	# Clear previous stats
	for child: Node in stats_container.get_children():
		child.queue_free()

	var summary: Dictionary = ScoreManager.get_summary()
	var grade: Dictionary = summary["grade"] as Dictionary
	var badges: Array = summary.get("badges", []) as Array

	# Grade display
	grade_label.text = str(grade["grade"])
	grade_label.add_theme_color_override("font_color", grade["color"] as Color)
	title_rank_label.text = str(grade["title"])
	title_rank_label.add_theme_color_override("font_color", grade["color"] as Color)

	# Badges
	if badges.size() > 0:
		var badge_texts: PackedStringArray = PackedStringArray()
		for b: Variant in badges:
			var bd: Dictionary = b as Dictionary
			badge_texts.append(str(bd["icon"]) + " " + str(bd["name"]))
		badge_label.text = " ".join(badge_texts)
		badge_label.add_theme_color_override("font_color", VALUE_COLOR)
	else:
		badge_label.text = ""

	# Stats rows
	_add_separator()

	# Kill breakdown
	var total_kills: int = int(summary["total_kills"])
	var kill_score: int = int(summary["kill_score"])
	if total_kills > 0:
		_add_stat_row("Zombies Killed  x%d" % total_kills, str(kill_score))
		var kills_by_type: Dictionary = summary["kills_by_type"] as Dictionary
		for z_type: int in [GameConstants.ZombieType.SHAMBLER, GameConstants.ZombieType.RUNNER, GameConstants.ZombieType.STALKER, GameConstants.ZombieType.BRUTE]:
			var count: int = int(kills_by_type.get(z_type, 0))
			if count > 0:
				var type_name: String = str(TYPE_NAMES.get(z_type, "Unknown"))
				_add_sub_row("  %s x%d" % [type_name, count])
		if summary["principal_killed"]:
			_add_sub_row("  Principal x1")
	else:
		_add_stat_row("Zombies Killed", "0")

	var best_combo: int = int(summary["best_combo"])
	if best_combo >= 2:
		_add_stat_row("Best Combo", "x%d" % best_combo)

	# Quest score
	var quest_score: int = int(summary["quest_score"])
	if quest_score > 0:
		_add_stat_row("Quests", str(quest_score))

	# Victory-only bonuses
	if is_victory:
		var npc_bonus: int = int(summary["npc_bonus"])
		if npc_bonus > 0:
			@warning_ignore("integer_division")
			var npc_count: int = npc_bonus / ScoreManager.NPC_SURVIVOR_POINTS
			_add_stat_row("NPC Survivors  x%d" % npc_count, str(npc_bonus))

		var time_bonus: int = int(summary["time_bonus"])
		if time_bonus > 0:
			_add_stat_row("Time Bonus", str(time_bonus))

		var eff_bonus: int = int(summary["efficiency_bonus"])
		if eff_bonus > 0:
			_add_stat_row("Low Damage", str(eff_bonus))

		var wpn_bonus: int = int(summary["weapon_variety_bonus"])
		if wpn_bonus > 0:
			var wpn_count: int = int(summary["weapons_used"])
			_add_stat_row("Weapons Used  x%d" % wpn_count, str(wpn_bonus))

		var ending_bonus: int = int(summary["ending_bonus"])
		if ending_bonus > 0:
			_add_stat_row("Ending Bonus", str(ending_bonus))

	# Total
	_add_separator()
	_add_total_row("TOTAL", str(int(summary["total_score"])))

func _add_stat_row(label_text: String, value_text: String) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER

	var lbl: Label = Label.new()
	lbl.text = label_text
	lbl.add_theme_font_size_override("font_size", 7)
	lbl.add_theme_color_override("font_color", LABEL_COLOR)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)

	var val: Label = Label.new()
	val.text = value_text
	val.add_theme_font_size_override("font_size", 7)
	val.add_theme_color_override("font_color", VALUE_COLOR)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(val)

	stats_container.add_child(row)

func _add_sub_row(text: String) -> void:
	var lbl: Label = Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 6)
	lbl.add_theme_color_override("font_color", DIM_COLOR)
	stats_container.add_child(lbl)

func _add_total_row(label_text: String, value_text: String) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER

	var lbl: Label = Label.new()
	lbl.text = label_text
	lbl.add_theme_font_size_override("font_size", 9)
	lbl.add_theme_color_override("font_color", TOTAL_COLOR)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)

	var val: Label = Label.new()
	val.text = value_text
	val.add_theme_font_size_override("font_size", 9)
	val.add_theme_color_override("font_color", TOTAL_COLOR)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(val)

	stats_container.add_child(row)

func _add_separator() -> void:
	var sep: HSeparator = HSeparator.new()
	sep.add_theme_constant_override("separation", 2)
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.55, 0.51, 0.35, 0.3)
	sep.add_theme_stylebox_override("separator", style)
	stats_container.add_child(sep)

func _on_retry() -> void:
	get_tree().paused = false
	GameManager.start_game()
	SceneTransition.transition_to("res://scenes/levels/school_hallway.tscn")

func _on_menu() -> void:
	get_tree().paused = false
	GameManager.change_state(GameManager.GameState.TITLE)
	SceneTransition.transition_to("res://scenes/main_menu.tscn")
