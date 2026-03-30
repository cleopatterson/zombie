class_name DamageNumber
extends Node2D

var velocity: Vector2 = Vector2(0, -80)
var lifetime: float = 1.0
var text: String = ""
var color: Color = Color.WHITE

func _ready() -> void:
	velocity.x = randf_range(-30, 30)

func _process(delta: float) -> void:
	position += velocity * delta
	velocity.y += 50 * delta
	lifetime -= delta
	modulate.a = clampf(lifetime, 0.0, 1.0)
	queue_redraw()
	if lifetime <= 0:
		queue_free()

func _draw() -> void:
	var font: Font = ThemeDB.fallback_font
	draw_string(font, Vector2(-20, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 40, 12, color)
