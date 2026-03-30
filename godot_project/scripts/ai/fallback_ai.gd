class_name FallbackAI
extends RefCounted

## Enriched rule-based AI that feels organic:
##  - ALERT phase on first spotting (pause, groan, THEN chase)
##  - Wander pauses & direction changes
##  - Investigation → LINGER (look around before leaving)
##  - Group awareness: spotting a target alerts nearby zombies
##  - Runners re-alert after losing sight and re-acquiring


static func decide(brain: ZombieBrain, zombie_pos: Vector2, stats: Dictionary, delta: float, zombie_type: int = GameConstants.ZombieType.SHAMBLER) -> void:
	brain.action_timer -= delta
	brain.attack_cooldown -= delta

	# --- Stunned overrides everything ---
	if brain.stun_timer > 0.0:
		brain.stun_timer -= delta
		brain.current_action = ZombieBrain.Action.STUNNED
		return

	# --- Currently in ALERT (spotted target, pausing before chase) ---
	if brain.current_action == ZombieBrain.Action.ALERT:
		brain.alert_timer -= delta
		if brain.alert_timer <= 0.0:
			# Alert finished — start chasing
			brain.current_action = ZombieBrain.Action.CHASE
		return

	# --- Currently LINGERING at a noise location ---
	if brain.current_action == ZombieBrain.Action.LINGER:
		brain.linger_timer -= delta
		if brain.linger_timer <= 0.0:
			brain.current_action = ZombieBrain.Action.IDLE
			brain.action_timer = randf_range(0.5, 1.5)
		return

	# Stalker-specific flanking AI
	if zombie_type == GameConstants.ZombieType.STALKER:
		_stalker_decide(brain, zombie_pos, stats)
		return

	# Default AI for all other types
	_default_decide(brain, zombie_pos, stats, zombie_type)


static func _default_decide(brain: ZombieBrain, zombie_pos: Vector2, stats: Dictionary, zombie_type: int = GameConstants.ZombieType.SHAMBLER) -> void:
	var detection_radius: float = float(stats["detection_radius"])
	var attack_range: float = float(stats["attack_range"])

	# --- Find a target ---
	var target: Node2D = _find_nearest_target(zombie_pos, detection_radius)

	if target:
		var dist: float = zombie_pos.distance_to(target.global_position)
		brain.target = target
		brain.target_position = target.global_position
		brain.last_known_target_pos = target.global_position

		# In attack range? Attack immediately
		if dist <= attack_range and brain.attack_cooldown <= 0.0:
			brain.current_action = ZombieBrain.Action.ATTACK
			brain.attack_cooldown = float(stats["attack_cooldown"])
			return

		# First time spotting? Enter ALERT (pause + groan)
		if not brain.has_spotted_target:
			brain.has_spotted_target = true
			_enter_alert(brain, zombie_type)
			_alert_nearby_zombies(zombie_pos, target, zombie_type)
			return

		# Runners re-alert when re-acquiring after losing sight
		if zombie_type == GameConstants.ZombieType.RUNNER:
			if brain.current_action == ZombieBrain.Action.WANDER or brain.current_action == ZombieBrain.Action.IDLE:
				_enter_alert(brain, zombie_type)
				return

		# Already spotted — chase
		brain.current_action = ZombieBrain.Action.CHASE
		return

	# --- No target visible ---
	# If we were chasing, keep heading to last known position
	if brain.has_spotted_target and brain.current_action == ZombieBrain.Action.CHASE:
		if zombie_pos.distance_to(brain.last_known_target_pos) > 16.0:
			brain.target_position = brain.last_known_target_pos
			brain.current_action = ZombieBrain.Action.INVESTIGATE
			return
		else:
			# Arrived at last known position — linger and look around
			brain.has_spotted_target = false
			_enter_linger(brain)
			return

	# Lost target entirely — reset spotted flag
	if brain.has_spotted_target and brain.current_action != ZombieBrain.Action.INVESTIGATE:
		brain.has_spotted_target = false

	# --- Check for noise or wander ---
	_check_noise_or_wander(brain, zombie_pos, stats, zombie_type)


static func _stalker_decide(brain: ZombieBrain, zombie_pos: Vector2, stats: Dictionary) -> void:
	var detection_radius: float = float(stats["detection_radius"])
	var attack_range: float = float(stats["attack_range"])

	# Find player specifically for flanking behaviour
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if not tree:
		return

	var player: Node2D = null
	var players: Array[Node] = tree.get_nodes_in_group("player")
	for p: Node in players:
		if p is Node2D:
			var p2d: Node2D = p as Node2D
			# Same floor check
			if absf(p2d.global_position.y - zombie_pos.y) < 250.0:
				player = p2d
			break

	if not player or zombie_pos.distance_to(player.global_position) > detection_radius:
		# No player in range — fall back to default targeting (NPCs, noise, wander)
		_default_decide(brain, zombie_pos, stats, GameConstants.ZombieType.STALKER)
		return

	var dist_to_player: float = zombie_pos.distance_to(player.global_position)
	brain.target = player
	brain.last_known_target_pos = player.global_position

	# First spot → alert (stalkers get a longer alert — they study the prey)
	if not brain.has_spotted_target:
		brain.has_spotted_target = true
		brain.current_action = ZombieBrain.Action.ALERT
		brain.alert_timer = randf_range(0.8, 1.4)  # longer, deliberate pause
		return

	if dist_to_player <= attack_range and brain.attack_cooldown <= 0.0:
		brain.current_action = ZombieBrain.Action.ATTACK
		brain.attack_cooldown = float(stats["attack_cooldown"])
	elif dist_to_player < 80.0:
		# Too close to flank — just chase
		brain.current_action = ZombieBrain.Action.CHASE
		brain.target_position = player.global_position
	else:
		# Approach from behind — target a position BEHIND the player
		var player_facing: float = sign(player.global_position.x - zombie_pos.x)
		var flank_x: float = player.global_position.x - player_facing * 60.0
		brain.current_action = ZombieBrain.Action.CHASE
		brain.target_position = Vector2(flank_x, player.global_position.y)


static func _enter_alert(brain: ZombieBrain, zombie_type: int) -> void:
	brain.current_action = ZombieBrain.Action.ALERT
	match zombie_type:
		GameConstants.ZombieType.SHAMBLER:
			brain.alert_timer = randf_range(0.5, 0.9)   # slow reaction
		GameConstants.ZombieType.RUNNER:
			brain.alert_timer = randf_range(0.15, 0.3)   # almost instant
		GameConstants.ZombieType.BRUTE:
			brain.alert_timer = randf_range(0.6, 1.0)    # slow but threatening
		_:
			brain.alert_timer = randf_range(0.3, 0.6)


static func _enter_linger(brain: ZombieBrain) -> void:
	brain.current_action = ZombieBrain.Action.LINGER
	brain.linger_timer = randf_range(1.5, 3.0)


static func _alert_nearby_zombies(zombie_pos: Vector2, target: Node2D, _zombie_type: int) -> void:
	## When a zombie spots a target, nearby zombies that are idle/wandering also become aware.
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if not tree:
		return

	var alert_radius: float = 150.0
	for z: Node in tree.get_nodes_in_group("zombies"):
		if z is CharacterBody2D and z.has_method("get") and not z.get("is_dead"):
			var zc: ZombieController = z as ZombieController
			if zc == null:
				continue
			var dist: float = zombie_pos.distance_to(zc.global_position)
			if dist > alert_radius:
				continue
			# Only alert zombies that haven't spotted anything yet
			if not zc.brain.has_spotted_target:
				var can_see: bool = zc.global_position.distance_to(target.global_position) <= float(zc.stats.get("detection_radius", 192.0)) * 1.3
				if can_see:
					zc.brain.has_spotted_target = true
					zc.brain.target = target
					zc.brain.target_position = target.global_position
					zc.brain.last_known_target_pos = target.global_position
					# Stagger their alert timing so they don't all react at once
					zc.brain.current_action = ZombieBrain.Action.ALERT
					zc.brain.alert_timer = randf_range(0.3, 0.8)


static func _check_noise_or_wander(brain: ZombieBrain, zombie_pos: Vector2, stats: Dictionary, zombie_type: int = GameConstants.ZombieType.SHAMBLER) -> void:
	# --- Check for noise ---
	var noise: Variant = NoiseSystem.get_loudest_noise_near(zombie_pos, float(stats["detection_radius"]))
	if noise:
		brain.target_position = noise.position
		brain.current_action = ZombieBrain.Action.INVESTIGATE
		return

	# --- Investigating: check if arrived ---
	if brain.current_action == ZombieBrain.Action.INVESTIGATE:
		if zombie_pos.distance_to(brain.target_position) < 16.0:
			_enter_linger(brain)
		return

	# --- Wander with pauses ---
	if brain.action_timer <= 0.0:
		# Random chance to pause between wanders (shamblers pause more)
		var pause_chance: float = 0.3
		if zombie_type == GameConstants.ZombieType.SHAMBLER:
			pause_chance = 0.45
		elif zombie_type == GameConstants.ZombieType.RUNNER:
			pause_chance = 0.15

		if brain.current_action == ZombieBrain.Action.WANDER and randf() < pause_chance:
			# Pause: stand idle briefly
			brain.current_action = ZombieBrain.Action.IDLE
			brain.action_timer = randf_range(0.8, 2.5)
		else:
			# Wander in a direction
			brain.current_action = ZombieBrain.Action.WANDER
			var directions: Array[float] = [-1.0, 1.0]
			brain.wander_direction = directions.pick_random()
			# Vary wander duration by type
			match zombie_type:
				GameConstants.ZombieType.SHAMBLER:
					brain.action_timer = randf_range(2.0, 6.0)
				GameConstants.ZombieType.RUNNER:
					brain.action_timer = randf_range(1.0, 2.5)
				GameConstants.ZombieType.BRUTE:
					brain.action_timer = randf_range(3.0, 8.0)
				_:
					brain.action_timer = randf_range(2.0, 5.0)


static func _find_nearest_target(from: Vector2, radius: float) -> Node2D:
	## Proximity-based targeting: zombies attack whoever is closest.
	## Player has a slight bias (NPCs must be ~30% closer to steal aggro),
	## and targets must be on the same floor (within 250 Y).
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if not tree:
		return null

	# Player aggro bias: NPCs' effective distance is multiplied by this,
	# so a zombie 100px from an NPC and 120px from the player still picks
	# the player. But if the NPC is 50px away and the player is 150px away,
	# the zombie attacks the NPC (50 * 1.3 = 65 < 150).
	const PLAYER_BIAS: float = 1.3

	var best_target: Node2D = null
	var best_effective_dist: float = radius + 1.0

	# Check player
	var players: Array[Node] = tree.get_nodes_in_group("player")
	for player: Node in players:
		if player is Node2D:
			var p2d: Node2D = player as Node2D
			# Same floor check (within 250 Y)
			if absf(p2d.global_position.y - from.y) > 250.0:
				continue
			var dist: float = from.distance_to(p2d.global_position)
			if dist <= radius and dist < best_effective_dist:
				best_effective_dist = dist
				best_target = p2d

	# Check living NPCs — apply bias so player is slightly preferred at equal distance
	var npcs: Array[Node] = tree.get_nodes_in_group("npcs")
	for npc: Node in npcs:
		if npc is Node2D and not npc.get("is_dead"):
			var npc2d: Node2D = npc as Node2D
			# Same floor check
			if absf(npc2d.global_position.y - from.y) > 250.0:
				continue
			var dist: float = from.distance_to(npc2d.global_position)
			if dist <= radius:
				var effective_dist: float = dist * PLAYER_BIAS
				if effective_dist < best_effective_dist:
					best_effective_dist = effective_dist
					best_target = npc2d

	return best_target
