class_name PlayerController
extends CharacterBody2D

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var stats: PlayerStats = $PlayerStats
@onready var combat: Node = $PlayerCombat
@onready var attack_area: Area2D = $AttackArea
@onready var hurtbox: Area2D = $HurtboxArea
@onready var collision_shape: CollisionShape2D = $CollisionShape2D

var gravity: float = GameConstants.PLAYER_GRAVITY
var facing_right: bool = true
var is_dodging: bool = false
var is_crouching: bool = false
var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _dodge_timer: float = 0.0
var _was_on_floor: bool = false
var _footstep_timer: float = 0.0
var _heartbeat_timer: float = 0.0
var _shake_intensity: float = 0.0
var _shake_decay: float = 0.0
# Shift camera down so game content renders above the chrome bar
# At 0.5x zoom, 40 world px = 20 viewport px up-shift
const _CHROME_OFFSET_Y: float = 40.0
var transition_active: bool = false

# Spin (face towards/away from camera) — up/down arrows cycle through spin frames
# Frame indices: 0=side-R, 1=back-R, 2=back, 3=back-L, 4=side-L, 5=front-L, 6=front, 7=front-R
var _knockback_active: bool = false
var _spin_active: bool = false
var _spin_frame: int = 0
var _spin_cooldown: float = 0.0
const SPIN_FRAME_DELAY: float = 0.08  # seconds between spin frame advances

# Grab mechanic — zombie latches on, player must mash punch to escape
var is_grabbed: bool = false
var _grab_zombie: Node2D = null             # the zombie that's grabbing us
var _shake_off_progress: int = 0            # how many times player has mashed
var _shake_off_required: int = 5            # how many mashes needed (set by zombie type)
const GRABBED_SPEED_MULT: float = 0.15      # movement slowed to 15% while grabbed

# Camera Y lock per floor — mutable so floor_door.gd can update it on transitions
# Auto-detected from spawn Y in _ready()
var camera_lock_y: float = 1160.0
var _camera_panning: bool = false

@onready var camera: Camera2D = $Camera2D

func _ready() -> void:
	add_to_group("player")
	stats.player_died.connect(_on_player_died)
	stats.damage_taken.connect(_on_damage_taken)
	attack_area.monitoring = false
	# Zoom out to see adjacent floors
	camera.zoom = Vector2(0.5, 0.5)
	# Set camera limits for level bounds (includes rooms on left/right)
	camera.limit_left = -960
	camera.limit_top = 100
	camera.limit_bottom = 1500
	camera.limit_right = 3520
	# Auto-detect starting floor from spawn Y position
	# At 0.5x zoom, viewport shows 720px of world height — show adjacent floor edges
	# Floor Y values: 536 (top), 936 (mid), 1336 (ground)
	if global_position.y > 1100.0:
		camera_lock_y = 1050.0  # ground floor — player in lower third
	elif global_position.y > 700.0:
		camera_lock_y = 750.0   # mid floor — same framing as ground
	else:
		camera_lock_y = 500.0   # top floor — same framing as ground
	camera.offset = Vector2(0, _CHROME_OFFSET_Y)

func _physics_process(delta: float) -> void:
	_handle_gravity(delta)

	# Freeze movement during floor transitions — zero velocity so gravity
	# doesn't accumulate and fight the tween, causing a jump on arrival.
	if transition_active:
		velocity = Vector2.ZERO
		_update_animation()
		_was_on_floor = is_on_floor()
		move_and_slide()
		if not _camera_panning:
			camera.position.y = camera_lock_y - global_position.y
		return

	# Block movement input while typing in chat, but keep gravity + physics
	if _is_typing():
		velocity.x = move_toward(velocity.x, 0.0, 1000.0 * delta)
		_update_animation()
		_was_on_floor = is_on_floor()
		move_and_slide()
		if not _camera_panning:
			camera.position.y = camera_lock_y - global_position.y
		return

	_handle_coyote_time(delta)
	_handle_jump_buffer(delta)

	if is_dodging:
		_handle_dodge(delta)
	elif _knockback_active:
		# During knockback, decelerate X but don't take input — let physics play out
		velocity.x = move_toward(velocity.x, 0.0, 600.0 * delta)
	else:
		_handle_movement(delta)
		_handle_jump()
		_handle_dodge_input()
		_handle_crouch()

	_handle_spin(delta)
	_update_animation()
	_update_screen_shake(delta)
	_was_on_floor = is_on_floor()
	move_and_slide()

	# Landing detection
	if not _was_on_floor and is_on_floor():
		AudioManager.play_land()

	# Footstep sounds
	if is_on_floor() and absf(velocity.x) > 10.0:
		_footstep_timer -= delta
		if _footstep_timer <= 0.0:
			var is_sprinting: bool = Input.is_action_pressed("sprint")
			AudioManager.play_footstep(is_sprinting)
			_footstep_timer = 0.35 if is_sprinting else 0.45
	else:
		_footstep_timer = 0.0

	# Lock camera Y so it never follows vertical movement (jumping, etc.)
	if not _camera_panning:
		camera.position.y = camera_lock_y - global_position.y

	# Heartbeat when low HP
	if stats.hp < 30:
		var rate: float = 0.6 + (1.0 - float(stats.hp) / 30.0) * 0.4
		_heartbeat_timer -= delta
		if _heartbeat_timer <= 0.0:
			AudioManager.play_heartbeat()
			_heartbeat_timer = rate
	else:
		_heartbeat_timer = 0.0

	# Generate noise
	if is_on_floor() and velocity.x != 0.0:
		var noise_radius: float = GameConstants.NOISE_RUN_RADIUS if Input.is_action_pressed("sprint") else GameConstants.NOISE_WALK_RADIUS
		NoiseSystem.make_noise(global_position, noise_radius, 0.5, 0.1)

func _handle_gravity(delta: float) -> void:
	if not is_on_floor():
		velocity.y += gravity * delta

func _handle_coyote_time(delta: float) -> void:
	if _was_on_floor and not is_on_floor() and velocity.y >= 0:
		_coyote_timer = GameConstants.PLAYER_COYOTE_TIME
	elif is_on_floor():
		_coyote_timer = GameConstants.PLAYER_COYOTE_TIME
	else:
		_coyote_timer -= delta

func _handle_jump_buffer(delta: float) -> void:
	if Input.is_action_just_pressed("jump"):
		_jump_buffer_timer = GameConstants.PLAYER_JUMP_BUFFER
	else:
		_jump_buffer_timer -= delta

func _handle_movement(delta: float) -> void:
	var direction: float = Input.get_axis("move_left", "move_right")
	var is_sprinting: bool = Input.is_action_pressed("sprint") and direction != 0.0

	if is_sprinting and not stats.use_stamina(_get_stamina_cost() * delta):
		is_sprinting = false

	var speed: float = _get_sprint_speed() if is_sprinting else _get_walk_speed()

	# Slow to a crawl while grabbed by a zombie
	if is_grabbed:
		speed *= GRABBED_SPEED_MULT
		is_sprinting = false

	if direction != 0.0:
		velocity.x = direction * speed
		facing_right = direction > 0
		sprite.flip_h = not facing_right
	else:
		velocity.x = move_toward(velocity.x, 0.0, speed * 10.0 * delta)

func _handle_jump() -> void:
	# Can't jump while grabbed
	if is_grabbed:
		return
	if _jump_buffer_timer > 0.0 and _coyote_timer > 0.0:
		velocity.y = _get_jump_velocity()
		_jump_buffer_timer = 0.0
		_coyote_timer = 0.0
		AudioManager.play_jump()

	# Variable jump height
	if Input.is_action_just_released("jump") and velocity.y < 0:
		velocity.y *= 0.5

func _handle_dodge_input() -> void:
	if Input.is_action_just_pressed("move_down") and is_on_floor() and absf(velocity.x) > 10.0:
		if stats.use_stamina(GameConstants.PLAYER_DODGE_STAMINA_COST):
			is_dodging = true
			AudioManager.play_dodge()
			_dodge_timer = GameConstants.PLAYER_DODGE_DURATION
			var dodge_dir: float = 1.0 if facing_right else -1.0
			velocity.x = dodge_dir * GameConstants.PLAYER_DODGE_SPEED
			stats.set_invincible(GameConstants.PLAYER_DODGE_DURATION)

func _handle_dodge(delta: float) -> void:
	_dodge_timer -= delta
	if _dodge_timer <= 0.0:
		is_dodging = false
		stats.is_invincible = false

func _handle_crouch() -> void:
	is_crouching = Input.is_action_pressed("move_down") and is_on_floor() and absf(velocity.x) < 1.0

func _handle_spin(delta: float) -> void:
	_spin_cooldown -= delta
	if _spin_cooldown > 0.0:
		return

	# UP arrow → advance towards frame 6 (front/towards camera = Spin07)
	if Input.is_action_pressed("move_up"):
		if not _spin_active:
			_spin_active = true
			# Start from side (frame 0) and go towards front (frame 6)
			# Choose shortest path: 0→7→6 (via front-right) is 2 steps
			# vs 0→1→2→3→4→5→6 is 6 steps. Go clockwise (decrement/wrap).
		if _spin_frame != 6:
			# Advance towards frame 6 via shortest path
			var diff: int = (6 - _spin_frame + 8) % 8
			if diff <= 4:
				_spin_frame = (_spin_frame + 1) % 8
			else:
				_spin_frame = (_spin_frame - 1 + 8) % 8
			_spin_cooldown = SPIN_FRAME_DELAY
		return

	# DOWN arrow → advance towards frame 2 (back/away = Spin03)
	if Input.is_action_pressed("move_down"):
		if not _spin_active:
			_spin_active = true
		if _spin_frame != 2:
			var diff: int = (2 - _spin_frame + 8) % 8
			if diff <= 4:
				_spin_frame = (_spin_frame + 1) % 8
			else:
				_spin_frame = (_spin_frame - 1 + 8) % 8
			_spin_cooldown = SPIN_FRAME_DELAY
		return

	# Neither up nor down — return to side view (frame 0) then deactivate
	if _spin_active:
		if _spin_frame != 0:
			var diff: int = (0 - _spin_frame + 8) % 8
			if diff <= 4:
				_spin_frame = (_spin_frame + 1) % 8
			else:
				_spin_frame = (_spin_frame - 1 + 8) % 8
			_spin_cooldown = SPIN_FRAME_DELAY
		else:
			_spin_active = false

func _update_animation() -> void:
	# Knockback overrides everything except death — must be checked first
	if _knockback_active:
		return  # animation_finished callback will clear this

	# Spin rendering works during transitions too — floor_door sets _spin_active/_spin_frame
	if _spin_active:
		sprite.play("spin")
		sprite.frame = _spin_frame
		sprite.pause()
		return

	if transition_active:
		return  # floor_door.gd controls position/camera during stair transitions

	if stats.hp <= 0:
		sprite.play("death")
		return

	if is_dodging:
		sprite.play("fall")
		return

	if is_crouching:
		sprite.play("idle")
		return

	if not is_on_floor():
		if velocity.y < 0:
			sprite.play("jump")
		else:
			sprite.play("fall")
		return

	if combat.is_attacking:
		# Combat script handles punch/use animation
		return

	var weapon_data: Dictionary = stats.get_weapon_data()
	var is_ranged: bool = str(weapon_data.get("type", "melee")) == "ranged"

	if absf(velocity.x) > 10.0:
		if Input.is_action_pressed("sprint") and absf(velocity.x) > GameConstants.PLAYER_WALK_SPEED:
			sprite.play("gun_run" if is_ranged else "run")
		else:
			sprite.play("gun_walk" if is_ranged else "walk")
	else:
		sprite.play("gun_aim" if is_ranged else "idle")

func _on_player_died() -> void:
	velocity = Vector2.ZERO
	set_physics_process(false)
	sprite.play("death")
	await sprite.animation_finished
	if is_instance_valid(self):
		GameManager.game_over()

func _on_damage_taken(amount: int) -> void:
	print("[Player] Took %d damage — playing knockback" % amount)
	AudioManager.play_damage(amount)
	# Spawn damage number
	var dmg_num: DamageNumber = DamageNumber.new()
	dmg_num.text = str(amount)
	dmg_num.color = Color.RED
	dmg_num.global_position = global_position + Vector2(0, -50)
	get_tree().current_scene.add_child(dmg_num)
	# Flash effect — store original color and restore after flash
	var original_color: Color = sprite.modulate
	sprite.modulate = Color(1, 0.3, 0.3)
	var tween: Tween = create_tween()
	tween.tween_property(sprite, "modulate", original_color, 0.3)
	# Screen shake when player takes damage
	shake_camera(8.0)

	# Physical knockback — push player away from nearest zombie
	var kb_dir: float = 0.0
	var nearest_zombie: Node2D = _find_nearest_zombie()
	if nearest_zombie:
		kb_dir = sign(global_position.x - nearest_zombie.global_position.x)
	if kb_dir == 0.0:
		kb_dir = -1.0 if sprite.flip_h else 1.0  # Push backward from facing dir
	velocity.x = kb_dir * 150.0
	# No vertical pop — keeps player grounded so animations don't break

	# Play knockback — use timer instead of await animation_finished
	# (await is fragile: overlapping hits or animation changes break it)
	_spin_active = false
	if not _knockback_active:
		_knockback_active = true
		sprite.play("knockback")
		get_tree().create_timer(0.4).timeout.connect(_end_knockback, CONNECT_ONE_SHOT)

func _end_knockback() -> void:
	_knockback_active = false
	velocity = Vector2.ZERO  # Full reset — stop all movement

func _find_nearest_zombie() -> Node2D:
	var closest: Node2D = null
	var closest_dist: float = 200.0  # Only consider zombies within 200px
	for z: Node in get_tree().get_nodes_in_group("zombies"):
		if z is Node2D:
			var dist: float = global_position.distance_to(z.global_position)
			if dist < closest_dist:
				closest_dist = dist
				closest = z as Node2D
	return closest

func _update_screen_shake(delta: float) -> void:
	if _shake_intensity > 0.1:
		camera.offset = Vector2(
			randf_range(-_shake_intensity, _shake_intensity),
			randf_range(-_shake_intensity, _shake_intensity) + _CHROME_OFFSET_Y
		)
		_shake_intensity = move_toward(_shake_intensity, 0.0, _shake_decay * delta)
	else:
		_shake_intensity = 0.0
		camera.offset = Vector2(0, _CHROME_OFFSET_Y)

func shake_camera(intensity: float, decay_rate: float = 60.0) -> void:
	_shake_intensity = intensity
	_shake_decay = decay_rate

func _get_walk_speed() -> float:
	return GameConstants.PLAYER_WALK_SPEED

func _get_sprint_speed() -> float:
	var base: float = GameConstants.PLAYER_SPRINT_SPEED
	if stats.has_ability("running_shoes"):
		return base * 1.5
	return base

func _get_jump_velocity() -> float:
	var base: float = GameConstants.PLAYER_JUMP_VELOCITY
	if stats.has_ability("high_jump_shoes"):
		return base * 1.45
	return base

func _get_stamina_cost() -> float:
	var base: float = GameConstants.PLAYER_SPRINT_STAMINA_COST
	if stats.has_ability("running_shoes"):
		return base * 0.6
	return base

func _unhandled_input(event: InputEvent) -> void:
	if _is_typing():
		return
	if event.is_action_pressed("use_consumable"):
		if stats.consumables.size() > 0:
			stats.use_consumable(0)
			AudioManager.play_pickup()
	# DEBUG: F9 = teleport to stairs and trigger transition up
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and key_event.keycode == KEY_F9:
			_debug_test_stairs(false)
		elif key_event.pressed and key_event.keycode == KEY_F10:
			_debug_test_stairs(true)

func _debug_test_stairs(go_down: bool) -> void:
	# Find a FloorDoor and trigger it
	var doors: Array[Node] = get_tree().get_nodes_in_group("floor_doors")
	for door: Node in doors:
		var fd: FloorDoor = door as FloorDoor
		if fd == null:
			continue
		if fd.going_down == go_down:
			global_position = fd.global_position
			fd.player_in_range = true
			fd._player_ref = self
			fd._transitioning = false
			# Simulate pressing W
			var ev: InputEventAction = InputEventAction.new()
			ev.action = "move_up"
			ev.pressed = true
			Input.parse_input_event(ev)
			print("[DEBUG] Triggered stair transition going_down=%s" % go_down)
			return
	print("[DEBUG] No FloorDoor found for going_down=%s" % go_down)

func get_facing_direction() -> float:
	return 1.0 if facing_right else -1.0

func set_floor(floor_y: float, lock_y: float) -> void:
	global_position = Vector2(global_position.x, floor_y - 20.0)
	camera_lock_y = lock_y

func _is_typing() -> bool:
	var focus_owner: Control = get_viewport().gui_get_focus_owner()
	return focus_owner is LineEdit

# ─────────────────── GRAB MECHANIC ──────────────────────

## Called by zombie when it initiates a grab.
func start_grabbed(zombie: Node2D, mash_required: int) -> void:
	is_grabbed = true
	_grab_zombie = zombie
	_shake_off_progress = 0
	_shake_off_required = mash_required
	shake_camera(4.0)
	print("[Player] GRABBED by zombie! Mash PUNCH %d times to escape!" % mash_required)

## Called when player successfully mashes enough or zombie releases.
func end_grabbed() -> void:
	if not is_grabbed:
		return
	is_grabbed = false
	_grab_zombie = null
	_shake_off_progress = 0
	shake_camera(6.0)
	# Brief invincibility after breaking free
	stats.is_invincible = true
	get_tree().create_timer(0.5).timeout.connect(func() -> void:
		if is_instance_valid(self):
			stats.is_invincible = false
	)
	print("[Player] Broke free!")

## Called by PlayerCombat when player presses punch while grabbed.
## Returns true if the grab was broken.
func mash_shake_off() -> bool:
	if not is_grabbed:
		return false
	_shake_off_progress += 1
	# Screen shake feedback per mash
	shake_camera(2.0)
	# Play a hit sound for feedback
	AudioManager.play_weapon_swing(GameConstants.WeaponType.FISTS)

	if _shake_off_progress >= _shake_off_required:
		# Break free!
		if is_instance_valid(_grab_zombie) and _grab_zombie.has_method("release_grab_from_player"):
			_grab_zombie.release_grab_from_player()
		else:
			end_grabbed()
		return true
	return false
