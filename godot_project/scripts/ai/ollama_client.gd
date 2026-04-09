extends Node

signal connection_status_changed(available: bool)

const OLLAMA_BASE_URL := "http://127.0.0.1:11434"
const GENERATE_ENDPOINT := "/api/generate"
const CHAT_ENDPOINT := "/api/chat"
const TAGS_ENDPOINT := "/api/tags"
const MODEL := "gemma4:26b"
const TIMEOUT_SEC := 10.0
const POOL_SIZE := 4  # Slots 0-2 for generate, slot 3 reserved for chat

var is_available: bool = false

var _pool: Array[HTTPRequest] = []
var _busy: Array[bool] = []
var _callbacks: Array[Callable] = []
var _timers: Array[Timer] = []
var _is_chat: Array[bool] = []  # Track which slots are chat requests
var _health_check_timer: Timer

func _ready() -> void:
	# Create HTTP request pool
	for i in range(POOL_SIZE):
		var req: HTTPRequest = HTTPRequest.new()
		req.timeout = TIMEOUT_SEC
		add_child(req)
		_pool.append(req)
		_busy.append(false)
		_callbacks.append(Callable())
		_is_chat.append(false)
		# Timeout timer per slot
		var timer: Timer = Timer.new()
		timer.one_shot = true
		timer.wait_time = TIMEOUT_SEC
		add_child(timer)
		_timers.append(timer)

	# Connect pool signals
	for i in range(POOL_SIZE):
		var idx: int = i
		_pool[i].request_completed.connect(_on_request_completed.bind(idx))

	# Health check on startup
	_health_check_timer = Timer.new()
	_health_check_timer.wait_time = 30.0
	_health_check_timer.autostart = true
	_health_check_timer.timeout.connect(_check_health)
	add_child(_health_check_timer)
	_check_health()

func generate(prompt: String, system_prompt: String, callback: Callable) -> bool:
	if not is_available:
		return false

	# Acquire from generate slots (0-2)
	var slot := _acquire_generate_slot()
	if slot == -1:
		return false

	_callbacks[slot] = callback
	_is_chat[slot] = false

	var body: Dictionary = {
		"model": MODEL,
		"prompt": prompt,
		"system": system_prompt,
		"stream": false,
		"format": "json",
		"options": {
			"temperature": 0.2,
			"num_predict": 192,
		}
	}

	var json_body: String = JSON.stringify(body)
	var headers: PackedStringArray = ["Content-Type: application/json"]
	var url: String = OLLAMA_BASE_URL + GENERATE_ENDPOINT

	var err: Error = _pool[slot].request(url, headers, HTTPClient.METHOD_POST, json_body)
	if err != OK:
		_release_slot(slot)
		return false

	return true

## Gemma 4 thinking-mode generation. Uses <|think|> token for step-by-step
## reasoning before emitting the final JSON. The reasoning trace is stripped
## from the response, so callers get the same structured output as generate().
## Ideal for strategic decisions (AI Director) where we want the model to
## reason carefully but don't need the thoughts back.
func generate_with_thinking(prompt: String, system_prompt: String, callback: Callable) -> bool:
	if not is_available:
		return false

	var slot := _acquire_generate_slot()
	if slot == -1:
		return false

	_callbacks[slot] = callback
	_is_chat[slot] = false

	# Prepend the Gemma 4 thinking sentinel to the prompt. Gemma 4 will emit
	# <|think|>...</|think|> reasoning, then the final JSON. We strip the
	# thinking trace in _on_request_completed.
	var thinking_prompt: String = "<|think|>\n" + prompt

	var body: Dictionary = {
		"model": MODEL,
		"prompt": thinking_prompt,
		"system": system_prompt,
		"stream": false,
		"format": "json",
		"options": {
			"temperature": 0.3,
			"num_predict": 512,  # room for reasoning + output
			"think": true,       # Gemma 4 native thinking mode toggle
		}
	}

	var json_body: String = JSON.stringify(body)
	var headers: PackedStringArray = ["Content-Type: application/json"]
	var url: String = OLLAMA_BASE_URL + GENERATE_ENDPOINT

	var err: Error = _pool[slot].request(url, headers, HTTPClient.METHOD_POST, json_body)
	if err != OK:
		_release_slot(slot)
		return false

	return true

## Gemma 4 native function calling. Pass a list of tool definitions (OpenAI-style
## function schemas) and the model will return structured tool_calls instead of
## hand-rolled JSON. This is more reliable than prompting for JSON format.
##
## tools: Array of {"type": "function", "function": {"name": "...", "description": "...", "parameters": {...}}}
## The callback receives a Dictionary with the parsed tool call: {"name": "...", "arguments": {...}}
func generate_with_tools(prompt: String, system_prompt: String, tools: Array, callback: Callable) -> bool:
	if not is_available:
		return false

	# Tool calling uses the chat endpoint, but we route it through the
	# generate slot pool (0-2) so many tool-call requests can run in parallel.
	# Slot 3 stays reserved for long-form narrator/dialogue chat.
	var slot := _acquire_generate_slot()
	if slot == -1:
		return false

	_callbacks[slot] = callback
	_is_chat[slot] = true  # chat response parsing handles tool_calls

	var messages: Array = [
		{"role": "system", "content": system_prompt},
		{"role": "user", "content": prompt},
	]

	var body: Dictionary = {
		"model": MODEL,
		"messages": messages,
		"tools": tools,
		"stream": false,
		"options": {
			"temperature": 0.2,
			"num_predict": 256,
		}
	}

	var json_body: String = JSON.stringify(body)
	var headers: PackedStringArray = ["Content-Type: application/json"]
	var url: String = OLLAMA_BASE_URL + CHAT_ENDPOINT

	var err: Error = _pool[slot].request(url, headers, HTTPClient.METHOD_POST, json_body)
	if err != OK:
		_release_slot(slot)
		return false

	return true

## Multimodal generation — Gemma 4 natively handles images. Pass base64-encoded
## PNG/JPEG data URIs in the images array. Used by the AI Director to analyze
## actual screenshots of the game state.
func generate_with_images(prompt: String, system_prompt: String, images: Array[String], callback: Callable) -> bool:
	if not is_available:
		return false

	var slot := _acquire_generate_slot()
	if slot == -1:
		return false

	_callbacks[slot] = callback
	_is_chat[slot] = false

	var body: Dictionary = {
		"model": MODEL,
		"prompt": prompt,
		"system": system_prompt,
		"images": images,  # Gemma 4 native multimodal input
		"stream": false,
		"format": "json",
		"options": {
			"temperature": 0.3,
			"num_predict": 256,
		}
	}

	var json_body: String = JSON.stringify(body)
	var headers: PackedStringArray = ["Content-Type: application/json"]
	var url: String = OLLAMA_BASE_URL + GENERATE_ENDPOINT

	var err: Error = _pool[slot].request(url, headers, HTTPClient.METHOD_POST, json_body)
	if err != OK:
		_release_slot(slot)
		return false

	return true

func chat(messages: Array[Dictionary], system_prompt: String, callback: Callable) -> bool:
	if not is_available:
		return false

	# Chat uses reserved slot 3
	if _busy[3]:
		return false
	_busy[3] = true
	_callbacks[3] = callback
	_is_chat[3] = true

	# Build messages array with system message prepended
	var full_messages: Array[Dictionary] = []
	full_messages.append({"role": "system", "content": system_prompt})
	for msg in messages:
		full_messages.append(msg)

	var body: Dictionary = {
		"model": MODEL,
		"messages": full_messages,
		"stream": false,
		"options": {
			"temperature": 0.7,
			"num_predict": 384,
		}
	}

	var json_body: String = JSON.stringify(body)
	var headers: PackedStringArray = ["Content-Type: application/json"]
	var url: String = OLLAMA_BASE_URL + CHAT_ENDPOINT

	var err: Error = _pool[3].request(url, headers, HTTPClient.METHOD_POST, json_body)
	if err != OK:
		_release_slot(3)
		return false

	return true

func _acquire_generate_slot() -> int:
	# Only use slots 0-2 for generate requests
	for i in range(POOL_SIZE - 1):
		if not _busy[i]:
			_busy[i] = true
			return i
	return -1

func _release_slot(slot: int) -> void:
	_busy[slot] = false
	_callbacks[slot] = Callable()
	_is_chat[slot] = false

func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, slot: int) -> void:
	var callback: Callable = _callbacks[slot]
	var is_chat_request: bool = _is_chat[slot]
	_release_slot(slot)

	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		if callback.is_valid():
			callback.call(null)
		return

	var json: JSON = JSON.new()
	var parse_err: Error = json.parse(body.get_string_from_utf8())
	if parse_err != OK:
		if callback.is_valid():
			callback.call(null)
		return

	var data: Dictionary = json.data

	if is_chat_request:
		# /api/chat format: {"message": {"role": "assistant", "content": "...", "tool_calls": [...]}}
		var msg: Dictionary = data.get("message", {})

		# Gemma 4 native function calling path — return normalized
		# {"function": name, "args": arguments} so existing parsers just work.
		if msg.has("tool_calls"):
			var tool_calls: Array = msg.get("tool_calls", []) as Array
			if tool_calls.size() > 0 and tool_calls[0] is Dictionary:
				var tc: Dictionary = tool_calls[0] as Dictionary
				var fn: Dictionary = tc.get("function", {}) as Dictionary
				var normalized: Dictionary = {
					"function": str(fn.get("name", "")),
					"args": fn.get("arguments", {}),
				}
				if callback.is_valid():
					callback.call(normalized)
				return

		var content: String = str(msg.get("content", ""))
		if content.is_empty():
			if callback.is_valid():
				callback.call(null)
			return
		if callback.is_valid():
			callback.call(content)
	else:
		# /api/generate format: {"response": "..."}
		if not data.has("response"):
			if callback.is_valid():
				callback.call(null)
			return

		# Strip any Gemma 4 thinking-mode reasoning trace before parsing JSON.
		# Gemma 4 emits <|think|>...</|think|> blocks when thinking mode is on.
		var raw_response: String = str(data["response"])
		var cleaned: String = _strip_thinking(raw_response)

		# Parse the response JSON string
		var response_json: JSON = JSON.new()
		var resp_err: Error = response_json.parse(cleaned)
		if resp_err != OK:
			# Return raw response text so AIManager can try regex extraction
			if callback.is_valid():
				callback.call(cleaned)
			return

		if callback.is_valid():
			callback.call(response_json.data)

## Strip Gemma 4 thinking-mode reasoning blocks from a response.
## Handles both <|think|>...</|think|> and <think>...</think> variants.
func _strip_thinking(text: String) -> String:
	var result: String = text
	# Remove <|think|>...</|think|> blocks (Gemma 4 native format)
	var think_regex: RegEx = RegEx.new()
	think_regex.compile("(?s)<\\|think\\|>.*?<\\|/think\\|>")
	result = think_regex.sub(result, "", true)
	# Also handle <think>...</think> variant
	var alt_regex: RegEx = RegEx.new()
	alt_regex.compile("(?s)<think>.*?</think>")
	result = alt_regex.sub(result, "", true)
	return result.strip_edges()

func _check_health() -> void:
	var req: HTTPRequest = HTTPRequest.new()
	req.timeout = 3.0
	add_child(req)
	req.request_completed.connect(_on_health_check_completed.bind(req))

	var err: Error = req.request(OLLAMA_BASE_URL + TAGS_ENDPOINT)
	if err != OK:
		_set_available(false)
		req.queue_free()

func _on_health_check_completed(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray, req: HTTPRequest) -> void:
	req.queue_free()
	var was_available: bool = is_available
	_set_available(result == HTTPRequest.RESULT_SUCCESS and response_code == 200)
	if is_available != was_available:
		print("[OllamaClient] Ollama ", "connected" if is_available else "disconnected")

func _set_available(available: bool) -> void:
	if is_available != available:
		is_available = available
		connection_status_changed.emit(available)
