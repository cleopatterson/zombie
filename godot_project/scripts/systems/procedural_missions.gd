extends Node

## Procedural Mission Generator — Gemma 4-powered dynamic side-missions.
## Generates contextual missions mid-game based on player progress and game state.
## Falls back to template-based generation when Ollama is unavailable.

signal mission_generated(mission_id: String, mission_data: Dictionary)

const GENERATE_COOLDOWN := 45.0  # seconds between generation attempts
const MAX_PROCEDURAL_MISSIONS := 3  # max active procedural missions at once

var _generate_timer: float = 0.0
var _generated_count: int = 0
var _active_procedural_ids: Array[String] = []
var _used_templates: Array[int] = []

const GENERATOR_SYSTEM_PROMPT := """You are a mission generator for a 2D zombie survival game set in a school. Generate a short, achievable side mission that fits the current game state.

THE SCHOOL LAYOUT:
- Ground Floor: Science Lab (left, x<0), hallway (x:0-2560), Gym (right, x>2560), exit door (far right)
- Floor 1: Classroom A (left), hallway, Locker Room (right), Principal's Office (locked, middle)
- Top Floor: Library (left), hallway, Computer Lab (right)

Given the current game state as JSON, create ONE new mission.

RESPOND with ONLY a JSON object:
{
  "name": "Short mission title (3-6 words)",
  "description": "One sentence describing what to do",
  "target_room": "one of: science_lab, gym, classroom_a, locker_room, library, computer_lab, hallway_ground, hallway_floor1, hallway_top",
  "reward_type": "one of: heal, weapon, consumable, score_bonus, stamina_boost",
  "difficulty": "one of: easy, medium, hard",
  "flavor_text": "A short atmospheric sentence the player sees when the mission starts"
}

RULES:
- The mission should be achievable by going to target_room
- Don't send the player to a room they're already in
- Scale difficulty to how long they've survived
- Easy missions: go to a nearby room, small reward
- Hard missions: go to a dangerous floor, big reward
- Make mission names creative and thematic (not generic)
- Each mission should feel unique and contextual"""

func _ready() -> void:
	pass

func _process(delta: float) -> void:
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return

	# Don't generate too early
	if GameManager.elapsed_time < 60.0:
		return

	# Don't exceed the cap
	if _active_procedural_ids.size() >= MAX_PROCEDURAL_MISSIONS:
		return

	_generate_timer += delta
	if _generate_timer >= GENERATE_COOLDOWN:
		_generate_timer = 0.0
		_try_generate()

func _try_generate() -> void:
	if OllamaClient.is_available:
		_query_llm()
	else:
		_fallback_generate()

func _query_llm() -> void:
	var state: Dictionary = _build_state()
	var prompt: String = "Generate a new side mission. Current state:\n" + JSON.stringify(state)
	OllamaClient.generate(prompt, GENERATOR_SYSTEM_PROMPT, _on_response)

func _build_state() -> Dictionary:
	var player_floor: String = "ground"
	var player_x: float = 640.0
	var player_hp: int = 100
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		var player: Node2D = players[0] as Node2D
		if player:
			player_x = player.global_position.x
			var py: float = player.global_position.y
			if py < 736.0:
				player_floor = "top"
			elif py < 1136.0:
				player_floor = "floor1"
			else:
				player_floor = "ground"
		var stats: PlayerStats = players[0].get_node_or_null("PlayerStats") as PlayerStats
		if stats:
			player_hp = stats.hp

	var active_missions: Array[String] = MissionManager.get_active_missions()

	return {
		"elapsed_time": snappedf(GameManager.elapsed_time, 1.0),
		"player_floor": player_floor,
		"player_x": snappedf(player_x, 1.0),
		"player_hp_pct": player_hp,
		"zombie_count": PopulationManager.zombie_count,
		"npc_count": PopulationManager.npc_count,
		"active_mission_count": active_missions.size(),
		"total_kills": ScoreManager.total_kills,
		"current_act": GameManager.current_act,
		"existing_procedural_missions": _active_procedural_ids,
	}

func _on_response(data: Variant) -> void:
	var parsed: Dictionary = _parse_response(data)
	if parsed.is_empty():
		_fallback_generate()
		return

	# Validate required fields
	if not parsed.has("name") or not parsed.has("target_room") or not parsed.has("reward_type"):
		_fallback_generate()
		return

	_register_mission(parsed)

func _parse_response(data: Variant) -> Dictionary:
	if data is Dictionary:
		return data
	if data is String:
		var json := JSON.new()
		if json.parse(data as String) == OK and json.data is Dictionary:
			return json.data
	return {}

func _register_mission(mission_data: Dictionary) -> void:
	_generated_count += 1
	var mission_id: String = "procedural_%d" % _generated_count
	_active_procedural_ids.append(mission_id)

	var target_room: String = str(mission_data.get("target_room", "hallway_ground"))
	var display_room: String = _room_display_name(target_room)

	# Register with MissionManager
	MissionManager.missions[mission_id] = {
		"name": str(mission_data.get("name", "Side Mission")),
		"required": false,
		"state": MissionManager.MissionState.IN_PROGRESS,
		"current_step": 0,
		"steps": [str(mission_data.get("description", "Go to %s" % display_room))],
		"hint": str(mission_data.get("description", "")),
		"reward": _map_reward(str(mission_data.get("reward_type", "score_bonus"))),
		"procedural": true,
		"target_room": target_room,
	}

	MissionManager.mission_started.emit(mission_id)
	MissionManager.active_missions_changed.emit()

	var flavor: String = str(mission_data.get("flavor_text", "A new objective has appeared."))
	GameManager.show_message(flavor, 4.0)
	mission_generated.emit(mission_id, mission_data)
	print("[ProceduralMissions] Generated: %s → %s" % [mission_id, str(mission_data.get("name", "?"))])

func _map_reward(reward_type: String) -> String:
	match reward_type:
		"heal": return "full_heal_and_first_aid"
		"weapon": return "sledgehammer"
		"consumable": return "full_heal_and_first_aid"
		"stamina_boost": return "full_heal_and_first_aid"
		"score_bonus": return "score_bonus"
	return "score_bonus"

func _room_display_name(room_id: String) -> String:
	match room_id:
		"science_lab": return "the Science Lab"
		"gym": return "the Gym"
		"classroom_a": return "Classroom A"
		"locker_room": return "the Locker Room"
		"library": return "the Library"
		"computer_lab": return "the Computer Lab"
		"hallway_ground": return "the ground floor hallway"
		"hallway_floor1": return "the Floor 1 hallway"
		"hallway_top": return "the top floor hallway"
	return room_id

## Check if the player is in the target room for a procedural mission.
## Called by the level script when the player enters a room zone.
func check_room_entry(room_id: String) -> void:
	for mission_id: String in _active_procedural_ids.duplicate():
		if mission_id not in MissionManager.missions:
			_active_procedural_ids.erase(mission_id)
			continue
		var m: Dictionary = MissionManager.missions[mission_id]
		if str(m.get("target_room", "")) == room_id:
			MissionManager.complete_mission(mission_id)
			_active_procedural_ids.erase(mission_id)
			# Award score bonus for procedural missions
			var reward: String = str(m.get("reward", ""))
			if reward == "score_bonus":
				ScoreManager.total_score += 200
				ScoreManager.quest_score += 200
				ScoreManager.score_changed.emit(ScoreManager.total_score, 200, "quest")
			print("[ProceduralMissions] Completed: %s" % mission_id)

# ── Template-based fallback ──────────────────────────────────────────────────

const MISSION_TEMPLATES: Array[Dictionary] = [
	{"name": "Medical Emergency", "description": "Find medical supplies in {room}", "target_rooms": ["science_lab", "locker_room"], "reward_type": "heal", "flavor_text": "Someone left a first aid kit nearby..."},
	{"name": "The Hidden Cache", "description": "Search {room} for a hidden weapon stash", "target_rooms": ["gym", "library", "locker_room"], "reward_type": "weapon", "flavor_text": "There might be something useful hidden away."},
	{"name": "Distress Signal", "description": "Investigate strange sounds coming from {room}", "target_rooms": ["computer_lab", "classroom_a", "library"], "reward_type": "score_bonus", "flavor_text": "You hear a faint noise echoing through the halls..."},
	{"name": "Survivor's Stash", "description": "A survivor left supplies in {room} before fleeing", "target_rooms": ["science_lab", "computer_lab", "gym"], "reward_type": "consumable", "flavor_text": "Someone scratched a note into the wall: 'supplies inside'."},
	{"name": "Clear the Nest", "description": "A zombie cluster has formed near {room} — clear them out", "target_rooms": ["hallway_ground", "hallway_floor1", "hallway_top"], "reward_type": "score_bonus", "flavor_text": "The groaning from the hallway is getting louder."},
	{"name": "Rescue Run", "description": "Rush to {room} — someone might still be alive", "target_rooms": ["classroom_a", "library", "gym"], "reward_type": "heal", "flavor_text": "A scream pierces the silence from across the school."},
]

func _fallback_generate() -> void:
	# Pick an unused template
	var available: Array[int] = []
	for i: int in range(MISSION_TEMPLATES.size()):
		if i not in _used_templates:
			available.append(i)

	if available.is_empty():
		_used_templates.clear()
		available = range(MISSION_TEMPLATES.size())

	var idx: int = available[randi() % available.size()]
	_used_templates.append(idx)
	var template: Dictionary = MISSION_TEMPLATES[idx]

	var rooms: Array = template["target_rooms"]
	var room: String = rooms[randi() % rooms.size()]

	var mission_data: Dictionary = {
		"name": str(template["name"]),
		"description": str(template["description"]).replace("{room}", _room_display_name(room)),
		"target_room": room,
		"reward_type": str(template["reward_type"]),
		"flavor_text": str(template["flavor_text"]),
	}

	_register_mission(mission_data)

func reset() -> void:
	_generate_timer = 0.0
	_generated_count = 0
	_active_procedural_ids.clear()
	_used_templates.clear()
