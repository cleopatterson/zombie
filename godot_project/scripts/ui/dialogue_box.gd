extends Control

const FALLBACK_RESPONSES: Array[String] = [
	"I can't think straight right now...",
	"Just... stay safe, okay?",
	"We need to keep moving...",
	"I'm too scared to think clearly...",
]

const PROXIMITY_COOLDOWN := 30.0
const CHAT_NPC_RANGE := 150.0

var _player: PlayerController = null
var _is_open: bool = false
var _bubble_timer: float = 0.0
var _bubble_fading: bool = false
var _queue: Array[Dictionary] = []  # [{name, text}]
var _npc_cooldowns: Dictionary = {}  # npc_id -> cooldown_remaining

var input_field: LineEdit
var send_button: Button

@onready var bubble: PanelContainer = $Bubble
@onready var bubble_name: Label = $Bubble/VBox/NameLabel
@onready var bubble_text: Label = $Bubble/VBox/ResponseLabel

func _ready() -> void:
	bubble.visible = false
	call_deferred("_setup_chat_input")
	call_deferred("_connect_to_npcs")

func _setup_chat_input() -> void:
	# Chat input lives in HUD's ChromeBar (sibling node under UI CanvasLayer)
	var hud: Control = get_parent().get_node_or_null("HUD")
	if hud:
		input_field = hud.get_node_or_null("ChromeBar/HBox/ChatInput") as LineEdit
		send_button = hud.get_node_or_null("ChromeBar/HBox/ChatSend") as Button
	if input_field:
		input_field.text_submitted.connect(_on_chat_submitted)
		input_field.gui_input.connect(_on_input_field_gui_input)
	if send_button:
		send_button.pressed.connect(_on_send_pressed)

func _connect_to_npcs() -> void:
	var npcs := get_tree().get_nodes_in_group("npcs")
	for npc in npcs:
		if npc.has_signal("dialogue_requested"):
			if not npc.dialogue_requested.is_connected(_on_dialogue_requested):
				npc.dialogue_requested.connect(_on_dialogue_requested)

	var players := get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		_player = players[0] as PlayerController

func _process(delta: float) -> void:
	# Tick NPC cooldowns
	var expired: Array[String] = []
	for npc_id in _npc_cooldowns:
		_npc_cooldowns[npc_id] -= delta
		if _npc_cooldowns[npc_id] <= 0.0:
			expired.append(npc_id)
	for npc_id in expired:
		_npc_cooldowns.erase(npc_id)

	if not _is_open:
		return

	# Bubble display timer
	if _bubble_timer > 0.0:
		_bubble_timer -= delta
		if _bubble_timer <= 0.0 and not _bubble_fading:
			if _queue.is_empty():
				_fade_bubble()
			else:
				_show_next_queued()

	# Position bubble at top-center of screen (fixed UI)
	if bubble.visible:
		bubble.position = Vector2((640.0 - bubble.size.x) * 0.5, 8.0)

func _on_dialogue_requested(npc: Node2D) -> void:
	var npc_id: String = str(npc.get("npc_id"))
	if npc_id.is_empty():
		npc_id = str(npc.get_instance_id())

	# Check cooldown
	if npc_id in _npc_cooldowns:
		return

	# Set cooldown
	_npc_cooldowns[npc_id] = PROXIMITY_COOLDOWN

	# Check if this NPC should trigger a mission on first talk
	MissionManager.check_npc_mission_trigger(npc_id)

	var npc_name_str: String = str(npc.get("npc_name"))
	if npc_name_str.is_empty():
		npc_name_str = "Survivor"

	# Check for pre-generated comment (Harvey periodic comments)
	if npc.has_method("get_pending_comment"):
		var pending: String = npc.get_pending_comment()
		if not pending.is_empty():
			if _is_open:
				_queue.append({"name": npc_name_str, "text": pending})
			else:
				_show_bubble(npc_name_str, pending)
			return

	# If NPC has a custom system_prompt AND Ollama is available, generate dynamic dialogue
	var custom_prompt: String = str(npc.get("system_prompt"))
	if not custom_prompt.is_empty() and OllamaClient.is_available:
		var chat_history: Array[Dictionary] = []
		if npc.has_method("get_chat_history"):
			chat_history = npc.get_chat_history()

		# Inject mission context into chat history
		var mission_context: String = _build_mission_context(npc)
		if not mission_context.is_empty():
			chat_history.append({"role": "system", "content": mission_context})

		# Add a user message to prompt a new line
		chat_history.append({"role": "user", "content": "The student Archie just walked up to you. Say something."})
		var sys_prompt: String = ""
		if npc.has_method("get_system_prompt"):
			sys_prompt = npc.get_system_prompt()
		var bound_callback: Callable = _on_ollama_response.bind(npc_name_str, npc as Variant)
		var sent: bool = OllamaClient.chat(chat_history, sys_prompt, bound_callback)
		if sent:
			_show_bubble(npc_name_str, "...")
			return
		# If Ollama busy, fall through to static greeting

	var greeting_text: String = str(npc.get("greeting"))
	if greeting_text.is_empty():
		greeting_text = FALLBACK_RESPONSES.pick_random()

	if _is_open:
		_queue.append({"name": npc_name_str, "text": greeting_text})
	else:
		_show_bubble(npc_name_str, greeting_text)

func _on_ollama_response(content: Variant, npc_name_str: String, npc_ref: Variant) -> void:
	# Accept Variant to avoid crash when NPC is freed during async request
	if not is_instance_valid(npc_ref):
		return
	var npc: Node2D = npc_ref as Node2D

	var raw_text: String = ""
	if content is String and not (content as String).is_empty():
		raw_text = (content as String).strip_edges()

	# Parse dual format: "DIALOGUE: ...\nACTION: {...}"
	var dialogue_text: String = ""
	var action_dict: Dictionary = {}
	var parsed_dual: bool = false

	if not raw_text.is_empty():
		var result: Dictionary = _parse_dual_response(raw_text)
		dialogue_text = result.get("dialogue", "") as String
		action_dict = result.get("action", {}) as Dictionary
		parsed_dual = not dialogue_text.is_empty()

	# Fallback: if parsing failed, treat the whole response as dialogue
	if not parsed_dual:
		dialogue_text = raw_text

	if dialogue_text.is_empty():
		dialogue_text = str(npc.get("greeting"))
		if dialogue_text.is_empty():
			dialogue_text = FALLBACK_RESPONSES.pick_random()

	# Store in NPC chat history
	if npc and npc.has_method("add_chat_message"):
		npc.add_chat_message("assistant", dialogue_text)

	# Apply action to NPC state machine if we got one
	if not action_dict.is_empty() and npc.has_method("apply_chat_action"):
		npc.apply_chat_action(action_dict)

	_show_bubble(npc_name_str, dialogue_text)

## Parse a dual-format LLM response into dialogue text and action JSON.
## Expected format:
##   DIALOGUE: Some spoken words here
##   ACTION: {"function":"follow_player","args":{}}
## Also handles LLMs that skip markers and just embed JSON in their response.
## Returns {"dialogue": String, "action": Dictionary}
func _parse_dual_response(raw: String) -> Dictionary:
	var dialogue: String = ""
	var action: Dictionary = {}

	# Look for DIALOGUE: and ACTION: markers (case-insensitive)
	var dialogue_idx: int = raw.findn("DIALOGUE:")
	var action_idx: int = raw.findn("ACTION:")

	if dialogue_idx != -1:
		# Extract dialogue text between DIALOGUE: and ACTION: (or end of string)
		var start: int = dialogue_idx + 9  # len("DIALOGUE:")
		var end: int = action_idx if action_idx > dialogue_idx else raw.length()
		dialogue = raw.substr(start, end - start).strip_edges()
	elif action_idx != -1:
		# No DIALOGUE marker but ACTION exists — everything before ACTION is dialogue
		dialogue = raw.substr(0, action_idx).strip_edges()
	else:
		# No markers at all — try to separate dialogue from any embedded JSON
		dialogue = raw.strip_edges()

	# Extract ACTION JSON if marker exists
	if action_idx != -1:
		var action_start: int = action_idx + 7  # len("ACTION:")
		var action_str: String = raw.substr(action_start).strip_edges()
		action = _try_parse_action_json(action_str)

	# Safety net: strip any JSON that leaked into dialogue text.
	# LLMs sometimes embed {"function":"..."} without ACTION: marker,
	# or put it on the same line as dialogue text.
	dialogue = _strip_json_from_dialogue(dialogue)

	# If we didn't find an action via markers, try to extract one from the raw text
	if action.is_empty():
		action = _extract_embedded_action(raw)

	return {"dialogue": dialogue, "action": action}

## Try to parse a JSON string into an action dictionary.
func _try_parse_action_json(text: String) -> Dictionary:
	var json: JSON = JSON.new()
	if json.parse(text) == OK and json.data is Dictionary:
		var parsed: Dictionary = json.data as Dictionary
		if parsed.has("function"):
			return parsed
	return {}

## Remove any JSON objects containing "function" from dialogue text.
func _strip_json_from_dialogue(text: String) -> String:
	var search_start: int = 0
	while search_start < text.length():
		var brace_pos: int = text.find("{", search_start)
		if brace_pos == -1:
			break
		# Find matching closing brace
		var depth: int = 0
		var end_pos: int = -1
		for i in range(brace_pos, text.length()):
			if text[i] == "{":
				depth += 1
			elif text[i] == "}":
				depth -= 1
				if depth == 0:
					end_pos = i
					break
		if end_pos == -1:
			break
		var candidate: String = text.substr(brace_pos, end_pos - brace_pos + 1)
		# Only strip if it looks like an action JSON (contains "function")
		if candidate.findn("function") != -1:
			text = text.substr(0, brace_pos).strip_edges() + " " + text.substr(end_pos + 1).strip_edges()
			text = text.strip_edges()
		else:
			search_start = end_pos + 1
	return text.strip_edges()

## Try to find and extract an action JSON from anywhere in the raw response text.
func _extract_embedded_action(raw: String) -> Dictionary:
	var search_start: int = 0
	while search_start < raw.length():
		var brace_pos: int = raw.find("{", search_start)
		if brace_pos == -1:
			break
		var depth: int = 0
		var end_pos: int = -1
		for i in range(brace_pos, raw.length()):
			if raw[i] == "{":
				depth += 1
			elif raw[i] == "}":
				depth -= 1
				if depth == 0:
					end_pos = i
					break
		if end_pos == -1:
			break
		var candidate: String = raw.substr(brace_pos, end_pos - brace_pos + 1)
		var result: Dictionary = _try_parse_action_json(candidate)
		if not result.is_empty():
			return result
		search_start = end_pos + 1
	return {}

func _show_bubble(speaker_name: String, text: String) -> void:
	_is_open = true
	bubble_name.text = speaker_name
	bubble_text.text = text
	bubble.modulate.a = 0.85
	bubble.visible = true
	_bubble_fading = false
	_bubble_timer = _reading_time(text)

func _show_next_queued() -> void:
	if _queue.is_empty():
		return
	var entry: Dictionary = _queue.pop_front()
	_show_bubble(str(entry["name"]), str(entry["text"]))

func _fade_bubble() -> void:
	_bubble_fading = true
	var tween: Tween = create_tween()
	tween.tween_property(bubble, "modulate:a", 0.0, 0.5)
	tween.tween_callback(func() -> void:
		bubble.visible = false
		_bubble_fading = false
		_is_open = false
		# Check for more queued messages
		if not _queue.is_empty():
			_show_next_queued()
	)

func _reading_time(text: String) -> float:
	return clampf(3.0 + float(text.length()) / 40.0, 3.0, 10.0)

func _on_input_field_gui_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and key_event.keycode == KEY_ESCAPE:
			if input_field:
				input_field.text = ""
				input_field.release_focus()
			get_viewport().set_input_as_handled()

func _on_send_pressed() -> void:
	if not input_field:
		return
	var text: String = input_field.text.strip_edges()
	if not text.is_empty():
		_on_chat_submitted(text)

func _on_chat_submitted(text: String) -> void:
	var msg: String = text.strip_edges()
	if input_field:
		input_field.text = ""
		input_field.release_focus()
	if msg.is_empty():
		return

	var nearest_npc: Node2D = _find_nearest_npc(CHAT_NPC_RANGE)
	if nearest_npc == null:
		_show_bubble("Archie", "(No one nearby to talk to...)")
		return

	var npc_id: String = str(nearest_npc.get("npc_id"))
	if npc_id.is_empty():
		npc_id = str(nearest_npc.get_instance_id())

	# Trigger mission on first chat
	MissionManager.check_npc_mission_trigger(npc_id)

	var npc_name_str: String = str(nearest_npc.get("npc_name"))
	if npc_name_str.is_empty():
		npc_name_str = "Survivor"

	# Show player's message
	_show_bubble("Archie", msg)

	# Add player message to NPC's chat history
	if nearest_npc.has_method("add_chat_message"):
		nearest_npc.add_chat_message("user", msg)

	# Send to Ollama if available
	var custom_prompt: String = str(nearest_npc.get("system_prompt"))
	if not custom_prompt.is_empty() and OllamaClient.is_available:
		var chat_history: Array[Dictionary] = []
		if nearest_npc.has_method("get_chat_history"):
			chat_history = nearest_npc.get_chat_history()
		var mission_context: String = _build_mission_context(nearest_npc)
		if not mission_context.is_empty():
			chat_history.append({"role": "system", "content": mission_context})
		var sys_prompt: String = ""
		if nearest_npc.has_method("get_system_prompt"):
			sys_prompt = nearest_npc.get_system_prompt()
		var bound_callback: Callable = _on_ollama_response.bind(npc_name_str, nearest_npc as Variant)
		var sent: bool = OllamaClient.chat(chat_history, sys_prompt, bound_callback)
		if sent:
			_queue.append({"name": npc_name_str, "text": "..."})
			return

	# Fallback if no Ollama
	var greeting: String = str(nearest_npc.get("greeting"))
	if greeting.is_empty():
		greeting = FALLBACK_RESPONSES.pick_random()
	_queue.append({"name": npc_name_str, "text": greeting})

func _find_nearest_npc(max_dist: float) -> Node2D:
	if _player == null:
		return null
	var npcs: Array[Node] = get_tree().get_nodes_in_group("npcs")
	var nearest: Node2D = null
	var nearest_dist: float = max_dist
	for npc_node in npcs:
		if npc_node is Node2D:
			var npc_2d: Node2D = npc_node as Node2D
			if npc_2d.get("is_dead") == true:
				continue
			var dist: float = _player.global_position.distance_to(npc_2d.global_position)
			if dist < nearest_dist:
				nearest_dist = dist
				nearest = npc_2d
	return nearest

func _build_mission_context(npc: Node2D) -> String:
	var context_parts: Array[String] = []
	var npc_id_val: String = str(npc.get("npc_id"))

	# Player inventory state
	if GameManager.has_item("school_bag"):
		context_parts.append("Archie has found his school bag.")
	if GameManager.has_item("keycard"):
		context_parts.append("Archie has the principal's keycard and needs to find the office on Floor 1.")
	if GameManager.has_item("master_key"):
		context_parts.append("Archie has the master key — the exit can now be unlocked.")
	if GameManager.has_item("chemicals"):
		context_parts.append("Archie has the chemicals from the science lab.")
	if GameManager.has_item("hamster_cage"):
		context_parts.append("Archie rescued the hamster.")
	if GameManager.friend_rescued:
		context_parts.append("Harvey has been rescued and is following Archie.")

	# NPC-specific context
	match npc_id_val:
		"davis":
			if MissionManager.is_mission_complete("science_experiment"):
				context_parts.append("You already helped with the science experiment. Congratulate Archie.")
			elif GameManager.has_item("chemicals"):
				context_parts.append("Archie found the chemicals! Help him combine the mixture.")
		"chen":
			if MissionManager.is_mission_complete("rescue_nurse"):
				context_parts.append("The nurse has been rescued. Thank Archie.")
		"brooks":
			if MissionManager.is_mission_complete("save_class_pet"):
				context_parts.append("The hamster has been saved! Express your relief.")
			elif GameManager.has_item("hamster_cage"):
				context_parts.append("Archie found the hamster cage! Express your relief.")
		"kelly":
			if MissionManager.is_mission_complete("power_lights"):
				context_parts.append("The lights are back on. Thank Archie.")
		"tyler":
			if MissionManager.is_mission_complete("find_master_key"):
				context_parts.append("Archie found the master key. Tell him he's amazing.")
			elif GameManager.has_item("keycard"):
				context_parts.append("Archie has the keycard! The principal's office is on Floor 1, mid-hallway.")

	if context_parts.is_empty():
		return ""
	return "Current situation: " + ". ".join(context_parts)
