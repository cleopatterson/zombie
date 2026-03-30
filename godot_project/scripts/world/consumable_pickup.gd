class_name ConsumablePickup
extends Interactable

@export var item_id: String = ""
@export var item_name: String = ""
@export var heal_amount: int = 25

func _ready() -> void:
	super._ready()
	prompt_text = "Press E to pick up " + item_name
	interacted.connect(_on_collected)
	var tween: Tween = create_tween().set_loops()
	tween.tween_property(self, "position:y", position.y - 4.0, 0.6).set_trans(Tween.TRANS_SINE)
	tween.tween_property(self, "position:y", position.y + 4.0, 0.6).set_trans(Tween.TRANS_SINE)

func _on_collected(body: Node2D) -> void:
	var pstats: PlayerStats = body.get_node_or_null("PlayerStats") as PlayerStats
	if pstats:
		var added: bool = pstats.add_consumable(item_id, item_name, heal_amount)
		if added:
			AudioManager.play_pickup()
			GameManager.show_message("Got " + item_name + " — press Q to use", 3.0)
			queue_free()
		else:
			GameManager.show_message("Inventory full!", 2.0)
