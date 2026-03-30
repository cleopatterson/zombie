class_name WeaponPickup
extends Interactable

@export var weapon_type: int = GameConstants.WeaponType.BASEBALL_BAT
@export var quest_id: String = ""

func _ready() -> void:
	super._ready()
	var weapon_data: Dictionary = GameConstants.WEAPONS.get(weapon_type, {})
	prompt_text = "Press E to pick up " + str(weapon_data.get("name", "Weapon"))
	interacted.connect(_on_weapon_interacted)
	# Bob up and down to draw attention
	var tween: Tween = create_tween().set_loops()
	tween.tween_property(self, "position:y", position.y - 4.0, 0.6).set_trans(Tween.TRANS_SINE)
	tween.tween_property(self, "position:y", position.y + 4.0, 0.6).set_trans(Tween.TRANS_SINE)

func _on_weapon_interacted(body: Node2D) -> void:
	var pstats: PlayerStats = body.get_node_or_null("PlayerStats") as PlayerStats
	if pstats:
		pstats.equip_weapon(weapon_type)
		AudioManager.play_pickup()
		if not quest_id.is_empty():
			QuestTracker.complete_quest(quest_id)
		else:
			# Legacy fallback
			QuestTracker.complete_quest("find_weapon")
		queue_free()
