class_name FloorDoor
extends Interactable

@export var target_y: float = 936.0
@export var target_lock_y: float = 760.0
@export var going_down: bool = true

var _transitioning: bool = false

func _ready() -> void:
	super._ready()
	prompt_text = ""
	add_to_group("floor_doors")

# Override Interactable — trigger on Up/W instead of E
func _unhandled_input(event: InputEvent) -> void:
	if player_in_range and event.is_action_pressed("move_up") and not _transitioning:
		_transitioning = true
		_do_floor_transition()

func _do_floor_transition() -> void:
	var player: PlayerController = _player_ref as PlayerController
	if player == null:
		_transitioning = false
		return

	var camera: Camera2D = player.camera
	var sprite: AnimatedSprite2D = player.sprite

	# Freeze player
	player.transition_active = true
	player.velocity = Vector2.ZERO
	AudioManager.play_stair_transition(target_y < global_position.y)

	# Safety timeout
	var safety_timer: SceneTreeTimer = get_tree().create_timer(4.0)
	safety_timer.timeout.connect(_force_reset_transition.bind(player as Variant))

	# --- DEPART: spin to facing direction using the player's own spin system ---
	var target_frame: int = 2 if not going_down else 6  # 2=back (up), 6=front (down)
	player._spin_active = true
	player._spin_frame = 0
	# Animate spin to target frame at same speed as up/down arrow
	await _animate_spin(player, 0, target_frame)

	# Move player up while bobbing
	var base_offset_y: float = sprite.offset.y
	var bob_tween: Tween = create_tween()
	bob_tween.set_loops(5)
	bob_tween.tween_property(sprite, "offset:y", base_offset_y - 3.0, 0.06)
	bob_tween.tween_property(sprite, "offset:y", base_offset_y, 0.06)

	var depart_y: float = player.global_position.y - 50.0
	var move_tween: Tween = create_tween()
	move_tween.tween_property(player, "global_position:y", depart_y, 0.5).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	await move_tween.finished
	bob_tween.kill()
	sprite.offset.y = base_offset_y

	# --- HIDE + TELEPORT + CAMERA PAN ---
	sprite.visible = false
	var old_lock_y: float = player.camera_lock_y
	var teleport_y: float = target_y - 60.0
	player.global_position = Vector2(player.global_position.x, teleport_y)
	player.camera_lock_y = target_lock_y

	var old_cam_y: float = old_lock_y - teleport_y
	var new_cam_y: float = target_lock_y - teleport_y

	player._camera_panning = true
	camera.position.y = old_cam_y
	var pan_tween: Tween = create_tween()
	pan_tween.tween_property(camera, "position:y", new_cam_y, 0.5).set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_CUBIC)
	await pan_tween.finished
	player._camera_panning = false

	# --- ARRIVE: show player, bob while moving, then spin back to side ---
	sprite.visible = true
	# Still on target_frame from departure

	var arrive_bob: Tween = create_tween()
	arrive_bob.set_loops(5)
	arrive_bob.tween_property(sprite, "offset:y", base_offset_y - 3.0, 0.06)
	arrive_bob.tween_property(sprite, "offset:y", base_offset_y, 0.06)

	var arrive_tween: Tween = create_tween()
	arrive_tween.tween_property(player, "global_position:y", target_y - 20.0, 0.5).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	await arrive_tween.finished
	arrive_bob.kill()
	sprite.offset.y = base_offset_y

	# Spin back to side view
	await _animate_spin(player, target_frame, 0)

	# Done — release player
	player._spin_active = false
	player._spin_frame = 0
	if safety_timer.timeout.is_connected(_force_reset_transition):
		safety_timer.timeout.disconnect(_force_reset_transition)
	sprite.play("idle")
	player.transition_active = false
	_transitioning = false

## Animate the player's spin frame from one to another via shortest path
## Uses the player's own _spin_frame so _update_animation renders it each frame
func _animate_spin(player: PlayerController, from_frame: int, to_frame: int) -> void:
	var current: int = from_frame
	player._spin_frame = current
	while current != to_frame:
		var diff: int = (to_frame - current + 8) % 8
		if diff <= 4:
			current = (current + 1) % 8
		else:
			current = (current - 1 + 8) % 8
		player._spin_frame = current
		# Faster spin for smoother transitions (was 0.08s — too choppy)
		await get_tree().create_timer(0.04).timeout

## Emergency reset if floor transition gets stuck
func _force_reset_transition(player_ref: Variant) -> void:
	if not _transitioning:
		return
	print("[FloorDoor] Safety timeout — force-resetting stuck floor transition")
	_transitioning = false
	if not is_instance_valid(player_ref):
		return
	var player: PlayerController = player_ref as PlayerController
	if player == null:
		return
	player.global_position.y = target_y - 20.0
	player.camera_lock_y = target_lock_y
	player._camera_panning = false
	player.transition_active = false
	player._spin_active = false
	player.sprite.visible = true
	player.sprite.play("idle")
