
extends Node

const EngineSoundSettings = preload(
	"res://DriftGame/scripts/car/engine_sound_settings.gd"
)

const TYRE_SKID_SOUND = preload(
	"res://DriftGame/assets/audio/effects/tyre_skid_1.wav"
)
const TYRE_WHEELSPIN_SOUND = preload(
	"res://DriftGame/assets/audio/effects/tyre_skid_2.wav"
)
const TYRE_GRASS_SOUND = preload(
	"res://DriftGame/assets/audio/effects/tyre_skid_3.wav"
)

const EngineSoundProfile = preload("res://DriftGame/scripts/car/engine_sound_profile.gd")
const MIN_AUDIO_GAIN: float = 0.0001
const ENGINE_HEADROOM_GAIN: float = 0.83
const BLOW_OFF_MIN_BOOST: float = 0.30
const ENGINE_MIN_PITCH: float = 0.78
const ENGINE_MAX_PITCH: float = 1.28

class EngineBand:
	var rpm: float
	var gain: float = 0.0
	# All four players start together to keep the engine and exhaust layers in phase.
	var players: Array[AudioStreamPlayer] = []

@onready var car: CharacterBody3D = get_parent()
@onready var skid_marks: Node = get_node_or_null("../../SkidMarks")
@onready var camera_controller: Camera3D = get_node(
	"../../CameraPivot/Camera3D"
) as Camera3D

@export_category("Engine Audio")
@export_range(-60.0, 6.0, 0.1, "suffix:dB") var engine_volume_db: float = 4.0
@export_range(-60.0, 4.0, 0.1, "suffix:dB") var exhaust_volume_db: float = 2.0
@export_range(-60.0, 0.0, 0.1, "suffix:dB") var turbo_volume_db: float = -10.0
@export_range(-60.0, 0.0, 0.1, "suffix:dB") var blow_off_valve_volume_db: float = 0.0
@export_range(-60.0, 0.0, 0.1, "suffix:dB") var transmission_volume_db: float = 0.0
@export_range(-60.0, 0.0, 0.1, "suffix:dB") var overall_engine_audio_volume_db: float = 0.0
@export_range(-12.0, 8.0, 0.1, "suffix:dB") var idle_volume_db: float = 5.0
@export_range(-12.0, 8.0, 0.1, "suffix:dB") var off_throttle_volume_db: float = 3.0
@export_range(-60.0, 0.0, 0.1, "suffix:dB") var gear_change_hiss_volume_db: float = -8.0


@export_category("Tyre Audio")
## Tarmac skid volume.
@export var skid_volume: float = 0.055
@export var wheelspin_volume: float = 1.0
## Grass skid volume.
@export var grass_volume: float = 0.18
@export var skid_fade_speed: float = 5.0


@export_category("Drift Pitch")
@export var drift_min_pitch: float = 0.80
@export var drift_max_pitch: float = 1.20
@export var drift_pitch_max_speed: float = 30.0
@export var drift_pitch_response: float = 6.0


@export_category("Wheelspin Pitch")
@export var wheelspin_min_pitch: float = 0.85
@export var wheelspin_max_pitch: float = 1.15
@export var wheelspin_pitch_max_rpm: float = 7000.0
@export var wheelspin_pitch_response: float = 4.0


@export_category("Camera Volume")
# C1 - World Fixed / default
@export var world_fixed_volume: float = 0.8

# C2 - Car Locked
@export var car_locked_volume: float = 1.0

# C3 - Chase
@export var chase_volume: float = 1.8

# C4 - World Overview
@export var world_overview_volume: float = 1.8


var engine_config: EngineSoundProfile
var engine_bands: Array[EngineBand] = []
var turbo_player: AudioStreamPlayer
var blow_off_player: AudioStreamPlayer
var reverse_whine_player: AudioStreamPlayer
var shift_player: AudioStreamPlayer

var audio_rpm: float
var audio_load: float = 0.0
var off_throttle_trim_db: float = 0.0
var boost: float = 0.0
var blow_off_strength: float = 0.0
var blow_off_from_upshift: bool = false
var reverse_whine_gain: float = 0.0
var shift_load_scale: float = 1.0
var previous_throttle: float = 0.0
var active_gear: int = 0

var skid_player: AudioStreamPlayer
var wheelspin_player: AudioStreamPlayer
var grass_player: AudioStreamPlayer

func setup() -> void:
	engine_config = EngineSoundSettings.get_engine(car.selected_car)
	audio_rpm = car.display_rpm
	active_gear = car.current_gear
	setup_engine_audio()
	setup_tyre_audio()


func setup_engine_audio() -> void:
	for index in range(engine_config.rpms.size()):
		var band := EngineBand.new()
		band.rpm = engine_config.rpms[index]
		band.gain = 1.0 if index == 0 else 0.0
		band.players = [
			create_engine_player(engine_config.engine_on[index], true),
			create_engine_player(engine_config.engine_off[index], true),
			create_engine_player(engine_config.exhaust_on[index], true),
			create_engine_player(engine_config.exhaust_off[index], true)
		]
		engine_bands.append(band)

	turbo_player = create_engine_player(engine_config.turbo, true)
	blow_off_player = create_engine_player(engine_config.blow_off, false)
	reverse_whine_player = create_engine_player(engine_config.reverse_whine, true)
	shift_player = create_engine_player(engine_config.shift, false)


func create_engine_player(stream: AudioStreamWAV, start_loop: bool) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.stream = stream
	player.volume_db = linear_to_db(MIN_AUDIO_GAIN)
	add_child(player)
	if start_loop:
		player.play()
	return player


func setup_tyre_audio() -> void:
	skid_player = create_tyre_audio_player(TYRE_SKID_SOUND)
	wheelspin_player = create_tyre_audio_player(TYRE_WHEELSPIN_SOUND)
	grass_player = create_tyre_audio_player(TYRE_GRASS_SOUND)


func create_tyre_audio_player(stream: AudioStream) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	add_child(player)

	player.stream = stream
	player.volume_db = -80.0
	player.pitch_scale = 1.0
	player.play()

	return player


func _process(delta: float) -> void:
	if engine_bands.is_empty():
		return

	var camera_volume: float = get_camera_volume()

	update_engine_audio(delta, camera_volume)
	update_tyre_audio(delta, camera_volume)


# --------------------------------------------------
# ENGINE AUDIO
# --------------------------------------------------

func update_engine_audio(delta: float, camera_volume: float) -> void:
	var gear: int = car.current_gear
	var reversing := gear == -1
	var throttle := Input.get_action_strength("brake" if reversing else "accelerate")
	var reverse_speed: float = 0.0
	var rpm_target: float = car.display_rpm
	if reversing:
		reverse_speed = maxf(-car.get_horizontal_velocity().dot(car.get_forward()), 0.0)
		var speed_ratio := clampf(reverse_speed / car.max_reverse_speed, 0.0, 1.0)
		var rpm_span: float = car.max_rpm - car.idle_rpm
		rpm_target = car.idle_rpm + rpm_span * (0.28 * speed_ratio + 0.075 * throttle)

	audio_rpm = lerpf(audio_rpm, rpm_target, 1.0 - exp(-23.0 * delta))
	var rpm_ratio := clampf(inverse_lerp(car.idle_rpm, car.max_rpm, audio_rpm), 0.0, 1.0)
	# Leave room for tyre peaks and resampling at the loudest camera setting.
	var engine_gain := camera_volume * db_to_linear(overall_engine_audio_volume_db) * ENGINE_HEADROOM_GAIN
	var transmission_gain := engine_gain * db_to_linear(transmission_volume_db)
	var shifted := gear != active_gear and gear != 0 and active_gear != 0
	var upshifted := active_gear > 0 and gear > active_gear
	if shifted:
		shift_load_scale = 0.15
		shift_player.volume_db = linear_to_db(maxf(transmission_gain, MIN_AUDIO_GAIN))
		shift_player.play()
	active_gear = gear

	var load_target := throttle * shift_load_scale
	if car.ground_contact == car.GroundContact.AIRBORNE:
		load_target *= 0.7
	var load_weight := 1.0 - exp(-15.0 * delta)
	audio_load = lerpf(audio_load, load_target, load_weight)
	shift_load_scale = lerpf(shift_load_scale, 1.0, 1.0 - exp(-9.0 * delta))

	# Use pedal input so the brief load dip on an upshift does not boost the off-throttle layers.
	var released := 1.0 - smoothstep(0.0, 0.12, throttle)
	var rpm_near_idle := 1.0 - smoothstep(car.idle_rpm + 75.0, car.idle_rpm + 550.0, audio_rpm)
	var speed: float = car.get_horizontal_velocity().length()
	var near_standstill := 1.0 - smoothstep(0.15, 1.25, speed)
	var target_trim := lerpf(off_throttle_volume_db, idle_volume_db, rpm_near_idle * near_standstill)
	off_throttle_trim_db = lerpf(off_throttle_trim_db, target_trim * released, load_weight)

	update_rpm_bands(
		delta,
		engine_gain * db_to_linear(engine_volume_db),
		engine_gain * db_to_linear(exhaust_volume_db)
	)

	update_turbo(delta, engine_gain, throttle, rpm_ratio, reversing, upshifted)
	var whine_target := smoothstep(0.10, 1.50, reverse_speed)
	reverse_whine_gain = lerpf(reverse_whine_gain, whine_target, load_weight)
	reverse_whine_player.pitch_scale = (104.0 + 56.0 * reverse_speed) / (104.0 + 56.0 * 3.2)
	reverse_whine_player.volume_db = linear_to_db(
		maxf(transmission_gain * reverse_whine_gain, MIN_AUDIO_GAIN)
	)
	shift_player.volume_db = linear_to_db(maxf(transmission_gain, MIN_AUDIO_GAIN))


func update_rpm_bands(delta: float, engine_gain: float, exhaust_gain: float) -> void:
	var upper := 0
	while upper < engine_bands.size() - 1 and audio_rpm > engine_bands[upper].rpm:
		upper += 1
	var lower := maxi(0, upper - 1)
	var blend: float = 0.0
	if upper != lower:
		var lower_rpm := engine_bands[lower].rpm
		var upper_rpm := engine_bands[upper].rpm
		# Crossfade where both recordings can reach the same pitch within their limits.
		var blend_start := maxf(lower_rpm, upper_rpm * ENGINE_MIN_PITCH)
		var blend_end := minf(upper_rpm, lower_rpm * ENGINE_MAX_PITCH)
		if blend_end <= blend_start:
			blend_start = lower_rpm
			blend_end = upper_rpm
		blend = clampf(
			inverse_lerp(blend_start, blend_end, audio_rpm),
			0.0,
			1.0
		)

	var fade_weight := 1.0 - exp(-27.0 * delta)
	var off_throttle_trim := db_to_linear(off_throttle_trim_db)
	for index in range(engine_bands.size()):
		var band := engine_bands[index]
		var band_gain: float = 0.0
		if index == lower:
			band_gain = 1.0 - blend
		elif index == upper:
			band_gain = blend
		band.gain = lerpf(band.gain, band_gain, fade_weight)

		var pitch := clampf(audio_rpm / band.rpm, ENGINE_MIN_PITCH, ENGINE_MAX_PITCH)
		for player in band.players:
			player.pitch_scale = pitch

		var on_gain := band.gain * audio_load
		var off_gain := band.gain * (1.0 - audio_load) * off_throttle_trim
		band.players[0].volume_db = linear_to_db(maxf(engine_gain * on_gain, MIN_AUDIO_GAIN))
		band.players[1].volume_db = linear_to_db(maxf(engine_gain * off_gain, MIN_AUDIO_GAIN))
		band.players[2].volume_db = linear_to_db(maxf(exhaust_gain * on_gain, MIN_AUDIO_GAIN))
		band.players[3].volume_db = linear_to_db(maxf(exhaust_gain * off_gain, MIN_AUDIO_GAIN))


func update_turbo(
	delta: float,
	engine_gain: float,
	throttle: float,
	rpm_ratio: float,
	reversing: bool,
	upshifted: bool
) -> void:
	var lifted := previous_throttle >= 0.34 and throttle < 0.34
	previous_throttle = throttle
	if not reversing and boost >= BLOW_OFF_MIN_BOOST and (lifted or upshifted):
		var can_retrigger := not blow_off_player.playing or blow_off_player.get_playback_position() > 0.38
		if can_retrigger:
			blow_off_strength = pow(boost, 0.7)
			blow_off_from_upshift = upshifted
			blow_off_player.volume_db = get_blow_off_gain_db(engine_gain)
			blow_off_player.play()
		boost *= 0.51

	var target_boost: float = 0.0
	if not reversing:
		target_boost = clampf((rpm_ratio - 0.19) * 1.6, 0.0, 1.0) * pow(audio_load, 1.5)
	var boost_time := 0.23 if target_boost > boost else 0.42
	boost = lerpf(boost, target_boost, 1.0 - exp(-delta / boost_time))
	turbo_player.pitch_scale = lerpf(0.8, 1.16, boost)
	turbo_player.volume_db = linear_to_db(
		maxf(engine_gain * db_to_linear(turbo_volume_db) * pow(boost, 1.4), MIN_AUDIO_GAIN)
	)
	blow_off_player.volume_db = get_blow_off_gain_db(engine_gain)


func get_blow_off_gain_db(engine_gain: float) -> float:
	var hiss_trim := gear_change_hiss_volume_db if blow_off_from_upshift else 0.0
	return linear_to_db(maxf(
		engine_gain * db_to_linear(blow_off_valve_volume_db + hiss_trim) * blow_off_strength,
		MIN_AUDIO_GAIN
	))


# --------------------------------------------------
# TYRE AUDIO
# --------------------------------------------------

func update_tyre_audio(
	delta: float,
	camera_volume: float
) -> void:
	if skid_player == null or wheelspin_player == null or grass_player == null:
		return

	var on_grass: bool = false

	if skid_marks != null:
		on_grass = skid_marks.is_on_grass(car.global_position)

	var drifting: bool = car.drive_state == car.DriveState.DRIFT
	var wheelspinning: bool = car.drive_state == car.DriveState.WHEELSPIN
	
	var handbrake_skidding: bool = (
		car.are_rear_wheels_locked()
		and car.get_horizontal_velocity().length() > 0.5
		and car.is_on_floor()
	)

	var skid_target: float = 0.0
	var wheelspin_target: float = 0.0
	var grass_target: float = 0.0

	if car.is_on_floor():
		if on_grass:
			if drifting or wheelspinning or handbrake_skidding:
				grass_target = grass_volume

		elif drifting or handbrake_skidding:
			skid_target = skid_volume

		elif wheelspinning:
			wheelspin_target = wheelspin_volume

	update_drift_pitch(delta)
	update_wheelspin_pitch(delta)

	update_tyre_player(
		skid_player,
		skid_target * camera_volume,
		delta
	)

	update_tyre_player(
		wheelspin_player,
		wheelspin_target * camera_volume,
		delta
	)

	update_tyre_player(
		grass_player,
		grass_target * camera_volume,
		delta
	)


func update_drift_pitch(delta: float) -> void:
	var max_speed: float = maxf(drift_pitch_max_speed, 0.01)

	var speed_ratio: float = clampf(
		car.get_horizontal_velocity().length() / max_speed,
		0.0,
		1.0
	)

	var target_pitch: float = lerpf(
		drift_min_pitch,
		drift_max_pitch,
		speed_ratio
	)

	skid_player.pitch_scale = lerpf(
		skid_player.pitch_scale,
		target_pitch,
		1.0 - exp(-drift_pitch_response * delta)
	)


func update_wheelspin_pitch(delta: float) -> void:
	var max_rpm: float = maxf(wheelspin_pitch_max_rpm, 1.0)

	var rpm_ratio: float = clampf(
		car.display_rpm / max_rpm,
		0.0,
		1.0
	)

	var target_pitch: float = lerpf(
		wheelspin_min_pitch,
		wheelspin_max_pitch,
		rpm_ratio
	)

	wheelspin_player.pitch_scale = move_toward(
		wheelspin_player.pitch_scale,
		target_pitch,
		wheelspin_pitch_response * delta
	)


func update_tyre_player(
	player: AudioStreamPlayer,
	target_volume: float,
	delta: float
) -> void:
	if target_volume > 0.0 and not player.playing:
		player.play()

	var current_volume: float = db_to_linear(player.volume_db)

	var new_volume: float = move_toward(
		current_volume,
		target_volume,
		skid_fade_speed * delta
	)

	player.volume_db = linear_to_db(
		maxf(new_volume, 0.0001)
	)


# --------------------------------------------------
# CAMERA VOLUME
# --------------------------------------------------

func get_camera_volume() -> float:
	match camera_controller.camera_mode:
		0:
			return world_fixed_volume
		1:
			return car_locked_volume
		2:
			return chase_volume
		3:
			return world_overview_volume
		_:
			return 1.0
