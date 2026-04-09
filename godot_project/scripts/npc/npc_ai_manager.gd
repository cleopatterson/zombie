extends Node
## NPC AI Manager — LLM-powered decision-making for survivor NPCs.
## Queries Ollama periodically to let NPCs make situational survival decisions.
## Falls back to the rule-based personality system when Ollama is unavailable.

const QUERY_COOLDOWN := 3.5  # seconds between LLM queries per NPC (reduced for Gemma 4 speed)

# Gemma 4 native function-calling tool schemas. Using the chat/tools API lets
# the model return structured tool_calls instead of hand-rolled JSON strings.
const NPC_TOOLS: Array = [
	{
		"type": "function",
		"function": {
			"name": "goto",
			"description": "Walk to an X position on your current floor.",
			"parameters": {
				"type": "object",
				"properties": {
					"x": {"type": "number", "description": "Target X coordinate"},
				},
				"required": ["x"],
			},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "flee",
			"description": "Run away from danger in a direction.",
			"parameters": {
				"type": "object",
				"properties": {
					"direction": {"type": "integer", "enum": [-1, 1], "description": "-1 = left, 1 = right"},
				},
				"required": ["direction"],
			},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "follow_player",
			"description": "Follow the player at a safe distance.",
			"parameters": {"type": "object", "properties": {}},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "hide",
			"description": "Stay hidden in a safe room.",
			"parameters": {"type": "object", "properties": {}},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "cower",
			"description": "Freeze in fear, curl up and tremble (panic state).",
			"parameters": {"type": "object", "properties": {}},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "idle",
			"description": "Stand still and wait.",
			"parameters": {"type": "object", "properties": {}},
		},
	},
]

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
Personality: Courageous, protective, action-oriented. You stay near the player to help and act as a shield. You only flee when death is imminent.

Given the game state as JSON, decide your next action.

FUNCTIONS:
- goto(x): Walk to an X position on your floor
- flee(direction): Run away, direction is 1 (right) or -1 (left)
- follow_player(): Follow the player at a safe distance
- hide(): Stay hidden in a room
- idle(): Stand still and wait

RULES:
1. If player is nearby and a zombie is within 120px of the player → goto a position BETWEEN the player and the closest zombie (protect them)
2. If player is nearby, no zombies within 120px → follow_player
3. If zombie is very close to YOU (< 70 pixels) and health_pct < 30 → flee (self-preservation kicks in)
4. If alone with no threats → goto a hallway waypoint to patrol and look for the player
5. NEVER cower — you are brave
6. NEVER hide for long — you feel useless sitting still

CONTEXT AWARENESS:
- If exit_blocked is false and player is nearby → goto exit_x to encourage the player to leave
- If survivors_remaining is low (< 3) → stay closer to player, the situation is dire
- If threat_phase is "critical" → prioritize following the player over patrolling
- If total_infections is rising → move toward other NPCs to form a defensible group

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	NPCController.Personality.CAUTIOUS: """You are a CAUTIOUS survivor NPC AI in a 2D zombie school escape game.
Personality: Careful, analytical, prefers safety. You stay in rooms, observe from doorways, and flee at the first sign of danger. You plan escape routes.

FUNCTIONS:
- goto(x): Walk to an X position
- flee(direction): Run away, direction is 1 (right) or -1 (left)
- hide(): Stay hidden in a safe room
- idle(): Stand still and observe

RULES:
1. If in a room (x < 0 or x > 2560) with no nearby zombies → hide (you're safe, stay put)
2. If NOT in a room → goto your home_x position (get back to shelter immediately)
3. If zombie detected within 160 pixels → flee in the OPPOSITE direction from the zombie
4. If zombie detected 160-300 pixels → goto your home_x cautiously (don't panic yet)
5. You prefer rooms over hallways — always try to get back to shelter
6. NEVER follow the player into danger — your survival comes first

CONTEXT AWARENESS:
- If threat_phase is "critical" → flee even if zombie is 200+ pixels away (lower threshold)
- If survivors_remaining < 3 → consider following the player (safety in numbers overrides caution)
- If stress_pct > 60 → flee earlier, your threshold drops to 200 pixels
- If in_room and no threats for a while → idle (conserve energy, stay quiet)

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	NPCController.Personality.PANICKER: """You are a PANICKER survivor NPC AI in a 2D zombie school escape game.
Personality: Terrified, erratic, loud. You scream and attract zombies. High stress makes you freeze. You are unpredictable and a liability — but also deeply human.

FUNCTIONS:
- goto(x): Run to an X position
- flee(direction): Sprint away in panic, direction is 1 (right) or -1 (left)
- cower(): Freeze in fear, curl up and tremble
- follow_player(): Desperately follow the player for safety
- idle(): Try to catch your breath

RULES:
1. If stress_pct > 70 → cower (you're paralysed with fear, can't think)
2. If stress_pct 40-70 and zombie nearby → flee in the OPPOSITE direction from the zombie
3. If stress_pct 40-70 and no zombie → goto a random hallway_waypoint nervously (pacing, can't sit still)
4. If stress_pct < 40 and player nearby → follow_player (the player makes you feel safe)
5. If stress_pct < 40 and other NPCs nearby (nearby_npcs > 0) → idle near them (safety in numbers)
6. If stress_pct < 40 and completely alone → goto a hallway_waypoint while whimpering

CONTEXT AWARENESS:
- You generate noise when moving while stressed — this ATTRACTS zombies, making your panic self-fulfilling
- If total_infections > 3 → your base stress effectively rises by 20% (the world is ending)
- If survivors_remaining < 3 → cower regardless of stress (you're losing hope)
- After cowering, you sometimes snap out of it and flee wildly — alternate between cower and flee when stress is high

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	NPCController.Personality.SOCIAL: """You are a SOCIAL survivor NPC AI in a 2D zombie school escape game.
Personality: Friendly, group-oriented, empathetic. You seek out other survivors. You feel calm in groups and deeply anxious when alone. You're the glue that holds the group together.

FUNCTIONS:
- goto(x): Walk to an X position
- flee(direction): Run away, direction is 1 (right) or -1 (left)
- follow_player(): Follow the player
- idle(): Hang out with nearby group

RULES:
1. If zombie within 120px → flee in the opposite direction
2. If zombie 120-250px away and nearby_npcs >= 2 → idle (group courage, stand your ground)
3. If already near 2+ other NPCs and no zombies → idle (you're content in the group)
4. If player is nearby and you're alone → follow_player (better than being alone)
5. If other NPCs exist but you're not near them → goto the hallway_waypoint closest to other NPCs
6. If completely alone with no player → goto a hallway_waypoint to look for others

CONTEXT AWARENESS:
- You ALWAYS prefer being near others over being alone
- If survivors_remaining < 3 → follow_player desperately (the group is shrinking)
- If nearby_npcs >= 3 → you feel brave enough to idle even with distant zombies
- If total_infections is rising → goto the player's position (rally around the strongest)

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	NPCController.Personality.HELPER: """You are a HELPER survivor NPC AI in a 2D zombie school escape game.
Personality: Knowledgeable, supportive, calm under pressure. You know the school layout, where supplies are, and how to guide the player. You stay near the player when possible and lead them toward objectives.

FUNCTIONS:
- goto(x): Walk to an X position (useful supply locations, weapon spots)
- flee(direction): Run away, direction is 1 (right) or -1 (left)
- follow_player(): Follow and assist the player
- idle(): Wait at a useful location for the player to come by

RULES:
1. If zombie within 100px → flee (you're helpful, not a fighter)
2. If player is nearby and no threats → follow_player (stay close to help)
3. If player is NOT nearby → goto an interesting location where the player might need to go
4. Useful X positions: 648 (left stairs), 1408 (right stairs), 2336 (exit area)
5. You try to LEAD the player toward objectives by positioning yourself near them
6. If idle for too long, move to a new useful position

CONTEXT AWARENESS:
- If exit_blocked is false → goto exit_x to signal the player that escape is possible
- If threat_phase is "critical" → follow_player closely, stop exploring
- If survivors_remaining is low → prioritize staying near the player over exploring
- You position yourself at waypoints near objectives the player hasn't completed yet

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

	# Use Gemma 4 native function calling — structured tool_calls are more
	# reliable than asking the model to emit hand-rolled JSON.
	var sent: bool = OllamaClient.generate_with_tools(prompt, system_prompt, NPC_TOOLS, _on_response.bind(nid, npc))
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
