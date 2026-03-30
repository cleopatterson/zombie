class_name PlayerStats
extends Node

signal hp_changed(current: int, maximum: int)
signal stamina_changed(current: float, maximum: float)
signal player_died
signal damage_taken(amount: int)
signal weapon_changed(weapon_type: int)
signal weapon_broke()
signal durability_changed(current: int, maximum: int)
signal ability_gained(ability_id: String)
signal consumable_added(item_name: String)
signal consumable_used(item_name: String)

var max_hp: int = GameConstants.PLAYER_MAX_HP
var hp: int = max_hp
var max_stamina: float = GameConstants.PLAYER_MAX_STAMINA
var stamina: float = max_stamina
var current_weapon: int = GameConstants.WeaponType.FISTS
var weapon_durability: int = -1
var weapon_max_durability: int = -1
var is_invincible: bool = false
var _invincibility_timer: float = 0.0
var _last_damage_time: float = 0.0
var _regen_timer: float = 0.0
const REGEN_COOLDOWN: float = 5.0
const REGEN_INTERVAL: float = 10.0

# Ability buffs (permanent once collected)
var abilities: Dictionary = {
	"boxing_gloves": false,
	"running_shoes": false,
	"high_jump_shoes": false,
	"flashlight": false,
	"walkie_talkie": false,
	"backpack_upgrade": false,
}

# Consumable inventory
var consumables: Array[Dictionary] = []
const MAX_CONSUMABLES: int = 3

func _process(delta: float) -> void:
	# Stamina regen
	if stamina < max_stamina:
		stamina = minf(stamina + GameConstants.PLAYER_STAMINA_REGEN * delta, max_stamina)
		stamina_changed.emit(stamina, max_stamina)

	# HP regen out of combat
	_last_damage_time += delta
	if _last_damage_time >= REGEN_COOLDOWN and hp < max_hp and hp > 0:
		_regen_timer += delta
		if _regen_timer >= REGEN_INTERVAL:
			hp = mini(hp + 1, max_hp)
			_regen_timer = 0.0
			AudioManager.play_heal()
			hp_changed.emit(hp, max_hp)

	# Invincibility timer
	if is_invincible:
		_invincibility_timer -= delta
		if _invincibility_timer <= 0.0:
			is_invincible = false

func set_invincible(duration: float) -> void:
	is_invincible = true
	_invincibility_timer = duration

func take_damage(amount: int) -> void:
	if is_invincible or hp <= 0:
		return
	_last_damage_time = 0.0
	_regen_timer = 0.0
	hp = maxi(hp - amount, 0)
	hp_changed.emit(hp, max_hp)
	damage_taken.emit(amount)
	if hp <= 0:
		player_died.emit()
	else:
		set_invincible(GameConstants.PLAYER_INVINCIBILITY_TIME)

func heal(amount: int) -> void:
	hp = mini(hp + amount, max_hp)
	hp_changed.emit(hp, max_hp)

func use_stamina(amount: float) -> bool:
	if stamina >= amount:
		stamina -= amount
		stamina_changed.emit(stamina, max_stamina)
		return true
	return false

func has_stamina(amount: float) -> bool:
	return stamina >= amount

func equip_weapon(weapon_type: int) -> void:
	current_weapon = weapon_type
	var data: Dictionary = get_weapon_data()
	weapon_durability = int(data.get("durability", -1))
	weapon_max_durability = weapon_durability
	AudioManager.play_weapon_equip()
	weapon_changed.emit(weapon_type)
	durability_changed.emit(weapon_durability, weapon_max_durability)

func use_weapon_durability() -> bool:
	if weapon_durability < 0:
		return true  # Infinite durability
	weapon_durability -= 1
	durability_changed.emit(weapon_durability, weapon_max_durability)
	if weapon_durability <= 0:
		AudioManager.play_weapon_break()
		weapon_broke.emit()
		equip_weapon(GameConstants.WeaponType.FISTS)
		return false
	return true

func get_weapon_data() -> Dictionary:
	return GameConstants.WEAPONS.get(current_weapon, GameConstants.WEAPONS[GameConstants.WeaponType.FISTS])

func gain_ability(ability_id: String) -> void:
	if ability_id in abilities:
		abilities[ability_id] = true
		ability_gained.emit(ability_id)

func has_ability(ability_id: String) -> bool:
	return abilities.get(ability_id, false)

func add_consumable(item_id: String, item_name: String, heal_amount: int) -> bool:
	var max_slots: int = MAX_CONSUMABLES + (2 if abilities["backpack_upgrade"] else 0)
	if consumables.size() >= max_slots:
		return false
	consumables.append({"id": item_id, "name": item_name, "heal": heal_amount})
	consumable_added.emit(item_name)
	return true

func use_consumable(index: int) -> void:
	if index < 0 or index >= consumables.size():
		return
	var item: Dictionary = consumables[index]
	heal(item["heal"])
	consumable_used.emit(item["name"])
	consumables.remove_at(index)

func reset() -> void:
	hp = max_hp
	stamina = max_stamina
	current_weapon = GameConstants.WeaponType.FISTS
	weapon_durability = -1
	weapon_max_durability = -1
	is_invincible = false
	hp_changed.emit(hp, max_hp)
	stamina_changed.emit(stamina, max_stamina)
	weapon_changed.emit(current_weapon)
