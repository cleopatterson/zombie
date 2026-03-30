extends Control

@onready var health_bar: ProgressBar = $StatsPanel/VBox/HealthBar
@onready var hp_text: Label = $StatsPanel/VBox/HpText
@onready var weapon_label: Label = $StatsPanel/VBox/WeaponRow/WeaponLabel
@onready var bag_tag: Label = $StatsPanel/VBox/WeaponRow/BagTag
@onready var durability_bar: ProgressBar = $StatsPanel/VBox/DurabilityBar
@onready var score_label: Label = $QuestPanel/VBox/ScoreRow/ScoreLabel
@onready var timer_label: Label = $QuestPanel/VBox/TimerRow/TimerLabel
@onready var survivor_item: Label = $ChromeBar/HBox/SurvivorItem
@onready var friend_item: Label = $ChromeBar/HBox/FriendItem
@onready var journal_button: Button = $ChromeBar/HBox/JournalButton
@onready var message_label: Label = $MessageLabel
@onready var journal_overlay: ColorRect = $JournalOverlay
@onready var journal_close_button: Button = $JournalOverlay/JournalPanel/VBox/TitleRow/JournalCloseButton
@onready var tab_content: VBoxContainer = $JournalOverlay/JournalPanel/VBox/TabContent
@onready var tab0_btn: Button = $JournalOverlay/JournalPanel/VBox/TabRow/Tab0
@onready var tab1_btn: Button = $JournalOverlay/JournalPanel/VBox/TabRow/Tab1
@onready var tab2_btn: Button = $JournalOverlay/JournalPanel/VBox/TabRow/Tab2

var _current_weapon_name: String = "Fists"
var _player_stats: PlayerStats
var _message_tween: Tween
var _damage_flash: ColorRect
var _vignette_rect: ColorRect
var _current_hp: int = 100
var _max_hp: int = 100
var _journal_open: bool = false
var _current_tab: int = 0
var _quest_hint_text: String = ""

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	call_deferred("_connect_to_player")
	QuestTracker.quest_hint_changed.connect(_on_quest_hint_changed)
	_on_quest_hint_changed(QuestTracker.get_current_hint())
	PopulationManager.npc_count_changed.connect(_on_npc_count_changed)
	_on_npc_count_changed(PopulationManager.npc_count)
	GameManager.message_requested.connect(_show_message)
	GameManager.countdown_updated.connect(_on_countdown_updated)
	ScoreManager.score_changed.connect(_on_score_changed)

	journal_button.pressed.connect(_toggle_journal.bind(0))
	journal_close_button.pressed.connect(_close_journal)
	tab0_btn.pressed.connect(_switch_tab.bind(0))
	tab1_btn.pressed.connect(_switch_tab.bind(1))
	tab2_btn.pressed.connect(_switch_tab.bind(2))
	_set_button_prop_icon(journal_button, "prop_47", "Journal")

	_damage_flash = ColorRect.new()
	_damage_flash.color = Color(1, 0, 0, 0)
	_damage_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_damage_flash.anchors_preset = Control.PRESET_FULL_RECT
	add_child(_damage_flash)

	_vignette_rect = ColorRect.new()
	_vignette_rect.color = Color(0.5, 0, 0, 0)
	_vignette_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette_rect.anchors_preset = Control.PRESET_FULL_RECT
	_vignette_rect.visible = false
	add_child(_vignette_rect)

func _connect_to_player() -> void:
	var players := get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return
	var player := players[0]
	_player_stats = player.get_node("PlayerStats") as PlayerStats
	if _player_stats:
		_player_stats.hp_changed.connect(_on_hp_changed)
		_player_stats.weapon_changed.connect(_on_weapon_changed)
		_player_stats.durability_changed.connect(_on_durability_changed)
		_player_stats.weapon_broke.connect(_on_weapon_broke)
		_player_stats.damage_taken.connect(_on_player_damage_flash)
		_player_stats.ability_gained.connect(_on_ability_gained)
		_player_stats.consumable_added.connect(_on_consumable_changed)
		_player_stats.consumable_used.connect(_on_consumable_changed)
		# Initialize
		_on_hp_changed(_player_stats.hp, _player_stats.max_hp)
		_on_weapon_changed(_player_stats.current_weapon)

func _process(_delta: float) -> void:
	_update_friend_status()
	_update_weapon_display()
	# Low HP vignette
	if _max_hp > 0:
		var hp_ratio: float = float(_current_hp) / float(_max_hp)
		if hp_ratio < 0.3:
			var intensity: float = (0.3 - hp_ratio) / 0.3 * 0.4
			_vignette_rect.color = Color(0.5, 0, 0, intensity)
			_vignette_rect.visible = true
		else:
			_vignette_rect.visible = false

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("inventory"):
		_toggle_journal(0)  # Missions tab default
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("map"):
		_toggle_journal(1)  # Map tab
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("missions"):
		_toggle_journal(0)  # Missions tab
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel") and _journal_open:
		_close_journal()
		get_viewport().set_input_as_handled()

# ── Journal overlay ──────────────────────────────────────────────────

func _toggle_journal(tab: int = -1) -> void:
	if _journal_open:
		_close_journal()
		return
	_journal_open = true
	journal_overlay.visible = true
	get_tree().paused = true
	if tab >= 0:
		_switch_tab(tab)
	else:
		_switch_tab(_current_tab)

func _close_journal() -> void:
	_journal_open = false
	journal_overlay.visible = false
	get_tree().paused = false

func _switch_tab(index: int) -> void:
	_current_tab = index
	# Update tab button styles - active tab gets brighter
	var tabs: Array[Button] = [tab0_btn, tab1_btn, tab2_btn]
	for i: int in range(3):
		if i == index:
			tabs[i].add_theme_color_override("font_color", Color(1.0, 0.95, 0.7, 1.0))
			tabs[i].add_theme_stylebox_override("normal", _active_tab_style())
		else:
			tabs[i].add_theme_color_override("font_color", Color(0.6, 0.58, 0.45, 0.7))
			tabs[i].remove_theme_stylebox_override("normal")

	# Clear and rebuild content
	for child: Node in tab_content.get_children():
		child.queue_free()

	match index:
		0: _build_missions_tab()
		1: _build_map_tab()
		2: _build_inventory_tab()

func _active_tab_style() -> StyleBoxFlat:
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = Color(0.45, 0.42, 0.3, 0.4)
	s.border_color = Color(0.7, 0.65, 0.4, 0.5)
	s.set_border_width_all(1)
	s.set_corner_radius_all(3)
	return s

# ── Missions tab ─────────────────────────────────────────────────────

func _build_missions_tab() -> void:
	# Quest hint at top if available
	if not _quest_hint_text.is_empty():
		var hint_lbl: Label = Label.new()
		hint_lbl.text = _quest_hint_text
		hint_lbl.add_theme_font_size_override("font_size", 10)
		hint_lbl.add_theme_color_override("font_color", Color(0.78, 0.75, 0.55, 0.85))
		hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
		tab_content.add_child(hint_lbl)

		var hint_sep: HSeparator = HSeparator.new()
		hint_sep.add_theme_constant_override("separation", 4)
		tab_content.add_child(hint_sep)

	# Show all missions (active and complete)
	var has_any: bool = false
	for mission_id: String in MissionManager.missions:
		var m: Dictionary = MissionManager.missions[mission_id]
		var state: int = int(m["state"])
		if state == MissionManager.MissionState.NOT_STARTED:
			continue
		has_any = true

		var is_complete: bool = MissionManager.is_mission_complete(mission_id)
		var is_required: bool = bool(m.get("required", false))

		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		tab_content.add_child(row)

		# Status icon
		var status_lbl: Label = Label.new()
		if is_complete:
			status_lbl.text = "\u2713"
			status_lbl.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3, 1.0))
		else:
			status_lbl.text = "\u25cb"
			status_lbl.add_theme_color_override("font_color", Color(0.78, 0.75, 0.55, 0.7))
		status_lbl.add_theme_font_size_override("font_size", 10)
		row.add_child(status_lbl)

		# Mission name + objective
		var name_lbl: Label = Label.new()
		var mission_name: String = str(m["name"])
		if is_required:
			mission_name += " *"
		if is_complete:
			name_lbl.text = mission_name + " (Complete)"
			name_lbl.add_theme_color_override("font_color", Color(0.5, 0.8, 0.5, 0.7))
		else:
			name_lbl.text = mission_name
			name_lbl.add_theme_color_override("font_color", Color(0.87, 0.87, 0.87, 1.0))
		name_lbl.add_theme_font_size_override("font_size", 10)
		row.add_child(name_lbl)

		# Current objective for active missions
		if not is_complete:
			var obj_lbl: Label = Label.new()
			obj_lbl.text = "    " + MissionManager.get_current_objective(mission_id)
			obj_lbl.add_theme_font_size_override("font_size", 9)
			obj_lbl.add_theme_color_override("font_color", Color(0.78, 0.75, 0.55, 0.6))
			obj_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
			tab_content.add_child(obj_lbl)

	if not has_any:
		var empty: Label = Label.new()
		empty.text = "No missions yet \u2014 explore and talk to NPCs"
		empty.add_theme_font_size_override("font_size", 10)
		empty.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5, 0.5))
		tab_content.add_child(empty)

# ── Map tab ──────────────────────────────────────────────────────────

func _build_map_tab() -> void:
	# Layout constants
	var room_w: float = 100.0
	var room_h: float = 48.0
	var hall_w: float = 100.0
	var floor_gap: float = 10.0

	# Determine player zone for the position indicator
	var player_zone: String = _get_player_zone()

	var floor_names: Array[String] = ["Floor 2", "Floor 1", "Ground"]
	var left_rooms: Array[String] = ["Library", "Classroom A", "Science Lab"]
	var right_rooms: Array[String] = ["Comp Lab", "Locker Room", "Gym"]
	var zone_keys: Array[String] = ["top", "mid", "gnd"]
	# Room background icon numbers for thumbnails
	var left_icons: Array[int] = [8, 15, 80]
	var right_icons: Array[int] = [125, 45, 37]

	for i: int in range(3):
		# Floor row container
		var row: HBoxContainer = HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 2)
		tab_content.add_child(row)

		# Left room with thumbnail
		var left_box: PanelContainer = _make_room_box(
			left_rooms[i], room_w, room_h,
			player_zone == zone_keys[i] + "_left",
			left_icons[i]
		)
		row.add_child(left_box)

		# Hallway bar
		var hall: PanelContainer = _make_hallway_bar(
			floor_names[i], hall_w, room_h,
			player_zone == zone_keys[i] + "_hall"
		)
		row.add_child(hall)

		# Right room with thumbnail
		var right_box: PanelContainer = _make_room_box(
			right_rooms[i], room_w, room_h,
			player_zone == zone_keys[i] + "_right",
			right_icons[i]
		)
		row.add_child(right_box)

		# Exit marker on ground floor right
		if i == 2:
			var exit_lbl: Label = Label.new()
			exit_lbl.text = " EXIT \u2192"
			exit_lbl.add_theme_font_size_override("font_size", 10)
			exit_lbl.add_theme_color_override("font_color", Color(1, 0.3, 0.3, 1.0))
			row.add_child(exit_lbl)

		# Stairs connector between floors (except after last)
		if i < 2:
			var stair_row: HBoxContainer = HBoxContainer.new()
			stair_row.alignment = BoxContainer.ALIGNMENT_CENTER
			stair_row.custom_minimum_size.y = floor_gap
			tab_content.add_child(stair_row)

			var spacer: Control = Control.new()
			spacer.custom_minimum_size.x = 120.0
			stair_row.add_child(spacer)

			var stair_label: Label = Label.new()
			stair_label.text = "\u25bc stairs \u25bc"
			stair_label.add_theme_font_size_override("font_size", 8)
			stair_label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.6, 0.6))
			stair_row.add_child(stair_label)

# ── Inventory tab ────────────────────────────────────────────────────

func _build_inventory_tab() -> void:
	# WEAPON section
	var weapon_header: Label = _make_section_header("WEAPON")
	tab_content.add_child(weapon_header)
	var weapon_lbl: Label = Label.new()
	weapon_lbl.text = _current_weapon_name
	weapon_lbl.add_theme_font_size_override("font_size", 11)
	weapon_lbl.add_theme_color_override("font_color", Color(0.87, 0.87, 0.87, 1))
	tab_content.add_child(weapon_lbl)

	# Separator
	tab_content.add_child(_make_section_sep())

	# PERKS section
	tab_content.add_child(_make_section_header("PERKS"))
	var has_perks: bool = false
	if _player_stats:
		for key: String in _player_stats.abilities:
			if _player_stats.abilities[key]:
				has_perks = true
				var slot: Label = Label.new()
				slot.text = key.replace("_", " ").capitalize()
				slot.add_theme_font_size_override("font_size", 10)
				slot.add_theme_color_override("font_color", Color(0.87, 0.8, 0.4, 1))
				tab_content.add_child(slot)
	if not has_perks:
		var empty: Label = Label.new()
		empty.text = "None"
		empty.add_theme_font_size_override("font_size", 10)
		empty.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5, 0.5))
		tab_content.add_child(empty)

	tab_content.add_child(_make_section_sep())

	# ITEMS section
	tab_content.add_child(_make_section_header("ITEMS"))
	var has_items: bool = false
	if _player_stats:
		for c: Dictionary in _player_stats.consumables:
			has_items = true
			var item_name: String = str(c.get("name", "?"))
			tab_content.add_child(_make_item_slot(item_name + " [Q]", _get_item_icon(item_name), Color(0.47, 0.87, 0.67, 1)))
	if GameManager.has_item("school_bag"):
		has_items = true
		tab_content.add_child(_make_prop_item_slot("School Bag", "prop_47", Color(0.47, 0.87, 0.67, 1)))
	if GameManager.has_item("ruler"):
		has_items = true
		tab_content.add_child(_make_prop_item_slot("Ruler", "prop_43", Color(0.87, 0.75, 0.4, 1)))
	if GameManager.has_item("fire_extinguisher"):
		has_items = true
		tab_content.add_child(_make_prop_item_slot("Fire Ext.", "prop_54", Color(1.0, 0.45, 0.3, 1)))
	if GameManager.has_item("key_pass"):
		has_items = true
		tab_content.add_child(_make_prop_item_slot("Key Pass", "prop_50", Color(1.0, 0.85, 0.3, 1)))
	if not has_items:
		var empty: Label = Label.new()
		empty.text = "None"
		empty.add_theme_font_size_override("font_size", 10)
		empty.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5, 0.5))
		tab_content.add_child(empty)

func _make_section_header(text: String) -> Label:
	var lbl: Label = Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 8)
	lbl.add_theme_color_override("font_color", Color(0.71, 0.67, 0.47, 0.7))
	return lbl

func _make_section_sep() -> HSeparator:
	var sep: HSeparator = HSeparator.new()
	sep.add_theme_constant_override("separation", 4)
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.55, 0.51, 0.35, 0.2)
	sep.add_theme_stylebox_override("separator", style)
	return sep

# ── Stats / signals (kept as-is) ────────────────────────────────────

func _on_hp_changed(current: int, maximum: int) -> void:
	health_bar.max_value = maximum
	health_bar.value = current
	_current_hp = current
	_max_hp = maximum
	hp_text.text = "%d / %d" % [current, maximum]

func _on_weapon_changed(weapon_type: int) -> void:
	var data: Dictionary = GameConstants.WEAPONS.get(weapon_type, {})
	_current_weapon_name = data.get("name", "Fists")
	_update_weapon_display()

func _on_durability_changed(current: int, maximum: int) -> void:
	if maximum <= 0:
		durability_bar.visible = false
		return
	durability_bar.visible = true
	durability_bar.max_value = maximum
	durability_bar.value = current

func _on_weapon_broke() -> void:
	_show_message("Weapon broke!", 2.0)
	durability_bar.visible = false

func _on_quest_hint_changed(hint: String) -> void:
	_quest_hint_text = hint

func _on_npc_count_changed(count: int) -> void:
	survivor_item.text = "\u263a Survivors: %d" % count
	if count == 0:
		survivor_item.add_theme_color_override("font_color", Color(1, 0.3, 0.3))
	else:
		survivor_item.add_theme_color_override("font_color", Color(0.53, 0.87, 0.53))

func _update_friend_status() -> void:
	if not GameManager.friend_rescued:
		friend_item.text = "Find Harvey"
		friend_item.add_theme_color_override("font_color", Color(0.47, 0.73, 0.93))
	elif not GameManager.friend_alive:
		friend_item.text = "Harvey: Dead"
		friend_item.add_theme_color_override("font_color", Color(1, 0.3, 0.3))
	else:
		friend_item.text = "Harvey: Following"
		friend_item.add_theme_color_override("font_color", Color(0.3, 1, 0.5))

const WEAPON_ICONS: Dictionary = {
	"Fists": "\u270a",       # fist
	"Bat": "\u2694",         # swords
	"Knife": "\u2620",       # skull
	"Pipe": "\u2694",        # swords
	"Ruler": "\u2694",       # swords
	"Pistol": "\u25b8",      # triangle
	"Shotgun": "\u25b8\u25b8", # double triangle
	"Fire Extinguisher": "\u2604", # comet
	"Fire Axe": "\u2620",    # skull
}

func _update_weapon_display() -> void:
	var icon: String = WEAPON_ICONS.get(_current_weapon_name, "\u2694")
	weapon_label.text = icon + " " + _current_weapon_name
	if GameManager.has_item("school_bag"):
		bag_tag.text = "Bag \u2713"
		bag_tag.visible = true
	else:
		bag_tag.visible = false

func flash_damage() -> void:
	_damage_flash.color.a = 0.3
	var tw: Tween = create_tween()
	tw.tween_property(_damage_flash, "color:a", 0.0, 0.3)

func _on_player_damage_flash(_amount: int) -> void:
	flash_damage()

func _on_countdown_updated(time_remaining: float) -> void:
	var total_seconds: int = int(time_remaining)
	@warning_ignore("integer_division")
	var minutes: int = total_seconds / 60
	var seconds: int = total_seconds % 60
	timer_label.text = "%d:%02d" % [minutes, seconds]

	if time_remaining < 30.0:
		timer_label.add_theme_color_override("font_color", Color.RED)
		timer_label.visible = fmod(time_remaining, 0.5) > 0.25
	elif time_remaining < 60.0:
		timer_label.add_theme_color_override("font_color", Color.RED)
		timer_label.visible = true
	elif time_remaining < 120.0:
		timer_label.add_theme_color_override("font_color", Color.YELLOW)
		timer_label.visible = true
	else:
		timer_label.add_theme_color_override("font_color", Color.WHITE)
		timer_label.visible = true

func _on_ability_gained(_ability_id: String) -> void:
	pass

func _on_consumable_changed(_item_name: String) -> void:
	pass

func _on_score_changed(total: int, delta: int, source: String) -> void:
	score_label.text = str(total)
	if delta > 0 and source != "reset" and source != "final":
		_spawn_score_popup(delta, source == "kill_combo")

func _spawn_score_popup(pts: int, is_combo: bool) -> void:
	if _player_stats == null:
		return
	var player: Node2D = _player_stats.get_parent() as Node2D
	if player == null:
		return
	var popup: ScorePopup = ScorePopup.new()
	popup.text = "+" + str(pts)
	if is_combo:
		popup.color = Color(1.0, 0.5, 0.1)
	popup.global_position = player.global_position + Vector2(-20, -60)
	player.get_parent().add_child(popup)

func _show_message(text: String, duration: float = 2.0) -> void:
	message_label.text = text
	message_label.visible = true
	message_label.modulate.a = 1.0
	if _message_tween and _message_tween.is_valid():
		_message_tween.kill()
	_message_tween = create_tween()
	_message_tween.tween_interval(duration)
	_message_tween.tween_property(message_label, "modulate:a", 0.0, 0.5)
	_message_tween.tween_callback(func() -> void:
		message_label.visible = false
	)

# ── Helper functions (kept as-is) ───────────────────────────────────

func _make_room_box(room_name: String, w: float, h: float, is_here: bool, icon_num: int) -> PanelContainer:
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(w, h)
	panel.clip_contents = true

	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.15, 0.95)
	style.border_color = Color(0.3, 0.3, 0.4, 0.6) if not is_here else Color(0.3, 1.0, 0.3, 0.9)
	style.set_border_width_all(1 if not is_here else 2)
	style.set_corner_radius_all(4)
	panel.add_theme_stylebox_override("panel", style)

	# Room thumbnail background
	var icon_path: String = "res://assets/backgrounds/school/T_Pixel_School_Icon" + str(icon_num) + ".png"
	var tex: Texture2D = load(icon_path) as Texture2D
	if tex:
		var thumb: TextureRect = TextureRect.new()
		thumb.texture = tex
		thumb.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		thumb.custom_minimum_size = Vector2(w, h)
		thumb.modulate = Color(0.6, 0.6, 0.6, 0.5) if not is_here else Color(0.8, 0.8, 0.8, 0.7)
		thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(thumb)

	# Room name label overlaid on top
	var lbl: Label = Label.new()
	lbl.text = room_name
	if is_here:
		lbl.text += "  [HERE]"
	lbl.add_theme_font_size_override("font_size", 8)
	var font_col: Color = Color(0.75, 0.75, 0.8, 0.9) if not is_here else Color(0.3, 1.0, 0.3, 1.0)
	lbl.add_theme_color_override("font_color", font_col)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(lbl)
	return panel

func _make_hallway_bar(floor_name: String, w: float, h: float, is_here: bool) -> PanelContainer:
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(w, h)

	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.08, 0.12, 0.8) if not is_here else Color(0.12, 0.25, 0.12, 0.9)
	style.border_color = Color(0.25, 0.25, 0.3, 0.3)
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.content_margin_left = 4.0
	style.content_margin_top = 2.0
	panel.add_theme_stylebox_override("panel", style)

	var lbl: Label = Label.new()
	lbl.text = floor_name
	if is_here:
		lbl.text += "  [HERE]"
	lbl.add_theme_font_size_override("font_size", 9)
	var font_col: Color = Color(0.5, 0.5, 0.55, 0.7) if not is_here else Color(0.3, 1.0, 0.3, 1.0)
	lbl.add_theme_color_override("font_color", font_col)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	panel.add_child(lbl)
	return panel

func _get_player_zone() -> String:
	if _player_stats == null:
		return ""
	var player: Node2D = _player_stats.get_parent() as Node2D
	if player == null:
		return ""
	var px: float = player.global_position.x
	var py: float = player.global_position.y

	var floor_key: String
	if py < 736.0:
		floor_key = "top"
	elif py < 1136.0:
		floor_key = "mid"
	else:
		floor_key = "gnd"

	if px < 0.0:
		return floor_key + "_left"
	elif px > 2560.0:
		return floor_key + "_right"
	else:
		return floor_key + "_hall"

func _make_item_slot(item_name: String, icon_num: int, text_color: Color) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)

	# Tiny room thumbnail as item icon
	var icon_path: String = "res://assets/backgrounds/school/T_Pixel_School_Icon" + str(icon_num) + ".png"
	var tex: Texture2D = load(icon_path) as Texture2D
	if tex:
		var icon_panel: PanelContainer = PanelContainer.new()
		icon_panel.custom_minimum_size = Vector2(24, 16)
		icon_panel.clip_contents = true
		var icon_style: StyleBoxFlat = StyleBoxFlat.new()
		icon_style.bg_color = Color(0.15, 0.15, 0.2, 0.8)
		icon_style.set_border_width_all(1)
		icon_style.border_color = text_color * Color(1, 1, 1, 0.4)
		icon_style.set_corner_radius_all(2)
		icon_panel.add_theme_stylebox_override("panel", icon_style)

		var thumb: TextureRect = TextureRect.new()
		thumb.texture = tex
		thumb.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		thumb.custom_minimum_size = Vector2(24, 16)
		thumb.modulate = Color(0.8, 0.8, 0.8, 0.7)
		thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_panel.add_child(thumb)
		row.add_child(icon_panel)

	var lbl: Label = Label.new()
	lbl.text = item_name
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.add_theme_color_override("font_color", text_color)
	row.add_child(lbl)
	return row

func _set_button_prop_icon(btn: Button, prop_name: String, tooltip: String) -> void:
	# Replace button text with just a pixel prop icon, tooltip on hover
	btn.text = ""
	btn.tooltip_text = tooltip
	var icon_path: String = "res://assets/backgrounds/school_new/props/" + prop_name + ".png"
	var tex: Texture2D = load(icon_path) as Texture2D
	if tex == null:
		btn.text = tooltip
		return

	# Use Button's built-in icon for proper centering
	btn.icon = tex
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.expand_icon = true
	btn.custom_minimum_size = Vector2(32, 0)

func _make_prop_item_slot(item_name: String, prop_name: String, text_color: Color) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)

	var icon_path: String = "res://assets/backgrounds/school_new/props/" + prop_name + ".png"
	var tex: Texture2D = load(icon_path) as Texture2D
	if tex:
		var icon_rect: TextureRect = TextureRect.new()
		icon_rect.texture = tex
		icon_rect.expand_mode = TextureRect.EXPAND_FIT_HEIGHT_PROPORTIONAL
		icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
		icon_rect.custom_minimum_size = Vector2(16, 16)
		icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(icon_rect)

	var lbl: Label = Label.new()
	lbl.text = item_name
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.add_theme_color_override("font_color", text_color)
	row.add_child(lbl)
	return row

func _get_item_icon(item_name: String) -> int:
	# Map consumable names to school prop icon numbers
	match item_name.to_lower():
		"bandage", "medkit": return 100
		"energy_drink", "energy drink": return 37
		_: return 1
