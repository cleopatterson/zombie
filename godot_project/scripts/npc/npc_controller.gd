class_name NPCController
extends CharacterBody2D

signal dialogue_requested(npc: NPCController)

# ── Personality types drive behaviour ──
enum Personality { BRAVE, CAUTIOUS, PANICKER, SOCIAL, HELPER }

# ── Expanded state machine ──
enum State { IDLE, GOTO, FLEE, FOLLOW, HIDE, COWER, INFECTED }

# ── Movement speeds ──
const GOTO_SPEED := 80.0
const FLEE_SPEED := 180.0
const FOLLOW_SPEED := 120.0
const MAX_HP := 20

# ── Detection ranges ──
const ZOMBIE_DANGER_RADIUS := 300.0   # stress increases when zombies this close
const FLEE_DETECT_RADIUS := 160.0     # immediate flee trigger
const BRAVE_FLEE_RADIUS := 90.0       # brave NPCs flee later
const GROUP_DETECT_RADIUS := 200.0    # notice other NPCs
const PLAYER_DETECT_RADIUS := 250.0   # notice the player
const ARRIVAL_THRESHOLD := 40.0       # close enough to goal

# ── Goal re-evaluation intervals per personality ──
const GOAL_INTERVAL_BRAVE := 3.0
const GOAL_INTERVAL_CAUTIOUS := 4.0
const GOAL_INTERVAL_PANICKER := 1.5
const GOAL_INTERVAL_SOCIAL := 2.5
const GOAL_INTERVAL_HELPER := 2.0

# ── Personality assignment by npc_id ──
const NPC_PERSONALITIES := {
	"davis": Personality.BRAVE,
	"chen": Personality.CAUTIOUS,
	"brooks": Personality.HELPER,
	"ben_kimble": Personality.BRAVE,
	"kelly": Personality.CAUTIOUS,
	"sophie": Personality.PANICKER,
	"liam": Personality.SOCIAL,
	"emily": Personality.PANICKER,
	"james": Personality.BRAVE,
	"tyler": Personality.SOCIAL,
	"aisha": Personality.PANICKER,
}

# ── Per-floor hallway waypoints (X positions) ──
const HALLWAY_WAYPOINTS: Array[float] = [200.0, 640.0, 1000.0, 1400.0, 1800.0, 2200.0]
const EXIT_WAYPOINTS: Array[float] = [1400.0, 1800.0, 2200.0]       # phase 2: bias toward exit
const EXIT_CONVERGE: Array[float] = [2200.0, 2336.0]                 # phase 3: converge on exit
const EXIT_X := 2336.0
const EXIT_PROXIMITY := 200.0  # "near the exit" threshold

# ── Room / safe zone X ranges ──
const ROOM_LEFT_CENTER := -480.0
const ROOM_RIGHT_CENTER := 3040.0

const COLOR_PALETTE: Array[Color] = [
	Color(0.6, 0.8, 1.0),
	Color(0.6, 1.0, 0.7),
	Color(1.0, 0.85, 0.75),
	Color(0.8, 0.7, 1.0),
	Color(1.0, 0.85, 0.5),
	Color(0.9, 0.6, 0.7),
	Color(0.7, 0.9, 0.9),
	Color(1.0, 0.75, 0.6),
]

# ── Per-NPC exports (configured in scene) ──
@export var npc_name: String = "Survivor"
@export var npc_id: String = ""
@export_multiline var system_prompt: String = ""
@export var greeting: String = "Please help me!"
@export var interaction_radius: float = 60.0
@export var npc_color: Color = Color.TRANSPARENT

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var detection_area: Area2D = $DetectionArea
@onready var hurtbox_area: Area2D = $HurtboxArea

var state: State = State.IDLE
var personality: Personality = Personality.SOCIAL
var hp: int = MAX_HP
var is_dead: bool = false
var gravity: float = GameConstants.PLAYER_GRAVITY

var _goal_position: Vector2 = Vector2.ZERO
var _goal_timer: float = 0.0
var _state_timer: float = 0.0
var _follow_target: Node2D = null
var _floor_y: float = 516.0
var _home_x: float = 0.0              # where this NPC started (for CAUTIOUS return)
var _stress: float = 0.0              # 0.0 – 1.0
var _panic_noise_timer: float = 0.0
var _hide_peek_timer: float = 0.0
var _has_alerted_flee: bool = false    # one-shot alert when entering FLEE
var _zombie_scene: PackedScene

# Persistent conversation history (Ollama messages format)
var _chat_history: Array[Dictionary] = []

# Child nodes added in _ready
var _interaction_area: Area2D
var _name_label: Label

# ───────────────────────────── READY ─────────────────────────────

func _ready() -> void:
	add_to_group("npcs")
	PopulationManager.register_npc()

	# Personality from lookup, fallback to SOCIAL
	personality = NPC_PERSONALITIES.get(npc_id, Personality.SOCIAL) as Personality

	# Remember starting position as "home"
	_home_x = global_position.x
	_floor_y = global_position.y

	# Use fixed color if set, otherwise random from palette
	if npc_color != Color.TRANSPARENT:
		sprite.modulate = npc_color
	else:
		sprite.modulate = COLOR_PALETTE.pick_random()

	# Preload zombie scene for infection spawning
	_zombie_scene = preload("res://prefabs/zombie.tscn")

	# Start with random idle
	_state_timer = randf_range(1.0, 3.0)
	_goal_timer = randf_range(0.5, 2.0)  # stagger first goal evaluation

	# Connect detection area
	detection_area.body_entered.connect(_on_zombie_detected)
	detection_area.body_exited.connect(_on_zombie_exited)

	# Set up interaction area for player proximity
	_setup_interaction_area()

	# Add floating name label for named NPCs (with dark badge background)
	if npc_name != "Survivor":
		var name_panel: PanelContainer = PanelContainer.new()
		var panel_style: StyleBoxFlat = StyleBoxFlat.new()
		panel_style.bg_color = Color(0.0, 0.0, 0.0, 0.6)
		panel_style.set_corner_radius_all(3)
		panel_style.content_margin_left = 4.0
		panel_style.content_margin_right = 4.0
		panel_style.content_margin_top = 1.0
		panel_style.content_margin_bottom = 1.0
		name_panel.add_theme_stylebox_override("panel", panel_style)
		name_panel.position = Vector2(-30, -68)
		name_panel.z_index = 0
		add_child(name_panel)

		_name_label = Label.new()
		_name_label.text = npc_name
		_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_name_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
		_name_label.add_theme_font_size_override("font_size", 8)
		_name_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		name_panel.add_child(_name_label)

func _setup_interaction_area() -> void:
	_interaction_area = Area2D.new()
	_interaction_area.collision_layer = 0
	_interaction_area.collision_mask = 2  # Player layer
	_interaction_area.monitorable = false
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = interaction_radius
	shape.shape = circle
	_interaction_area.add_child(shape)
	add_child(_interaction_area)
	_interaction_area.body_entered.connect(_on_player_entered)

# ───────────────────────── PHYSICS PROCESS ──────────────────────

func _physics_process(delta: float) -> void:
	if is_dead:
		return

	# Gravity
	if not is_on_floor():
		velocity.y += gravity * delta

	# Update stress level
	_update_stress(delta)

	# Periodically re-evaluate goals
	_goal_timer -= delta
	if _goal_timer <= 0.0:
		_evaluate_goals()
		_goal_timer = _get_goal_interval()

	# Execute current state
	match state:
		State.IDLE:
			_process_idle(delta)
		State.GOTO:
			_process_goto(delta)
		State.FLEE:
			_process_flee(delta)
		State.FOLLOW:
			_process_follow(delta)
		State.HIDE:
			_process_hide(delta)
		State.COWER:
			_process_cower(delta)
		State.INFECTED:
			return

	_update_animation()
	move_and_slide()

# ───────────────────────── STRESS SYSTEM ─────────────────────────

func _update_stress(delta: float) -> void:
	var phase: int = _get_threat_phase()

	# Ambient stress from outbreak awareness — NPCs know things are bad
	# even when no zombie is nearby (screams echo, lights flicker, etc.)
	var ambient: float = 0.0
	if phase == 2:
		ambient = 0.02
	elif phase >= 3:
		ambient = 0.05
	if personality == Personality.PANICKER:
		ambient *= 2.0
	elif personality == Personality.BRAVE:
		ambient *= 0.3
	if ambient > 0.0:
		_stress = clampf(_stress + ambient * delta, 0.0, 1.0)

	var nearest_z: Node2D = _find_nearest_zombie_in_range(ZOMBIE_DANGER_RADIUS)
	if nearest_z:
		var dist: float = global_position.distance_to(nearest_z.global_position)
		var proximity: float = 1.0 - clampf(dist / ZOMBIE_DANGER_RADIUS, 0.0, 1.0)
		var stress_rate: float = 0.15 * proximity
		# Panickers stress faster, brave ones slower
		if personality == Personality.PANICKER:
			stress_rate *= 2.0
		elif personality == Personality.BRAVE:
			stress_rate *= 0.4
		_stress = clampf(_stress + stress_rate * delta, 0.0, 1.0)
	else:
		# Calm down — faster near player or in a group
		var calm_rate: float = 0.05
		if _is_player_nearby():
			calm_rate = 0.15
		elif _count_nearby_npcs() >= 2:
			calm_rate = 0.1
		# Calm rate reduced in higher phases — hard to relax in an apocalypse
		if phase >= 2:
			calm_rate *= 0.5
		_stress = clampf(_stress - calm_rate * delta, 0.0, 1.0)

# ────────────────────────── GOAL EVALUATION ──────────────────────

func _evaluate_goals() -> void:
	# Ask LLM for a decision (non-blocking, only fires every 5s per NPC)
	NPCAIManager.request_decision(self)

	var phase: int = _get_threat_phase()

	# Priority 1: Immediate zombie danger → FLEE
	var flee_radius: float = BRAVE_FLEE_RADIUS if personality == Personality.BRAVE else FLEE_DETECT_RADIUS
	var nearest_z: Node2D = _find_nearest_zombie_in_range(flee_radius)
	if nearest_z:
		state = State.FLEE
		return

	# Priority 2: Phase 3 desperation — everyone tries to reach the exit
	if phase >= 3:
		if _try_exit_or_cower():
			return

	# Priority 3: Personality-driven goals (now phase-aware)
	match personality:
		Personality.BRAVE:
			_evaluate_brave(phase)
		Personality.CAUTIOUS:
			_evaluate_cautious(phase)
		Personality.PANICKER:
			_evaluate_panicker(phase)
		Personality.SOCIAL:
			_evaluate_social(phase)
		Personality.HELPER:
			_evaluate_helper(phase)

func _evaluate_brave(phase: int) -> void:
	var player: Node2D = _find_player()

	if phase >= 2:
		# Phase 2+: Brave NPCs become leaders — head toward exit, protect others
		if player and global_position.distance_to(player.global_position) < PLAYER_DETECT_RADIUS:
			var threat: Node2D = _find_nearest_zombie_in_range(ZOMBIE_DANGER_RADIUS)
			if threat:
				# Shield player from threat
				var shield_x: float = player.global_position.x + sign(threat.global_position.x - player.global_position.x) * 60.0
				_goal_position = Vector2(shield_x, _floor_y)
				state = State.GOTO
			else:
				_follow_target = player
				state = State.FOLLOW
			return
		# No player — head toward exit side to stand guard
		_set_goal_waypoint()
		state = State.GOTO
		return

	# Phase 1: Original behavior — protect player or patrol
	if player and global_position.distance_to(player.global_position) < PLAYER_DETECT_RADIUS:
		var threat: Node2D = _find_nearest_zombie_in_range(ZOMBIE_DANGER_RADIUS)
		if threat:
			var shield_x: float = player.global_position.x + sign(threat.global_position.x - player.global_position.x) * 60.0
			_goal_position = Vector2(shield_x, _floor_y)
			state = State.GOTO
		else:
			_follow_target = player
			state = State.FOLLOW
		return
	_set_goal_waypoint()
	state = State.GOTO

func _evaluate_cautious(phase: int) -> void:
	if phase >= 3:
		# Desperation — abandon hiding, head for exit despite fear
		if _is_in_room():
			# Emerge from room toward hallway
			_goal_position = Vector2(clampf(_home_x + sign(1280.0 - _home_x) * 300.0, 0.0, 2560.0), _floor_y)
			state = State.GOTO
		else:
			_set_goal_waypoint()
			state = State.GOTO
		return

	if phase >= 2:
		# Phase 2: Peek more, emerge if a group is forming nearby
		if _is_in_room():
			var nearby: int = _count_nearby_npcs()
			if nearby >= 2:
				# Others are grouping up — join them
				var cluster: Vector2 = _find_npc_cluster_center()
				if cluster != Vector2.ZERO:
					_goal_position = cluster
					state = State.GOTO
					return
			# Still hiding but peek more often
			state = State.HIDE
			_hide_peek_timer = randf_range(2.0, 4.0)  # faster peek than phase 1
		else:
			_goal_position = Vector2(_home_x, _floor_y)
			state = State.GOTO
		return

	# Phase 1: Original cautious — hide in room
	if _is_in_room():
		state = State.HIDE
		_hide_peek_timer = randf_range(5.0, 10.0)
	else:
		_goal_position = Vector2(_home_x, _floor_y)
		state = State.GOTO

func _evaluate_panicker(phase: int) -> void:
	# Panickers have lower thresholds in higher phases
	var cower_threshold: float = 0.7
	var panic_threshold: float = 0.3
	if phase >= 2:
		cower_threshold = 0.5
		panic_threshold = 0.2
	if phase >= 3:
		cower_threshold = 0.4
		panic_threshold = 0.1

	if _stress > cower_threshold:
		state = State.COWER
		_state_timer = randf_range(2.0, 4.0)
	elif _stress > panic_threshold:
		# Panicking — run somewhere. Phase 2+ biases toward exit
		_set_goal_waypoint()
		state = State.GOTO
	else:
		# Calm-ish — look for other NPCs to be near
		var cluster: Vector2 = _find_npc_cluster_center()
		if cluster != Vector2.ZERO:
			_goal_position = cluster
			state = State.GOTO
		else:
			_set_goal_waypoint()
			state = State.GOTO

func _evaluate_social(phase: int) -> void:
	var cluster: Vector2 = _find_npc_cluster_center()
	var player: Node2D = _find_player()

	if phase >= 2:
		# Phase 2+: Social NPCs rally groups and move them toward exit
		if _count_nearby_npcs() >= 2:
			if phase >= 3:
				# In a group in phase 3 — lead them toward exit
				_set_goal_waypoint()
				state = State.GOTO
			else:
				# In a group — idle but face exit direction
				state = State.IDLE
				_state_timer = randf_range(1.5, 3.0)
			return
		# Not in a group — seek one or seek player
		if player and global_position.distance_to(player.global_position) < PLAYER_DETECT_RADIUS:
			_follow_target = player
			state = State.FOLLOW
		elif cluster != Vector2.ZERO:
			_goal_position = cluster
			state = State.GOTO
		else:
			_set_goal_waypoint()
			state = State.GOTO
		return

	# Phase 1: Original social behavior
	if _count_nearby_npcs() >= 2:
		state = State.IDLE
		_state_timer = randf_range(2.0, 4.0)
	elif player and global_position.distance_to(player.global_position) < PLAYER_DETECT_RADIUS:
		_follow_target = player
		state = State.FOLLOW
	elif cluster != Vector2.ZERO:
		_goal_position = cluster
		state = State.GOTO
	else:
		_set_goal_waypoint()
		state = State.GOTO

func _evaluate_helper(phase: int) -> void:
	var player: Node2D = _find_player()

	if phase >= 2:
		# Phase 2+: Helpers become exit guides — patrol near exit, call others
		if player and global_position.distance_to(player.global_position) < PLAYER_DETECT_RADIUS:
			_follow_target = player
			state = State.FOLLOW
			return
		# Patrol exit area to show others where to go
		if absf(global_position.x - EXIT_X) < EXIT_PROXIMITY:
			# Already near exit — idle and face hallway (beacon for others)
			state = State.IDLE
			_state_timer = randf_range(2.0, 4.0)
		else:
			_goal_position = Vector2(EXIT_X - randf_range(50.0, 200.0), _floor_y)
			state = State.GOTO
		return

	# Phase 1: Follow player when nearby, otherwise patrol
	if player and global_position.distance_to(player.global_position) < PLAYER_DETECT_RADIUS:
		_follow_target = player
		state = State.FOLLOW
	else:
		_set_goal_waypoint()
		state = State.GOTO

# ──────────────────────── STATE PROCESSORS ───────────────────────

func _process_idle(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, 300.0 * delta)
	_state_timer -= delta
	if _state_timer <= 0.0:
		# Re-evaluate on next goal tick
		_goal_timer = 0.0

func _process_goto(delta: float) -> void:
	var dir: float = sign(_goal_position.x - global_position.x)
	var speed: float = GOTO_SPEED
	# Panickers move faster when stressed
	if personality == Personality.PANICKER and _stress > 0.3:
		speed = GOTO_SPEED * (1.0 + _stress)

	velocity.x = dir * speed
	_face_velocity()

	# Panickers generate noise while moving stressed
	if personality == Personality.PANICKER and _stress > 0.5:
		_panic_noise_timer -= delta
		if _panic_noise_timer <= 0.0:
			NoiseSystem.make_noise(global_position, 80.0, 0.2, 0.1)
			_panic_noise_timer = randf_range(1.0, 2.0)

	# Arrived at goal?
	if absf(global_position.x - _goal_position.x) < ARRIVAL_THRESHOLD:
		state = State.IDLE
		_state_timer = randf_range(2.0, 5.0)

	# Turn around at walls
	if is_on_wall():
		state = State.IDLE
		_state_timer = randf_range(1.0, 2.0)

func _process_flee(_delta: float) -> void:
	# Alert nearby NPCs on first frame of fleeing (one-shot per flee episode)
	if not _has_alerted_flee:
		_has_alerted_flee = true
		_alert_nearby_npcs()

	var nearest_zombie: Node2D = _find_nearest_zombie_in_range(FLEE_DETECT_RADIUS * 2.0)
	if nearest_zombie:
		var away_dir: float = sign(global_position.x - nearest_zombie.global_position.x)
		if away_dir == 0.0:
			var flee_dirs: Array[float] = [-1.0, 1.0]
			away_dir = flee_dirs.pick_random()
		velocity.x = away_dir * FLEE_SPEED
		_face_velocity()

		# Generate noise while fleeing (panickers are louder)
		var noise_radius: float = 120.0 if personality == Personality.PANICKER else 80.0
		var noise_intensity: float = 0.5 if personality == Personality.PANICKER else 0.3
		NoiseSystem.make_noise(global_position, noise_radius, noise_intensity, 0.1)
	else:
		# No zombie nearby — calm down
		_has_alerted_flee = false
		state = State.IDLE
		_state_timer = randf_range(1.0, 2.0)

	if is_on_wall():
		velocity.x *= -1.0

func _process_follow(delta: float) -> void:
	if not _follow_target or not is_instance_valid(_follow_target):
		state = State.IDLE
		_state_timer = randf_range(1.0, 2.0)
		return

	var dist: float = global_position.distance_to(_follow_target.global_position)
	var dir: float = sign(_follow_target.global_position.x - global_position.x)

	if dist > PLAYER_DETECT_RADIUS * 1.5:
		# Target moved too far away — stop following
		_follow_target = null
		state = State.IDLE
		_state_timer = randf_range(1.0, 2.0)
		return

	if dist > 80.0:
		# Too far — move closer
		var speed: float = FOLLOW_SPEED
		if dist > 150.0:
			speed = FOLLOW_SPEED * 1.3  # hurry to catch up
		velocity.x = dir * speed
		_face_velocity()
	elif dist < 40.0:
		# Too close — back off slightly
		velocity.x = -dir * GOTO_SPEED * 0.5
	else:
		# Goldilocks zone — slow down / idle
		velocity.x = move_toward(velocity.x, 0.0, 200.0 * delta)
		# Face toward follow target
		if dir > 0:
			sprite.flip_h = false
		elif dir < 0:
			sprite.flip_h = true

func _process_hide(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, 400.0 * delta)

	# Occasionally "peek" — turn to face the hallway
	_hide_peek_timer -= delta
	if _hide_peek_timer <= 0.0:
		# Face toward hallway center (X ~1280)
		var to_hallway: float = sign(1280.0 - global_position.x)
		if to_hallway > 0:
			sprite.flip_h = false
		else:
			sprite.flip_h = true
		_hide_peek_timer = randf_range(4.0, 8.0)

	# If a zombie gets close even in hiding, flee
	var z: Node2D = _find_nearest_zombie_in_range(FLEE_DETECT_RADIUS * 0.7)
	if z:
		state = State.FLEE

func _process_cower(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, 500.0 * delta)
	_state_timer -= delta
	if _state_timer <= 0.0 or _stress < 0.3:
		state = State.IDLE
		_state_timer = randf_range(1.0, 2.0)

# ──────────────────────── ANIMATION ──────────────────────────────

func _face_velocity() -> void:
	if velocity.x > 1.0:
		sprite.flip_h = false
	elif velocity.x < -1.0:
		sprite.flip_h = true

func _update_animation() -> void:
	match state:
		State.FLEE:
			sprite.play("run")
		State.COWER:
			sprite.play("damage")  # crouching / scared pose
		State.HIDE:
			if sprite.sprite_frames.has_animation("wait"):
				sprite.play("wait")
			else:
				sprite.play("idle")
		_:
			if absf(velocity.x) > 1.0:
				if absf(velocity.x) > 100.0:
					sprite.play("run")
				else:
					sprite.play("walk")
			else:
				sprite.play("idle")

# ──────────────────────── HELPER FUNCTIONS ───────────────────────

func _find_nearest_zombie_in_range(radius: float) -> Node2D:
	var nearest: Node2D = null
	var nearest_dist: float = radius + 1.0
	for body in detection_area.get_overlapping_bodies():
		if body.is_in_group("zombies") and body is Node2D:
			var zc: ZombieController = body as ZombieController
			if zc and zc.is_dead:
				continue
			var dist: float = global_position.distance_to(body.global_position)
			if dist < nearest_dist:
				nearest_dist = dist
				nearest = body
	return nearest

func _find_player() -> Node2D:
	var tree: SceneTree = get_tree()
	if not tree:
		return null
	for p: Node in tree.get_nodes_in_group("player"):
		if p is Node2D:
			# Only consider player on same floor (within 250 Y)
			if absf((p as Node2D).global_position.y - _floor_y) < 250.0:
				return p as Node2D
	return null

func _is_player_nearby() -> bool:
	var player: Node2D = _find_player()
	if player:
		return global_position.distance_to(player.global_position) < PLAYER_DETECT_RADIUS
	return false

func _count_nearby_npcs() -> int:
	var count: int = 0
	for npc: Node in get_tree().get_nodes_in_group("npcs"):
		if npc != self and npc is Node2D and not npc.get("is_dead"):
			if global_position.distance_to((npc as Node2D).global_position) < GROUP_DETECT_RADIUS:
				count += 1
	return count

func _find_npc_cluster_center() -> Vector2:
	var center: Vector2 = Vector2.ZERO
	var count: int = 0
	for npc: Node in get_tree().get_nodes_in_group("npcs"):
		if npc != self and npc is Node2D and not npc.get("is_dead"):
			var npc2d: Node2D = npc as Node2D
			# Only same floor
			if absf(npc2d.global_position.y - _floor_y) < 250.0:
				var dist: float = global_position.distance_to(npc2d.global_position)
				if dist < GROUP_DETECT_RADIUS * 2.0:
					center += npc2d.global_position
					count += 1
	if count > 0:
		return center / float(count)
	return Vector2.ZERO

func _is_in_room() -> bool:
	return global_position.x < 0.0 or global_position.x > 2560.0

func _set_goal_waypoint() -> void:
	## Phase-aware waypoint selection — replaces random wandering with purposeful movement.
	var phase: int = _get_threat_phase()
	var waypoints: Array[float] = HALLWAY_WAYPOINTS
	if phase == 2:
		waypoints = EXIT_WAYPOINTS
	elif phase >= 3:
		waypoints = EXIT_CONVERGE
	var wp: float = waypoints[randi() % waypoints.size()]
	_goal_position = Vector2(wp, _floor_y)

func _get_threat_phase() -> int:
	## Returns escalation phase 1-3 based on how many NPCs have been infected.
	var infections: int = PopulationManager.infection_count
	if infections >= 6:
		return 3
	elif infections >= 3:
		return 2
	return 1

func _alert_nearby_npcs() -> void:
	## Warn same-floor NPCs when fleeing — raises their stress and triggers awareness.
	## Panickers scream (noise event), alerting zombies too.
	var tree: SceneTree = get_tree()
	if not tree:
		return
	for npc: Node in tree.get_nodes_in_group("npcs"):
		if npc == self or not (npc is Node2D):
			continue
		var other: Node2D = npc as Node2D
		if other.get("is_dead"):
			continue
		# Same floor only (within 250 Y)
		if absf(other.global_position.y - _floor_y) > 250.0:
			continue
		# Within warning range (broader than detection)
		if global_position.distance_to(other.global_position) > 400.0:
			continue
		# Boost their stress
		var stress_boost: float = 0.25
		if personality == Personality.PANICKER:
			stress_boost = 0.4  # panickers' screams are more alarming
		var other_stress: float = float(other.get("_stress"))
		other.set("_stress", clampf(other_stress + stress_boost, 0.0, 1.0))

	# Panickers scream — creates noise that attracts zombies AND alerts more NPCs
	if personality == Personality.PANICKER:
		NoiseSystem.make_noise(global_position, 200.0, 0.6, 1.5)

func _try_exit_or_cower() -> bool:
	## Phase 3: NPCs try to reach the exit. If they're near it and it's blocked, cower.
	## Returns true if this handled the NPC's goal (caller should return).
	if absf(global_position.x - EXIT_X) < EXIT_PROXIMITY and absf(global_position.y - 1316.0) < 250.0:
		# Near the exit on ground floor — is it open?
		if MissionManager.can_escape():
			# Exit is open! Idle near it (they can't actually leave without Archie)
			state = State.IDLE
			_state_timer = randf_range(2.0, 4.0)
			return true
		# Exit blocked — cower in desperation
		if personality == Personality.BRAVE:
			# Brave NPCs stand guard instead of cowering
			state = State.IDLE
			_state_timer = randf_range(2.0, 4.0)
			# Face away from exit (watching for zombies)
			sprite.flip_h = true
		else:
			state = State.COWER
			_state_timer = randf_range(3.0, 6.0)
		# Emit desperation noise — draws other NPCs to converge
		NoiseSystem.make_noise(global_position, 200.0, 0.3, 2.0)
		return true
	# Not near exit — head toward it
	_goal_position = Vector2(EXIT_X, _floor_y)
	state = State.GOTO
	return true

func _get_goal_interval() -> float:
	var base: float = 3.0
	match personality:
		Personality.BRAVE:
			base = GOAL_INTERVAL_BRAVE + randf_range(-0.5, 0.5)
		Personality.CAUTIOUS:
			base = GOAL_INTERVAL_CAUTIOUS + randf_range(-0.5, 0.5)
		Personality.PANICKER:
			base = GOAL_INTERVAL_PANICKER + randf_range(-0.3, 0.3)
		Personality.SOCIAL:
			base = GOAL_INTERVAL_SOCIAL + randf_range(-0.5, 0.5)
		Personality.HELPER:
			base = GOAL_INTERVAL_HELPER + randf_range(-0.3, 0.3)
	# Faster re-evaluation in higher phases — more urgency
	var phase: int = _get_threat_phase()
	if phase >= 3:
		base *= 0.6
	elif phase >= 2:
		base *= 0.8
	return base

# ──────────────────── DETECTION CALLBACKS ────────────────────────

func _on_zombie_detected(body: Node2D) -> void:
	if body.is_in_group("zombies") and state != State.INFECTED:
		var zc: ZombieController = body as ZombieController
		if zc and zc.is_dead:
			return
		# Immediate flee unless brave and zombie is far
		var dist: float = global_position.distance_to(body.global_position)
		if personality == Personality.BRAVE and dist > BRAVE_FLEE_RADIUS:
			return  # brave NPCs don't panic at first sight
		_has_alerted_flee = false  # reset so alert fires on next flee
		state = State.FLEE

func _on_zombie_exited(body: Node2D) -> void:
	if body.is_in_group("zombies") and state == State.FLEE:
		if _find_nearest_zombie_in_range(FLEE_DETECT_RADIUS) == null:
			state = State.IDLE
			_state_timer = randf_range(1.0, 2.0)

func _on_player_entered(body: Node2D) -> void:
	if body.is_in_group("player") and not is_dead:
		AudioManager.play_npc_speak()
		dialogue_requested.emit(self)

# ─────────────────── DIALOGUE INTERFACE ──────────────────────────

func start_dialogue() -> void:
	pass

func end_dialogue() -> void:
	pass

func get_chat_history() -> Array[Dictionary]:
	return _chat_history

func add_chat_message(role: String, content: String) -> void:
	_chat_history.append({"role": role, "content": content})
	if _chat_history.size() > 20:
		var first: Dictionary = _chat_history[0]
		_chat_history = [first] + _chat_history.slice(_chat_history.size() - 18)

func get_system_prompt() -> String:
	var base_prompt: String = system_prompt
	if base_prompt.is_empty():
		base_prompt = "You are %s, a survivor in a zombie apocalypse at a school. You are scared but trying to stay calm. Keep responses to 1-2 sentences. Stay in character." % npc_name

	# Append action instructions so chat responses can drive NPC movement
	var action_suffix: String = """

When you respond, you may also take a physical action based on the conversation.
Your response MUST use this exact format:

DIALOGUE: Your spoken words here (1-2 sentences, in character)
ACTION: {"function":"action_name","args":{}}

Available actions:
- follow_player - Follow the student who is talking to you
- goto(x) - Walk to an X position (hallway range: 200-2200, left rooms: -480, right rooms: 3040)
- flee - Run away from danger
- hide - Hide in a room
- idle - Stay where you are
- cower - Freeze in fear

If the student asks you to come with them, follow them, or help them: use follow_player.
If the student asks you to go somewhere specific: use goto with an appropriate X position.
If the student tells you to hide or stay safe: use hide.
If nothing in the conversation warrants movement, use idle.

IMPORTANT: Always include both DIALOGUE and ACTION lines. Never skip either one."""

	return base_prompt + action_suffix

## Apply an action that came from a chat response (player asked NPC to do something).
## This overrides the current goal evaluation and forces a state change.
func apply_chat_action(action: Dictionary) -> void:
	if is_dead:
		return

	var func_name: String = str(action.get("function", ""))
	var args: Dictionary = {}
	if action.has("args") and action["args"] is Dictionary:
		args = action["args"] as Dictionary

	match func_name:
		"follow_player":
			var player: Node2D = _find_player()
			if player:
				_follow_target = player
				state = State.FOLLOW
				# Extend goal timer so personality doesn't immediately override
				_goal_timer = 8.0
				print("[NPC] %s: now following player (chat action)" % npc_name)
		"goto":
			var target_x: float = float(args.get("x", _home_x))
			_goal_position = Vector2(target_x, _floor_y)
			state = State.GOTO
			_goal_timer = 8.0
			print("[NPC] %s: going to X=%d (chat action)" % [npc_name, int(target_x)])
		"flee":
			state = State.FLEE
			_goal_timer = 5.0
			print("[NPC] %s: fleeing (chat action)" % npc_name)
		"hide":
			state = State.HIDE
			_hide_peek_timer = randf_range(5.0, 10.0)
			_goal_timer = 10.0
			print("[NPC] %s: hiding (chat action)" % npc_name)
		"idle":
			state = State.IDLE
			_state_timer = randf_range(3.0, 6.0)
			_goal_timer = 6.0
			print("[NPC] %s: idling (chat action)" % npc_name)
		"cower":
			state = State.COWER
			_state_timer = randf_range(2.0, 4.0)
			_goal_timer = 5.0
			print("[NPC] %s: cowering (chat action)" % npc_name)
		_:
			print("[NPC] %s: unknown chat action '%s'" % [npc_name, func_name])

# ─────────────────── DAMAGE & INFECTION ──────────────────────────

func take_damage(amount: int) -> void:
	if is_dead:
		return
	hp -= amount
	_stress = clampf(_stress + 0.3, 0.0, 1.0)

	# Flash red
	var original_color: Color = sprite.modulate
	sprite.modulate = Color(1, 0.3, 0.3)
	var tween: Tween = create_tween()
	tween.tween_property(sprite, "modulate", original_color, 0.2)

	if hp <= 0:
		_begin_infection()

func _begin_infection() -> void:
	AudioManager.play_npc_infected()
	is_dead = true
	state = State.INFECTED
	velocity = Vector2.ZERO
	set_physics_process(false)

	collision_layer = 0
	collision_mask = 0
	hurtbox_area.monitoring = false
	hurtbox_area.monitorable = false

	PopulationManager.unregister_npc()
	PopulationManager.record_infection()

	var infection_tween: Tween = create_tween()
	infection_tween.tween_property(sprite, "modulate", Color(0.3, 0.7, 0.2), 0.5)
	sprite.play("death")

	await sprite.animation_finished

	if PopulationManager.can_spawn():
		_spawn_replacement_zombie()

	var fade_tween: Tween = create_tween()
	fade_tween.tween_property(sprite, "modulate:a", 0.0, 0.5)
	await fade_tween.finished
	queue_free()

func _spawn_replacement_zombie() -> void:
	if _zombie_scene == null:
		return

	var zombie: Node = _zombie_scene.instantiate()
	zombie.global_position = global_position
	zombie.zombie_type = GameConstants.ZombieType.SHAMBLER
	zombie.use_llm = false

	print("[NPC] %s infected! Spawning zombie at (%d, %d)" % [npc_name, int(global_position.x), int(global_position.y)])
	get_tree().current_scene.add_child(zombie)
