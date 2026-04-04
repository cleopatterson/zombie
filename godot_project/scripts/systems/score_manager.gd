extends Node

signal score_changed(total: int, delta: int, source: String)
signal combo_changed(combo_count: int, multiplier: float)

# === Point values ===

const KILL_POINTS: Dictionary = {
	GameConstants.ZombieType.SHAMBLER: 50,
	GameConstants.ZombieType.RUNNER: 75,
	GameConstants.ZombieType.STALKER: 100,
	GameConstants.ZombieType.BRUTE: 150,
}
const PRINCIPAL_POINTS: int = 200

const QUEST_POINTS: Dictionary = {
	"find_ruler": 100,
	"collect_school_bag": 150,
	"find_extinguisher": 100,
	"rescue_friend": 250,
	"escape_school": 500,
}

const ENDING_POINTS: Dictionary = {
	GameManager.EndingType.GOOD: 1000,
	GameManager.EndingType.NEUTRAL: 300,
	GameManager.EndingType.BAD: 0,
}

const NPC_SURVIVOR_POINTS: int = 100
const WEAPON_VARIETY_POINTS: int = 50

# === Combo ===

const COMBO_WINDOW: float = 3.0
const COMBO_STEP: float = 0.25
const COMBO_MAX_MULT: float = 3.0

# === Grade thresholds ===

const GRADES: Array[Dictionary] = [
	{"min": 8000, "grade": "S+", "title": "Undead Annihilator", "color": Color(1.0, 0.85, 0.0)},
	{"min": 6000, "grade": "S", "title": "Apocalypse Hero", "color": Color(1.0, 0.6, 0.0)},
	{"min": 4500, "grade": "A", "title": "Zombie Hunter", "color": Color(0.3, 1.0, 0.3)},
	{"min": 3000, "grade": "B", "title": "Slayer", "color": Color(0.4, 0.7, 1.0)},
	{"min": 2000, "grade": "C", "title": "Fighter", "color": Color(0.8, 0.8, 0.8)},
	{"min": 1000, "grade": "D", "title": "Survivor", "color": Color(0.7, 0.5, 0.3)},
	{"min": 0, "grade": "F", "title": "Zombie Bait", "color": Color(0.6, 0.3, 0.3)},
]

# === Badge definitions ===

const BADGE_DEFS: Array[Dictionary] = [
	{"id": "untouchable", "name": "Untouchable", "icon": "[*]", "desc": "No damage taken"},
	{"id": "combo_king", "name": "Combo King", "icon": "[C]", "desc": "10+ combo"},
	{"id": "pacifist", "name": "Pacifist", "icon": "[P]", "desc": "Escaped with 0 kills"},
	{"id": "exterminator", "name": "Exterminator", "icon": "[X]", "desc": "30+ kills"},
	{"id": "speed_demon", "name": "Speed Demon", "icon": "[!]", "desc": "Escaped in under 3 min"},
	{"id": "guardian", "name": "Guardian", "icon": "[+]", "desc": "All NPCs survived"},
	{"id": "arsenal", "name": "Arsenal", "icon": "[W]", "desc": "Used 6+ weapons"},
	{"id": "one_punch", "name": "One-Punch", "icon": "[F]", "desc": "Killed Brute with fists"},
]

# === Running state ===

var total_score: int = 0
var kill_score: int = 0
var quest_score: int = 0
var total_kills: int = 0
var kills_by_type: Dictionary = {}
var principal_killed: bool = false

# Combo
var _combo_count: int = 0
var _combo_timer: float = 0.0
var _best_combo: int = 0

# Tracking
var weapons_used: Dictionary = {}
var total_damage_taken: int = 0
var _finalized: bool = false
var _fist_brute_kill: bool = false
var _last_kill_weapon: int = GameConstants.WeaponType.FISTS

# End-of-game breakdown
var ending_bonus: int = 0
var time_bonus: int = 0
var npc_bonus: int = 0
var efficiency_bonus: int = 0
var weapon_variety_bonus: int = 0

func _ready() -> void:
	QuestTracker.quest_updated.connect(_on_quest_completed)
	call_deferred("_connect_to_player")

func _connect_to_player() -> void:
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return
	var player: Node = players[0]
	var stats: PlayerStats = player.get_node("PlayerStats") as PlayerStats
	if stats:
		if not stats.damage_taken.is_connected(_on_damage_taken):
			stats.damage_taken.connect(_on_damage_taken)
		if not stats.weapon_changed.is_connected(_on_weapon_changed):
			stats.weapon_changed.connect(_on_weapon_changed)

func _process(delta: float) -> void:
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return
	if _combo_count > 0:
		_combo_timer -= delta
		if _combo_timer <= 0.0:
			_combo_count = 0
			_combo_timer = 0.0
			combo_changed.emit(0, 1.0)

# === Zombie kills ===

func on_zombie_killed(zombie: Node) -> void:
	if _finalized:
		return

	var zombie_ctrl: ZombieController = zombie as ZombieController
	if zombie_ctrl == null:
		return

	# Track weapon used for this kill (for fist-brute badge)
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		var stats: PlayerStats = players[0].get_node("PlayerStats") as PlayerStats
		if stats:
			_last_kill_weapon = stats.current_weapon

	# Determine base points
	var base_pts: int = 0
	if zombie_ctrl.is_principal:
		base_pts = PRINCIPAL_POINTS
		principal_killed = true
	else:
		base_pts = int(KILL_POINTS.get(zombie_ctrl.zombie_type, 50))

	# Combo
	_combo_count += 1
	_combo_timer = COMBO_WINDOW
	if _combo_count > _best_combo:
		_best_combo = _combo_count

	var multiplier: float = minf(1.0 + float(_combo_count - 1) * COMBO_STEP, COMBO_MAX_MULT)
	var pts: int = int(float(base_pts) * multiplier)

	# Track kills
	total_kills += 1
	var z_type: int = zombie_ctrl.zombie_type
	if kills_by_type.has(z_type):
		kills_by_type[z_type] = int(kills_by_type[z_type]) + 1
	else:
		kills_by_type[z_type] = 1

	# Check fist-brute badge
	if z_type == GameConstants.ZombieType.BRUTE and _last_kill_weapon == GameConstants.WeaponType.FISTS:
		_fist_brute_kill = true

	kill_score += pts
	total_score += pts

	# Notify combat narrator of the zombie type
	CombatNarrator.on_zombie_killed(z_type)

	var source: String = "kill"
	if _combo_count >= 2:
		source = "kill_combo"

	score_changed.emit(total_score, pts, source)
	combo_changed.emit(_combo_count, multiplier)

# === Quest completion ===

func _on_quest_completed(quest_id: String, completed: bool) -> void:
	if not completed or _finalized:
		return
	var pts: int = int(QUEST_POINTS.get(quest_id, 0))
	if pts > 0:
		quest_score += pts
		total_score += pts
		score_changed.emit(total_score, pts, "quest")

# === Tracking ===

func _on_damage_taken(amount: int) -> void:
	total_damage_taken += amount

func _on_weapon_changed(weapon_type: int) -> void:
	weapons_used[weapon_type] = true

# === End of game ===

func finalize_score(ending: GameManager.EndingType, elapsed_time: float) -> void:
	if _finalized:
		return
	_finalized = true

	ending_bonus = int(ENDING_POINTS.get(ending, 0))
	npc_bonus = PopulationManager.npc_count * NPC_SURVIVOR_POINTS
	time_bonus = maxi(0, 3000 - int(elapsed_time) * 5)
	efficiency_bonus = maxi(0, 500 - total_damage_taken * 5)
	weapon_variety_bonus = weapons_used.size() * WEAPON_VARIETY_POINTS

	total_score += ending_bonus + npc_bonus + time_bonus + efficiency_bonus + weapon_variety_bonus
	score_changed.emit(total_score, ending_bonus + npc_bonus + time_bonus + efficiency_bonus + weapon_variety_bonus, "final")

# === Grade lookup ===

func get_grade() -> Dictionary:
	for g: Dictionary in GRADES:
		if total_score >= int(g["min"]):
			return g
	return GRADES[-1]

# === Badge evaluation ===

func get_earned_badges() -> Array[Dictionary]:
	var earned: Array[Dictionary] = []
	for badge: Dictionary in BADGE_DEFS:
		var bid: String = str(badge["id"])
		var got: bool = false
		match bid:
			"untouchable":
				got = total_damage_taken == 0
			"combo_king":
				got = _best_combo >= 10
			"pacifist":
				got = total_kills == 0 and _finalized
			"exterminator":
				got = total_kills >= 30
			"speed_demon":
				got = _finalized and GameManager.elapsed_time < 180.0
			"guardian":
				got = _finalized and PopulationManager.npc_count == PopulationManager.initial_npc_count
			"arsenal":
				got = weapons_used.size() >= 6
			"one_punch":
				got = _fist_brute_kill
		if got:
			earned.append(badge)
	return earned

# === Summary for game over screen ===

func get_summary() -> Dictionary:
	return {
		"total_score": total_score,
		"kill_score": kill_score,
		"quest_score": quest_score,
		"total_kills": total_kills,
		"kills_by_type": kills_by_type,
		"principal_killed": principal_killed,
		"best_combo": _best_combo,
		"weapons_used": weapons_used.size(),
		"total_damage_taken": total_damage_taken,
		"ending_bonus": ending_bonus,
		"npc_bonus": npc_bonus,
		"time_bonus": time_bonus,
		"efficiency_bonus": efficiency_bonus,
		"weapon_variety_bonus": weapon_variety_bonus,
		"finalized": _finalized,
		"grade": get_grade(),
		"badges": get_earned_badges(),
	}

# === Reset ===

func reset() -> void:
	total_score = 0
	kill_score = 0
	quest_score = 0
	total_kills = 0
	kills_by_type.clear()
	principal_killed = false
	_combo_count = 0
	_combo_timer = 0.0
	_best_combo = 0
	weapons_used.clear()
	total_damage_taken = 0
	_finalized = false
	_fist_brute_kill = false
	_last_kill_weapon = GameConstants.WeaponType.FISTS
	ending_bonus = 0
	time_bonus = 0
	npc_bonus = 0
	efficiency_bonus = 0
	weapon_variety_bonus = 0
	call_deferred("_connect_to_player")
	score_changed.emit(0, 0, "reset")
