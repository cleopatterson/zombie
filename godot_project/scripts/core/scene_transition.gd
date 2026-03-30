extends CanvasLayer

signal transition_finished

@onready var color_rect: ColorRect = ColorRect.new()
var _tween: Tween
var _is_transitioning: bool = false

func _ready() -> void:
	layer = 100
	color_rect.color = Color(0, 0, 0, 0)
	color_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	color_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(color_rect)
	process_mode = Node.PROCESS_MODE_ALWAYS

func transition_to(scene_path: String, duration: float = 0.5) -> void:
	if _is_transitioning:
		push_warning("[SceneTransition] Transition already in progress, ignoring: %s" % scene_path)
		return
	_is_transitioning = true

	# Fade out
	if _tween:
		_tween.kill()
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.tween_property(color_rect, "color:a", 1.0, duration / 2.0)
	await _tween.finished

	# Change scene
	var err: Error = get_tree().change_scene_to_file(scene_path)
	if err != OK:
		push_error("[SceneTransition] Failed to change scene to '%s': error %d" % [scene_path, err])

	# Fade in
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.tween_property(color_rect, "color:a", 0.0, duration / 2.0)
	await _tween.finished

	_is_transitioning = false
	transition_finished.emit()
