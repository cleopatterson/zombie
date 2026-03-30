class_name ZombieController
extends CharacterBody2D

@export var zombie_type: int = GameConstants.ZombieType.SHAMBLER
@export var use_llm: bool = false
## When true this zombie is the special Principal Morrison — unique stats/visuals and drops keycard on death.
@export var is_principal: bool = false

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var detection_area: Area2D = $DetectionArea
@onready var attack_area: Area2D = $AttackArea
@onready var contact_area: Area2D = $ContactArea

var brain: ZombieBrain = ZombieBrain.new()
var stats: Dictionary = {}
var hp: int = 30
var max_hp: int = 30
var facing_right: bool = false
var gravity: float = GameConstants.PLAYER_GRAVITY
var is_dead: bool = false
var _is_attacking: bool = false
var _groan_timer: float = 0.0
var _health_bar: ProgressBar
var _health_bar_bg: ColorRect
var _spotted_player: bool = false
var _speed_burst_timer: float = 0.0
var _contact_damage_cooldown: float = 0.0

const CONTACT_DAMAGE_INTERVAL: float = 1.0
const CONTACT_DAMAGE_BASE: int = 5

# Grab mechanic — zombie latches onto player, player must mash punch to escape
const GRAB_CHANCE: float = 0.25           # 25% chance per contact hit to initiate grab
const GRAB_DAMAGE_PER_TICK: int = 3       # HP damage per tick while grabbing
const GRAB_DAMAGE_INTERVAL: float = 0.5   # seconds between grab damage ticks
const GRAB_MAX_DURATION: float = 5.0      # auto-release after this long (safety)
const GRAB_OFFSET_X: float = 30.0         # how close zombie locks to player

# Per-type grab difficulty (mash count to escape)
const GRAB_MASH_REQUIRED := {
	GameConstants.ZombieType.SHAMBLER: 5,
	GameConstants.ZombieType.RUNNER: 3,     # fast but weak grip
	GameConstants.ZombieType.STALKER: 6,    # tenacious
	GameConstants.ZombieType.BRUTE: 8,      # iron grip
}

signal died(zombie: ZombieController)

# Per-type sprite frames (unique art per type)
const TYPE_SPRITE_FRAMES := {
	GameConstants.ZombieType.SHAMBLER: preload("res://resources/sprite_frames/zombie_1_frames.tres"),
	GameConstants.ZombieType.RUNNER: preload("res://resources/sprite_frames/zombie_2_frames.tres"),
	GameConstants.ZombieType.BRUTE: preload("res://resources/sprite_frames/zombie_3_frames.tres"),
	GameConstants.ZombieType.STALKER: preload("res://resources/sprite_frames/zombie_4_frames.tres"),
}

# Per-type visual profiles — white now that each type has unique art
const TYPE_COLORS := {
	GameConstants.ZombieType.SHAMBLER: Color(1.0, 1.0, 1.0),
	GameConstants.ZombieType.RUNNER: Color(1.0, 1.0, 1.0),
	GameConstants.ZombieType.STALKER: Color(1.0, 1.0, 1.0, 0.8),  # slight transparency for sneaky feel
	GameConstants.ZombieType.BRUTE: Color(1.0, 1.0, 1.0),
}

const TYPE_SCALES := {
	GameConstants.ZombieType.SHAMBLER: Vector2(2.0, 2.0),
	GameConstants.ZombieType.RUNNER: Vector2(1.7, 1.7),
	GameConstants.ZombieType.STALKER: Vector2(1.9, 1.9),
	GameConstants.ZombieType.BRUTE: Vector2(2.0, 2.0),
}

const TYPE_ANIM_SPEED := {
	GameConstants.ZombieType.SHAMBLER: 0.7,   # slow shamble
	GameConstants.ZombieType.RUNNER: 1.8,      # fast, frantic
	GameConstants.ZombieType.STALKER: 1.0,     # normal, deliberate
	GameConstants.ZombieType.BRUTE: 0.5,       # slow, heavy
}

const TYPE_SPRITE_OFFSETS := {
	GameConstants.ZombieType.SHAMBLER: Vector2(0, -128),
	GameConstants.ZombieType.RUNNER: Vector2(0, -109),
	GameConstants.ZombieType.STALKER: Vector2(0, -122),
	GameConstants.ZombieType.BRUTE: Vector2(0, -128),
}

const RUNNER_BURST_SPEED: float = 1.5
const RUNNER_BURST_DURATION: float = 1.5

func _ready() -> void:
	add_to_group("zombies")
	stats = GameConstants.ZOMBIE_STATS.get(zombie_type, GameConstants.ZOMBIE_STATS[GameConstants.ZombieType.SHAMBLER])
	hp = int(stats["hp"])
	max_hp = hp
	attack_area.monitoring = false

	# Set detection area radius
	var detection_shape: CollisionShape2D = detection_area.get_node("DetectionShape") as CollisionShape2D
	if detection_shape and detection_shape.shape is CircleShape2D:
		(detection_shape.shape as CircleShape2D).radius = float(stats["detection_radius"])

	# Per-type visuals: sprite frames, color, scale, animation speed, sprite offset
	sprite.sprite_frames = TYPE_SPRITE_FRAMES.get(zombie_type, TYPE_SPRITE_FRAMES[GameConstants.ZombieType.SHAMBLER])
	sprite.modulate = TYPE_COLORS.get(zombie_type, Color.WHITE)
	sprite.scale = TYPE_SCALES.get(zombie_type, Vector2(1.4, 1.4))
	sprite.speed_scale = TYPE_ANIM_SPEED.get(zombie_type, 1.0)
	sprite.position = TYPE_SPRITE_OFFSETS.get(zombie_type, Vector2(0, -90))

	# Scale collision shape to match type size and keep grounded
	var coll_shape: CollisionShape2D = get_node_or_null("CollisionShape2D") as CollisionShape2D
	if coll_shape and coll_shape.shape is CapsuleShape2D:
		var new_shape: CapsuleShape2D = CapsuleShape2D.new()
		var type_scale: float = TYPE_SCALES[zombie_type].x / 1.4
		new_shape.radius = 20.0 * type_scale
		new_shape.height = 100.0 * type_scale
		coll_shape.shape = new_shape
		coll_shape.position.y = -(new_shape.height / 2.0)

	# Floating type label
	var type_label: Label = Label.new()
	type_label.text = str(stats["name"])
	type_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var label_y: float = -100.0
	match zombie_type:
		GameConstants.ZombieType.SHAMBLER:
			label_y = -145.0
		GameConstants.ZombieType.RUNNER:
			label_y = -120.0
		GameConstants.ZombieType.STALKER:
			label_y = -135.0
		GameConstants.ZombieType.BRUTE:
			label_y = -210.0
	type_label.position = Vector2(-35, label_y)
	type_label.size = Vector2(70, 16)
	type_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	type_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	type_label.add_theme_font_size_override("font_size", 9)
	add_child(type_label)

	# Y-sort: zombies further right/forward render on top for depth illusion
	y_sort_enabled = false  # handle manually via z_index in _physics_process

	# Health bar
	_setup_health_bar()

	PopulationManager.register_zombie()

	if is_principal:
		_setup_principal()

func _setup_health_bar() -> void:
	var bar_y: float = -130.0
	match zombie_type:
		GameConstants.ZombieType.SHAMBLER:
			bar_y = -130.0
		GameConstants.ZombieType.RUNNER:
			bar_y = -105.0
		GameConstants.ZombieType.STALKER:
			bar_y = -120.0
		GameConstants.ZombieType.BRUTE:
			bar_y = -195.0

	# Background
	_health_bar_bg = ColorRect.new()
	_health_bar_bg.size = Vector2(52, 10)
	_health_bar_bg.position = Vector2(-26, bar_y)
	_health_bar_bg.color = Color(0.15, 0.15, 0.15, 0.8)
	_health_bar_bg.visible = false
	add_child(_health_bar_bg)

	# Progress bar
	_health_bar = ProgressBar.new()
	_health_bar.size = Vector2(48, 8)
	_health_bar.position = Vector2(-24, bar_y + 1.0)
	_health_bar.max_value = max_hp
	_health_bar.value = hp
	_health_bar.show_percentage = false
	_health_bar.visible = false

	# Style the bar red
	var bar_style: StyleBoxFlat = StyleBoxFlat.new()
	bar_style.bg_color = Color(0.8, 0.15, 0.1)
	bar_style.corner_radius_top_left = 1
	bar_style.corner_radius_top_right = 1
	bar_style.corner_radius_bottom_left = 1
	bar_style.corner_radius_bottom_right = 1
	_health_bar.add_theme_stylebox_override("fill", bar_style)

	var bg_style: StyleBoxFlat = StyleBoxFlat.new()
	bg_style.bg_color = Color(0.2, 0.2, 0.2, 0.6)
	bg_style.corner_radius_top_left = 1
	bg_style.corner_radius_top_right = 1
	bg_style.corner_radius_bottom_left = 1
	bg_style.corner_radius_bottom_right = 1
	_health_bar.add_theme_stylebox_override("background", bg_style)

	add_child(_health_bar)

func _physics_process(delta: float) -> void:
	if is_dead:
		return

	# Depth sort: entities further right appear on top when overlapping
	z_index = int(global_position.x * 0.01)

	# Apply gravity
	if not is_on_floor():
		velocity.y += gravity * delta

	# AI decision
	if use_llm:
		AIManager.request_decision(self, brain, global_position, stats, delta, zombie_type)
	else:
		FallbackAI.decide(brain, global_position, stats, delta, zombie_type)

	# Runner speed burst — triggers when ALERT → CHASE transition completes
	if zombie_type == GameConstants.ZombieType.RUNNER:
		if not _spotted_player and brain.current_action == ZombieBrain.Action.CHASE:
			_spotted_player = true
			_speed_burst_timer = RUNNER_BURST_DURATION
			AudioManager.play_zombie_groan(zombie_type)
		if brain.current_action == ZombieBrain.Action.WANDER or brain.current_action == ZombieBrain.Action.IDLE or brain.current_action == ZombieBrain.Action.LINGER:
			_spotted_player = false
		_speed_burst_timer = maxf(_speed_burst_timer - delta, 0.0)

	# Execute action
	match brain.current_action:
		ZombieBrain.Action.IDLE:
			_do_idle(delta)
		ZombieBrain.Action.WANDER:
			_do_wander(delta)
		ZombieBrain.Action.CHASE:
			_do_chase(delta)
		ZombieBrain.Action.ATTACK:
			_do_attack()
		ZombieBrain.Action.INVESTIGATE:
			_do_investigate(delta)
		ZombieBrain.Action.STUNNED:
			_do_stunned()
		ZombieBrain.Action.ALERT:
			_do_alert()
		ZombieBrain.Action.LINGER:
			_do_linger(delta)
		ZombieBrain.Action.GRAB:
			_do_grab(delta)

	_update_animation()
	_update_health_bar()
	move_and_slide()

	# Contact damage — touching zombie hurts player (not while grabbing)
	if brain.current_action != ZombieBrain.Action.GRAB:
		_contact_damage_cooldown -= delta
		if _contact_damage_cooldown <= 0.0:
			_check_contact_damage()

func _do_idle(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, float(stats["speed"]) * 5.0 * delta)

func _do_wander(_delta: float) -> void:
	velocity.x = brain.wander_direction * float(stats["speed"]) * 0.5
	_face_velocity()

func _do_chase(delta: float) -> void:
	if brain.target and is_instance_valid(brain.target):
		var chase_pos: Vector2 = brain.target.global_position
		if zombie_type == GameConstants.ZombieType.STALKER:
			chase_pos = brain.target_position
		var dir: float = sign(chase_pos.x - global_position.x)
		velocity.x = dir * _get_move_speed()
		_face_velocity()
	_groan_timer -= delta
	if _groan_timer <= 0.0:
		AudioManager.play_zombie_groan(zombie_type)
		_groan_timer = randf_range(3.0, 6.0)

func _do_attack() -> void:
	if _is_attacking:
		velocity.x = 0.0
		return
	_is_attacking = true
	velocity.x = 0.0
	AudioManager.play_zombie_attack(zombie_type)

	# Telegraph: flash orange for 0.3s before damage connects
	var base_color: Color = Color(0.3, 0.3, 0.4) if is_principal else TYPE_COLORS.get(zombie_type, Color.WHITE)
	sprite.modulate = Color(1.0, 0.6, 0.2)
	sprite.play("punch")

	await get_tree().create_timer(0.3, true, false, true).timeout
	if not is_instance_valid(self) or is_dead:
		return

	sprite.modulate = base_color
	attack_area.monitoring = true

	await get_tree().physics_frame
	await get_tree().physics_frame

	if not is_instance_valid(self) or is_dead:
		return

	# Deal damage once per attack cycle
	for body in attack_area.get_overlapping_bodies():
		if body.is_in_group("player"):
			var player_stats: PlayerStats = body.get_node_or_null("PlayerStats") as PlayerStats
			if player_stats:
				player_stats.take_damage(int(stats["damage"]))
				# Reset contact cooldown to prevent double damage
				_contact_damage_cooldown = CONTACT_DAMAGE_INTERVAL
		elif body.is_in_group("npcs") and body.has_method("take_damage"):
			body.take_damage(int(stats["damage"]))

	# Brute screen shake on attack
	if zombie_type == GameConstants.ZombieType.BRUTE:
		var shake_players: Array[Node] = get_tree().get_nodes_in_group("player")
		if not shake_players.is_empty():
			var pc: PlayerController = shake_players[0] as PlayerController
			if pc:
				pc.shake_camera(8.0)

	# Hold attack area active briefly, then disable
	await get_tree().create_timer(0.3, true, false, true).timeout
	if is_instance_valid(self):
		attack_area.monitoring = false
		_is_attacking = false

func _do_investigate(_delta: float) -> void:
	var dir: float = sign(brain.target_position.x - global_position.x)
	velocity.x = dir * float(stats["speed"]) * 0.7
	_face_velocity()

	if global_position.distance_to(brain.target_position) < 16.0:
		brain.current_action = ZombieBrain.Action.IDLE
		brain.action_timer = 1.0

func _do_stunned() -> void:
	velocity.x = move_toward(velocity.x, 0.0, 500.0 * get_physics_process_delta_time())


func _do_alert() -> void:
	# Freeze in place — the "oh, it saw me" beat
	velocity.x = 0.0
	# Face toward the target
	if brain.target and is_instance_valid(brain.target):
		var dir: float = brain.target.global_position.x - global_position.x
		if dir > 1.0:
			facing_right = true
			sprite.flip_h = false
		elif dir < -1.0:
			facing_right = false
			sprite.flip_h = true
	# Groan at the start of alert
	if brain.alert_timer > 0.3:
		AudioManager.play_zombie_groan(zombie_type)
		brain.alert_timer = minf(brain.alert_timer, 0.3)  # only groan once


func _do_linger(_delta: float) -> void:
	# Standing at a noise source, looking around — slowly turn back and forth
	velocity.x = 0.0
	if fmod(brain.linger_timer, 1.0) < 0.5:
		sprite.flip_h = false
	else:
		sprite.flip_h = true

func _get_move_speed() -> float:
	var base_speed: float = float(stats["speed"])
	if zombie_type == GameConstants.ZombieType.RUNNER and _speed_burst_timer > 0.0:
		return base_speed * RUNNER_BURST_SPEED
	return base_speed

func _get_contact_damage() -> int:
	match zombie_type:
		GameConstants.ZombieType.BRUTE:
			return 10
		_:
			return CONTACT_DAMAGE_BASE

func _check_contact_damage() -> void:
	for body in contact_area.get_overlapping_bodies():
		if body.is_in_group("player"):
			var player_stats: PlayerStats = body.get_node_or_null("PlayerStats") as PlayerStats
			if player_stats and not player_stats.is_invincible:
				var pc: PlayerController = body as PlayerController
				# Try to initiate a grab instead of normal contact damage
				if pc and not pc.is_grabbed and randf() < GRAB_CHANCE and not _is_attacking:
					_initiate_grab(pc)
					return
				player_stats.take_damage(_get_contact_damage())
				_contact_damage_cooldown = CONTACT_DAMAGE_INTERVAL
				# Small knockback away from zombie (horizontal only — no vertical launch)
				if pc:
					var kb_dir: float = sign(pc.global_position.x - global_position.x)
					if kb_dir == 0.0:
						kb_dir = 1.0
					pc.velocity.x = kb_dir * 150.0
			break
		elif body.is_in_group("npcs") and body.has_method("take_damage"):
			if not body.get("is_dead"):
				body.take_damage(_get_contact_damage())
				_contact_damage_cooldown = CONTACT_DAMAGE_INTERVAL
			break

## Initiate a grab on the player — zombie latches on and player must mash to escape.
func _initiate_grab(pc: PlayerController) -> void:
	brain.current_action = ZombieBrain.Action.GRAB
	brain.grab_target = pc
	brain.grab_timer = 0.0
	brain.grab_damage_tick = 0.0
	var mash_needed: int = GRAB_MASH_REQUIRED.get(zombie_type, 5)
	pc.start_grabbed(self, mash_needed)
	AudioManager.play_zombie_groan(zombie_type)
	print("[Zombie] %s grabbed the player! Mash %d times to escape." % [str(stats["name"]), mash_needed])

## Execute the grab state — lock position to player, deal periodic damage.
func _do_grab(delta: float) -> void:
	var target: Node2D = brain.grab_target
	if not is_instance_valid(target) or not target.is_in_group("player"):
		_release_grab()
		return

	var pc: PlayerController = target as PlayerController
	if pc == null or not pc.is_grabbed:
		_release_grab()
		return

	# Lock zombie to player position (offset to the side they grabbed from)
	var grab_side: float = sign(global_position.x - pc.global_position.x)
	if grab_side == 0.0:
		grab_side = 1.0
	global_position.x = pc.global_position.x + grab_side * GRAB_OFFSET_X
	global_position.y = pc.global_position.y
	velocity = Vector2.ZERO

	# Face the player
	if grab_side > 0:
		facing_right = false
		sprite.flip_h = true
	else:
		facing_right = true
		sprite.flip_h = false

	# Periodic damage
	brain.grab_damage_tick -= delta
	if brain.grab_damage_tick <= 0.0:
		var player_stats: PlayerStats = pc.get_node_or_null("PlayerStats") as PlayerStats
		if player_stats:
			player_stats.take_damage(GRAB_DAMAGE_PER_TICK)
		brain.grab_damage_tick = GRAB_DAMAGE_INTERVAL

	# Safety timeout — auto-release after max duration
	brain.grab_timer += delta
	if brain.grab_timer >= GRAB_MAX_DURATION:
		_release_grab()

## Release the grab — zombie gets knocked back and stunned.
func release_grab_from_player() -> void:
	_release_grab()

func _release_grab() -> void:
	var target: Node2D = brain.grab_target
	if is_instance_valid(target) and target is PlayerController:
		var pc: PlayerController = target as PlayerController
		if pc.is_grabbed and pc._grab_zombie == self:
			pc.end_grabbed()

	brain.grab_target = null
	brain.current_action = ZombieBrain.Action.STUNNED
	brain.stun_timer = 1.0  # stunned briefly after being shaken off
	# Knockback away from where the player was
	if is_instance_valid(target):
		var kb_dir: float = sign(global_position.x - target.global_position.x)
		if kb_dir == 0.0:
			kb_dir = 1.0
		velocity.x = kb_dir * 200.0
		velocity.y = -80.0

func _face_velocity() -> void:
	if velocity.x > 1.0:
		facing_right = true
		sprite.flip_h = false
	elif velocity.x < -1.0:
		facing_right = false
		sprite.flip_h = true

func _update_animation() -> void:
	if is_dead:
		return

	match brain.current_action:
		ZombieBrain.Action.ATTACK:
			pass  # punch animation set in _do_attack
		ZombieBrain.Action.GRAB:
			sprite.play("punch")  # grabbing/biting animation
		ZombieBrain.Action.STUNNED:
			sprite.play("damage")
		ZombieBrain.Action.ALERT:
			# Spotted target — tense, alert pose
			sprite.play("wait")
		ZombieBrain.Action.LINGER:
			# Looking around at a noise location
			sprite.play("wait")
		_:
			if absf(velocity.x) > 1.0:
				match zombie_type:
					GameConstants.ZombieType.SHAMBLER:
						sprite.play("walk")  # shamblers never run
					GameConstants.ZombieType.RUNNER:
						sprite.play("run")   # runners always run
					_:
						if absf(velocity.x) > float(stats["speed"]) * 0.7:
							sprite.play("run")
						else:
							sprite.play("walk")
			else:
				match zombie_type:
					GameConstants.ZombieType.STALKER:
						sprite.play("wait")  # stalkers look observant
					GameConstants.ZombieType.BRUTE:
						sprite.play("wait")  # brutes stand menacingly
					_:
						sprite.play("idle")

func _update_health_bar() -> void:
	var show_distance: float = 250.0
	var show_bar: bool = false
	var alpha: float = 1.0

	if hp < max_hp and hp > 0:
		var players: Array[Node] = get_tree().get_nodes_in_group("player")
		if not players.is_empty():
			var player_pos: Vector2 = (players[0] as Node2D).global_position
			var dist: float = global_position.distance_to(player_pos)
			if dist <= show_distance:
				show_bar = true
				alpha = clampf(1.0 - (dist / show_distance), 0.5, 1.0)

	_health_bar.visible = show_bar
	_health_bar_bg.visible = show_bar
	if show_bar:
		_health_bar.value = hp
		_health_bar.modulate.a = alpha
		_health_bar_bg.modulate.a = alpha

func take_damage(amount: int, knockback_dir: float = 0.0) -> void:
	if is_dead:
		return
	hp -= amount
	# Stun scales with damage — bigger hits = longer stagger
	var stun_time: float = clampf(float(amount) * 0.04, 0.4, 1.2)
	brain.stun_timer = stun_time
	brain.current_action = ZombieBrain.Action.STUNNED

	# Knockback — always apply minimum knockback even on 0 damage (unarmed pushback)
	var kb_force: float = clampf(float(maxi(amount, 5)) * 15.0, 100.0, 400.0)
	velocity.x = knockback_dir * kb_force
	# Upward pop scales with damage
	if is_on_floor():
		velocity.y = clampf(float(-amount) * 3.0, -120.0, -30.0)

	# Hit particles
	_spawn_hit_particles(knockback_dir)
	AudioManager.play_zombie_hit()

	# Flash white then red, play damage animation + stagger wobble
	sprite.modulate = Color.WHITE
	sprite.play("damage")
	var base_color: Color = Color(0.3, 0.3, 0.4) if is_principal else TYPE_COLORS.get(zombie_type, Color.WHITE)
	var hit_tween: Tween = create_tween()
	# Quick white flash → red → back to normal
	hit_tween.tween_property(sprite, "modulate", Color(1, 0.2, 0.2), 0.08)
	hit_tween.tween_property(sprite, "modulate", base_color, 0.3)

	# Stagger wobble — tilt sprite in knockback direction then recover
	var wobble_dir: float = knockback_dir if knockback_dir != 0.0 else 1.0
	var wobble_tween: Tween = create_tween()
	wobble_tween.tween_property(sprite, "rotation", wobble_dir * 0.3, 0.1).set_ease(Tween.EASE_OUT)
	wobble_tween.tween_property(sprite, "rotation", wobble_dir * -0.1, 0.15)
	wobble_tween.tween_property(sprite, "rotation", 0.0, 0.2).set_ease(Tween.EASE_IN_OUT)

	if hp <= 0:
		_die()

## Override stats and visuals for the zombified principal.
## Called at end of _ready() when is_principal=true.
func _setup_principal() -> void:
	# Override stats
	stats = stats.duplicate()
	stats["speed"] = 70.0
	stats["damage"] = 15
	stats["detection_radius"] = 200.0
	stats["name"] = "Mr Schuster"

	hp = 60
	max_hp = 60

	# Update detection radius on the shape itself
	var det_shape: CollisionShape2D = detection_area.get_node_or_null("DetectionShape") as CollisionShape2D
	if det_shape and det_shape.shape is CircleShape2D:
		(det_shape.shape as CircleShape2D).radius = 200.0

	# Distinct visual: grey-blue suit, same size as normal zombies
	sprite.modulate = Color(0.3, 0.3, 0.4)
	sprite.scale = Vector2(2.0, 2.0)
	sprite.position = Vector2(0, -128)

	# Relabel the floating type label
	for child: Node in get_children():
		if child is Label:
			(child as Label).text = "Mr Schuster"
			(child as Label).position.y = -155.0
			break

	# Sync health bar to new max
	if _health_bar:
		_health_bar.max_value = max_hp
		_health_bar.value = hp
		_health_bar.position.y = -142.0
	if _health_bar_bg:
		_health_bar_bg.position.y = -142.0

## Spawn the keycard pickup at the principal's death position.
func _drop_keycard() -> void:
	var keycard: CollectibleItem = CollectibleItem.new()
	keycard.item_id = "keycard"
	keycard.item_name = "Mr Schuster's Keycard"
	keycard.mission_id = "find_master_key"
	keycard.mission_action = "advance"

	# Collision so player can interact
	var cshape: CollisionShape2D = CollisionShape2D.new()
	var circle: CircleShape2D = CircleShape2D.new()
	circle.radius = 24.0
	cshape.shape = circle
	keycard.add_child(cshape)

	# Yellow visual rectangle
	var visual: ColorRect = ColorRect.new()
	visual.size = Vector2(20.0, 12.0)
	visual.position = Vector2(-10.0, -12.0)
	visual.color = Color(1.0, 0.85, 0.1)
	keycard.add_child(visual)

	# Prompt label (Interactable._show_prompt looks for this)
	var plabel: Label = Label.new()
	plabel.name = "PromptLabel"
	plabel.text = "Press E — Mr Schuster's Keycard"
	plabel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plabel.position = Vector2(-72.0, -32.0)
	plabel.size = Vector2(144.0, 16.0)
	plabel.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	plabel.add_theme_color_override("font_color", Color(1.0, 0.9, 0.2))
	plabel.add_theme_font_size_override("font_size", 9)
	plabel.visible = false
	keycard.add_child(plabel)

	get_tree().current_scene.add_child(keycard)
	keycard.global_position = global_position
	GameManager.show_message("Mr Schuster dropped a keycard!", 4.0)

func _spawn_hit_particles(dir: float) -> void:
	var particles: CPUParticles2D = CPUParticles2D.new()
	particles.position = Vector2(0, -40)
	particles.emitting = true
	particles.one_shot = true
	particles.amount = 8
	particles.lifetime = 0.4
	particles.explosiveness = 0.9
	particles.direction = Vector2(dir * 2.0, -1.0)
	particles.spread = 30.0
	particles.gravity = Vector2(0, 300)
	particles.initial_velocity_min = 80.0
	particles.initial_velocity_max = 160.0
	particles.scale_amount_min = 2.0
	particles.scale_amount_max = 4.0
	particles.color = Color(0.8, 0.15, 0.1)
	add_child(particles)
	# Auto-cleanup
	get_tree().create_timer(0.6).timeout.connect(particles.queue_free)

func _die() -> void:
	is_dead = true
	AudioManager.play_zombie_death()
	_is_attacking = false
	velocity = Vector2.ZERO
	set_physics_process(false)
	attack_area.monitoring = false
	contact_area.monitoring = false
	collision_layer = 0
	collision_mask = 0
	_health_bar.visible = false
	_health_bar_bg.visible = false
	sprite.play("death")
	died.emit(self)
	PopulationManager.unregister_zombie()
	ScoreManager.on_zombie_killed(self)
	if use_llm:
		AIManager.cleanup_zombie(self)
	if is_principal:
		_drop_keycard()

	# Slight rotation on death for visual impact
	var death_tilt: float = randf_range(-0.15, 0.15)
	var death_tween: Tween = create_tween()
	death_tween.tween_property(sprite, "rotation", death_tilt, 0.3)

	await sprite.animation_finished

	# Fade out corpse instead of instant removal
	var fade_tween: Tween = create_tween()
	fade_tween.tween_property(sprite, "modulate:a", 0.0, 1.0)
	await fade_tween.finished
	queue_free()
