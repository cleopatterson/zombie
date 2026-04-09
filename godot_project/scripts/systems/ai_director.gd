extends Node

## AI Director — Gemma 4-powered adaptive difficulty system.
## Monitors player performance and adjusts zombie spawning, types, and pacing
## in real time, similar to Left 4 Dead's AI Director.

signal intensity_changed(level: String)
signal director_decision(action: String, reason: String)

const QUERY_COOLDOWN := 10.0  # seconds between LLM queries
const FALLBACK_EVAL_COOLDOWN := 8.0  # rule-based fallback interval
const VISION_QUERY_EVERY := 3       # use multimodal vision every Nth query
const VISION_MAX_DIMENSION := 512   # downscale screenshots before sending

enum Intensity { CALM, BUILDING, PEAK, RELENT }

var current_intensity: Intensity = Intensity.BUILDING
var _query_timer: float = 0.0
var _calm_duration: float = 0.0
var _peak_duration: float = 0.0
var _query_count: int = 0  # counts director queries to schedule vision calls

# Spawn rate modifiers (applied by the level's spawn system)
var spawn_rate_multiplier: float = 1.0
var runner_weight: float = 0.2
var stalker_weight: float = 0.1
var brute_weight: float = 0.05
var shambler_weight: float = 0.65

# Tracking
var _recent_damage_taken: int = 0
var _recent_kills: int = 0
var _damage_window_timer: float = 0.0
const DAMAGE_WINDOW := 15.0  # track damage over 15s windows

const DIRECTOR_SYSTEM_PROMPT := """You are the AI Director for a 2D zombie survival game, controlling pacing and difficulty in real time. Your goal is to create a dramatic, fun experience — not to kill the player.

REASONING PROCESS:
Before responding, think step-by-step inside a <|think|>...</|think|> block about:
1. What is the player's current state? (HP, stamina, kills, survival time)
2. Are they struggling, dominating, or bored?
3. What was the previous intensity and how long has it lasted?
4. What would create the most dramatic arc right now — tension, relief, or escalation?
5. What spawn composition fits that goal?
After reasoning, emit the final JSON function call(s) only.

Given the current game state as JSON, decide how to adjust the difficulty.

FUNCTIONS:
- set_intensity(level): Set pacing to "calm" (rest period), "building" (gradual ramp), "peak" (maximum pressure), or "relent" (ease off after peak)
- adjust_spawns(rate, runners, stalkers, brutes): Set spawn_rate multiplier (0.3-2.0) and type weights (0.0-1.0 each, must sum to ~1.0)

PACING PHILOSOPHY:
1. Alternate between tension and relief — never constant pressure
2. If player HP is low (< 30%) → relent, give them breathing room
3. If player is dominating (high kills, full HP) → build toward a peak
4. After a peak (30+ seconds of high intensity) → relent for at least 20 seconds
5. If player hasn't seen action in 20+ seconds → start building
6. Early game (< 2 min elapsed) → keep it calm with occasional building
7. Late game (> 5 min elapsed) → shorter calm periods, more intense peaks

SPAWN TYPE GUIDANCE:
- Calm: mostly shamblers (0.8), few runners (0.2)
- Building: mix of shamblers (0.5) and runners (0.3), introduce stalkers (0.2)
- Peak: runners (0.4), stalkers (0.3), shamblers (0.2), brute chance (0.1)
- Relent: shamblers only (0.9), minimal runners (0.1), rate at 0.3-0.5

Return ONLY a JSON object: {"function":"name","args":{"key":"value"}}
You may return multiple function calls as an array: [{"function":"...","args":{...}}, ...]"""

func _ready() -> void:
	ScoreManager.score_changed.connect(_on_score_event)
	call_deferred("_connect_to_player")

func _connect_to_player() -> void:
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return
	var stats: PlayerStats = players[0].get_node_or_null("PlayerStats") as PlayerStats
	if stats and not stats.damage_taken.is_connected(_on_player_damage):
		stats.damage_taken.connect(_on_player_damage)

func _on_player_damage(amount: int) -> void:
	_recent_damage_taken += amount

func _process(delta: float) -> void:
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return

	_query_timer += delta
	_damage_window_timer += delta

	# Reset damage/kill tracking window
	if _damage_window_timer >= DAMAGE_WINDOW:
		_recent_damage_taken = 0
		_recent_kills = 0
		_damage_window_timer = 0.0

	# Track intensity durations
	match current_intensity:
		Intensity.CALM:
			_calm_duration += delta
			_peak_duration = 0.0
		Intensity.PEAK:
			_peak_duration += delta
			_calm_duration = 0.0
		_:
			_calm_duration = 0.0
			_peak_duration = 0.0

	# Query Gemma 4 or use fallback
	if _query_timer >= QUERY_COOLDOWN:
		_query_timer = 0.0
		if OllamaClient.is_available:
			_query_llm()
		else:
			_fallback_evaluate()

func _query_llm() -> void:
	_query_count += 1
	var state: Dictionary = _build_state()
	var prompt: String = JSON.stringify(state)

	# Every Nth query, attach a downscaled screenshot so Gemma 4 can visually
	# assess the battlefield (zombie clustering, player cornering, room layout)
	# in addition to the raw state JSON. Other queries use plain thinking mode.
	if _query_count % VISION_QUERY_EVERY == 0:
		var shot: String = _capture_screenshot_base64()
		if not shot.is_empty():
			var vision_prompt: String = (
				"Analyze the attached screenshot AND the state JSON to decide "
				+ "the next pacing action. Look at where zombies are clustering, "
				+ "whether the player looks cornered, and how much visual chaos is "
				+ "on screen right now. State:\n" + prompt
			)
			var images: Array[String] = [shot]
			if OllamaClient.generate_with_images(vision_prompt, DIRECTOR_SYSTEM_PROMPT, images, _on_response):
				print("[AIDirector] Sent vision query (frame %d)" % _query_count)
				return
			# Vision send failed — fall through to text-only thinking mode

	# Use Gemma 4 thinking mode — the director makes strategic pacing decisions
	# that benefit from step-by-step reasoning. The reasoning trace is stripped
	# by OllamaClient before the JSON is returned.
	OllamaClient.generate_with_thinking(prompt, DIRECTOR_SYSTEM_PROMPT, _on_response)

## Grab the current viewport, downscale to keep the base64 payload small,
## and return it as a base64-encoded PNG ready for Ollama's image input.
func _capture_screenshot_base64() -> String:
	var tree: SceneTree = get_tree()
	if tree == null:
		return ""
	var vp: Viewport = tree.root
	if vp == null:
		return ""
	var tex: ViewportTexture = vp.get_texture()
	if tex == null:
		return ""
	var img: Image = tex.get_image()
	if img == null:
		return ""

	# Downscale so we don't ship a 10MB base64 blob every 30 seconds.
	var w: int = img.get_width()
	var h: int = img.get_height()
	var max_dim: int = maxi(w, h)
	if max_dim > VISION_MAX_DIMENSION:
		var scale: float = float(VISION_MAX_DIMENSION) / float(max_dim)
		img.resize(int(w * scale), int(h * scale), Image.INTERPOLATE_BILINEAR)

	var png_bytes: PackedByteArray = img.save_png_to_buffer()
	if png_bytes.is_empty():
		return ""
	return Marshalls.raw_to_base64(png_bytes)

func _build_state() -> Dictionary:
	var player_hp: int = 100
	var player_stamina: float = 100.0
	var player_weapon: String = "Fists"
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		var stats: PlayerStats = players[0].get_node_or_null("PlayerStats") as PlayerStats
		if stats:
			player_hp = stats.hp
			player_stamina = stats.stamina
			var wdata: Dictionary = GameConstants.WEAPONS.get(stats.current_weapon, {})
			player_weapon = str(wdata.get("name", "Fists"))

	return {
		"elapsed_time": snappedf(GameManager.elapsed_time, 1.0),
		"current_act": GameManager.current_act,
		"current_intensity": Intensity.keys()[current_intensity],
		"player_hp_pct": player_hp,
		"player_stamina_pct": int(player_stamina),
		"player_weapon": player_weapon,
		"total_kills": ScoreManager.total_kills,
		"recent_kills_15s": _recent_kills,
		"recent_damage_taken_15s": _recent_damage_taken,
		"zombie_count": PopulationManager.zombie_count,
		"npc_count": PopulationManager.npc_count,
		"survivors_remaining": PopulationManager.npc_count,
		"infections": PopulationManager.infection_count,
		"calm_duration": snappedf(_calm_duration, 1.0),
		"peak_duration": snappedf(_peak_duration, 1.0),
		"best_combo": ScoreManager._best_combo,
		"wave_number": GameManager.wave_number,
	}

func _on_response(data: Variant) -> void:
	if data == null:
		_fallback_evaluate()
		return

	var actions: Array = []
	if data is Array:
		actions = data
	elif data is Dictionary:
		actions = [data]
	elif data is String:
		var json := JSON.new()
		if json.parse(data as String) == OK:
			if json.data is Array:
				actions = json.data
			elif json.data is Dictionary:
				actions = [json.data]

	for action: Variant in actions:
		if action is Dictionary:
			_apply_action(action as Dictionary)

func _apply_action(parsed: Dictionary) -> void:
	var func_name: String = parsed.get("function", "")
	var args: Dictionary = parsed.get("args", {})

	match func_name:
		"set_intensity":
			var level: String = str(args.get("level", "building")).to_lower()
			match level:
				"calm":
					current_intensity = Intensity.CALM
					spawn_rate_multiplier = 0.4
				"building":
					current_intensity = Intensity.BUILDING
					spawn_rate_multiplier = 1.0
				"peak":
					current_intensity = Intensity.PEAK
					spawn_rate_multiplier = 1.8
				"relent":
					current_intensity = Intensity.RELENT
					spawn_rate_multiplier = 0.3
			intensity_changed.emit(level)
			director_decision.emit("intensity", level)
			print("[AIDirector] Intensity → %s (rate: %.1f)" % [level, spawn_rate_multiplier])

		"adjust_spawns":
			spawn_rate_multiplier = clampf(float(args.get("rate", 1.0)), 0.3, 2.0)
			runner_weight = clampf(float(args.get("runners", 0.2)), 0.0, 1.0)
			stalker_weight = clampf(float(args.get("stalkers", 0.1)), 0.0, 1.0)
			brute_weight = clampf(float(args.get("brutes", 0.05)), 0.0, 1.0)
			shambler_weight = clampf(1.0 - runner_weight - stalker_weight - brute_weight, 0.0, 1.0)
			director_decision.emit("spawns", "R:%.0f%% S:%.0f%% B:%.0f%%" % [runner_weight * 100, stalker_weight * 100, brute_weight * 100])
			print("[AIDirector] Spawns adjusted — rate:%.1f sham:%.0f%% run:%.0f%% stalk:%.0f%% brute:%.0f%%" % [spawn_rate_multiplier, shambler_weight * 100, runner_weight * 100, stalker_weight * 100, brute_weight * 100])

## Pick a zombie type based on current director weights.
func pick_zombie_type() -> int:
	var roll: float = randf()
	if roll < brute_weight:
		return GameConstants.ZombieType.BRUTE
	roll -= brute_weight
	if roll < stalker_weight:
		return GameConstants.ZombieType.STALKER
	roll -= stalker_weight
	if roll < runner_weight:
		return GameConstants.ZombieType.RUNNER
	return GameConstants.ZombieType.SHAMBLER

## Rule-based fallback when Gemma 4 is unavailable.
func _fallback_evaluate() -> void:
	var player_hp: int = 100
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		var stats: PlayerStats = players[0].get_node_or_null("PlayerStats") as PlayerStats
		if stats:
			player_hp = stats.hp

	# Auto-relent if player is in danger
	if player_hp < 30:
		_apply_action({"function": "set_intensity", "args": {"level": "relent"}})
		_apply_action({"function": "adjust_spawns", "args": {"rate": 0.3, "runners": 0.1, "stalkers": 0.0, "brutes": 0.0}})
		return

	# Auto-relent after sustained peak
	if current_intensity == Intensity.PEAK and _peak_duration > 30.0:
		_apply_action({"function": "set_intensity", "args": {"level": "relent"}})
		return

	# Build after extended calm
	if current_intensity == Intensity.CALM and _calm_duration > 20.0:
		_apply_action({"function": "set_intensity", "args": {"level": "building"}})
		return

	# Escalate if player is dominating
	if player_hp > 70 and _recent_kills >= 5 and _recent_damage_taken < 15:
		_apply_action({"function": "set_intensity", "args": {"level": "peak"}})
		_apply_action({"function": "adjust_spawns", "args": {"rate": 1.6, "runners": 0.35, "stalkers": 0.25, "brutes": 0.1}})
		return

	# Default: building
	if current_intensity == Intensity.RELENT and _calm_duration > 15.0:
		_apply_action({"function": "set_intensity", "args": {"level": "building"}})

func _on_score_event(_total: int, _delta: int, source: String) -> void:
	if source == "kill" or source == "kill_combo":
		_recent_kills += 1

func reset() -> void:
	current_intensity = Intensity.BUILDING
	spawn_rate_multiplier = 1.0
	runner_weight = 0.2
	stalker_weight = 0.1
	brute_weight = 0.05
	shambler_weight = 0.65
	_query_timer = 0.0
	_calm_duration = 0.0
	_peak_duration = 0.0
	_recent_damage_taken = 0
	_recent_kills = 0
	_damage_window_timer = 0.0
	_query_count = 0
