class_name FriendController
extends NPCController

enum FriendState { WAITING, FOLLOWING, DEAD }

const FRIEND_FOLLOW_SPEED := 260.0
const FRIEND_FOLLOW_DISTANCE := 80.0
const TELEPORT_DISTANCE := 400.0
const FIGHT_RANGE := 32.0
const FIGHT_DETECT_RADIUS := 180.0
const FRIEND_DAMAGE := 8
const ATTACK_COOLDOWN := 1.2
const FRIEND_MAX_HP := 40
const FLEE_HP_THRESHOLD := 5

var friend_state: FriendState = FriendState.WAITING
var _player_ref: Node2D = null
var _player_nearby: bool = false
var _attack_cooldown: float = 0.0
var _prompt_label: Label
var _attack_area: Area2D
var _comment_timer: float = 30.0
var _pending_comment: String = ""

func _ready() -> void:
	# Override NPC defaults before super._ready()
	hp = FRIEND_MAX_HP
	npc_color = Color(0.4, 0.6, 1.0)  # Blue tint

	super._ready()

	# Override the hp that super set
	hp = FRIEND_MAX_HP

	_setup_e_prompt()
	_setup_attack_area()
	call_deferred("_find_player_ref")

func _find_player_ref() -> void:
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		_player_ref = players[0]

func _setup_e_prompt() -> void:
	_prompt_label = Label.new()
	_prompt_label.text = "Press E to rescue"
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.position = Vector2(-60, -100)
	_prompt_label.size = Vector2(120, 18)
	_prompt_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_prompt_label.add_theme_color_override("font_color", Color(1, 1, 0.5))
	_prompt_label.add_theme_font_size_override("font_size", 10)
	_prompt_label.visible = false
	add_child(_prompt_label)

	# Track player proximity for E-press rescue
	_interaction_area.body_entered.connect(_on_friend_player_entered)
	_interaction_area.body_exited.connect(_on_friend_player_exited)

# Override parent: only trigger dialogue bubble when WAITING (not after rescue)
func _on_player_entered(body: Node2D) -> void:
	if body.is_in_group("player") and not is_dead and friend_state == FriendState.WAITING:
		dialogue_requested.emit(self)

func _setup_attack_area() -> void:
	_attack_area = Area2D.new()
	_attack_area.collision_layer = 0
	_attack_area.collision_mask = 4  # Enemy layer
	_attack_area.monitoring = false
	_attack_area.monitorable = false
	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(40, 50)
	shape.shape = rect
	shape.position = Vector2(24, -36)
	_attack_area.add_child(shape)
	add_child(_attack_area)

func _physics_process(delta: float) -> void:
	if is_dead or friend_state == FriendState.DEAD:
		return

	# Gravity
	if not is_on_floor():
		velocity.y += gravity * delta

	_attack_cooldown -= delta

	match friend_state:
		FriendState.WAITING:
			# Use normal NPC idle/goto behavior
			match state:
				State.IDLE:
					_process_idle(delta)
				State.GOTO:
					_process_goto(delta)
				State.FLEE:
					_process_flee(delta)
				State.INFECTED:
					return
		FriendState.FOLLOWING:
			_process_following(delta)

	_update_friend_animation()
	move_and_slide()

func _process_following(delta: float) -> void:
	if _player_ref == null or not is_instance_valid(_player_ref):
		_find_player_ref()
		return

	# Flee if low HP
	if hp <= FLEE_HP_THRESHOLD:
		var flee_target: Node2D = _find_nearest_zombie_to_fight()
		if flee_target:
			var away_dir: float = sign(global_position.x - flee_target.global_position.x)
			if away_dir == 0.0:
				var dirs: Array[float] = [-1.0, 1.0]
				away_dir = dirs.pick_random()
			velocity.x = away_dir * FLEE_SPEED
			_face_velocity()
			if is_on_wall():
				velocity.x *= -1.0
			return

	# Check for nearby zombies to fight
	var nearest_zombie: Node2D = _find_nearest_zombie_to_fight()
	if nearest_zombie:
		var dist: float = global_position.distance_to(nearest_zombie.global_position)
		if dist <= FIGHT_RANGE and _attack_cooldown <= 0.0:
			_do_attack(nearest_zombie)
			return
		elif dist <= FIGHT_DETECT_RADIUS:
			var dir: float = sign(nearest_zombie.global_position.x - global_position.x)
			velocity.x = dir * FRIEND_FOLLOW_SPEED * 0.8
			_face_velocity()
			return

	# Follow player
	var dist_to_player: float = global_position.distance_to(_player_ref.global_position)

	# Teleport if too far
	if dist_to_player > TELEPORT_DISTANCE:
		global_position = _player_ref.global_position + Vector2(-60.0, 0.0)
		return

	if dist_to_player > FRIEND_FOLLOW_DISTANCE:
		var dir: float = sign(_player_ref.global_position.x - global_position.x)
		velocity.x = dir * FRIEND_FOLLOW_SPEED
		_face_velocity()
	else:
		velocity.x = move_toward(velocity.x, 0.0, 400.0 * delta)

	# Complete the rescue_harvey mission when Harvey reaches the exit zone with the player
	if global_position.x >= EXIT_X - 200.0 and absf(global_position.y - 1316.0) < 200.0:
		if not MissionManager.is_mission_complete("rescue_harvey"):
			MissionManager.complete_mission("rescue_harvey")

	# Periodic comments while following
	_comment_timer -= delta
	if _comment_timer <= 0.0:
		_comment_timer = randf_range(30.0, 60.0)
		_say_comment()

func _say_comment() -> void:
	if not OllamaClient.is_available:
		return
	var context: String = "You are following Archie through the school. "
	if hp < 20:
		context += "You're injured and scared. "
	var nearby_zombies: int = 0
	for z: Node in get_tree().get_nodes_in_group("zombies"):
		if z is Node2D and (z as Node2D).global_position.distance_to(global_position) < 200.0:
			nearby_zombies += 1
	if nearby_zombies > 0:
		context += "There are " + str(nearby_zombies) + " zombies nearby! "
	else:
		context += "It seems quiet for now. "

	var messages: Array[Dictionary] = [
		{"role": "user", "content": context + "Say something short."}
	]
	var sys: String = get_system_prompt()
	var bound_cb: Callable = _on_comment_response
	OllamaClient.chat(messages, sys, bound_cb)

func _on_comment_response(content: Variant) -> void:
	if content is String and not (content as String).is_empty():
		_pending_comment = (content as String).strip_edges()
		add_chat_message("assistant", _pending_comment)
		dialogue_requested.emit(self)

func get_pending_comment() -> String:
	var comment: String = _pending_comment
	_pending_comment = ""
	return comment

func _find_nearest_zombie_to_fight() -> Node2D:
	var nearest: Node2D = null
	var nearest_dist: float = FIGHT_DETECT_RADIUS
	for zombie: Node in get_tree().get_nodes_in_group("zombies"):
		if zombie is Node2D:
			var zc: ZombieController = zombie as ZombieController
			if zc and zc.is_dead:
				continue
			var dist: float = global_position.distance_to(zombie.global_position)
			if dist < nearest_dist:
				nearest_dist = dist
				nearest = zombie
	return nearest

func _do_attack(target: Node2D) -> void:
	_attack_cooldown = ATTACK_COOLDOWN
	velocity.x = 0.0
	sprite.play("punch")

	# Face the target
	if target.global_position.x > global_position.x:
		sprite.flip_h = false
		_attack_area.get_child(0).position.x = 24
	else:
		sprite.flip_h = true
		_attack_area.get_child(0).position.x = -24

	_attack_area.monitoring = true
	await get_tree().physics_frame
	await get_tree().physics_frame

	if not is_instance_valid(self) or is_dead:
		return

	for body in _attack_area.get_overlapping_bodies():
		if body.is_in_group("zombies") and body.has_method("take_damage"):
			var dir: float = sign(body.global_position.x - global_position.x)
			body.take_damage(FRIEND_DAMAGE, dir)

	await get_tree().create_timer(0.3, true, false, true).timeout
	if is_instance_valid(self):
		_attack_area.monitoring = false

func _update_friend_animation() -> void:
	if _attack_cooldown > ATTACK_COOLDOWN - 0.3:
		return  # Still in punch animation

	if absf(velocity.x) > 1.0:
		if absf(velocity.x) > FRIEND_FOLLOW_SPEED * 0.7:
			sprite.play("run")
		else:
			sprite.play("walk")
	else:
		sprite.play("idle")

func _unhandled_input(event: InputEvent) -> void:
	if friend_state != FriendState.WAITING:
		return
	if event.is_action_pressed("interact") and _player_nearby and not is_dead:
		# Rescue Harvey
		friend_state = FriendState.FOLLOWING
		GameManager.friend_rescued = true
		QuestTracker.complete_quest("rescue_friend")
		# Advance the rescue_harvey mission from "Find Harvey" to "Escort to exit"
		MissionManager.advance_mission("rescue_harvey")
		_prompt_label.visible = false
		# Emit dialogue for rescue line
		dialogue_requested.emit(self)

func _on_friend_player_entered(body: Node2D) -> void:
	if body.is_in_group("player") and not is_dead:
		_player_nearby = true
		if friend_state == FriendState.WAITING:
			_prompt_label.visible = true

func _on_friend_player_exited(body: Node2D) -> void:
	if body.is_in_group("player"):
		_player_nearby = false
		_prompt_label.visible = false

# Override: Harvey does NOT turn into a zombie
func _begin_infection() -> void:
	is_dead = true
	friend_state = FriendState.DEAD
	GameManager.friend_alive = false
	velocity = Vector2.ZERO
	set_physics_process(false)

	# Disable collision
	collision_layer = 0
	collision_mask = 0
	hurtbox_area.monitoring = false
	hurtbox_area.monitorable = false
	_prompt_label.visible = false

	PopulationManager.unregister_npc()

	# Gray tint death (not green infection)
	sprite.modulate = Color(0.5, 0.5, 0.5)
	sprite.play("death")
	await sprite.animation_finished

	var fade_tween: Tween = create_tween()
	fade_tween.tween_property(sprite, "modulate:a", 0.0, 1.0)
	await fade_tween.finished
	queue_free()
