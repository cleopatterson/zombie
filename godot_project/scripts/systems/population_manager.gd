extends Node

signal zombie_count_changed(count: int)
signal npc_count_changed(count: int)

var zombie_count: int = 0
var npc_count: int = 0
var infection_count: int = 0
var initial_npc_count: int = 0

func get_cap() -> int:
	return 25

func can_spawn() -> bool:
	return zombie_count < get_cap()

func register_zombie() -> void:
	zombie_count += 1
	zombie_count_changed.emit(zombie_count)

func unregister_zombie() -> void:
	zombie_count = maxi(zombie_count - 1, 0)
	zombie_count_changed.emit(zombie_count)

func register_npc() -> void:
	npc_count += 1
	initial_npc_count += 1
	npc_count_changed.emit(npc_count)

func unregister_npc() -> void:
	npc_count = maxi(npc_count - 1, 0)
	npc_count_changed.emit(npc_count)

func record_infection() -> void:
	infection_count += 1

func reset() -> void:
	zombie_count = 0
	npc_count = 0
	infection_count = 0
	initial_npc_count = 0
	zombie_count_changed.emit(zombie_count)
	npc_count_changed.emit(npc_count)
