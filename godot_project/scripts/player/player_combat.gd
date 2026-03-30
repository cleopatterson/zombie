class_name PlayerCombat
extends Node

var is_attacking: bool = false
var _attack_cooldown: float = 0.0
var _bullet_scene: PackedScene = preload("res://prefabs/bullet.tscn")

@onready var player: PlayerController = get_parent()
@onready var sprite: AnimatedSprite2D
@onready var attack_area: Area2D
@onready var stats: PlayerStats

func _ready() -> void:
	sprite = player.get_node("AnimatedSprite2D")
	attack_area = player.get_node("AttackArea")
	stats = player.get_node("PlayerStats")
	attack_area.monitoring = false
	sprite.animation_finished.connect(_on_animation_finished)

func _process(delta: float) -> void:
	_attack_cooldown -= delta

	if player.transition_active:
		return

	# Block attacks while typing in chat
	if player._is_typing():
		return

	if Input.is_action_just_pressed("attack"):
		# While grabbed: mash punch to shake off the zombie
		if player.is_grabbed:
			player.mash_shake_off()
			return
		if not is_attacking and _attack_cooldown <= 0.0:
			var weapon := stats.get_weapon_data()
			if weapon.get("is_throwable", false):
				_start_throw_attack()
			elif str(weapon.get("type", "melee")) == "ranged":
				_start_ranged_attack()
			elif str(weapon.get("type", "melee")) == "melee_aoe":
				_start_aoe_attack()
			else:
				_start_attack()

func _start_attack() -> void:
	var weapon := stats.get_weapon_data()
	is_attacking = true
	_attack_cooldown = float(weapon["speed"])
	AudioManager.play_weapon_swing(stats.current_weapon)

	# Position attack area based on facing direction
	var dir := player.get_facing_direction()
	attack_area.position.x = absf(attack_area.position.x) * dir

	# Enable hitbox
	attack_area.monitoring = true
	var is_unarmed: bool = stats.current_weapon == GameConstants.WeaponType.FISTS
	sprite.play("punch" if is_unarmed else "sword_attack")

	# Generate noise
	var noise_radius := float(weapon.get("noise_radius", GameConstants.NOISE_MELEE_RADIUS))
	NoiseSystem.make_noise(player.global_position, noise_radius, 0.8, 0.5)

	# Hitstop on hit
	_check_hits()

func _start_aoe_attack() -> void:
	var weapon := stats.get_weapon_data()
	is_attacking = true
	_attack_cooldown = float(weapon["speed"])
	AudioManager.play_weapon_swing(GameConstants.WeaponType.FIRE_EXTINGUISHER)

	sprite.play("use")

	var noise_radius := float(weapon.get("noise_radius", 192.0))
	NoiseSystem.make_noise(player.global_position, noise_radius, 0.8, 0.5)

	# Wait for animation start
	await get_tree().physics_frame
	await get_tree().physics_frame

	if not is_instance_valid(player):
		return

	# Stun + damage all zombies within stun_radius
	var stun_radius := float(weapon.get("stun_radius", 96.0))
	var stun_duration := float(weapon.get("stun_duration", 2.0))
	var damage := int(weapon["damage"])

	for zombie in get_tree().get_nodes_in_group("zombies"):
		if zombie is Node2D and zombie.has_method("take_damage"):
			var dist := player.global_position.distance_to(zombie.global_position)
			if dist <= stun_radius:
				var zc: ZombieController = zombie as ZombieController
				if zc and not zc.is_dead:
					zc.take_damage(damage, sign(zombie.global_position.x - player.global_position.x))
					zc.brain.stun_timer = stun_duration
					zc.brain.current_action = ZombieBrain.Action.STUNNED
					AudioManager.play_zombie_stunned()

	# Use durability
	stats.use_weapon_durability()
	player.shake_camera(5.0)

func _check_hits() -> void:
	# Small delay to let physics update
	await get_tree().physics_frame
	await get_tree().physics_frame

	if not is_instance_valid(player):
		return

	var weapon := stats.get_weapon_data()
	var dir := player.get_facing_direction()
	var damage := int(weapon["damage"])
	var is_unarmed := stats.current_weapon == GameConstants.WeaponType.FISTS
	if is_unarmed:
		damage = _get_unarmed_damage()
	var hit_something := false

	var bodies := attack_area.get_overlapping_bodies()
	for body in bodies:
		if body.is_in_group("zombies") and body.has_method("take_damage"):
			body.take_damage(damage, dir)
			hit_something = true
			# Knockback multiplier (e.g. sledgehammer)
			var kb_mult: float = float(weapon.get("knockback_multiplier", 1.0))
			if kb_mult > 1.0 and body is CharacterBody2D:
				var cb: CharacterBody2D = body as CharacterBody2D
				cb.velocity.x *= kb_mult
				cb.velocity.y *= kb_mult
			AudioManager.play_weapon_hit(damage)
			# Spawn damage number
			var dmg_num: DamageNumber = DamageNumber.new()
			dmg_num.text = str(damage)
			dmg_num.color = Color.WHITE
			dmg_num.global_position = body.global_position + Vector2(0, -40)
			get_tree().current_scene.add_child(dmg_num)
			# Screen shake scales with weapon damage
			var shake_strength := clampf(float(maxi(damage, 5)) * 0.4, 3.0, 12.0)
			player.shake_camera(shake_strength)
			_do_hitstop()

		# Breakable objects (lockers, crates, desks)
		elif body.is_in_group("breakables") and body.has_method("take_damage"):
			body.take_damage(damage)
			hit_something = true
			AudioManager.play_weapon_hit(damage)
			player.shake_camera(3.0)
			_do_hitstop()

	# Unarmed self-damage on hit
	if is_unarmed and hit_something:
		var self_dmg: int = _get_unarmed_self_damage()
		if self_dmg > 0:
			stats.take_damage(self_dmg)

	# Use durability for non-fist weapons
	if hit_something and not is_unarmed:
		stats.use_weapon_durability()

func _do_hitstop() -> void:
	Engine.time_scale = 0.05
	get_tree().create_timer(0.05, true, false, true).timeout.connect(
		func() -> void: Engine.time_scale = 1.0
	)

func _start_throw_attack() -> void:
	var weapon: Dictionary = stats.get_weapon_data()
	is_attacking = true
	_attack_cooldown = float(weapon["speed"])
	var dir: float = player.get_facing_direction()
	# Spawn projectile
	var projectile_scene: PackedScene = preload("res://prefabs/acid_projectile.tscn")
	var proj: Node2D = projectile_scene.instantiate() as Node2D
	proj.global_position = player.global_position + Vector2(dir * 16.0, -20.0)
	proj.set("direction", int(dir))
	proj.set("damage", int(weapon.get("damage", 40)))
	proj.set("aoe_radius", float(weapon.get("aoe_radius", 64.0)))
	get_tree().current_scene.add_child(proj)
	sprite.play("sword_attack")
	AudioManager.play_weapon_swing(stats.current_weapon)
	var noise_radius: float = float(weapon.get("noise_radius", 96.0))
	NoiseSystem.make_noise(player.global_position, noise_radius, 0.8, 0.5)
	stats.use_weapon_durability()

func _start_ranged_attack() -> void:
	var weapon: Dictionary = stats.get_weapon_data()
	is_attacking = true
	_attack_cooldown = float(weapon["speed"])
	var dir: float = player.get_facing_direction()

	# Spawn bullet from gun muzzle position (prototype sprite at 2.5x scale)
	var bullet: Node2D = _bullet_scene.instantiate() as Node2D
	bullet.global_position = player.global_position + Vector2(dir * 32.0, -70.0)
	bullet.set("direction", int(dir))
	bullet.set("damage", int(weapon.get("damage", 25)))
	bullet.set("max_range", float(weapon.get("range", 320.0)))
	get_tree().current_scene.add_child(bullet)

	# Animation + audio
	sprite.play("gun_fire")
	AudioManager.play_weapon_swing(stats.current_weapon)

	# Gunshots are LOUD — attract zombies
	var noise_radius: float = float(weapon.get("noise_radius", GameConstants.NOISE_GUNSHOT_RADIUS))
	NoiseSystem.make_noise(player.global_position, noise_radius, 1.0, 0.8)

	# Screen shake for gun recoil feel
	player.shake_camera(4.0)

	# Use ammo
	stats.use_weapon_durability()

func _get_unarmed_damage() -> int:
	if stats.has_ability("boxing_gloves"):
		return 15
	return 0  # Fists can't damage zombies — knockback only

func _get_unarmed_self_damage() -> int:
	# No self-damage — fists are just knockback, boxing gloves do real damage
	return 0

func _on_animation_finished() -> void:
	if sprite.animation == &"punch" or sprite.animation == &"sword_attack" or sprite.animation == &"use" or sprite.animation == &"gun_fire":
		is_attacking = false
		attack_area.monitoring = false
