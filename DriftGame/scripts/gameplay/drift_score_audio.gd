extends Node

const LIVE_SCORE = preload("res://DriftGame/assets/audio/effects/score/live_score.wav")
const SCORE_LOST = preload("res://DriftGame/assets/audio/effects/score/score_lost.wav")
const SCORE_BANKED = preload("res://DriftGame/assets/audio/effects/score/score_banked.wav")

const MIN_TICKS_PER_SECOND: float = 2.5
const MAX_TICKS_PER_SECOND: float = 9.0
const POINTS_PER_SECOND_FOR_MAX_TICKS: float = 400.0
const TICK_RATE_RESPONSE: float = 12.0

@export var enabled: bool = true:
	set(value):
		enabled = value
		if not enabled and is_node_ready():
			stop_sounds()
@export_range(-60.0, 0.0, 0.5, "suffix:dB") var overall_volume_db: float = 0.0
@export_range(-60.0, 0.0, 0.5, "suffix:dB") var live_score_volume_db: float = -23.0
@export_range(-60.0, 0.0, 0.5, "suffix:dB") var score_lost_volume_db: float = -15.0
@export_range(-60.0, 0.0, 0.5, "suffix:dB") var score_banked_volume_db: float = -13.0

var tick_player := AudioStreamPlayer.new()
var outcome_player := AudioStreamPlayer.new()
var tick_progress: float = 0.0
var smoothed_score_rate: float = 0.0
var pitch_random := RandomNumberGenerator.new()


func _ready() -> void:
	tick_player.stream = LIVE_SCORE
	add_child(tick_player)
	add_child(outcome_player)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED and is_node_ready():
		stop_sounds()


func update_live_score(points_gained: float, delta: float) -> void:
	if not enabled or not can_process() or points_gained <= 0.0 or delta <= 0.0:
		tick_progress = 0.0
		smoothed_score_rate = 0.0
		return

	var score_rate := minf(points_gained / delta, POINTS_PER_SECOND_FOR_MAX_TICKS)
	smoothed_score_rate = lerpf(smoothed_score_rate, score_rate, 1.0 - exp(-TICK_RATE_RESPONSE * delta))
	var tick_rate := lerpf(MIN_TICKS_PER_SECOND, MAX_TICKS_PER_SECOND, smoothed_score_rate / POINTS_PER_SECOND_FOR_MAX_TICKS)
	tick_progress += tick_rate * delta
	if tick_progress >= 1.0:
		# Discard excess progress so a slow frame can't play a burst of ticks.
		tick_progress = 0.0
		tick_player.volume_db = overall_volume_db + live_score_volume_db
		tick_player.pitch_scale = pitch_random.randf_range(0.94, 1.06)
		tick_player.play()


func play_score_lost() -> void:
	play_outcome(SCORE_LOST, score_lost_volume_db)


func play_score_banked() -> void:
	play_outcome(SCORE_BANKED, score_banked_volume_db)


func play_outcome(stream: AudioStream, volume_db: float) -> void:
	if not enabled or not can_process():
		return
	tick_player.stop()
	outcome_player.stream = stream
	outcome_player.volume_db = overall_volume_db + volume_db
	outcome_player.play()


func stop_sounds() -> void:
	tick_progress = 0.0
	smoothed_score_rate = 0.0
	tick_player.stop()
	outcome_player.stop()
