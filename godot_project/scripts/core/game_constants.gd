class_name GameConstants
extends RefCounted

# === Scale ===
const PIXELS_PER_UNIT := 32
const TILE_SIZE := 32

# === Player ===
const PLAYER_MAX_HP := 100
const PLAYER_MAX_STAMINA := 100.0
const PLAYER_WALK_SPEED := 280.0       # px/s
const PLAYER_SPRINT_SPEED := 440.0     # px/s
const PLAYER_JUMP_VELOCITY := -350.0   # px/s (negative = up in Godot)
const PLAYER_GRAVITY := 1200.0         # px/s^2
const PLAYER_COYOTE_TIME := 0.1        # seconds
const PLAYER_JUMP_BUFFER := 0.1        # seconds
const PLAYER_DODGE_SPEED := 400.0      # px/s
const PLAYER_DODGE_DURATION := 0.2     # seconds
const PLAYER_STAMINA_REGEN := 15.0     # per second
const PLAYER_SPRINT_STAMINA_COST := 20.0  # per second
const PLAYER_DODGE_STAMINA_COST := 25.0
const PLAYER_INVINCIBILITY_TIME := 0.5 # seconds after taking damage

# === Weapons ===
enum WeaponType { FISTS, BASEBALL_BAT, KITCHEN_KNIFE, PIPE, PISTOL, SHOTGUN, RULER, FIRE_EXTINGUISHER, FIRE_AXE, CROWBAR, ACID_FLASK, SLEDGEHAMMER }

const WEAPONS := {
	WeaponType.FISTS: {
		"name": "Fists",
		"type": "melee",
		"damage": 5,
		"range": 16.0,
		"speed": 0.3,
		"noise_radius": 96.0,
		"durability": -1,
	},
	WeaponType.BASEBALL_BAT: {
		"name": "Baseball Bat",
		"type": "melee",
		"damage": 15,
		"range": 32.0,
		"speed": 0.5,
		"noise_radius": 128.0,
		"durability": -1,
	},
	WeaponType.KITCHEN_KNIFE: {
		"name": "Kitchen Knife",
		"type": "melee",
		"damage": 12,
		"range": 16.0,
		"speed": 0.3,
		"noise_radius": 96.0,
		"durability": -1,
	},
	WeaponType.PIPE: {
		"name": "Pipe",
		"type": "melee",
		"damage": 18,
		"range": 32.0,
		"speed": 0.6,
		"noise_radius": 128.0,
		"durability": -1,
	},
	WeaponType.PISTOL: {
		"name": "Pistol",
		"type": "ranged",
		"damage": 25,
		"range": 320.0,
		"speed": 0.4,
		"noise_radius": 480.0,
		"durability": 6,
	},
	WeaponType.SHOTGUN: {
		"name": "Shotgun",
		"type": "ranged",
		"damage": 40,
		"range": 160.0,
		"speed": 0.8,
		"noise_radius": 640.0,
		"durability": -1,
	},
	WeaponType.RULER: {
		"name": "Ruler",
		"type": "melee",
		"damage": 15,
		"range": 20.0,
		"speed": 0.4,
		"noise_radius": 96.0,
		"durability": 10,
	},
	WeaponType.FIRE_EXTINGUISHER: {
		"name": "Fire Extinguisher",
		"type": "melee_aoe",
		"damage": 5,
		"range": 48.0,
		"speed": 0.8,
		"noise_radius": 192.0,
		"durability": 5,
		"stun_duration": 2.0,
		"stun_radius": 96.0,
	},
	WeaponType.FIRE_AXE: {
		"name": "Fire Axe",
		"type": "melee",
		"damage": 100,
		"range": 36.0,
		"speed": 0.6,
		"noise_radius": 160.0,
		"durability": -1,
	},
	WeaponType.CROWBAR: {
		"name": "Crowbar",
		"type": "melee",
		"damage": 25,
		"range": 28.0,
		"speed": 0.5,
		"noise_radius": 160.0,
		"durability": -1,
		"can_break_barricades": true,
	},
	WeaponType.ACID_FLASK: {
		"name": "Acid Flask",
		"type": "throwable",
		"damage": 40,
		"range": 128.0,
		"speed": 1.0,
		"noise_radius": 96.0,
		"durability": 3,
		"is_throwable": true,
		"aoe_radius": 64.0,
	},
	WeaponType.SLEDGEHAMMER: {
		"name": "Sledgehammer",
		"type": "melee",
		"damage": 50,
		"range": 36.0,
		"speed": 0.8,
		"noise_radius": 256.0,
		"durability": -1,
		"knockback_multiplier": 2.0,
	},
}

# === Zombie Types ===
enum ZombieType { SHAMBLER, RUNNER, STALKER, BRUTE }

const ZOMBIE_STATS := {
	ZombieType.SHAMBLER: {
		"name": "Shambler",
		"speed": 45.0,
		"hp": 30,
		"damage": 10,
		"detection_radius": 192.0,
		"attack_range": 24.0,
		"attack_cooldown": 1.5,
	},
	ZombieType.RUNNER: {
		"name": "Runner",
		"speed": 110.0,
		"hp": 20,
		"damage": 15,
		"detection_radius": 256.0,
		"attack_range": 24.0,
		"attack_cooldown": 1.0,
	},
	ZombieType.STALKER: {
		"name": "Stalker",
		"speed": 70.0,
		"hp": 40,
		"damage": 20,
		"detection_radius": 320.0,
		"attack_range": 24.0,
		"attack_cooldown": 1.2,
	},
	ZombieType.BRUTE: {
		"name": "Brute",
		"speed": 30.0,
		"hp": 100,
		"damage": 35,
		"detection_radius": 192.0,
		"attack_range": 32.0,
		"attack_cooldown": 2.0,
	},
}

# === Noise ===
const NOISE_WALK_RADIUS := 96.0
const NOISE_RUN_RADIUS := 192.0
const NOISE_MELEE_RADIUS := 128.0
const NOISE_GUNSHOT_RADIUS := 480.0

# === Population Caps ===
const POPULATION_CAP := 12
const POPULATION_CAPS := {
	1: 12,
	2: 12,
	3: 12,
}

# === Escalation ===
const RUNNER_UNLOCK_TIME := 180.0   # 3 minutes
const BRUTE_UNLOCK_TIME := 360.0    # 6 minutes
