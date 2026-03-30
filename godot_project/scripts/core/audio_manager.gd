extends Node

var _sfx_pool: Array[AudioStreamPlayer] = []
var _ambient_player: AudioStreamPlayer
var _music_player: AudioStreamPlayer
const POOL_SIZE: int = 8
const SAMPLE_RATE: int = 22050

# Pre-cached sounds
var _footstep_walk: AudioStreamWAV
var _footstep_sprint: AudioStreamWAV
var _jump_sound: AudioStreamWAV
var _land_sound: AudioStreamWAV
var _heartbeat_sound: AudioStreamWAV
var _pickup_sound: AudioStreamWAV
var _equip_sound: AudioStreamWAV
var _ui_confirm_sound: AudioStreamWAV
var _zombie_hit_sound: AudioStreamWAV
var _door_open_sound: AudioStreamWAV
var _door_enter_sound: AudioStreamWAV
var _npc_speak_sound: AudioStreamWAV

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_audio_buses()

	for i in range(POOL_SIZE):
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_sfx_pool.append(p)

	_ambient_player = AudioStreamPlayer.new()
	_ambient_player.bus = "Ambient"
	add_child(_ambient_player)

	_music_player = AudioStreamPlayer.new()
	_music_player.bus = "Music"
	add_child(_music_player)

	_precache_sounds()

func _setup_audio_buses() -> void:
	if AudioServer.get_bus_index("SFX") == -1:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, "SFX")
		AudioServer.set_bus_send(AudioServer.get_bus_index("SFX"), "Master")
	if AudioServer.get_bus_index("Ambient") == -1:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, "Ambient")
		AudioServer.set_bus_send(AudioServer.get_bus_index("Ambient"), "Master")
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Ambient"), -6.0)
	if AudioServer.get_bus_index("Music") == -1:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, "Music")
		AudioServer.set_bus_send(AudioServer.get_bus_index("Music"), "Master")
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Music"), -3.0)

func _precache_sounds() -> void:
	_footstep_walk = _make_noise(0.05, 0.15)
	_footstep_sprint = _make_noise(0.05, 0.25)
	_jump_sound = _make_sweep(200.0, 400.0, 0.1, "sine", 0.4)
	_land_sound = _mix(_make_noise(0.08, 0.3), _make_tone(80.0, 0.05, "sine", 0.4))
	_heartbeat_sound = _make_heartbeat()
	_pickup_sound = _make_chime()
	_equip_sound = _mix(_make_tone(800.0, 0.08, "sine", 0.3), _make_tone(1200.0, 0.08, "sine", 0.2))
	_ui_confirm_sound = _make_tone(800.0, 0.05, "sine", 0.3)
	_zombie_hit_sound = _mix(_make_noise(0.08, 0.3), _make_tone(100.0, 0.05, "sine", 0.3))
	_door_open_sound = _make_sweep(100.0, 200.0, 0.2, "sawtooth", 0.3)
	_door_enter_sound = _make_noise(0.3, 0.2)
	_npc_speak_sound = _make_tone(500.0, 0.05, "sine", 0.2)

func _get_free_player() -> AudioStreamPlayer:
	for p in _sfx_pool:
		if not p.playing:
			return p
	return _sfx_pool[0]

# === HELPERS ===

func _make_tone(freq: float, duration: float, wave: String = "sine", volume: float = 0.5) -> AudioStreamWAV:
	var samples: int = int(duration * SAMPLE_RATE)
	var data: PackedByteArray = PackedByteArray()
	data.resize(samples * 2)
	for i in range(samples):
		var t: float = float(i) / SAMPLE_RATE
		var envelope: float = 1.0 - (t / duration)
		var sample_val: float = 0.0
		match wave:
			"sine":
				sample_val = sin(TAU * freq * t)
			"square":
				sample_val = 1.0 if fmod(t * freq, 1.0) < 0.5 else -1.0
			"sawtooth":
				sample_val = 2.0 * fmod(t * freq, 1.0) - 1.0
		sample_val *= envelope * volume
		var s: int = clampi(int(sample_val * 32767), -32768, 32767)
		data[i * 2] = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	return stream

func _make_noise(duration: float, volume: float = 0.3) -> AudioStreamWAV:
	var samples: int = int(duration * SAMPLE_RATE)
	var data: PackedByteArray = PackedByteArray()
	data.resize(samples * 2)
	for i in range(samples):
		var t: float = float(i) / SAMPLE_RATE
		var envelope: float = 1.0 - (t / duration)
		var sample_val: float = randf_range(-1.0, 1.0) * envelope * volume
		var s: int = clampi(int(sample_val * 32767), -32768, 32767)
		data[i * 2] = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	return stream

func _make_sweep(freq_start: float, freq_end: float, duration: float, wave: String = "sine", volume: float = 0.5) -> AudioStreamWAV:
	var samples: int = int(duration * SAMPLE_RATE)
	var data: PackedByteArray = PackedByteArray()
	data.resize(samples * 2)
	var phase: float = 0.0
	for i in range(samples):
		var t: float = float(i) / SAMPLE_RATE
		var progress: float = t / duration
		var freq: float = lerpf(freq_start, freq_end, progress)
		var envelope: float = 1.0 - progress
		phase += freq / SAMPLE_RATE
		var sample_val: float = 0.0
		match wave:
			"sine":
				sample_val = sin(TAU * phase)
			"square":
				sample_val = 1.0 if fmod(phase, 1.0) < 0.5 else -1.0
			"sawtooth":
				sample_val = 2.0 * fmod(phase, 1.0) - 1.0
		sample_val *= envelope * volume
		var s: int = clampi(int(sample_val * 32767), -32768, 32767)
		data[i * 2] = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	return stream

func _mix(a: AudioStreamWAV, b: AudioStreamWAV) -> AudioStreamWAV:
	var len_a: int = a.data.size()
	var len_b: int = b.data.size()
	var max_len: int = maxi(len_a, len_b)
	var data: PackedByteArray = PackedByteArray()
	data.resize(max_len)
	for i in range(0, max_len, 2):
		var sa: int = 0
		var sb: int = 0
		if i + 1 < len_a:
			sa = a.data[i] | (a.data[i + 1] << 8)
			if sa > 32767:
				sa -= 65536
		if i + 1 < len_b:
			sb = b.data[i] | (b.data[i + 1] << 8)
			if sb > 32767:
				sb -= 65536
		var mixed: int = clampi(sa + sb, -32768, 32767)
		data[i] = mixed & 0xFF
		data[i + 1] = (mixed >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	return stream

func _make_heartbeat() -> AudioStreamWAV:
	var beat1: AudioStreamWAV = _make_tone(80.0, 0.08, "sine", 0.5)
	var gap_samples: int = int(0.1 * SAMPLE_RATE) * 2
	var beat2: AudioStreamWAV = _make_tone(80.0, 0.06, "sine", 0.4)
	var total_len: int = beat1.data.size() + gap_samples + beat2.data.size()
	var data: PackedByteArray = PackedByteArray()
	data.resize(total_len)
	data.fill(0)
	for i in range(beat1.data.size()):
		data[i] = beat1.data[i]
	var offset: int = beat1.data.size() + gap_samples
	for i in range(beat2.data.size()):
		data[offset + i] = beat2.data[i]
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	return stream

func _make_chime() -> AudioStreamWAV:
	var dur: float = 0.15
	var samples: int = int(dur * SAMPLE_RATE)
	var data: PackedByteArray = PackedByteArray()
	data.resize(samples * 2)
	for i in range(samples):
		var t: float = float(i) / SAMPLE_RATE
		var env: float = 1.0 - (t / dur)
		var val: float = sin(TAU * 600.0 * t) * 0.2
		if t > 0.03:
			val += sin(TAU * 900.0 * t) * 0.15
		if t > 0.06:
			val += sin(TAU * 1200.0 * t) * 0.1
		val *= env
		var s: int = clampi(int(val * 32767), -32768, 32767)
		data[i * 2] = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	return stream

func _play(stream: AudioStreamWAV, volume_db: float = 0.0) -> void:
	var p: AudioStreamPlayer = _get_free_player()
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = 1.0
	p.play()

# === PLAYER SOUNDS ===

func play_footstep(is_sprint: bool) -> void:
	var p: AudioStreamPlayer = _get_free_player()
	p.stream = _footstep_sprint if is_sprint else _footstep_walk
	p.pitch_scale = randf_range(0.8, 1.2)
	p.volume_db = -12.0 if is_sprint else -18.0
	p.play()

func play_jump() -> void:
	_play(_jump_sound, -6.0)

func play_land() -> void:
	_play(_land_sound, -8.0)

func play_dodge() -> void:
	_play(_make_noise(0.15, 0.25), -6.0)

func play_damage(amount: int) -> void:
	var vol: float = clampf(float(amount) / 50.0, 0.3, 1.0)
	_play(_mix(_make_tone(150.0, 0.1, "square", vol * 0.4), _make_noise(0.05, vol * 0.3)), -3.0)

func play_heal() -> void:
	_play(_make_sweep(400.0, 600.0, 0.2, "sine", 0.3), -6.0)

# === WEAPON SOUNDS ===

func play_weapon_swing(weapon_type: int) -> void:
	var stream: AudioStreamWAV
	match weapon_type:
		GameConstants.WeaponType.FISTS:
			stream = _make_sweep(400.0, 300.0, 0.1, "sine", 0.25)
		GameConstants.WeaponType.KITCHEN_KNIFE:
			stream = _make_sweep(350.0, 250.0, 0.1, "sine", 0.25)
		GameConstants.WeaponType.BASEBALL_BAT, GameConstants.WeaponType.PIPE, GameConstants.WeaponType.RULER:
			stream = _make_sweep(250.0, 150.0, 0.15, "sine", 0.3)
		GameConstants.WeaponType.FIRE_AXE:
			stream = _make_sweep(150.0, 80.0, 0.2, "sine", 0.4)
		GameConstants.WeaponType.FIRE_EXTINGUISHER:
			stream = _make_noise(0.3, 0.35)
		GameConstants.WeaponType.PISTOL:
			stream = _mix(_make_tone(800.0, 0.02, "square", 0.5), _make_noise(0.1, 0.4))
		GameConstants.WeaponType.SHOTGUN:
			stream = _mix(_make_tone(200.0, 0.03, "square", 0.6), _make_noise(0.2, 0.5))
		_:
			stream = _make_sweep(300.0, 200.0, 0.12, "sine", 0.3)
	_play(stream, -3.0)

func play_weapon_hit(damage: int) -> void:
	var vol: float = clampf(float(damage) / 40.0, 0.2, 0.6)
	var dur: float = clampf(float(damage) / 100.0 + 0.05, 0.05, 0.15)
	_play(_mix(_make_noise(dur, vol), _make_tone(80.0, dur * 0.8, "sine", vol * 0.5)), -3.0)

func play_weapon_break() -> void:
	_play(_make_sweep(400.0, 100.0, 0.3, "sawtooth", 0.4), -3.0)

func play_weapon_equip() -> void:
	_play(_equip_sound, -6.0)

# === ZOMBIE SOUNDS ===

func play_zombie_groan(zombie_type_val: int) -> void:
	var freq: float = 60.0
	var dur: float = 0.5
	match zombie_type_val:
		GameConstants.ZombieType.SHAMBLER:
			freq = 60.0; dur = 0.5
		GameConstants.ZombieType.RUNNER:
			freq = 120.0; dur = 0.2
		GameConstants.ZombieType.STALKER:
			freq = 90.0; dur = 0.4
		GameConstants.ZombieType.BRUTE:
			freq = 40.0; dur = 0.6
	_play(_make_tone(freq, dur, "sawtooth", 0.2), -10.0)

func play_zombie_attack(zombie_type_val: int) -> void:
	var vol: float = 0.3 if zombie_type_val == GameConstants.ZombieType.BRUTE else 0.2
	_play(_mix(_make_noise(0.1, vol), _make_sweep(200.0, 120.0, 0.1, "sine", vol)), -6.0)

func play_zombie_hit() -> void:
	_play(_zombie_hit_sound, -6.0)

func play_zombie_death() -> void:
	_play(_make_sweep(80.0, 40.0, 0.4, "sawtooth", 0.3), -6.0)

func play_zombie_stunned() -> void:
	var samples: int = int(0.3 * SAMPLE_RATE)
	var data: PackedByteArray = PackedByteArray()
	data.resize(samples * 2)
	for i in range(samples):
		var t: float = float(i) / SAMPLE_RATE
		var env: float = 1.0 - (t / 0.3)
		var freq: float = 300.0 + sin(TAU * 8.0 * t) * 50.0
		var val: float = sin(TAU * freq * t) * env * 0.25
		var s: int = clampi(int(val * 32767), -32768, 32767)
		data[i * 2] = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	_play(stream, -8.0)

# === ENVIRONMENT SOUNDS ===

func play_door_open() -> void:
	_play(_door_open_sound, -6.0)

func play_door_enter() -> void:
	_play(_door_enter_sound, -6.0)

func play_stair_transition(going_up: bool) -> void:
	if going_up:
		_play(_make_sweep(200.0, 400.0, 0.3, "sine", 0.3), -6.0)
	else:
		_play(_make_sweep(400.0, 200.0, 0.3, "sine", 0.3), -6.0)

func play_pickup() -> void:
	_play(_pickup_sound, -3.0)

# === NPC SOUNDS ===

func play_npc_speak() -> void:
	_play(_npc_speak_sound, -10.0)

func play_npc_infected() -> void:
	_play(_make_sweep(400.0, 100.0, 0.5, "square", 0.3), -3.0)

# === GAME STATE SOUNDS ===

func play_game_over() -> void:
	_play(_make_sweep(400.0, 100.0, 0.9, "square", 0.4), 0.0)

func play_victory() -> void:
	_play(_make_sweep(300.0, 600.0, 0.6, "sine", 0.4), 0.0)

func play_escalation_warning() -> void:
	var samples: int = int(0.6 * SAMPLE_RATE)
	var data: PackedByteArray = PackedByteArray()
	data.resize(samples * 2)
	for i in range(samples):
		var t: float = float(i) / SAMPLE_RATE
		var pulse: int = int(t / 0.1)
		var freq: float = 600.0 if pulse % 2 == 0 else 400.0
		var env: float = 0.0 if pulse >= 6 else 1.0 - fmod(t, 0.1) / 0.1
		var val: float = (1.0 if fmod(t * freq, 1.0) < 0.5 else -1.0) * env * 0.3
		var s: int = clampi(int(val * 32767), -32768, 32767)
		data[i * 2] = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	_play(stream, -3.0)

func play_ui_confirm() -> void:
	_play(_ui_confirm_sound, -10.0)

# === AMBIENT ===

func start_ambient() -> void:
	if _ambient_player.playing:
		return
	var dur: float = 4.0
	var samples: int = int(dur * SAMPLE_RATE)
	var data: PackedByteArray = PackedByteArray()
	data.resize(samples * 2)
	for i in range(samples):
		var t: float = float(i) / SAMPLE_RATE
		var val: float = sin(TAU * 50.0 * t) * 0.15
		val += sin(TAU * 75.0 * t) * 0.08
		val *= 0.7 + sin(TAU * 0.25 * t) * 0.3
		var s: int = clampi(int(val * 32767), -32768, 32767)
		data[i * 2] = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = samples * 2
	stream.data = data
	_ambient_player.volume_db = 0.0
	_ambient_player.stream = stream
	_ambient_player.play()

func stop_ambient() -> void:
	if _ambient_player.playing:
		var tw: Tween = create_tween()
		tw.tween_property(_ambient_player, "volume_db", -40.0, 1.0)
		tw.tween_callback(_ambient_player.stop)

func play_heartbeat() -> void:
	_play(_heartbeat_sound, -3.0)

# === MENU MUSIC ===

func play_menu_music() -> void:
	if _music_player.playing:
		return
	var stream: AudioStreamWAV = _generate_menu_music()
	_music_player.volume_db = 0.0
	_music_player.stream = stream
	_music_player.play()

func stop_menu_music() -> void:
	if _music_player.playing:
		var tw: Tween = create_tween()
		tw.tween_property(_music_player, "volume_db", -40.0, 0.5)
		tw.tween_callback(_music_player.stop)

func _generate_menu_music() -> AudioStreamWAV:
	# 8-bar loop at 110 BPM, A minor — eerie retro chiptune
	var bpm: float = 110.0
	var beat_dur: float = 60.0 / bpm
	var bar_dur: float = beat_dur * 4.0
	var total_dur: float = bar_dur * 8.0
	var total_samples: int = int(total_dur * SAMPLE_RATE)
	var data: PackedByteArray = PackedByteArray()
	data.resize(total_samples * 2)
	data.fill(0)

	# Note frequencies (A minor scale + chromatic)
	var A2: float = 110.0
	var C3: float = 130.81
	var D3: float = 146.83
	var E3: float = 164.81
	var F3: float = 174.61
	var G3: float = 196.0
	var A3: float = 220.0
	var B3: float = 246.94
	var C4: float = 261.63
	var D4: float = 293.66
	var E4: float = 329.63
	var F4: float = 349.23
	var G4: float = 392.0
	var A4: float = 440.0
	var Gs3: float = 207.65  # G#3 for harmonic minor flavor

	# Bass line: square wave, 1 note per beat (8 bars × 4 beats = 32 notes)
	var bass_notes: Array[float] = [
		A2, A2, C3, C3,  E3, E3, D3, D3,    # bar 1-2
		F3, F3, E3, E3,  D3, D3, C3, C3,    # bar 3-4
		A2, A2, C3, C3,  E3, E3, G3, Gs3,   # bar 5-6 (G# tension)
		F3, F3, E3, E3,  D3, D3, E3, A2,    # bar 7-8 (resolve)
	]

	# Melody: sawtooth arpeggios, 2 notes per beat (16th-ish feel)
	var melody_notes: Array[float] = [
		A3, C4, E4, C4,  A3, E4, D4, C4,    # bar 1-2: Am arpeggio
		F4, D4, A3, D4,  E4, C4, A3, C4,    # bar 3-4: Dm → Am
		A3, C4, E4, G4,  A4, G4, E4, C4,    # bar 5-6: ascending run
		F4, E4, D4, C4,  B3, A3, Gs3, A3,   # bar 7-8: descending with G# resolve
	]

	var half_beat: float = beat_dur / 2.0

	for i in range(total_samples):
		var t: float = float(i) / SAMPLE_RATE
		var val: float = 0.0

		# === Bass (square wave) ===
		var bass_idx: int = mini(int(t / beat_dur), bass_notes.size() - 1)
		var bass_t: float = fmod(t, beat_dur)
		var bass_env: float = 1.0 if bass_t < beat_dur * 0.8 else (1.0 - (bass_t - beat_dur * 0.8) / (beat_dur * 0.2))
		var bass_freq: float = bass_notes[bass_idx]
		var bass_val: float = 1.0 if fmod(t * bass_freq, 1.0) < 0.5 else -1.0
		val += bass_val * bass_env * 0.12

		# === Melody (sawtooth, 2 notes per beat) ===
		var mel_idx: int = mini(int(t / half_beat), melody_notes.size() - 1)
		var mel_t: float = fmod(t, half_beat)
		var mel_env: float = maxf(1.0 - mel_t / (half_beat * 0.9), 0.0)
		mel_env *= mel_env  # sharper decay for retro feel
		var mel_freq: float = melody_notes[mel_idx]
		var mel_val: float = 2.0 * fmod(t * mel_freq, 1.0) - 1.0
		val += mel_val * mel_env * 0.1

		# === Hi-hat (noise on every half beat) ===
		var hat_t: float = fmod(t, half_beat)
		if hat_t < 0.02:
			var hat_env: float = 1.0 - hat_t / 0.02
			val += randf_range(-1.0, 1.0) * hat_env * 0.06

		# === Kick drum (sine thud on beats 1 and 3) ===
		var beat_pos: float = fmod(t, bar_dur)
		var kick_times: Array[float] = [0.0, beat_dur * 2.0]
		for kt in kick_times:
			var kick_t: float = beat_pos - kt
			if kick_t >= 0.0 and kick_t < 0.08:
				var kick_env: float = 1.0 - kick_t / 0.08
				var kick_freq: float = lerpf(150.0, 50.0, kick_t / 0.08)
				val += sin(TAU * kick_freq * kick_t) * kick_env * 0.15

		# Master soft clip
		val = clampf(val, -0.4, 0.4)

		var s: int = clampi(int(val * 32767), -32768, 32767)
		data[i * 2] = s & 0xFF
		data[i * 2 + 1] = (s >> 8) & 0xFF

	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = total_samples * 2
	stream.data = data
	return stream
