extends Node

signal mission_started(mission_id: String)
signal mission_updated(mission_id: String, step: int)
signal mission_completed(mission_id: String)
signal active_missions_changed()

enum MissionState { NOT_STARTED, IN_PROGRESS, COMPLETE }

# Mission definitions.
# Dynamic locations (backpack, Harvey) are filled in by apply_scenario()
# once the GameMaster scenario is ready.
var missions: Dictionary = {
	# ── Required ─────────────────────────────────────────────────────────────
	"get_school_bag": {
		"name": "Get Your School Bag",
		"required": true,
		"state": MissionState.NOT_STARTED,
		"current_step": 0,
		"steps": ["Find your school bag — ask around, NPCs may know where it is"],
		"hint": "Your bag is somewhere in the school — talk to people to find out where.",
		"reward": "backpack_upgrade",
	},
	"rescue_harvey": {
		"name": "Rescue Harvey",
		"required": true,
		"state": MissionState.NOT_STARTED,
		"current_step": 0,
		"steps": [
			"Find Harvey — NPCs may know which room he's hiding in",
			"Escort Harvey to the exit",
		],
		"hint": "Harvey is hiding somewhere in the school. Ask the others.",
		"reward": "friend_follows",
	},
	"find_master_key": {
		"name": "Get the Master Key",
		"required": true,
		"state": MissionState.NOT_STARTED,
		"current_step": 0,
		"steps": [
			"Find and defeat the zombified Mr Schuster to get his keycard",
			"Use the keycard to unlock Mr Schuster's office on Floor 1",
			"Get the master key from inside the office",
		],
		"hint": "Mr Schuster is a zombie now — NPCs might know which floor he's on.",
		"reward": "master_key",
	},
	# ── Optional ──────────────────────────────────────────────────────────────
	"rescue_nurse": {
		"name": "Rescue the Nurse",
		"required": false,
		"state": MissionState.NOT_STARTED,
		"current_step": 0,
		"steps": [
			"Ms Chen said the nurse is trapped — search Floor 1",
			"Clear the zombies near the nurse's office",
		],
		"hint": "Ms Chen on Floor 1 mentioned the nurse is trapped.",
		"reward": "full_heal_and_first_aid",
	},
	"save_class_pet": {
		"name": "Save the Class Pet",
		"required": false,
		"state": MissionState.NOT_STARTED,
		"current_step": 0,
		"steps": [
			"Mr Brooks said a hamster is stuck in the Library — find the hamster cage",
			"Return the cage to Mr Brooks",
		],
		"hint": "Mr Brooks in the Library knows about a lost hamster.",
		"reward": "hamster_distraction",
	},
	"janitor_stash": {
		"name": "The Janitor's Stash",
		"required": false,
		"state": MissionState.NOT_STARTED,
		"current_step": 0,
		"steps": [
			"Find the janitor's note in the closet",
			"Search the boiler room on the ground floor",
		],
		"hint": "There might be something hidden in the janitor's closet.",
		"reward": "sledgehammer",
	},
	"power_lights": {
		"name": "Power the Lights",
		"required": false,
		"state": MissionState.NOT_STARTED,
		"current_step": 0,
		"steps": [
			"Mrs Kelly knows the fuse box is on the ground floor — find it",
			"Flip the fuse box switches to restore power",
		],
		"hint": "Mrs Kelly on the top floor knows the electrical system.",
		"reward": "lights_on",
	},
	"science_experiment": {
		"name": "The Science Experiment",
		"required": false,
		"state": MissionState.NOT_STARTED,
		"current_step": 0,
		"steps": [
			"Mr Davis said chemicals are in the Library upstairs — find them",
			"Bring the chemicals back to Mr Davis",
		],
		"hint": "Mr Davis on the ground floor mentioned a useful experiment.",
		"reward": "acid_flask",
	},
}

var _triggered_npcs: Dictionary = {}

# ── Scenario integration ──────────────────────────────────────────────────────

## Called by the level once GameMaster.scenario_ready fires.
## Updates mission hints with the actual dynamic locations.
func apply_scenario(scenario: Dictionary) -> void:
	var bag_loc: String = scenario.get("backpack", {}).get("location", "")
	var harvey_loc: String = scenario.get("harvey", {}).get("location", "")

	var bag_room: String = _location_display(bag_loc)
	var harvey_room: String = _location_display(harvey_loc)

	if bag_room != "":
		missions["get_school_bag"]["hint"] = "Your bag is in %s." % bag_room
		missions["get_school_bag"]["steps"][0] = "Find your school bag in %s" % bag_room

	if harvey_room != "":
		missions["rescue_harvey"]["hint"] = "Harvey is hiding in %s." % harvey_room
		missions["rescue_harvey"]["steps"][0] = "Find Harvey in %s" % harvey_room

func _location_display(location_id: String) -> String:
	match location_id:
		"locker_room": return "the Locker Room (Floor 1, right)"
		"science_lab": return "the Science Lab (ground floor, left)"
		"library": return "the Library (top floor, left)"
		"gym": return "the Gym (ground floor, right)"
		"computer_lab": return "the Computer Lab (top floor, right)"
		"classroom_a": return "Classroom A (Floor 1, left)"
	return ""

# ── Mission state machine ─────────────────────────────────────────────────────

func start_mission(mission_id: String) -> void:
	if mission_id not in missions:
		return
	if int(missions[mission_id]["state"]) == MissionState.NOT_STARTED:
		missions[mission_id]["state"] = MissionState.IN_PROGRESS
		missions[mission_id]["current_step"] = 0
		mission_started.emit(mission_id)
		active_missions_changed.emit()
		var m: Dictionary = missions[mission_id]
		GameManager.show_message("New Mission: " + str(m["name"]), 6.0)

func advance_mission(mission_id: String) -> void:
	if mission_id not in missions:
		return
	var m: Dictionary = missions[mission_id]
	if int(m["state"]) != MissionState.IN_PROGRESS:
		return
	var next_step: int = int(m["current_step"]) + 1
	var steps: Array = m["steps"] as Array
	if next_step >= steps.size():
		complete_mission(mission_id)
	else:
		m["current_step"] = next_step
		mission_updated.emit(mission_id, next_step)
		active_missions_changed.emit()
		GameManager.show_message(str(steps[next_step]), 4.0)

func complete_mission(mission_id: String) -> void:
	if mission_id not in missions:
		return
	missions[mission_id]["state"] = MissionState.COMPLETE
	mission_completed.emit(mission_id)
	active_missions_changed.emit()
	var m: Dictionary = missions[mission_id]
	GameManager.show_message("Mission Complete: " + str(m["name"]) + "!", 6.0)
	_give_reward(mission_id)

func _give_reward(mission_id: String) -> void:
	var reward: String = str(missions[mission_id].get("reward", ""))
	var pstats: PlayerStats = _get_player_stats()
	match reward:
		"backpack_upgrade":
			if pstats:
				pstats.gain_ability("backpack_upgrade")
		"master_key":
			GameManager.collect_item("master_key")
		"full_heal_and_first_aid":
			if pstats:
				pstats.heal(100)
				pstats.add_consumable("first_aid", "First Aid Kit", 75)
		"sledgehammer":
			if pstats:
				pstats.equip_weapon(GameConstants.WeaponType.SLEDGEHAMMER)
		"acid_flask":
			if pstats:
				pstats.equip_weapon(GameConstants.WeaponType.ACID_FLASK)
		"lights_on":
			GameManager.collect_item("lights_on")
		"hamster_distraction":
			GameManager.collect_item("hamster_cage")

func _get_player_stats() -> PlayerStats:
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return null
	return (players[0] as Node2D).get_node_or_null("PlayerStats") as PlayerStats

# ── Queries ───────────────────────────────────────────────────────────────────

func get_mission_state(mission_id: String) -> int:
	if mission_id in missions:
		return int(missions[mission_id]["state"])
	return MissionState.NOT_STARTED

func is_mission_active(mission_id: String) -> bool:
	return get_mission_state(mission_id) == MissionState.IN_PROGRESS

func is_mission_complete(mission_id: String) -> bool:
	return get_mission_state(mission_id) == MissionState.COMPLETE

func get_active_missions() -> Array[String]:
	var active: Array[String] = []
	for id: String in missions:
		if int(missions[id]["state"]) == MissionState.IN_PROGRESS:
			active.append(id)
	return active

func get_current_objective(mission_id: String) -> String:
	if mission_id not in missions:
		return ""
	var m: Dictionary = missions[mission_id]
	var steps: Array = m["steps"] as Array
	var step: int = int(m["current_step"])
	if step < steps.size():
		return str(steps[step])
	return "Complete"

## All three required objectives must be done to use the exit door.
func can_escape() -> bool:
	return (
		GameManager.has_item("school_bag")
		and GameManager.has_item("master_key")
		and is_mission_complete("rescue_harvey")
	)

# ── NPC mission triggers ──────────────────────────────────────────────────────

func has_npc_triggered(npc_id: String) -> bool:
	return _triggered_npcs.get(npc_id, false)

func mark_npc_triggered(npc_id: String) -> void:
	_triggered_npcs[npc_id] = true

## Called when the player talks to an NPC — starts any linked optional mission.
func check_npc_mission_trigger(npc_id: String) -> void:
	if has_npc_triggered(npc_id):
		return
	match npc_id:
		"davis":
			mark_npc_triggered(npc_id)
			start_mission("science_experiment")
		"chen":
			mark_npc_triggered(npc_id)
			start_mission("rescue_nurse")
		"brooks":
			mark_npc_triggered(npc_id)
			start_mission("save_class_pet")
		"kelly":
			mark_npc_triggered(npc_id)
			start_mission("power_lights")

func reset() -> void:
	for id: String in missions:
		missions[id]["state"] = MissionState.NOT_STARTED
		missions[id]["current_step"] = 0
	_triggered_npcs.clear()
