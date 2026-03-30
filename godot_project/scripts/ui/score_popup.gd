class_name ScorePopup
extends Node2D

var velocity: Vector2 = Vector2(-40, -90)
var lifetime: float = 1.2
var text: String = ""
var color: Color = Color(1.0, 0.85, 0.2)

func _process(delta: float) -> void:
	position += velocity * delta
	velocity.y += 40 * delta
	lifetime -= delta
	modulate.a = clampf(lifetime, 0.0, 1.0)
	queue_redraw()
	if lifetime <= 0:
		queue_free()

func _draw() -> void:
	var font: Font = ThemeDB.fallback_font
	# Shadow
	draw_string(font, Vector2(-19, 1), text, HORIZONTAL_ALIGNMENT_CENTER, 50, 10, Color(0, 0, 0, 0.6))
	# Main text
	draw_string(font, Vector2(-20, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 50, 10, color)
