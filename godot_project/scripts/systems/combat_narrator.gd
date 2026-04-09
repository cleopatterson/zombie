extends Node

## Combat Narrator — Gemma 4-powered dynamic flavor text during gameplay.
## Generates brief combat commentary, act summaries, and game-over narratives.
## Falls back to template-based text when Ollama is unavailable.

signal narration_ready(text: String)

const NARRATION_COOLDOWN := 8.0  # minimum seconds between narrations
const KILL_STREAK_THRESHOLD := 3  # kills within combo window triggers narration

var _cooldown_timer: float = 0.0
var _pending_narration: bool = false
var _kill_streak: int = 0
var _last_zombie_type: int = GameConstants.ZombieType.SHAMBLER
var _journal_entries: Array[String] = []

# Session event log — rolling timeline of significant events.
# Gemma 4's 256K context window lets us include the full session history
# in the game-over summary for richly personalized narratives.
# Each entry: {"t": elapsed_time, "type": event_type, "detail": summary}
var _session_events: Array[Dictionary] = []
const MAX_SESSION_EVENTS: int = 200  # plenty of headroom for a full playthrough

const NARRATOR_SYSTEM_PROMPT := """You are the narrator for a 2D zombie survival game set in a school. Generate SHORT, atmospheric flavor text for combat events and story moments.

STYLE:
- Terse, punchy, cinematic — like a graphic novel caption
- 1 sentence maximum, under 15 words
- Present tense, second person ("You" or character name)
- Dark humor is welcome but not required
- Match the intensity of the situation

EVENTS you may narrate:
- kill: A zombie was just killed. Type and weapon provided.
- streak: Player got a kill streak. Count provided.
- brute_down: A Brute zombie was killed (rare, impressive).
- low_hp: Player is at critical health.
- act_change: The game escalated to a new act.
- game_over: The player died.
- victory: The player escaped.
- combo: Player hit a high combo.

Return ONLY a JSON object: {"text": "Your narration here."}"""

func _ready() -> void:
	ScoreManager.score_changed.connect(_on_score_event)
	ScoreManager.combo_changed.connect(_on_combo_changed)
	GameManager.act_changed.connect(_on_act_changed)
	GameManager.state_changed.connect(_on_state_changed)

func _process(delta: float) -> void:
	if _cooldown_timer > 0.0:
		_cooldown_timer -= delta

func _on_score_event(_total: int, _delta: int, source: String) -> void:
	if source == "kill" or source == "kill_combo":
		_kill_streak += 1
		# Log significant kills into the session history
		if _last_zombie_type == GameConstants.ZombieType.BRUTE:
			_log_event("kill", "killed a Brute")
		elif _kill_streak >= KILL_STREAK_THRESHOLD:
			_log_event("streak", "hit a %d-kill streak" % _kill_streak)

		if _kill_streak >= KILL_STREAK_THRESHOLD and _can_narrate():
			_request_narration("streak", {"streak_count": _kill_streak})
		elif _kill_streak == 1 and _last_zombie_type == GameConstants.ZombieType.BRUTE and _can_narrate():
			_request_narration("brute_down", {})
	elif source == "quest":
		_log_event("quest", "completed an objective")
	elif source != "kill" and source != "kill_combo":
		_kill_streak = 0

## Append a significant event to the session timeline.
## Automatically tagged with elapsed game time.
func _log_event(event_type: String, detail: String) -> void:
	_session_events.append({
		"t": snappedf(GameManager.elapsed_time, 1.0),
		"type": event_type,
		"detail": detail,
	})
	# Cap to prevent runaway growth even with 256K context
	if _session_events.size() > MAX_SESSION_EVENTS:
		_session_events.pop_front()

## Public helper so other systems (level, player) can log narrative beats.
func log_event(event_type: String, detail: String) -> void:
	_log_event(event_type, detail)

func _on_combo_changed(combo_count: int, _multiplier: float) -> void:
	if combo_count >= 5 and _can_narrate():
		_request_narration("combo", {"combo_count": combo_count})
	if combo_count == 0:
		_kill_streak = 0

func _on_act_changed(new_act: int) -> void:
	_log_event("act_change", "escalated to Act %d" % new_act)
	_request_narration("act_change", {"act": new_act})
	# Generate a journal entry summarizing the previous act
	_generate_journal_entry(new_act - 1)

func _on_state_changed(new_state: GameManager.GameState) -> void:
	match new_state:
		GameManager.GameState.GAME_OVER:
			_request_narration("game_over", {"kills": ScoreManager.total_kills, "time": snappedf(GameManager.elapsed_time, 1.0)})
		GameManager.GameState.VICTORY:
			_request_narration("victory", {"kills": ScoreManager.total_kills, "time": snappedf(GameManager.elapsed_time, 1.0), "ending": GameManager.EndingType.keys()[GameManager.last_ending]})

func _can_narrate() -> bool:
	return _cooldown_timer <= 0.0 and GameManager.current_state == GameManager.GameState.PLAYING

func _request_narration(event_type: String, context: Dictionary) -> void:
	_cooldown_timer = NARRATION_COOLDOWN

	if not OllamaClient.is_available:
		var fallback: String = _fallback_narration(event_type, context)
		if not fallback.is_empty():
			_emit_narration(fallback)
		return

	context["event"] = event_type
	var prompt: String = "Narrate this event: " + JSON.stringify(context)
	OllamaClient.generate(prompt, NARRATOR_SYSTEM_PROMPT, _on_narration_response)

func _on_narration_response(data: Variant) -> void:
	if data == null:
		return

	var text: String = ""
	if data is Dictionary:
		text = str((data as Dictionary).get("text", ""))
	elif data is String:
		var json := JSON.new()
		if json.parse(data as String) == OK and json.data is Dictionary:
			text = str((json.data as Dictionary).get("text", ""))
		else:
			# Raw string might be the narration itself
			text = (data as String).strip_edges().trim_prefix("\"").trim_suffix("\"")

	if not text.is_empty() and text.length() < 80:
		_emit_narration(text)

func _emit_narration(text: String) -> void:
	narration_ready.emit(text)
	GameManager.show_message(text, 3.0)

func _generate_journal_entry(act: int) -> void:
	if act < 1:
		return

	if not OllamaClient.is_available:
		_journal_entries.append(_fallback_journal(act))
		return

	var state: Dictionary = {
		"event": "journal_entry",
		"act": act,
		"kills": ScoreManager.total_kills,
		"time": snappedf(GameManager.elapsed_time, 1.0),
		"npc_survivors": PopulationManager.npc_count,
		"infections": PopulationManager.infection_count,
		"friend_rescued": GameManager.friend_rescued,
	}

	var prompt: String = "Write a brief journal entry (2-3 sentences) summarizing Act %d of the player's survival. " % act + JSON.stringify(state)
	OllamaClient.generate(prompt, NARRATOR_SYSTEM_PROMPT, _on_journal_response)

func _on_journal_response(data: Variant) -> void:
	var text: String = ""
	if data is Dictionary:
		text = str((data as Dictionary).get("text", ""))
	elif data is String:
		var json := JSON.new()
		if json.parse(data as String) == OK and json.data is Dictionary:
			text = str((json.data as Dictionary).get("text", ""))
		else:
			text = data as String

	if not text.is_empty():
		_journal_entries.append(text.strip_edges())

func get_journal_entries() -> Array[String]:
	return _journal_entries

# ── Generate a narrative game-over summary ───────────────────────────────────

func generate_game_over_summary(callback: Callable) -> void:
	if not OllamaClient.is_available:
		callback.call(_fallback_game_over_summary())
		return

	var summary: Dictionary = ScoreManager.get_summary()
	var state: Dictionary = {
		"event": "game_over_summary",
		"total_score": summary["total_score"],
		"kills": summary["total_kills"],
		"best_combo": summary["best_combo"],
		"weapons_used": summary["weapons_used"],
		"damage_taken": summary["total_damage_taken"],
		"time_survived": snappedf(GameManager.elapsed_time, 1.0),
		"grade": summary["grade"].get("grade", "F"),
		"ending": GameManager.EndingType.keys()[GameManager.last_ending],
		"friend_rescued": GameManager.friend_rescued,
		"friend_alive": GameManager.friend_alive,
		"npc_survivors": PopulationManager.npc_count,
		# Full session event timeline — Gemma 4's 256K context can handle this
		"session_timeline": _session_events,
		"journal_entries": _journal_entries,
	}

	var prompt: String = (
		"Write a 3-4 sentence dramatic summary of this player's run through the zombie school. "
		+ "Reference SPECIFIC events from their session_timeline to make it personal. "
		+ "Make it feel like the end of an episode. Context:\n"
		+ JSON.stringify(state)
	)
	OllamaClient.generate(prompt, NARRATOR_SYSTEM_PROMPT, func(data: Variant) -> void:
		var text: String = ""
		if data is Dictionary:
			text = str((data as Dictionary).get("text", ""))
		elif data is String:
			var json := JSON.new()
			if json.parse(data as String) == OK and json.data is Dictionary:
				text = str((json.data as Dictionary).get("text", ""))
			else:
				text = data as String
		if text.is_empty():
			text = _fallback_game_over_summary()
		callback.call(text.strip_edges())
	)

# ── Fallback templates ──────────────────────────────────────────────────────

func _fallback_narration(event_type: String, context: Dictionary) -> String:
	match event_type:
		"streak":
			var count: int = int(context.get("streak_count", 3))
			var options: Array[String] = [
				"%d down. Keep swinging." % count,
				"That's %d in a row. They just keep coming." % count,
				"%d and counting. The hallway runs red." % count,
			]
			return options[randi() % options.size()]
		"brute_down":
			var options: Array[String] = [
				"The Brute crumbles. The floor shakes.",
				"That one was bigger than the rest. Was.",
				"One less mountain to climb.",
			]
			return options[randi() % options.size()]
		"combo":
			var count: int = int(context.get("combo_count", 5))
			return "%dx combo! Unstoppable." % count
		"act_change":
			var act: int = int(context.get("act", 2))
			match act:
				2: return "The infection spreads. Things are getting worse."
				3: return "Final stretch. Everything or nothing."
			return "A new chapter begins."
		"game_over":
			var options: Array[String] = [
				"The school claims another.",
				"Silence falls. It's over.",
				"You fought. It wasn't enough.",
			]
			return options[randi() % options.size()]
		"victory":
			var ending: String = str(context.get("ending", "NEUTRAL"))
			match ending:
				"GOOD": return "You made it out. Both of you."
				"BAD": return "You escaped. Harvey didn't."
				_: return "The doors close behind you. It's over."
	return ""

func _fallback_journal(act: int) -> String:
	match act:
		1: return "The first wave hit hard, but Archie held the line. The school's layout is becoming clearer — every room could be salvation or a dead end."
		2: return "The infection is accelerating. More runners in the hallways, more screaming from the upper floors. Time is not on anyone's side."
		3: return "This is it. The school is overrun, the exits are in sight, and every second counts. Whatever happens next defines the end."
	return "Another chapter in the school's descent into chaos."

func _fallback_game_over_summary() -> String:
	var kills: int = ScoreManager.total_kills
	var time: float = GameManager.elapsed_time
	if kills > 20:
		return "Archie carved a path through %d zombies across %.0f seconds of pure survival. The school will remember this fight — even if nobody else does." % [kills, time]
	elif kills > 5:
		return "With %d kills and %.0f seconds on the clock, Archie's run through the zombie-infested school was a desperate scramble for survival." % [kills, time]
	else:
		return "Archie's time in the school was brief but harrowing. %.0f seconds of terror, and %d zombies stood between survival and the end." % [time, kills]

## Track the last killed zombie type (called by zombie death logic)
func on_zombie_killed(zombie_type: int) -> void:
	_last_zombie_type = zombie_type

func reset() -> void:
	_cooldown_timer = 0.0
	_kill_streak = 0
	_journal_entries.clear()
	_session_events.clear()
	_pending_narration = false
