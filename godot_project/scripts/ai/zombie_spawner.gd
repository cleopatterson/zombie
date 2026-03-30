extends Node

@export var spawn_interval: float = 30.0
@export var passive_spawn_count: int = 2
@export var horde_base_count: int = 15

var _spawn_timer: float = 0.0
var _player: Node2D = null

# Spawn points — spread across all 3 floors
var _spawn_points: Array[Dictionary] = [
	{"x": 648, "y": 1316, "floor": 2},   # Ground floor left
	{"x": 1800, "y": 1316, "floor": 2},   # Ground floor right
	{"x": 648, "y": 916, "floor": 1},     # Floor 1 left
	{"x": 1408, "y": 916, "floor": 1},    # Floor 1 right
	{"x": 648, "y": 516, "floor": 0},     # Floor 2 left
	{"x": 1408, "y": 516, "floor": 0},    # Floor 2 right
]

const MIN_PLAYER_DISTANCE: float = 300.0

func _ready() -> void:
	_spawn_timer = 10.0  # First passive spawn after 10 seconds

	# Auto-start game if running scene directly (state still TITLE)
	if GameManager.current_state == GameManager.GameState.TITLE:
		GameManager.start_game()

	call_deferred("_find_player")
	call_deferred("_do_initial_spawn")
	GameManager.horde_triggered.connect(_on_horde_triggered)

	# Apply the AI Game Master scenario to this level.
	# If it's already been generated (normal game start), apply immediately.
	# If not (e.g. scene opened directly from editor), wait for the signal.
	if GameMaster.has_scenario():
		call_deferred("_apply_scenario", GameMaster.current_scenario)
	else:
		GameMaster.scenario_ready.connect(_apply_scenario, CONNECT_ONE_SHOT)

func _find_player() -> void:
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		_player = players[0] as Node2D

func _do_initial_spawn() -> void:
	# Spread initial zombies across all 3 floors for better distribution
	_spawn_zombie_at(Vector2(1000, 1316), GameConstants.ZombieType.SHAMBLER)  # Ground
	_spawn_zombie_at(Vector2(1200, 916), GameConstants.ZombieType.RUNNER)     # Floor 1
	_spawn_zombie_at(Vector2(800, 516), GameConstants.ZombieType.STALKER)     # Floor 2
	_spawn_zombie_at(Vector2(1500, 916), GameConstants.ZombieType.SHAMBLER)   # Floor 1

func _process(delta: float) -> void:
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return

	_spawn_timer -= delta
	if _spawn_timer <= 0.0:
		_spawn_timer = spawn_interval
		_passive_spawn()

func _passive_spawn() -> void:
	if not PopulationManager.can_spawn():
		return

	var count: int = mini(passive_spawn_count, 2)
	for i: int in range(count):
		if not PopulationManager.can_spawn():
			break
		var point: Dictionary = _get_safe_spawn_point()
		if point.is_empty():
			continue
		var ztype: int = _pick_zombie_type()
		var pos: Vector2 = Vector2(float(point["x"]), float(point["y"]))
		_spawn_zombie_at(pos, ztype)
		print("Spawned %s at (%d, %d) — total: %d" % [
			GameConstants.ZombieType.keys()[ztype],
			int(point["x"]), int(point["y"]),
			PopulationManager.zombie_count
		])

func _on_horde_triggered(wave: int) -> void:
	var count: int = horde_base_count + (wave - 1) * 5
	for i: int in range(count):
		if not PopulationManager.can_spawn():
			break
		var delay: float = randf_range(0.0, 3.0)
		get_tree().create_timer(delay).timeout.connect(func() -> void:
			if PopulationManager.can_spawn():
				var point: Dictionary = _spawn_points[randi() % _spawn_points.size()]
				var ztype: int = _pick_zombie_type()
				_spawn_zombie_at(Vector2(float(point["x"]), float(point["y"])), ztype)
		)

func _get_safe_spawn_point() -> Dictionary:
	var shuffled: Array[Dictionary] = _spawn_points.duplicate()
	shuffled.shuffle()
	for point: Dictionary in shuffled:
		if _player and is_instance_valid(_player):
			var spawn_pos: Vector2 = Vector2(float(point["x"]), float(point["y"]))
			if spawn_pos.distance_to(_player.global_position) >= MIN_PLAYER_DISTANCE:
				return point
	# Fallback: return furthest point from player
	if not shuffled.is_empty():
		return shuffled[0]
	return {}

func _pick_zombie_type() -> int:
	var elapsed: float = GameManager.elapsed_time
	var roll: float = randf()

	if elapsed < 60.0:  # 0-1 min: mostly shamblers, some runners
		if roll < 0.7:
			return GameConstants.ZombieType.SHAMBLER
		return GameConstants.ZombieType.RUNNER
	elif elapsed < 120.0:  # 1-2 min: shamblers + runners + stalkers
		if roll < 0.4:
			return GameConstants.ZombieType.SHAMBLER
		elif roll < 0.7:
			return GameConstants.ZombieType.RUNNER
		return GameConstants.ZombieType.STALKER
	elif elapsed < 180.0:  # 2-3 min: all types, brutes appear
		if roll < 0.3:
			return GameConstants.ZombieType.SHAMBLER
		elif roll < 0.55:
			return GameConstants.ZombieType.RUNNER
		elif roll < 0.8:
			return GameConstants.ZombieType.STALKER
		return GameConstants.ZombieType.BRUTE
	else:  # 3+ min: full mix, more heavies
		if roll < 0.25:
			return GameConstants.ZombieType.SHAMBLER
		elif roll < 0.5:
			return GameConstants.ZombieType.RUNNER
		elif roll < 0.75:
			return GameConstants.ZombieType.STALKER
		return GameConstants.ZombieType.BRUTE

func _spawn_zombie_at(pos: Vector2, ztype: int) -> void:
	var zombie_scene: PackedScene = preload("res://prefabs/zombie.tscn")
	var zombie: Node2D = zombie_scene.instantiate() as Node2D
	zombie.global_position = pos
	zombie.set("zombie_type", ztype)
	zombie.set("use_llm", ztype != GameConstants.ZombieType.SHAMBLER)
	get_tree().current_scene.add_child(zombie)

# ─── Scenario Application (Phase 3 + Phase 4) ──────────────────────────────

## Called once when GameMaster.scenario_ready fires (or immediately if ready).
## Applies all scenario-driven content to the loaded level.
func _apply_scenario(scenario: Dictionary) -> void:
	print("[ZombieSpawner] Applying scenario to level.")

	# Phase 2 hook — update mission hints with dynamic locations
	MissionManager.apply_scenario(scenario)

	# Auto-start all three required missions
	MissionManager.start_mission("get_school_bag")
	MissionManager.start_mission("rescue_harvey")
	MissionManager.start_mission("find_master_key")

	# Phase 3: reposition Harvey, spawn backpack + principal + office door
	_reposition_harvey(str(scenario.get("harvey", {}).get("location", "")))
	_spawn_backpack(str(scenario.get("backpack", {}).get("location", "")))
	_spawn_principal_zombie(str(scenario.get("principal_zombie", {}).get("floor", "")))
	_spawn_office_door()

	# Phase 4: inject personalised Ollama system prompts into every NPC
	_apply_npc_prompts()

## Move Harvey to the room chosen by the AI Game Master.
func _reposition_harvey(location: String) -> void:
	var target_pos: Vector2 = _harvey_spawn_pos(location)
	if target_pos == Vector2.ZERO:
		print("[ZombieSpawner] Unknown Harvey location '%s', keeping default." % location)
		return
	for npc: Node in get_tree().get_nodes_in_group("npcs"):
		if npc is FriendController:
			(npc as Node2D).global_position = target_pos
			print("[ZombieSpawner] Harvey moved to %s (%v)." % [location, target_pos])
			return

## Spawn the school bag collectible at the AI-chosen location.
func _spawn_backpack(location: String) -> void:
	var pos: Vector2 = _bag_spawn_pos(location)
	if pos == Vector2.ZERO:
		print("[ZombieSpawner] Unknown backpack location '%s', skipping." % location)
		return
	_spawn_collectible_item(
		pos,
		"school_bag", "Your School Bag",
		"get_school_bag", "complete",
		Color(0.4, 0.25, 0.1)  # brown bag colour
	)
	print("[ZombieSpawner] Backpack spawned at %s (%v)." % [location, pos])

## Spawn Mr Schuster on the top floor (always).
func _spawn_principal_zombie(_floor_id: String) -> void:
	var pos: Vector2 = _principal_spawn_pos("top")
	if pos == Vector2.ZERO:
		print("[ZombieSpawner] Unknown principal floor, skipping.")
		return
	if not PopulationManager.can_spawn():
		# Force-register so the cap doesn't block this special zombie
		pass
	var zombie_scene: PackedScene = preload("res://prefabs/zombie.tscn")
	var zombie: Node2D = zombie_scene.instantiate() as Node2D
	zombie.global_position = pos
	zombie.set("zombie_type", GameConstants.ZombieType.SHAMBLER)  # uses shambler anims
	zombie.set("use_llm", false)   # rule-based patrol
	zombie.set("is_principal", true)
	get_tree().current_scene.add_child(zombie)
	print("[ZombieSpawner] Mr Schuster spawned on top floor (%v)." % [pos])

## Spawn the principal's office locked door on Floor 1 mid-hallway.
func _spawn_office_door() -> void:
	var door: PrincipalOfficeDoor = PrincipalOfficeDoor.new()
	get_tree().current_scene.add_child(door)
	door.global_position = Vector2(1280.0, 884.0)
	print("[ZombieSpawner] Principal's office door spawned.")

## Set scenario-aware Ollama system prompts on all NPCs in the scene (Phase 4).
func _apply_npc_prompts() -> void:
	if not GameMaster.has_scenario():
		return
	var scenario: Dictionary = GameMaster.current_scenario
	var narrative: String = str(scenario.get("scenario_narrative", ""))

	for npc: Node in get_tree().get_nodes_in_group("npcs"):
		var npc_id: String = str(npc.get("npc_id"))
		if npc_id.is_empty():
			continue

		if npc is FriendController:
			# Harvey gets a custom prompt referencing why he was hiding
			var harvey_backstory: String = str(scenario.get("harvey", {}).get("backstory", ""))
			npc.set("system_prompt", _build_harvey_prompt(narrative, harvey_backstory))
		else:
			var prompt: String = GameMaster.get_npc_system_prompt(npc_id)
			if not prompt.is_empty():
				npc.set("system_prompt", prompt)

	print("[ZombieSpawner] NPC system prompts applied for %d NPCs." % get_tree().get_nodes_in_group("npcs").size())

## Programmatically instantiate a CollectibleItem with visual and prompt.
func _spawn_collectible_item(
		pos: Vector2,
		item_id: String, item_name: String,
		mission_id: String, mission_action: String,
		visual_color: Color) -> void:
	var item: CollectibleItem = CollectibleItem.new()
	item.item_id = item_id
	item.item_name = item_name
	item.mission_id = mission_id
	item.mission_action = mission_action

	var cshape: CollisionShape2D = CollisionShape2D.new()
	var circle: CircleShape2D = CircleShape2D.new()
	circle.radius = 24.0
	cshape.shape = circle
	item.add_child(cshape)

	var visual: ColorRect = ColorRect.new()
	visual.size = Vector2(20.0, 20.0)
	visual.position = Vector2(-10.0, -20.0)
	visual.color = visual_color
	item.add_child(visual)

	var plabel: Label = Label.new()
	plabel.name = "PromptLabel"
	plabel.text = "Press E — " + item_name
	plabel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plabel.position = Vector2(-60.0, -36.0)
	plabel.size = Vector2(120.0, 16.0)
	plabel.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	plabel.add_theme_color_override("font_color", Color(1.0, 1.0, 0.7))
	plabel.add_theme_font_size_override("font_size", 9)
	plabel.visible = false
	item.add_child(plabel)

	get_tree().current_scene.add_child(item)
	item.global_position = pos

# ─── Position look-up tables ────────────────────────────────────────────────
# Right rooms: X≈3040 | Left rooms: X≈-480
# Ground (Y=1316) | Floor 1 (Y=916) | Top (Y=516)

func _harvey_spawn_pos(location: String) -> Vector2:
	match location:
		"gym":          return Vector2(3040.0, 1316.0)   # ground floor right
		"classroom_a":  return Vector2(-480.0, 916.0)    # floor 1 left
		"locker_room":  return Vector2(3040.0, 916.0)    # floor 1 right
		"library":      return Vector2(-480.0, 516.0)    # top floor left
		"computer_lab": return Vector2(3040.0, 516.0)    # top floor right (default)
	return Vector2.ZERO

func _bag_spawn_pos(location: String) -> Vector2:
	match location:
		"gym":          return Vector2(2900.0, 1316.0)
		"science_lab":  return Vector2(-340.0, 1316.0)
		"library":      return Vector2(-340.0, 516.0)
		"locker_room":  return Vector2(2900.0, 916.0)
		"computer_lab": return Vector2(2900.0, 516.0)
	return Vector2.ZERO

func _principal_spawn_pos(floor_id: String) -> Vector2:
	match floor_id:
		"ground":  return Vector2(1280.0, 1316.0)
		"floor1":  return Vector2(1280.0, 916.0)
		"top":     return Vector2(1280.0, 516.0)
	return Vector2.ZERO

func _build_harvey_prompt(narrative: String, backstory: String) -> String:
	return ("You are Harvey, Archie's best friend. You were hiding in the school when the zombie outbreak started.\n\n"
		+ "THE SITUATION:\n" + narrative + "\n\n"
		+ "WHY YOU WERE HIDING:\n" + backstory + "\n\n"
		+ "Archie has now rescued you and you're following him, trying to escape together. "
		+ "You're scared but relieved to not be alone. Keep responses to 1-2 sentences. "
		+ "React with appropriate fear and occasional dark humour -- you and Archie are mates.")
