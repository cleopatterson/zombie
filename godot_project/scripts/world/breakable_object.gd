class_name BreakableObject
extends StaticBody2D
## A destructible object (locker, crate, desk) that reveals a hidden item when smashed.
## Place a WeaponPickup / CollectibleItem as a sibling node and point
## `contained_item_path` at it. The item is auto-hidden on _ready and
## revealed when HP reaches 0.

signal broken

@export var hp: int = 3
@export var contained_item_path: NodePath = ""
@export var object_label: String = "Locker"

var _current_hp: int = 0
var _is_broken: bool = false
var _original_x: float = 0.0


func _ready() -> void:
	_current_hp = hp
	_original_x = position.x
	add_to_group("breakables")
	# Hide contained item after its own _ready has run
	if not contained_item_path.is_empty():
		call_deferred("_hide_contained_item")


func _hide_contained_item() -> void:
	var item: Node = get_node_or_null(contained_item_path)
	if item == null:
		return
	item.visible = false
	if item is Area2D:
		var area: Area2D = item as Area2D
		area.collision_layer = 0
		area.collision_mask = 0
		area.monitoring = false
		# Hide child labels too
		var prompt: Label = area.get_node_or_null("PromptLabel") as Label
		if prompt:
			prompt.visible = false


func take_damage(amount: int) -> void:
	if _is_broken:
		return
	# Always take at least 1 damage — even fists can smash a locker
	_current_hp -= maxi(amount, 1)

	# Flash white on hit
	modulate = Color(2.0, 2.0, 2.0, 1.0)
	var flash_tw: Tween = create_tween()
	flash_tw.tween_property(self, "modulate", Color.WHITE, 0.15)

	_shake()

	if _current_hp <= 0:
		_break()


func _shake() -> void:
	var tw: Tween = create_tween()
	tw.tween_property(self, "position:x", _original_x + 3.0, 0.04)
	tw.tween_property(self, "position:x", _original_x - 3.0, 0.04)
	tw.tween_property(self, "position:x", _original_x + 1.5, 0.03)
	tw.tween_property(self, "position:x", _original_x, 0.03)


func _break() -> void:
	_is_broken = true
	broken.emit()

	# Reveal the contained item
	_show_contained_item()

	# Break apart: shrink + fade, then disable
	var tw: Tween = create_tween().set_parallel(true)
	tw.tween_property(self, "modulate:a", 0.0, 0.35)
	tw.tween_property(self, "scale", Vector2(0.6, 0.6), 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(func() -> void:
		collision_layer = 0
		visible = false
	)

	# Noise event — smashing stuff is loud
	NoiseSystem.make_noise(global_position, 192.0, 0.7, 0.4)


func _show_contained_item() -> void:
	if contained_item_path.is_empty():
		return
	var item: Node = get_node_or_null(contained_item_path)
	if item == null:
		return
	item.visible = true
	if item is Area2D:
		var area: Area2D = item as Area2D
		area.collision_layer = 8
		area.collision_mask = 2
		area.monitoring = true
