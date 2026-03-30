class_name AbilityPickup
extends Interactable

@export var ability_id: String = ""
@export var ability_name: String = ""
@export var description: String = ""

func _ready() -> void:
	super._ready()
	prompt_text = "Press E to pick up " + ability_name
	interacted.connect(_on_collected)
	# Bob animation
	var tween: Tween = create_tween().set_loops()
	tween.tween_property(self, "position:y", position.y - 4.0, 0.6).set_trans(Tween.TRANS_SINE)
	tween.tween_property(self, "position:y", position.y + 4.0, 0.6).set_trans(Tween.TRANS_SINE)

func _on_collected(body: Node2D) -> void:
	var pstats: PlayerStats = body.get_node_or_null("PlayerStats") as PlayerStats
	if pstats:
		pstats.gain_ability(ability_id)
		AudioManager.play_pickup()
		GameManager.show_message("Got " + ability_name + "! " + description, 4.0)
		queue_free()
