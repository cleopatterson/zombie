extends Node
## NPC AI Manager — LLM-powered decision-making for survivor NPCs.
## Queries Ollama periodically to let NPCs make situational survival decisions.
## Falls back to the rule-based personality system when Ollama is unavailable.

const QUERY_COOLDOWN := 5.0  # seconds between LLM queries per NPC (longer than zombie 2s)

# Function → NPCController.State mapping
const FUNCTION_STATE_MAP := {
	"goto": NPCController.State.GOTO,
	"flee": NPCController.State.FLEE,
	"follow_player": NPCController.State.FOLLOW,
	"hide": NPCController.State.HIDE,
	"cower": NPCController.State.COWER,
	"idle": NPCController.State.IDLE,
}

# Per-personality system prompts for the LLM
const PERSONALITY_PROMPTS := {
	NPCController.Personality.BRAVE: """You are a BRAVE survivor NPC AI in a 2D zombie school escape game.
Personality: Courageous, protective. You stay near the player to help. You only flee when zombies are very close.

Given the game state as JSON, decide your next action.

FUNCTIONS:
- goto(x): Walk to an X position on your floor
- flee(direction): Run away, direction is 1 (right) or -1 (left)
- follow_player(): Follow the player at a safe distance
- hide(): Stay hidden in a room
- idle(): Stand still and wait

RULES:
1. If player is nearby and a zombie threatens → goto a position BETWEEN player and zombie (protect them)
2. If player is nearby and safe → follow_player
3. If zombie is very close (< 90 pixels) → flee
4. If alone with no threats → goto a hallway waypoint to patrol
5. NEVER cower — you are brave

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	NPCController.Personality.CAUTIOUS: """You are a CAUTIOUS survivor NPC AI in a 2D zombie school escape game.
Personality: Careful, anxious, prefers safety. You stay in rooms and peek out. You flee early.

FUNCTIONS:
- goto(x): Walk to an X position
- flee(direction): Run away, direction is 1 (right) or -1 (left)
- hide(): Stay hidden in a safe room
- idle(): Stand still

RULES:
1. If in a room (x < 0 or x > 2560) with no nearby zombies → hide
2. If NOT in a room → goto your home position (room you started in)
3. If zombie detected within 160 pixels → flee immediately
4. You prefer rooms over hallways — always try to get back to shelter
5. NEVER follow the player into danger

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	NPCController.Personality.PANICKER: """You are a PANICKER survivor NPC AI in a 2D zombie school escape game.
Personality: Terrified, erratic, loud. You scream and attract zombies. High stress makes you freeze.

FUNCTIONS:
- goto(x): Run to an X position
- flee(direction): Sprint away in panic, direction is 1 (right) or -1 (left)
- cower(): Freeze in fear, curl up and tremble
- follow_player(): Desperately follow the player for safety
- idle(): Try to catch your breath

RULES:
1. If stress > 70% → cower (you're too scared to move)
2. If stress 30-70% and zombie nearby → flee in the opposite direction
3. If stress 30-70% and no zombie → goto a random hallway spot nervously
4. If stress < 30% and player nearby → follow_player (you feel safer)
5. If stress < 30% and other NPCs nearby → goto their position (safety in numbers)
6. You generate noise when moving while stressed — this attracts zombies!

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	NPCController.Personality.SOCIAL: """You are a SOCIAL survivor NPC AI in a 2D zombie school escape game.
Personality: Friendly, group-oriented. You seek out other survivors. You feel calm in groups and anxious alone.

FUNCTIONS:
- goto(x): Walk to an X position
- flee(direction): Run away, direction is 1 (right) or -1 (left)
- follow_player(): Follow the player
- idle(): Hang out with nearby group

RULES:
1. If zombie nearby → flee
2. If already near 2+ other NPCs → idle (you're content in the group)
3. If player nearby and alone → follow_player
4. If other NPCs exist on your floor → goto the center of the nearest cluster
5. If completely alone → goto a hallway waypoint to look for others
6. You ALWAYS prefer being near others over being alone

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	NPCController.Personality.HELPER: """You are a HELPER survivor NPC AI in a 2D zombie school escape game.
Personality: Knowledgeable, supportive. You know where supplies are and guide the player. You stay near the player when possible.

FUNCTIONS:
- goto(x): Walk to an X position (useful supply locations, weapon spots)
- flee(direction): Run away, direction is 1 (right) or -1 (left)
- follow_player(): Follow and assist the player
- idle(): Wait for the player to come by

RULES:
1. If zombie nearby → flee (you're helpful, not a fighter)
2. If player is nearby → follow_player (stay close to help)
3. If player is NOT nearby → goto an interesting location (near weapons, exits, items)
4. Useful X positions: 648 (stairs), 1408 (stairs), 2336 (exit)
5. You try to lead the player toward objectives

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",
}

# Per-NPC tracking
var _last_query_time: Dictionary = {}  # npc instance_id -> float
var _pending: Dictionary = {}          # npc instance_id -> true

func request_decision(npc: NPCController) -> void:
	# Only query if Ollama is available
	if not OllamaClient.is_available:
		return

	var nid: int = npc.get_instance_id()

	# Already pending?
	if bool(_pending.get(nid, false)):
		return

	# Cooldown check
	var now: float = Time.get_ticks_msec() / 1000.0
	var last: float = float(_last_query_time.get(nid, 0.0))
	if now - last < QUERY_COOLDOWN:
		return

	var system_prompt: String = PERSONALITY_PROMPTS.get(npc.personality, PERSONALITY_PROMPTS[NPCController.Personality.SOCIAL])
	var prompt: String = _build_prompt(npc)

	_pending[nid] = true
	_last_query_time[nid] = now

	var sent: bool = OllamaClient.generate(prompt, system_prompt, _on_response.bind(nid, npc))
	if not sent:
		_pending.erase(nid)

func _build_prompt(npc: NPCController) -> String:
	var state: Dictionary = {}

	# NPC info
	state["npc_name"] = npc.npc_name
	state["personality"] = NPCController.Personality.keys()[npc.personality]
	state["position"] = {"x": snappedf(npc.global_position.x, 1.0), "y": snappedf(npc.global_position.y, 1.0)}
	state["health_pct"] = int((float(npc.hp) / float(NPCController.MAX_HP)) * 100.0)
	state["stress_pct"] = int(npc._stress * 100.0)
	state["current_state"] = NPCController.State.keys()[npc.state]
	state["in_room"] = npc._is_in_room()
	state["home_x"] = snappedf(npc._home_x, 1.0)

	# Player info
	var player: Node2D = npc._find_player()
	if player:
		var dist: float = npc.global_position.distance_to(player.global_position)
		state["player"] = {
			"position": {"x": snappedf(player.global_position.x, 1.0)},
			"distance": snappedf(dist, 1.0),
			"visible": dist <= NPCController.PLAYER_DETECT_RADIUS,
		}
	else:
		state["player"] = {"visible": false}

	# Nearby zombies
	var nearby_zombies: Array[Dictionary] = []
	var tree: SceneTree = npc.get_tree()
	if tree:
		for z: Node in tree.get_nodes_in_group("zombies"):
			if z is Node2D and not z.get("is_dead"):
				var zpos: Vector2 = (z as Node2D).global_position
				var zdist: float = npc.global_position.distance_to(zpos)
				if zdist < NPCController.ZOMBIE_DANGER_RADIUS:
					nearby_zombies.append({
						"distance": snappedf(zdist, 1.0),
						"direction": 1 if zpos.x > npc.global_position.x else -1,
					})
	nearby_zombies.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["distance"] < b["distance"])
	state["nearby_zombies"] = nearby_zombies.slice(0, 3)

	# Nearby NPCs
	state["nearby_npcs"] = npc._count_nearby_npcs()

	# Global threat awareness — infection escalation
	state["threat_phase"] = npc._get_threat_phase()
	state["total_infections"] = PopulationManager.infection_count
	state["survivors_remaining"] = PopulationManager.npc_count
	state["exit_blocked"] = not MissionManager.can_escape()
	state["exit_x"] = NPCController.EXIT_X

	# Available waypoints
	state["hallway_waypoints"] = NPCController.HALLWAY_WAYPOINTS

	return JSON.stringify(state)

func _on_response(data: Variant, nid: int, npc_ref: Variant) -> void:
	_pending.erase(nid)

	# The NPC may have been freed (infected/killed) while the request was in flight.
	# Using Variant avoids Godot's typed-argument check on freed objects.
	if not is_instance_valid(npc_ref):
		return
	var npc: NPCController = npc_ref as NPCController
	if npc == null or npc.is_dead:
		return

	var parsed: Dictionary = _parse_response(data)
	if parsed.is_empty():
		return

	var func_name: String = parsed.get("function", "")
	var args: Dictionary = parsed.get("args", {})

	if func_name not in FUNCTION_STATE_MAP:
		return

	var new_state: NPCController.State = FUNCTION_STATE_MAP[func_name] as NPCController.State

	# Apply the LLM decision
	match func_name:
		"goto":
			npc._goal_position = Vector2(float(args.get("x", npc._home_x)), npc._floor_y)
			npc.state = new_state
		"flee":
			npc.state = NPCController.State.FLEE
		"follow_player":
			var player: Node2D = npc._find_player()
			if player:
				npc._follow_target = player
				npc.state = NPCController.State.FOLLOW
		"hide":
			npc.state = NPCController.State.HIDE
		"cower":
			npc.state = NPCController.State.COWER
			npc._state_timer = randf_range(2.0, 4.0)
		"idle":
			npc.state = NPCController.State.IDLE
			npc._state_timer = randf_range(2.0, 4.0)

	print("[NPCAIManager] %s decided: %s (args: %s)" % [npc.npc_name, func_name, str(args)])

func _parse_response(data: Variant) -> Dictionary:
	if data is Dictionary:
		var dict: Dictionary = data as Dictionary
		if dict.has("function"):
			return dict

	if data is String:
		var json: JSON = JSON.new()
		if json.parse(data as String) == OK and json.data is Dictionary:
			var dict: Dictionary = json.data as Dictionary
			if dict.has("function"):
				return dict

	return {}

func cleanup_npc(npc: NPCController) -> void:
	var nid: int = npc.get_instance_id()
	_last_query_time.erase(nid)
	_pending.erase(nid)
