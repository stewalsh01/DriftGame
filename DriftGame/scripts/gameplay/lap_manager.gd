extends Node3D

@onready var lap_label: Label = $"../HUD/LapInfoPanel/LapInfoRow/LapSection/LapLabel"
@onready var lap_timer_label: Label = $"../HUD/LapInfoPanel/LapInfoRow/TimeSection/LapTimerLabel"

@onready var lap_drift_score_label: Label = $"../HUD/ScoreInfoPanel/ScoreInfoRow/CurrentScoreSection/CurrentScoreValue"
@onready var last_lap_score_label: Label = $"../HUD/ScoreInfoPanel/ScoreInfoRow/LastScoreSection/LastScoreValue"
@onready var best_lap_score_label: Label = $"../HUD/ScoreInfoPanel/ScoreInfoRow/BestScoreSection/BestScoreValue"

@onready var total_score_label: Label = $"../HUD/TotalScoreLabel"
@onready var drift_scoring = $"../DriftScoring"

@onready var trophy_container: HBoxContainer = $"../HUD/TrophyContainer"
@onready var bronze_trophy: VBoxContainer = $"../HUD/TrophyContainer/BronzeTrophy"
@onready var silver_trophy: VBoxContainer = $"../HUD/TrophyContainer/SilverTrophy"
@onready var gold_trophy: VBoxContainer = $"../HUD/TrophyContainer/GoldTrophy"
@onready var track_progress = $"../TrackProgress"

const TROPHY_LOCKED: Color = Color("#252525")
const TROPHY_BRONZE: Color = Color("#CD7F32")
const TROPHY_SILVER: Color = Color("#C0C0C0")
const TROPHY_GOLD: Color = Color("#FFD700")

var bronze_score: int = 0
var silver_score: int = 0
var gold_score: int = 0

var current_lap: int = 0
var lap_time: float = 0.0
var lap_running: bool = false
var lap_drift_score: int = 0
var best_lap_score: int = 0
var track_id: String = ""


func _on_car_crossed() -> void:
	if not lap_running:
		current_lap = 1
		lap_running = true

		reset_current_lap()
	else:
		# Reject incomplete laps and allow a fresh attempt.
		if not track_progress.is_lap_complete():
			print("Lap incomplete - restarting lap")

			drift_scoring.bank_current_drift()
			reset_current_lap(false)
			return

		drift_scoring.bank_current_drift()

		last_lap_score_label.text = "%d" % lap_drift_score

		if lap_drift_score > best_lap_score:
			best_lap_score = lap_drift_score
			best_lap_score_label.text = "%d" % best_lap_score

			SaveManager.update_best_lap_score(
				track_id,
				best_lap_score
			)

			update_trophies(true)

		current_lap += 1
		reset_current_lap()

	lap_label.text = "%d" % current_lap


func reset_current_lap(reset_scoring_progress: bool = true) -> void:
	lap_time = 0.0
	lap_drift_score = 0

	lap_drift_score_label.text = "0"
	lap_timer_label.text = "00:00.00"

	track_progress.start_lap(reset_scoring_progress)


func _physics_process(delta: float) -> void:
	if lap_running:
		lap_time += delta

	var minutes: int = int(lap_time) / 60
	var seconds: int = int(lap_time) % 60
	var hundredths: int = int((lap_time - floorf(lap_time)) * 100.0)

	lap_timer_label.text = "%02d:%02d.%02d" % [
		minutes,
		seconds,
		hundredths
	]


func _on_score_banked(points: int) -> void:
	if not lap_running:
		return

	lap_drift_score += points
	lap_drift_score_label.text = "%d" % lap_drift_score

	lap_drift_score_label.add_theme_color_override(
		"font_color", Color("#55ff66")
	)

	lap_drift_score_label.pivot_offset = (
		lap_drift_score_label.size / 2.0
	)

	var pop_tween: Tween = create_tween()
	pop_tween.tween_property(
		lap_drift_score_label, "scale", Vector2(1.2, 1.2), 0.12
	)
	pop_tween.tween_property(
		lap_drift_score_label, "scale", Vector2.ONE, 0.25
	)

	await get_tree().create_timer(1.5).timeout

	lap_drift_score_label.add_theme_color_override(
		"font_color", Color("#FFDA38")
	)


func initialize_track(id: String) -> void:
	track_id = id

	best_lap_score = SaveManager.get_best_lap_score(track_id)
	best_lap_score_label.text = "%d" % best_lap_score


func initialize_trophies(location: Node3D) -> void:
	bronze_score = location.bronze_score
	silver_score = location.silver_score
	gold_score = location.gold_score

	update_trophies()


func update_trophies(animate: bool = false) -> void:
	trophy_container.visible = (
		bronze_score > 0
		or silver_score > 0
		or gold_score > 0
	)

	update_trophy(bronze_trophy, bronze_score, TROPHY_BRONZE, animate)
	update_trophy(silver_trophy, silver_score, TROPHY_SILVER, animate)
	update_trophy(gold_trophy, gold_score, TROPHY_GOLD, animate)


func update_trophy(
	trophy: VBoxContainer,
	target: int,
	unlocked_color: Color,
	animate: bool = false
) -> void:
	trophy.visible = target > 0

	var trophy_icon: TextureRect = trophy.get_node("TrophyIcon")
	var target_label: Label = trophy.get_node("TargetLabel")

	target_label.text = str(target)

	var unlocked: bool = target > 0 and best_lap_score >= target
	var was_locked: bool = trophy_icon.modulate == TROPHY_LOCKED

	trophy_icon.modulate = unlocked_color if unlocked else TROPHY_LOCKED
	target_label.modulate = Color.WHITE

	if animate and unlocked and was_locked:
		animate_trophy_unlock(trophy_icon)


func animate_trophy_unlock(trophy_icon: TextureRect) -> void:
	trophy_icon.pivot_offset = trophy_icon.size / 2.0

	var original_color: Color = trophy_icon.modulate

	var tween: Tween = create_tween()

	tween.tween_property(
		trophy_icon, "scale", Vector2(1.4, 1.4), 0.2
	).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	tween.parallel().tween_property(
		trophy_icon, "modulate", Color.WHITE, 0.2
	)

	tween.tween_property(
		trophy_icon, "scale", Vector2.ONE, 0.4
	).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	tween.parallel().tween_property(
		trophy_icon, "modulate", original_color, 0.4
	)
