class_name AcidProjectile
extends Area2D

var direction: int = 1
var damage: int = 40
var aoe_radius: float = 64.0
var speed: float = 400.0
var lifetime: float = 0.5

func _ready() -> void:
	collision_layer = 0
	collision_mask = 4 | 1  # Enemies + World
	body_entered.connect(_on_hit)
	# Visual: green circle
	var circle: ColorRect = ColorRect.new()
	circle.size = Vector2(8, 8)
	circle.position = Vector2(-4, -4)
	circle.color = Color(0.3, 0.9, 0.2, 0.8)
	add_child(circle)

func _process(delta: float) -> void:
	position.x += direction * speed * delta
	lifetime -= delta
	if lifetime <= 0.0:
		_explode()

func _on_hit(_body: Node2D) -> void:
	_explode()

func _explode() -> void:
	# AOE damage to all zombies in radius
	var zombies: Array[Node] = get_tree().get_nodes_in_group("zombies")
	for z: Node in zombies:
		var zombie: Node2D = z as Node2D
		if zombie and zombie.global_position.distance_to(global_position) < aoe_radius:
			if zombie.has_method("take_damage"):
				var kb_dir: float = sign(zombie.global_position.x - global_position.x)
				zombie.take_damage(damage, kb_dir)
	# Green splash particles
	var particles: CPUParticles2D = CPUParticles2D.new()
	particles.position = global_position
	particles.emitting = true
	particles.one_shot = true
	particles.amount = 12
	particles.lifetime = 0.5
	particles.explosiveness = 0.9
	particles.direction = Vector2(0, -1)
	particles.spread = 180.0
	particles.gravity = Vector2(0, 200)
	particles.initial_velocity_min = 60.0
	particles.initial_velocity_max = 120.0
	particles.scale_amount_min = 2.0
	particles.scale_amount_max = 4.0
	particles.color = Color(0.3, 0.9, 0.2)
	get_tree().current_scene.add_child(particles)
	get_tree().create_timer(0.8).timeout.connect(particles.queue_free)
	AudioManager.play_zombie_hit()
	queue_free()
