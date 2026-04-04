extends Node

enum GameState { TITLE, PLAYING, PAUSED, GAME_OVER, VICTORY }
enum EndingType { GOOD, NEUTRAL, BAD }

signal state_changed(new_state: GameState)
signal act_changed(new_act: int)
signal message_requested(text: String, duration: float)
signal countdown_updated(time_remaining: float)
signal horde_triggered(wave_number: int)

var current_state: GameState = GameState.TITLE
var current_act: int = 1
var elapsed_time: float = 0.0
var last_ending: EndingType = EndingType.NEUTRAL

# Countdown / horde system
var countdown_timer: float = 300.0
var countdown_active: bool = false
var wave_number: int = 0
const FIRST_WAVE_TIME: float = 300.0
const SUBSEQUENT_WAVE_TIME: float = 180.0

# Inventory
var collected_items: Array[String] = []
var friend_alive: bool = true
var friend_rescued: bool = false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _process(delta: float) -> void:
	if current_state == GameState.PLAYING:
		elapsed_time += delta
		if countdown_active:
			countdown_timer -= delta
			countdown_updated.emit(countdown_timer)
			if countdown_timer <= 0.0:
				_trigger_horde()

func change_state(new_state: GameState) -> void:
	if current_state == new_state:
		return
	current_state = new_state
	state_changed.emit(new_state)

	match new_state:
		GameState.PLAYING:
			get_tree().paused = false
		GameState.PAUSED:
			get_tree().paused = true
		GameState.GAME_OVER, GameState.VICTORY:
			get_tree().paused = true
		GameState.TITLE:
			get_tree().paused = false

func set_act(act: int) -> void:
	current_act = clampi(act, 1, 3)
	act_changed.emit(current_act)

func start_game() -> void:
	elapsed_time = 0.0
	current_act = 1
	countdown_timer = FIRST_WAVE_TIME
	countdown_active = true
	wave_number = 0
	reset_items()
	PopulationManager.reset()
	QuestTracker.reset()
	ScoreManager.reset()
	NoiseSystem.clear()
	AIDirector.reset()
	ProceduralMissions.reset()
	CombatNarrator.reset()
	change_state(GameState.PLAYING)
	AudioManager.start_ambient()

func _trigger_horde() -> void:
	wave_number += 1
	horde_triggered.emit(wave_number)
	# Reset timer — shorter each wave, minimum 60s
	countdown_timer = maxf(SUBSEQUENT_WAVE_TIME - float(wave_number - 1) * 30.0, 60.0)

func pause_toggle() -> void:
	if current_state == GameState.PLAYING:
		change_state(GameState.PAUSED)
	elif current_state == GameState.PAUSED:
		change_state(GameState.PLAYING)

func game_over() -> void:
	AudioManager.stop_ambient()
	AudioManager.play_game_over()
	change_state(GameState.GAME_OVER)

func victory() -> void:
	# Auto-detect ending type from friend state
	if friend_rescued and friend_alive:
		last_ending = EndingType.GOOD
	elif not friend_rescued:
		last_ending = EndingType.NEUTRAL
	else:
		last_ending = EndingType.BAD
	ScoreManager.finalize_score(last_ending, elapsed_time)
	AudioManager.stop_ambient()
	AudioManager.play_victory()
	change_state(GameState.VICTORY)

# === Inventory ===

func collect_item(item_id: String) -> void:
	if item_id not in collected_items:
		collected_items.append(item_id)

func has_item(item_id: String) -> bool:
	return item_id in collected_items

func reset_items() -> void:
	collected_items.clear()
	friend_alive = true
	friend_rescued = false
	last_ending = EndingType.NEUTRAL

# === Messages ===

func show_message(text: String, duration: float = 2.0) -> void:
	AudioManager.play_ui_confirm()
	message_requested.emit(text, duration)

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if current_state in [GameState.PLAYING, GameState.PAUSED]:
			pause_toggle()
