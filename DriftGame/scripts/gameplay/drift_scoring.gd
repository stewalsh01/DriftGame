extends Node

signal score_banked(points: int)

const COLOR_NORMAL: Color = Color("#FFFFFF")
const COLOR_DANGER: Color = Color("#FF9933")
const COLOR_COMBO_ACTIVE: Color = Color("#FFDA38")
const COLOR_SCORE_LOST: Color = Color("#FF6666")

@export var minimum_speed: float = 3.0
@export var minimum_drift_angle: float = 10.0
@export var points_per_second: float = 100.0

@onready var car: CharacterBody3D = $"../Car"
@onready var score_label: Label = $"../HUD/DriftScoreLabel"
@onready var combo_label: Label = $"../HUD/ComboLabel"
@onready var total_label: Label = $"../HUD/TotalScoreLabel"
@onready var banked_score_label: Label = $"../HUD/BankedScoreLabel"
@onready var skid_marks = $"../SkidMarks"
@onready var track_direction = $"../TrackDirection"
@onready var wrong_way_label: Label = $"../HUD/WrongWayLabel"
@onready var combo_progress_bar: ProgressBar = $"../HUD/ComboProgressBar"

var grass_area: Area3D = null
var current_drift_score: float = 0.0
var total_score: int = 0

@export var combo_window: float = 0.5
var combo_timer: float = 0.0
@export var minimum_combo_duration: float = 2.0
@export var combo_duration_increment: float = 0.5
var drift_duration: float = 0.0

var combo_multiplier: int = 1
var was_scoring: bool = false

var drift_invalidated: bool = false
var lost_score_timer: float = 0.0
var combo_pulse_time: float = 0.0

func _physics_process(delta: float) -> void:
	var speed: float = car.get_horizontal_velocity().length()
	var drift_angle: float = absf(
		car.get_drift_angle(car.get_horizontal_velocity())
	)

	var is_scoring: bool = (
		car.drive_state == car.DriveState.DRIFT
		and speed >= minimum_speed
		and drift_angle >= minimum_drift_angle
	)
	
	var on_grass: bool = skid_marks.is_on_grass(car.global_position)
	track_direction.update_direction(car, delta)

	var wrong_way: bool = track_direction.is_wrong_way()
	wrong_way_label.visible = wrong_way

	# Touching grass or driving the wrong way invalidates the current drift.
	if on_grass or wrong_way:
		if not drift_invalidated and current_drift_score > 0.0:
			score_label.text = "%d" % roundi(current_drift_score)
			score_label.add_theme_color_override("font_color", Color("#FF6666"))
			score_label.visible = true
			lost_score_timer = 1.0

		drift_invalidated = true
		current_drift_score = 0.0
		combo_multiplier = 1
		combo_timer = 0.0

	# Only allow scoring again after the car has returned to
	# asphalt AND the previous drift has ended.
	if not on_grass and not wrong_way and car.drive_state != car.DriveState.DRIFT:
		drift_invalidated = false

	if drift_invalidated:
		is_scoring = false

	if is_scoring:
		if current_drift_score == 0.0:
			score_label.pivot_offset = score_label.size / 2.0
			score_label.scale = Vector2.ONE

			var score_tween: Tween = create_tween()
			score_tween.tween_property(score_label, "scale", Vector2(1.2, 1.2), 0.12)
			score_tween.tween_property(score_label, "scale", Vector2.ONE, 0.25)
		# Increase the multiplier when a new drift links to the previous one.
		if not was_scoring and current_drift_score > 0.0 and drift_duration >= get_required_combo_duration():
			combo_multiplier += 1

			combo_label.pivot_offset = combo_label.size / 2.0

			var combo_tween: Tween = create_tween()
			combo_tween.tween_property(combo_label, "scale", Vector2(1.2, 1.2), 0.12)
			combo_tween.tween_property(combo_label, "scale", Vector2.ONE, 0.25)
		# A new drift continues the current combo.
		if not was_scoring:
			drift_duration = 0.0

		drift_duration += delta
		combo_timer = combo_window

		var angle_multiplier: float = clampf(
			drift_angle / 20.0,
			0.5,
			4.0
		)

		current_drift_score += (
			points_per_second
			* angle_multiplier
			* delta
		)

	elif current_drift_score > 0.0:
		# Give the player time to start another drift.
		combo_timer = maxf(combo_timer - delta, 0.0)

		if combo_timer <= 0.0:
			bank_current_drift()
			total_label.pivot_offset = Vector2(0, total_label.size.y)

			var pop_tween: Tween = create_tween()
			pop_tween.tween_property(total_label, "scale", Vector2(1.2, 1.2), 0.12)
			pop_tween.tween_property(total_label, "scale", Vector2.ONE, 0.25)

			current_drift_score = 0.0
			combo_multiplier = 1

			await get_tree().create_timer(1.5).timeout
			banked_score_label.visible = false
			total_label.remove_theme_color_override("font_color")
		
	if lost_score_timer > 0.0:
		lost_score_timer = maxf(lost_score_timer - delta, 0.0)

		score_label.visible = lost_score_timer > 0.0
		combo_label.visible = lost_score_timer > 0.0

		score_label.add_theme_color_override("font_color", COLOR_SCORE_LOST)
		combo_label.add_theme_color_override("font_color", COLOR_SCORE_LOST)

		combo_label.text = "SCORE LOST"

	else:
		var has_score: bool = current_drift_score > 0.0
		var display_color: Color = COLOR_NORMAL

		score_label.text = "%d" % roundi(current_drift_score)
		score_label.visible = has_score
		combo_label.visible = has_score

		if combo_multiplier >= 2:
			display_color = COLOR_COMBO_ACTIVE
			combo_label.text = "×%d COMBO" % combo_multiplier
		else:
			combo_label.text = "COMBO"

		score_label.add_theme_color_override("font_color", display_color)
		combo_label.add_theme_color_override("font_color", display_color)
		
	# Combo readiness indicator
	combo_progress_bar.visible = (
		current_drift_score > 0.0
		and lost_score_timer <= 0.0
		and not drift_invalidated
	)

	combo_progress_bar.value = clampf(
		drift_duration / maxf(get_required_combo_duration(), 0.001),
		0.0,
		1.0
	)

	if combo_progress_bar.value >= 1.0 and combo_progress_bar.visible:
		combo_pulse_time += delta

		var brightness: float = 1.0 + (
			sin(combo_pulse_time * 6.0) * 0.5 + 0.5
		) * 0.5

		combo_progress_bar.modulate = Color(
			brightness,
			brightness,
			brightness,
			1.0
		)
	else:
		combo_pulse_time = 0.0
		combo_progress_bar.modulate = Color(1.0, 1.0, 1.0, 0.5)
	total_label.text = "TOTAL: %d" % total_score
	was_scoring = is_scoring

func bank_current_drift() -> void:
	if current_drift_score <= 0.0 or drift_invalidated:
		return

	var final_score: int = roundi(
		current_drift_score * combo_multiplier
	)

	total_score += final_score
	score_banked.emit(final_score)

	banked_score_label.text = "+%d" % final_score
	banked_score_label.visible = false

	total_label.add_theme_color_override(
		"font_color", Color("#55ff66")
	)
	total_label.pivot_offset = Vector2(0, total_label.size.y)

	var pop_tween: Tween = create_tween()
	pop_tween.tween_property(
		total_label, "scale", Vector2(1.2, 1.2), 0.12
	)
	pop_tween.tween_property(
		total_label, "scale", Vector2.ONE, 0.25
	)

	current_drift_score = 0.0
	combo_multiplier = 1
	combo_timer = 0.0
	drift_duration = 0.0

	await get_tree().create_timer(1.5).timeout
	banked_score_label.visible = false
	total_label.remove_theme_color_override("font_color")


func get_required_combo_duration() -> float:
	return minimum_combo_duration + (
		(combo_multiplier - 1) * combo_duration_increment
	)
