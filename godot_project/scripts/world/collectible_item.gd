class_name CollectibleItem
extends Interactable

@export var item_id: String = ""
@export var item_name: String = ""
@export var quest_id: String = ""
@export var mission_id: String = ""
## "advance" or "complete" — what to do to the mission when collected
@export var mission_action: String = "advance"

func _ready() -> void:
	super._ready()
	prompt_text = "Press E to pick up " + item_name
	interacted.connect(_on_collected)
	# Bob animation
	var tween: Tween = create_tween().set_loops()
	tween.tween_property(self, "position:y", position.y - 4.0, 0.6).set_trans(Tween.TRANS_SINE)
	tween.tween_property(self, "position:y", position.y + 4.0, 0.6).set_trans(Tween.TRANS_SINE)

func _on_collected(_body: Node2D) -> void:
	AudioManager.play_pickup()
	GameManager.collect_item(item_id)
	if not quest_id.is_empty():
		QuestTracker.complete_quest(quest_id)
	if not mission_id.is_empty():
		if mission_action == "complete":
			MissionManager.complete_mission(mission_id)
		else:
			MissionManager.advance_mission(mission_id)
	queue_free()
