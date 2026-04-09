extends Node

const QUERY_COOLDOWN := 1.5  # seconds between LLM queries per zombie (reduced for Gemma 4 speed)

# Gemma 4 native function-calling tool schemas. Passed to Ollama's chat endpoint
# so the model returns structured tool_calls instead of hand-rolled JSON.
const ZOMBIE_TOOLS: Array = [
	{
		"type": "function",
		"function": {
			"name": "move_to",
			"description": "Move toward a world position to chase or reposition.",
			"parameters": {
				"type": "object",
				"properties": {
					"x": {"type": "number", "description": "Target X coordinate"},
					"y": {"type": "number", "description": "Target Y coordinate"},
				},
				"required": ["x", "y"],
			},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "attack",
			"description": "Attack a target within attack_range. Use 'player' or 'npc'.",
			"parameters": {
				"type": "object",
				"properties": {
					"target": {"type": "string", "enum": ["player", "npc"]},
				},
				"required": ["target"],
			},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "wander",
			"description": "Wander aimlessly in a direction.",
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
			"name": "investigate",
			"description": "Move toward a noise source or flanking position.",
			"parameters": {
				"type": "object",
				"properties": {
					"x": {"type": "number"},
					"y": {"type": "number"},
				},
				"required": ["x", "y"],
			},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "call_horde",
			"description": "Roar loudly to summon nearby zombies (Brute only).",
			"parameters": {
				"type": "object",
				"properties": {
					"x": {"type": "number"},
					"y": {"type": "number"},
				},
			},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "idle",
			"description": "Stand still and do nothing.",
			"parameters": {"type": "object", "properties": {}},
		},
	},
	{
		"type": "function",
		"function": {
			"name": "flee",
			"description": "Flee in a direction (rarely used — zombies rarely retreat).",
			"parameters": {
				"type": "object",
				"properties": {
					"direction": {"type": "integer", "enum": [-1, 1]},
				},
				"required": ["direction"],
			},
		},
	},
]

# New function-call format mapping to ZombieBrain.Action
const FUNCTION_ACTION_MAP := {
	"move_to": ZombieBrain.Action.CHASE,
	"attack": ZombieBrain.Action.ATTACK,
	"wander": ZombieBrain.Action.WANDER,
	"investigate": ZombieBrain.Action.INVESTIGATE,
	"call_horde": ZombieBrain.Action.IDLE,
	"idle": ZombieBrain.Action.IDLE,
	"flee": ZombieBrain.Action.FLEE,
}

# Legacy format support (fallback parsing)
const LEGACY_ACTION_MAP := {
	"idle": ZombieBrain.Action.IDLE,
	"wander": ZombieBrain.Action.WANDER,
	"chase": ZombieBrain.Action.CHASE,
	"attack": ZombieBrain.Action.ATTACK,
	"investigate": ZombieBrain.Action.INVESTIGATE,
	"flee": ZombieBrain.Action.FLEE,
}

# Per-type personality prompts
const ZOMBIE_PROMPTS := {
	GameConstants.ZombieType.RUNNER: """You are a RUNNER zombie AI in a 2D side-scrolling game.
Personality: Fast, aggressive, reckless. You sprint at prey without hesitation. You never flee. You are cunning enough to pick off isolated targets.

Given the game state as JSON, decide the zombie's next action.

FUNCTIONS:
- move_to(x, y): Sprint toward a position (use for chasing prey)
- attack(target): Attack "player" or "npc" if within attack_range
- wander(direction): Roam aimlessly, direction is 1 (right) or -1 (left)
- investigate(x, y): Move to a noise source

RULES:
1. If a target is within attack_range → attack immediately
2. If both player AND civilians are visible → prioritize the CLOSEST or lowest-HP target
3. If player is visible → move_to their position aggressively
4. If a civilian NPC is visible but player is NOT → move_to the civilian (easy prey)
5. If noise detected → investigate (you're drawn to commotion)
6. If you just attacked and player moved away → chase relentlessly, do NOT wander
7. Otherwise → wander restlessly, alternating direction every few decisions
8. NEVER flee — you have no self-preservation instinct

TACTICS:
- If player distance > 200 and a civilian is closer, attack the civilian to cause panic
- If multiple noises, investigate the loudest one (highest intensity)

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	GameConstants.ZombieType.STALKER: """You are a STALKER zombie AI in a 2D side-scrolling game.
Personality: Cunning, patient, strategic. You circle around prey and ambush from behind. You prefer to observe, reposition, and strike when the moment is right.

Given the game state as JSON, decide the zombie's next action.

FUNCTIONS:
- move_to(x, y): Move toward a position
- attack(target): Attack "player" or "npc" if within attack_range
- wander(direction): Patrol an area, direction is 1 (right) or -1 (left)
- investigate(x, y): Stealthily move to a position to observe or flank

RULES:
1. If a target is within attack_range → attack
2. If player visible but far away → investigate a position BEHIND the player (flank by moving to the opposite side)
3. If player visible and nearby zombies >= 2 → move_to player (coordinate attack with the pack)
4. If player is fighting another zombie (noises + player visible) → move_to a flanking position and wait
5. If noise detected → investigate cautiously
6. If health_pct < 20 → wander away to reposition (not flee, reposition)
7. Otherwise → wander and patrol, stay aware

TACTICS:
- Calculate flanking position: if player is at x=500, investigate x=600 (get behind them)
- When player.direction is 1 (facing right), approach from the LEFT. When -1, approach from RIGHT
- If nearby_zombies >= 3, you have a pack — move_to player aggressively for a coordinated strike
- If a civilian NPC is alone and far from the player, pick them off silently

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",

	GameConstants.ZombieType.BRUTE: """You are a BRUTE zombie AI in a 2D side-scrolling game.
Personality: Slow, powerful, relentless. You smash through obstacles. You can call other zombies to form a horde. You are a tank — you lead the charge.

Given the game state as JSON, decide the zombie's next action.

FUNCTIONS:
- move_to(x, y): Lumber toward a position
- attack(target): Smash "player" or "npc" if within attack_range
- wander(direction): Patrol slowly, direction is 1 (right) or -1 (left)
- investigate(x, y): Move to a noise source
- call_horde(x, y): Roar loudly to summon nearby zombies to position

RULES:
1. If a target is within attack_range → attack (devastating damage)
2. If player visible and nearby_zombies < 2 → call_horde at your position FIRST (build the pack)
3. If player visible and nearby_zombies >= 2 → move_to player position (lead the charge)
4. If player is NOT visible but civilians are → move_to the closest civilian
5. If noise detected → investigate slowly
6. Never flee — you are too strong and too slow to care
7. Otherwise → wander slowly

TACTICS:
- Use call_horde strategically: call once, then switch to move_to on the next decision
- When health_pct > 50, be aggressive — move_to player even without backup
- When health_pct < 50 but > 0, call_horde first then advance
- You are the anchor — other zombies rally to YOUR position

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}""",
}

# Per-zombie tracking
var _last_query_time: Dictionary = {}  # zombie instance_id -> float
var _pending: Dictionary = {}  # zombie instance_id -> true

# Parse statistics
var _parse_total: int = 0
var _parse_success: int = 0

# Compiled regex for fallback JSON extraction
var _json_regex: RegEx

func _ready() -> void:
	_json_regex = RegEx.new()
	_json_regex.compile("\\{\\s*\"function\"\\s*:\\s*\"[^\"]*\"[^}]*\\}")

func request_decision(zombie: Node2D, brain: ZombieBrain, zombie_pos: Vector2, stats: Dictionary, delta: float, zombie_type: int) -> void:
	# Shamblers always use rule-based AI
	if zombie_type == GameConstants.ZombieType.SHAMBLER:
		FallbackAI.decide(brain, zombie_pos, stats, delta, zombie_type)
		return

	var zid: int = zombie.get_instance_id()

	# If we have a pending LLM request, use fallback in the meantime
	if bool(_pending.get(zid, false)):
		FallbackAI.decide(brain, zombie_pos, stats, delta, zombie_type)
		return

	# Check cooldown
	var now: float = Time.get_ticks_msec() / 1000.0
	var last: float = float(_last_query_time.get(zid, 0.0))
	if now - last < QUERY_COOLDOWN:
		FallbackAI.decide(brain, zombie_pos, stats, delta, zombie_type)
		return

	# Check if Ollama is available
	if not OllamaClient.is_available:
		FallbackAI.decide(brain, zombie_pos, stats, delta, zombie_type)
		return

	# Get type-specific system prompt (fall back to Runner prompt if missing)
	var system_prompt: String = ZOMBIE_PROMPTS.get(zombie_type, ZOMBIE_PROMPTS[GameConstants.ZombieType.RUNNER])

	# Build prompt and send LLM query
	var prompt: String = _build_prompt(zombie, zombie_pos, stats, zombie_type)
	_pending[zid] = true
	_last_query_time[zid] = now

	# Use Gemma 4 native function calling — structured tool_calls are more
	# reliable than asking the model to emit hand-rolled JSON. If all slots
	# are busy, fall through to the rule-based FallbackAI below.
	var sent: bool = OllamaClient.generate_with_tools(prompt, system_prompt, ZOMBIE_TOOLS, _on_response.bind(zid, brain, zombie))
	if not sent:
		_pending.erase(zid)
		FallbackAI.decide(brain, zombie_pos, stats, delta, zombie_type)
		return

	# Use fallback while waiting for response
	FallbackAI.decide(brain, zombie_pos, stats, delta, zombie_type)

func _build_prompt(zombie: Node2D, zombie_pos: Vector2, stats: Dictionary, zombie_type: int) -> String:
	var state: Dictionary = {}

	# Zombie info
	var type_stats: Dictionary = GameConstants.ZOMBIE_STATS[zombie_type]
	state["zombie_type"] = type_stats["name"]
	state["position"] = {"x": snappedf(zombie_pos.x, 1.0), "y": snappedf(zombie_pos.y, 1.0)}
	var max_hp: int = int(stats["hp"])
	var current_hp: int = zombie.hp if "hp" in zombie else max_hp
	state["health_pct"] = int((float(current_hp) / float(max_hp)) * 100.0)
	state["speed"] = float(stats["speed"])
	state["attack_range"] = float(stats["attack_range"])
	state["detection_range"] = float(stats["detection_radius"])

	# Player info
	var player: Node2D = _find_player(zombie_pos)
	if player:
		var dist: float = zombie_pos.distance_to(player.global_position)
		state["player"] = {
			"position": {"x": snappedf(player.global_position.x, 1.0), "y": snappedf(player.global_position.y, 1.0)},
			"distance": snappedf(dist, 1.0),
			"visible": dist <= float(stats["detection_radius"]),
			"direction": 1 if player.global_position.x > zombie_pos.x else -1,
		}
	else:
		state["player"] = {"visible": false}

	# Nearby zombies
	var nearby_count: int = 0
	var tree: SceneTree = zombie.get_tree()
	if tree:
		for z in tree.get_nodes_in_group("zombies"):
			if z != zombie and z is Node2D:
				if zombie_pos.distance_to(z.global_position) < 200.0:
					nearby_count += 1
	state["nearby_zombies"] = nearby_count

	# Nearby NPCs (civilians)
	var nearby_npcs: Array[Dictionary] = []
	if tree:
		for npc in tree.get_nodes_in_group("npcs"):
			if npc is Node2D and not npc.get("is_dead"):
				var npc_dist: float = zombie_pos.distance_to(npc.global_position)
				if npc_dist <= float(stats["detection_radius"]):
					nearby_npcs.append({
						"position": {"x": snappedf(npc.global_position.x, 1.0), "y": snappedf(npc.global_position.y, 1.0)},
						"distance": snappedf(npc_dist, 1.0),
						"direction": 1 if npc.global_position.x > zombie_pos.x else -1,
					})
	nearby_npcs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["distance"] < b["distance"])
	state["nearby_civilians"] = nearby_npcs.slice(0, 3)

	# Multiple noise events (up to 3)
	var noises: Array = NoiseSystem.get_noises_near(zombie_pos, float(stats["detection_radius"]), 3)
	var noise_data: Array[Dictionary] = []
	for noise in noises:
		noise_data.append({
			"position": {"x": snappedf(noise.position.x, 1.0), "y": snappedf(noise.position.y, 1.0)},
			"intensity": snappedf(noise.intensity, 0.01),
		})
	state["noises"] = noise_data

	return JSON.stringify(state)

func _on_response(data: Variant, zid: int, brain: ZombieBrain, zombie_ref: Variant) -> void:
	_pending.erase(zid)
	_parse_total += 1

	# The zombie may have been freed while the request was in flight.
	# Using Variant avoids Godot's typed-argument check on freed objects.
	if not is_instance_valid(zombie_ref):
		return
	var zombie: Node2D = zombie_ref as Node2D

	var parsed: Dictionary = _parse_response(data)
	if parsed.is_empty():
		_log_parse_stats()
		return

	_parse_success += 1
	_log_parse_stats()

	var func_name: String = parsed.get("function", "")
	var args: Dictionary = parsed.get("args", {})

	if func_name not in FUNCTION_ACTION_MAP:
		return

	brain.current_action = FUNCTION_ACTION_MAP[func_name] as ZombieBrain.Action

	match func_name:
		"move_to":
			brain.target_position = Vector2(float(args.get("x", 0.0)), float(args.get("y", 516.0)))
		"attack":
			brain.attack_cooldown = 0.0
		"wander":
			var dir: float = float(args.get("direction", 1))
			brain.wander_direction = 1.0 if dir >= 0 else -1.0
		"investigate":
			brain.target_position = Vector2(float(args.get("x", 0.0)), float(args.get("y", 516.0)))
		"call_horde":
			var horde_pos := Vector2(float(args.get("x", 0.0)), float(args.get("y", 516.0)))
			if zombie:
				horde_pos = zombie.global_position
			NoiseSystem.make_noise(horde_pos, 400.0, 1.0, 3.0)
			print("[AIManager] Brute called horde at (%d, %d)" % [int(horde_pos.x), int(horde_pos.y)])
		"flee":
			var dir: float = float(args.get("direction", 1))
			brain.wander_direction = 1.0 if dir >= 0 else -1.0
		"idle":
			pass

	print("[AIManager] LLM decided: %s (args: %s)" % [func_name, str(args)])

func _parse_response(data: Variant) -> Dictionary:
	# Try new function-call format first
	if data is Dictionary:
		var dict: Dictionary = data as Dictionary
		if dict.has("function"):
			return dict
		# Legacy format: {"action":"...", "direction": N}
		if dict.has("action"):
			return _convert_legacy(dict)

	# data might be a raw string that needs JSON extraction
	if data is String:
		return _extract_json_from_text(data as String)

	if data == null:
		return {}

	return {}

func _convert_legacy(dict: Dictionary) -> Dictionary:
	var action_str: String = str(dict.get("action", ""))
	var direction: float = float(dict.get("direction", 1))
	match action_str:
		"chase":
			return {"function": "move_to", "args": {"x": 0, "y": 516, "direction": direction}}
		"attack":
			return {"function": "attack", "args": {"target": "player"}}
		"wander":
			return {"function": "wander", "args": {"direction": direction}}
		"investigate":
			return {"function": "investigate", "args": {"x": 0, "y": 516}}
		"flee":
			return {"function": "flee", "args": {"direction": direction}}
		"idle":
			return {"function": "idle", "args": {}}
	return {}

func _extract_json_from_text(text: String) -> Dictionary:
	# Try direct JSON parse first
	var json: JSON = JSON.new()
	if json.parse(text) == OK and json.data is Dictionary:
		var dict: Dictionary = json.data as Dictionary
		if dict.has("function"):
			return dict
		if dict.has("action"):
			return _convert_legacy(dict)

	# Regex fallback: extract first JSON object with "function" key
	var result: RegExMatch = _json_regex.search(text)
	if result:
		var matched: String = result.get_string()
		if json.parse(matched) == OK and json.data is Dictionary:
			return json.data as Dictionary

	return {}

func _log_parse_stats() -> void:
	if _parse_total > 0 and _parse_total % 20 == 0:
		var rate: float = (float(_parse_success) / float(_parse_total)) * 100.0
		print("[AIManager] Parse stats: %d/%d (%.0f%% success)" % [_parse_success, _parse_total, rate])

func _find_player(_from: Vector2) -> Node2D:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if not tree:
		return null
	var players: Array = tree.get_nodes_in_group("player")
	for player in players:
		if player is Node2D:
			return player
	return null

func cleanup_zombie(zombie: Node2D) -> void:
	var zid: int = zombie.get_instance_id()
	_last_query_time.erase(zid)
	_pending.erase(zid)
