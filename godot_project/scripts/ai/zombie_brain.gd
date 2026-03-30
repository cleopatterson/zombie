class_name ZombieBrain
extends RefCounted

enum Action { IDLE, WANDER, CHASE, ATTACK, INVESTIGATE, FLEE, STUNNED, ALERT, LINGER, GRAB }

var current_action: Action = Action.IDLE
var target: Node2D = null
var target_position: Vector2 = Vector2.ZERO
var wander_direction: float = 0.0
var action_timer: float = 0.0
var attack_cooldown: float = 0.0
var stun_timer: float = 0.0

# --- behaviour enrichment ---
var has_spotted_target: bool = false   # true once this zombie has seen a target
var alert_timer: float = 0.0          # countdown while in ALERT
var linger_timer: float = 0.0         # countdown while in LINGER (looking around at noise)
var wander_pause_timer: float = 0.0   # random pause mid-wander
var last_known_target_pos: Vector2 = Vector2.ZERO  # where the target was last seen

# --- grab mechanic ---
var grab_target: Node2D = null        # the player being grabbed
var grab_timer: float = 0.0          # how long the grab has lasted
var grab_damage_tick: float = 0.0    # timer for periodic damage while grabbing

func reset() -> void:
	current_action = Action.IDLE
	target = null
	target_position = Vector2.ZERO
	wander_direction = 0.0
	action_timer = 0.0
	attack_cooldown = 0.0
	stun_timer = 0.0
	has_spotted_target = false
	alert_timer = 0.0
	linger_timer = 0.0
	wander_pause_timer = 0.0
	last_known_target_pos = Vector2.ZERO
