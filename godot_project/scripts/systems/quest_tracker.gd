extends Node

signal quest_updated(quest_id: String, completed: bool)
signal quest_hint_changed(hint: String)

var _quests: Dictionary = {}
var _current_hint: String = ""

const QUEST_DEFINITIONS := {
	"find_ruler": {"act": 1, "description": "Find a weapon", "hint": "Get out of the Science Lab (W at door). Find weapons in hallways and classrooms"},
	"collect_school_bag": {"act": 1, "description": "Get your school bag", "hint": "Your bag is in the Gym on the ground floor (right side)"},
	"find_extinguisher": {"act": 1, "description": "Find the fire extinguisher", "hint": "The best weapons are on the top floor — check the Library and Computer Lab"},
	"rescue_friend": {"act": 1, "description": "Rescue Harvey", "hint": "Harvey is hiding in the Gym on the ground floor (right side)"},
	"escape_school": {"act": 1, "description": "Escape the school", "hint": "Head to the EXIT door on the ground floor — you need your school bag!"},
}

func _ready() -> void:
	for quest_id in QUEST_DEFINITIONS:
		_quests[quest_id] = false
	# Show initial hint on load
	call_deferred("_update_hint")

func is_completed(quest_id: String) -> bool:
	return _quests.get(quest_id, false)

func complete_quest(quest_id: String) -> void:
	if quest_id in _quests and not _quests[quest_id]:
		_quests[quest_id] = true
		quest_updated.emit(quest_id, true)
		_update_hint()
		# Bridge to MissionManager
		match quest_id:
			"collect_school_bag":
				MissionManager.complete_mission("get_school_bag")
			"rescue_friend":
				MissionManager.advance_mission("rescue_harvey")

func get_current_act_quests() -> Array[String]:
	var act := GameManager.current_act
	var result: Array[String] = []
	for quest_id in QUEST_DEFINITIONS:
		if QUEST_DEFINITIONS[quest_id]["act"] == act:
			result.append(quest_id)
	return result

func get_current_hint() -> String:
	return _current_hint

func _update_hint() -> void:
	var act_quests: Array[String] = get_current_act_quests()
	for quest_id in act_quests:
		if not _quests[quest_id]:
			_current_hint = QUEST_DEFINITIONS[quest_id]["hint"]
			quest_hint_changed.emit(_current_hint)
			return
	_current_hint = ""
	quest_hint_changed.emit(_current_hint)

func reset() -> void:
	for quest_id in _quests:
		_quests[quest_id] = false
	_update_hint()
	MissionManager.reset()
