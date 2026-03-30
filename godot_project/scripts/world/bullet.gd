class_name Bullet
extends Area2D

var direction: int = 1
var damage: int = 25
var speed: float = 800.0
var max_range: float = 320.0

var _distance_traveled: float = 0.0
var _hit: bool = false

func _ready() -> void:
	collision_layer = 0
	collision_mask = 4 | 1  # Enemies + World
	body_entered.connect(_on_hit)
	# Flip sprite to face direction
	if direction < 0:
		scale.x = -1.0

func _process(delta: float) -> void:
	if _hit:
		return
	var move: float = speed * delta
	position.x += direction * move
	_distance_traveled += move
	if _distance_traveled >= max_range:
		_impact()

func _on_hit(body: Node2D) -> void:
	if _hit:
		return
	_hit = true

	# Damage zombies
	if body.is_in_group("zombies") and body.has_method("take_damage"):
		var kb_dir: float = sign(body.global_position.x - global_position.x)
		body.take_damage(damage, kb_dir)
		AudioManager.play_weapon_hit(damage)
		# Spawn damage number
		var dmg_num: DamageNumber = DamageNumber.new()
		dmg_num.text = str(damage)
		dmg_num.color = Color.WHITE
		dmg_num.global_position = body.global_position + Vector2(0, -40)
		get_tree().current_scene.add_child(dmg_num)

	# Damage NPCs that are in zombie group after infection — skip living NPCs
	_impact()

func _impact() -> void:
	# Yellow-orange impact particles
	var particles: CPUParticles2D = CPUParticles2D.new()
	particles.position = global_position
	particles.emitting = true
	particles.one_shot = true
	particles.amount = 6
	particles.lifetime = 0.3
	particles.explosiveness = 0.9
	particles.direction = Vector2(-direction, -1)
	particles.spread = 45.0
	particles.gravity = Vector2(0, 200)
	particles.initial_velocity_min = 40.0
	particles.initial_velocity_max = 80.0
	particles.scale_amount_min = 1.5
	particles.scale_amount_max = 3.0
	particles.color = Color(1.0, 0.8, 0.2)
	get_tree().current_scene.add_child(particles)
	get_tree().create_timer(0.6).timeout.connect(particles.queue_free)
	queue_free()
