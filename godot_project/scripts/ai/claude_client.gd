extends Node

## HTTP client for Anthropic Claude API.
## Used once at game start by GameMaster to generate the scenario.
## Separate from ollama_client.gd — Claude handles narrative design,
## Ollama handles real-time NPC dialogue.

signal request_completed(result: Dictionary)

const API_URL := "https://api.anthropic.com/v1/messages"
const API_VERSION := "2023-06-01"
const MODEL := "claude-sonnet-4-20250514"
const TIMEOUT_SEC := 30.0

var _api_key: String = ""
var _http_request: HTTPRequest
var _callback: Callable
var _busy: bool = false

func _ready() -> void:
	_load_api_key()
	_http_request = HTTPRequest.new()
	_http_request.timeout = TIMEOUT_SEC
	_http_request.request_completed.connect(_on_request_completed)
	add_child(_http_request)

func _load_api_key() -> void:
	# Priority: config file → environment variable → user settings
	# Tries api_keys.cfg first, then api_keys.cfg.example as a fallback
	var config := ConfigFile.new()
	var cfg_paths: Array[String] = [
		"res://config/api_keys.cfg",
		"res://config/api_keys.cfg.example",
	]
	for path: String in cfg_paths:
		if config.load(path) == OK:
			var key: String = config.get_value("anthropic", "api_key", "")
			if not key.is_empty() and not key.begins_with("YOUR_"):
				_api_key = key
				print("[ClaudeClient] API key loaded from %s" % path)
				break
	if _api_key.is_empty():
		_api_key = OS.get_environment("ANTHROPIC_API_KEY")
	if _api_key.is_empty():
		var user_config := ConfigFile.new()
		if user_config.load("user://settings.cfg") == OK:
			_api_key = user_config.get_value("api", "anthropic_key", "")

func is_configured() -> bool:
	return not _api_key.is_empty()

## Send a scenario generation request to Claude.
## callback receives a Dictionary (parsed scenario) or null on failure.
func generate_scenario(system_prompt: String, user_message: String, callback: Callable) -> bool:
	if not is_configured():
		push_warning("[ClaudeClient] No API key configured.")
		return false
	if _busy:
		push_warning("[ClaudeClient] Request already in flight.")
		return false

	_callback = callback
	_busy = true

	var body: Dictionary = {
		"model": MODEL,
		"max_tokens": 2048,
		"temperature": 0.9,
		"system": system_prompt,
		"messages": [
			{"role": "user", "content": user_message}
		]
	}

	var json_body: String = JSON.stringify(body)
	var headers: PackedStringArray = [
		"Content-Type: application/json",
		"x-api-key: " + _api_key,
		"anthropic-version: " + API_VERSION,
	]

	var err: Error = _http_request.request(API_URL, headers, HTTPClient.METHOD_POST, json_body)
	if err != OK:
		_busy = false
		push_warning("[ClaudeClient] HTTP request failed to send: %s" % error_string(err))
		return false

	return true

func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	var callback: Callable = _callback
	_callback = Callable()

	if result != HTTPRequest.RESULT_SUCCESS:
		push_warning("[ClaudeClient] HTTP error (result=%d)" % result)
		if callback.is_valid():
			callback.call(null)
		return

	if response_code == 401 or response_code == 403:
		push_warning("[ClaudeClient] API key rejected (HTTP %d). Check api_keys.cfg." % response_code)
		if callback.is_valid():
			callback.call(null)
		return

	if response_code == 429:
		push_warning("[ClaudeClient] Rate limited (HTTP 429). Falling back.")
		if callback.is_valid():
			callback.call(null)
		return

	if response_code != 200:
		push_warning("[ClaudeClient] Unexpected HTTP %d" % response_code)
		if callback.is_valid():
			callback.call(null)
		return

	var outer_json := JSON.new()
	if outer_json.parse(body.get_string_from_utf8()) != OK:
		push_warning("[ClaudeClient] Failed to parse outer API response.")
		if callback.is_valid():
			callback.call(null)
		return

	var data: Dictionary = outer_json.data
	var content_array: Array = data.get("content", [])
	if content_array.is_empty():
		push_warning("[ClaudeClient] Empty content array in response.")
		if callback.is_valid():
			callback.call(null)
		return

	# Extract text from content[0].text
	var first_item: Dictionary = content_array[0]
	var text: String = str(first_item.get("text", ""))
	if text.is_empty():
		push_warning("[ClaudeClient] Empty text in response content.")
		if callback.is_valid():
			callback.call(null)
		return

	# Parse scenario JSON — strip markdown code fences if present
	text = text.strip_edges()
	if text.begins_with("```"):
		var lines: PackedStringArray = text.split("\n")
		var cleaned: PackedStringArray = []
		for i in range(1, lines.size() - 1):
			cleaned.append(lines[i])
		text = "\n".join(cleaned)
		text = text.strip_edges()

	var scenario_json := JSON.new()
	if scenario_json.parse(text) != OK:
		push_warning("[ClaudeClient] Could not parse scenario JSON from Claude response.")
		if callback.is_valid():
			callback.call(null)
		return

	if callback.is_valid():
		callback.call(scenario_json.data)
