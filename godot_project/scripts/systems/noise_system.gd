extends Node

class NoiseEvent:
	var position: Vector2
	var radius: float
	var intensity: float
	var time_remaining: float

	func _init(pos: Vector2, rad: float, intens: float = 1.0, duration: float = 1.0) -> void:
		position = pos
		radius = rad
		intensity = intens
		time_remaining = duration

var _active_noises: Array[NoiseEvent] = []

func _process(delta: float) -> void:
	var i := _active_noises.size() - 1
	while i >= 0:
		_active_noises[i].time_remaining -= delta
		if _active_noises[i].time_remaining <= 0.0:
			_active_noises.remove_at(i)
		i -= 1

func make_noise(position: Vector2, radius: float, intensity: float = 1.0, duration: float = 1.0) -> void:
	var noise := NoiseEvent.new(position, radius, intensity, duration)
	_active_noises.append(noise)

func get_noises_near(position: Vector2, hearing_radius: float, max_count: int = 5) -> Array[NoiseEvent]:
	var results: Array[NoiseEvent] = []
	var intensities: Array[float] = []

	for noise in _active_noises:
		var dist := position.distance_to(noise.position)
		if dist <= hearing_radius + noise.radius:
			var effective: float = noise.intensity * (1.0 - dist / (hearing_radius + noise.radius))
			results.append(noise)
			intensities.append(effective)

	# Sort by effective intensity descending (simple insertion sort — small N)
	for i in range(1, results.size()):
		var j := i
		while j > 0 and intensities[j] > intensities[j - 1]:
			var tmp_n: NoiseEvent = results[j]
			results[j] = results[j - 1]
			results[j - 1] = tmp_n
			var tmp_f: float = intensities[j]
			intensities[j] = intensities[j - 1]
			intensities[j - 1] = tmp_f
			j -= 1

	if results.size() > max_count:
		results.resize(max_count)
	return results

func get_loudest_noise_near(position: Vector2, hearing_radius: float) -> NoiseEvent:
	var loudest: NoiseEvent = null
	var loudest_intensity := 0.0

	for noise in _active_noises:
		var dist := position.distance_to(noise.position)
		if dist <= hearing_radius + noise.radius:
			var effective_intensity := noise.intensity * (1.0 - dist / (hearing_radius + noise.radius))
			if effective_intensity > loudest_intensity:
				loudest_intensity = effective_intensity
				loudest = noise

	return loudest

func clear() -> void:
	_active_noises.clear()
