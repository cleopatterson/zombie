extends Node2D

# Sensor-light fog of war for rooms.
# Each room is covered by a near-opaque black ColorRect that fades away
# when the player enters and returns when they leave.
# Hallways are always fully lit. White room-name labels sit on the fog
# so players can identify dark rooms from the hallway.

const FOG_ALPHA: float = 0.93
const FADE_DURATION: float = 0.4

# Hallway X boundaries — rooms live outside this range
const HALLWAY_LEFT_X: float = 0.0
const HALLWAY_RIGHT_X: float = 2560.0

# Floor Y midpoints used to determine which floor the player is on
const FLOOR_TOP_MID_Y: float = 736.0   # midpoint of top(536) and mid(936)
const FLOOR_MID_GND_Y: float = 1136.0  # midpoint of mid(936) and ground(1336)

const ROOM_NAMES: Dictionary = {
	"top_left": "Library",
	"top_right": "Computer Lab",
	"mid_left": "Classroom A",
	"mid_right": "Locker Room",
	"gnd_left": "Science Lab",
	"gnd_right": "Gym",
}

# Room fog ColorRects and labels, keyed by room id
var _fog_rects: Dictionary = {}
var _fog_labels: Dictionary = {}
var _tweens: Dictionary = {}
var _active_room: String = ""
var _player: CharacterBody2D = null

func _ready() -> void:
	z_index = 1
	_create_fog_overlays()
	# Wait one frame so the scene is fully loaded before finding the player
	await get_tree().process_frame
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		_player = players[0] as CharacterBody2D
	# Reveal starting room immediately (no tween — player is already there)
	var start_room: String = _get_player_room()
	if start_room != "":
		_fog_rects[start_room].color.a = 0.0
		_fog_labels[start_room].modulate.a = 0.0
		_active_room = start_room

func _create_fog_overlays() -> void:
	# Each entry: [room_id, top_left_position, size]
	var rooms: Array = [
		["top_left",  Vector2(-960.0, 176.0),  Vector2(960.0, 400.0)],
		["top_right", Vector2(2560.0, 176.0),  Vector2(960.0, 400.0)],
		["mid_left",  Vector2(-960.0, 576.0),  Vector2(960.0, 400.0)],
		["mid_right", Vector2(2560.0, 576.0),  Vector2(960.0, 400.0)],
		["gnd_left",  Vector2(-960.0, 976.0),  Vector2(960.0, 400.0)],
		["gnd_right", Vector2(2560.0, 976.0),  Vector2(960.0, 400.0)],
	]
	for entry: Array in rooms:
		var room_id: String = entry[0]
		var pos: Vector2 = entry[1]
		var sz: Vector2 = entry[2]

		# Dark fog overlay
		var rect: ColorRect = ColorRect.new()
		rect.position = pos
		rect.size = sz
		rect.color = Color(0.0, 0.0, 0.0, FOG_ALPHA)
		add_child(rect)
		_fog_rects[room_id] = rect

		# Room name label with dark badge background — centered in room fog
		var label_panel: PanelContainer = PanelContainer.new()
		var lp_style: StyleBoxFlat = StyleBoxFlat.new()
		lp_style.bg_color = Color(0.0, 0.0, 0.0, 0.5)
		lp_style.set_corner_radius_all(4)
		lp_style.content_margin_left = 8.0
		lp_style.content_margin_right = 8.0
		lp_style.content_margin_top = 2.0
		lp_style.content_margin_bottom = 2.0
		label_panel.add_theme_stylebox_override("panel", lp_style)
		label_panel.position = Vector2(sz.x * 0.5 - 60.0, sz.y * 0.5 - 12.0)
		label_panel.size = Vector2(120.0, 24.0)
		# Label panel must not inherit the fog rect's color alpha
		label_panel.self_modulate = Color(1.0, 1.0, 1.0, 1.0)
		rect.add_child(label_panel)

		var label: Label = Label.new()
		label.text = ROOM_NAMES.get(room_id, "")
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", 11)
		label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.9))
		label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		label_panel.add_child(label)
		_fog_labels[room_id] = label_panel

func _process(_delta: float) -> void:
	if _player == null:
		return
	var room: String = _get_player_room()
	if room == _active_room:
		return
	_switch_to_room(room)

func _get_player_room() -> String:
	if _player == null:
		return ""
	var px: float = _player.global_position.x
	var py: float = _player.global_position.y
	if px >= HALLWAY_LEFT_X and px <= HALLWAY_RIGHT_X:
		return ""  # in hallway — no room active
	var floor_key: String
	if py < FLOOR_TOP_MID_Y:
		floor_key = "top"
	elif py < FLOOR_MID_GND_Y:
		floor_key = "mid"
	else:
		floor_key = "gnd"
	var side: String = "left" if px < HALLWAY_LEFT_X else "right"
	return floor_key + "_" + side

func _switch_to_room(new_room: String) -> void:
	if _active_room != "" and _fog_rects.has(_active_room):
		_fade_fog(_active_room, FOG_ALPHA)
	if new_room != "" and _fog_rects.has(new_room):
		_fade_fog(new_room, 0.0)
	_active_room = new_room

func _fade_fog(room_id: String, target_alpha: float) -> void:
	if _tweens.has(room_id) and _tweens[room_id] != null:
		_tweens[room_id].kill()
	var rect: ColorRect = _fog_rects[room_id]
	var label_panel: PanelContainer = _fog_labels[room_id] as PanelContainer
	# Label panel fades inversely — visible on dark fog, hidden when room is lit
	var label_target: float = 0.0 if target_alpha < 0.5 else 1.0
	var tween: Tween = create_tween()
	tween.set_parallel(true)
	tween.tween_property(rect, "color:a", target_alpha, FADE_DURATION)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tween.tween_property(label_panel, "modulate:a", label_target, FADE_DURATION)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	_tweens[room_id] = tween
