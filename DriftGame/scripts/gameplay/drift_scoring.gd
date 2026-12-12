extends Node

signal score_banked(points: int)

# ================================================================
# CONSTANTS
# ================================================================

const COLOR_NORMAL: Color = Color("#FFFFFF")
const COLOR_DANGER: Color = Color("#FF9933")
const COLOR_COMBO_ACTIVE: Color = Color("#FFDA38")
const COLOR_CRITICAL: Color = Color("#FF6666")
const COLOR_EDGE: Color = Color("#FF2222")
const COLOR_SCORE_LOST: Color = Color("#CC0000")
const COLOR_RISK_REWARD: Color = Color("#55FF66")

# ================================================================
# EXPORTS
# ================================================================

@export_category("Drift Scoring")
@export var minimum_speed: float = 3.0
@export var minimum_drift_angle: float = 10.0
@export var points_per_second: float = 100.0

@export_category("Combo")
@export var combo_window: float = 0.5
@export var minimum_combo_duration: float = 2.0
@export var combo_duration_increment: float = 0.5

@export_category("Risk Bonus")
@export var risk_bonus_points: int = 250
@export var minimum_risk_duration: float = 0.7
@export var risk_bonus_cooldown: float = 0.5
@export_range(0.0, 1.0, 0.01)
var risk_bonus_threshold: float = 0.30

@export_category("Score Loss Animation")
@export var score_loss_duration: float = 1.2
@export var score_loss_fall_distance: float = 100.0
@export var score_loss_scatter_distance: float = 80.0

# ================================================================
# NODE REFERENCES
# ================================================================

@onready var car: CharacterBody3D = $"../Car"
@onready var score_label: Label = $"../HUD/DriftScoreLabel"
@onready var combo_label: Label = $"../HUD/ComboLabel"
@onready var total_label: Label = $"../HUD/TotalScoreLabel"
@onready var banked_score_label: Label = $"../HUD/BankedScoreLabel"

@onready var skid_marks = $"../SkidMarks"
@onready var track_direction = $"../TrackDirection"
@onready var track_progress = $"../TrackProgress"
@onready var score_audio = $ScoreAudio

@onready var wrong_way_label: Label = $"../HUD/WrongWayLabel"
@onready var combo_progress_bar: ProgressBar = $"../HUD/ComboProgressBar"

@onready var risk_bonus_label: Label = $"../HUD/RiskBonusLabel"
@onready var risk_bonus_start_position: Vector2 = risk_bonus_label.position

@onready var score_start_position: Vector2 = score_label.position
# ================================================================
# STATE
# ================================================================

var grass_area: Area3D = null

var current_drift_score: float = 0.0
var total_score: int = 0

var combo_timer: float = 0.0
var drift_duration: float = 0.0
var combo_multiplier: int = 1
var drift_has_scored: bool = false

var drift_invalidated: bool = false
var lost_score_timer: float = 0.0
var combo_pulse_time: float = 0.0

var risk_duration: float = 0.0
var risk_cooldown_timer: float = 0.0
var pending_risk_bonus: int = 0
var risk_bonus_tween: Tween

var score_loss_tween: Tween
var shattered_digits: Array[Label] = []
# ================================================================
# DRIFT SCORING
# ================================================================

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

	var on_grass: bool = skid_marks.is_on_grass(
		car.global_position
	)
	var scoring_delta: float = track_progress.get_scoring_delta(delta, on_grass)

	var risk_level: float = skid_marks.get_road_risk_level(
		car.global_position
	)

	var in_danger_zone: bool = (
		risk_level >= risk_bonus_threshold
		and not on_grass
	)

	track_direction.update_direction(car, delta)

	var wrong_way: bool = track_direction.is_wrong_way()
	wrong_way_label.visible = wrong_way

	# Touching grass or driving the wrong way
	# invalidates the current drift.
	if on_grass or wrong_way:
		if not drift_invalidated and current_drift_score > 0.0:
			score_label.text = "%d" % roundi(current_drift_score)

			score_label.add_theme_color_override(
				"font_color", COLOR_SCORE_LOST
			)

			score_label.visible = true
			lost_score_timer = score_loss_duration
			animate_score_loss()

		drift_invalidated = true
		current_drift_score = 0.0
		combo_multiplier = 1
		combo_timer = 0.0

	# Only allow scoring again after the car has returned
	# to asphalt and the previous drift has ended.
	if not on_grass and not wrong_way and car.drive_state != car.DriveState.DRIFT:
		drift_invalidated = false

	if drift_invalidated:
		is_scoring = false

	# Update the accumulating risk bonus.
	var score_before_accrual := current_drift_score
	update_risk_bonus(delta, scoring_delta, is_scoring, in_danger_zone)

	# Retracing pauses accrual but keeps a physically valid drift and its points active.
	if is_scoring and scoring_delta > 0.0:
		if current_drift_score == 0.0:
			score_label.pivot_offset = score_label.size / 2.0
			score_label.scale = Vector2.ONE

			var score_tween: Tween = create_tween()

			score_tween.tween_property(
				score_label, "scale", Vector2(1.2, 1.2), 0.12
			)

			score_tween.tween_property(
				score_label, "scale", Vector2.ONE, 0.25
			)

		# Increase the multiplier when a new drift
		# links to a qualifying previous drift.
		if not drift_has_scored and current_drift_score > 0.0 and drift_duration >= get_required_combo_duration():
			combo_multiplier += 1

			combo_label.pivot_offset = combo_label.size / 2.0

			var combo_tween: Tween = create_tween()

			combo_tween.tween_property(
				combo_label, "scale", Vector2(1.2, 1.2), 0.12
			)

			combo_tween.tween_property(
				combo_label, "scale", Vector2.ONE, 0.25
			)

		# A new drift continues the current combo.
		if not drift_has_scored:
			drift_duration = 0.0
			drift_has_scored = true

		drift_duration += scoring_delta
		combo_timer = combo_window

		var angle_multiplier: float = clampf(
			drift_angle / 20.0,
			0.5,
			4.0
		)

		current_drift_score += (
			points_per_second
			* angle_multiplier
			* scoring_delta
		)

	elif not is_scoring and current_drift_score > 0.0:
		# Give the player time to start another drift.
		combo_timer = maxf(combo_timer - delta, 0.0)

		if combo_timer <= 0.0:
			bank_current_drift()

	score_audio.update_live_score(current_drift_score - score_before_accrual, delta)

	# ============================================================
	# SCORE DISPLAY
	# ============================================================

	if lost_score_timer > 0.0:
		lost_score_timer = maxf(lost_score_timer - delta, 0.0)

		score_label.visible = lost_score_timer > 0.0
		combo_label.visible = lost_score_timer > 0.0

		score_label.add_theme_color_override(
			"font_color", COLOR_SCORE_LOST
		)

		combo_label.add_theme_color_override(
			"font_color", COLOR_SCORE_LOST
		)

		combo_label.text = "SCORE LOST"

	else:
		if score_loss_tween != null:
			clear_score_loss_animation()

		var has_score: bool = current_drift_score > 0.0

		var display_color: Color = get_drift_score_color(risk_level)
		
		if pending_risk_bonus > 0:
			risk_bonus_label.add_theme_color_override(
				"font_color", display_color
			)

		score_label.text = "%d" % roundi(current_drift_score)
		score_label.visible = has_score
		combo_label.visible = has_score

		score_label.add_theme_color_override(
			"font_color", display_color
		)

		if combo_multiplier >= 2:
			combo_label.text = "×%d COMBO" % combo_multiplier

			combo_label.add_theme_color_override(
				"font_color", COLOR_COMBO_ACTIVE
			)
		else:
			combo_label.text = "COMBO"

			combo_label.add_theme_color_override(
				"font_color", COLOR_NORMAL
			)

	# ============================================================
	# COMBO READINESS INDICATOR
	# ============================================================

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

		combo_progress_bar.modulate = Color(
			1.0, 1.0, 1.0, 0.5
		)

	total_label.text = "TOTAL: %d" % total_score
	if not is_scoring:
		drift_has_scored = false


func get_drift_score_color(risk_level: float) -> Color:
	risk_level = clampf(risk_level, 0.0, 1.0)

	if risk_level <= 0.25:
		return COLOR_NORMAL.lerp(
			COLOR_COMBO_ACTIVE,
			risk_level / 0.25
		)

	if risk_level <= 0.50:
		return COLOR_COMBO_ACTIVE.lerp(
			COLOR_DANGER,
			(risk_level - 0.25) / 0.25
		)

	if risk_level <= 0.85:
		return COLOR_DANGER.lerp(
			COLOR_CRITICAL,
			(risk_level - 0.50) / 0.35
		)

	return COLOR_CRITICAL.lerp(
		COLOR_EDGE,
		(risk_level - 0.85) / 0.15
	)


func animate_score_loss() -> void:
	score_audio.play_score_lost()
	clear_score_loss_animation()

	score_label.position = score_start_position
	score_label.modulate = Color.WHITE
	combo_label.modulate = Color.WHITE

	var score_text: String = score_label.text
	var font: Font = score_label.get_theme_font("font")
	var font_size: int = score_label.get_theme_font_size("font_size")

	var total_width: float = font.get_string_size(
		score_text,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size
	).x

	var start_x: float = (
		score_label.size.x - total_width
	) / 2.0

	var digit_x: float = start_x

	score_loss_tween = create_tween()
	score_loss_tween.set_parallel(true)

	var hold_duration: float = score_loss_duration * 0.15
	var shatter_duration: float = score_loss_duration - hold_duration

	for i in range(score_text.length()):
		var digit_text: String = score_text.substr(i, 1)
		var digit: Label = score_label.duplicate() as Label

		digit.text = digit_text
		digit.visible = true
		digit.modulate = Color.WHITE
		digit.scale = Vector2.ONE
		digit.rotation = 0.0
		digit.mouse_filter = Control.MOUSE_FILTER_IGNORE

		var digit_width: float = font.get_string_size(
			digit_text,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			font_size
		).x

		score_label.get_parent().add_child(digit)

		digit.size = Vector2(
			digit_width,
			score_label.size.y
		)

		digit.position = score_start_position + Vector2(
			digit_x,
			0.0
		)

		digit.pivot_offset = digit.size / 2.0

		shattered_digits.append(digit)

		var spread: float = (
			float(i) - float(score_text.length() - 1) / 2.0
		)

		var scatter: Vector2 = Vector2(
			spread * score_loss_scatter_distance,
			score_loss_fall_distance * randf_range(0.7, 1.3)
		)

		score_loss_tween.tween_property(
			digit,
			"position",
			digit.position + scatter,
			shatter_duration
		).set_delay(hold_duration).set_trans(
			Tween.TRANS_QUAD
		).set_ease(Tween.EASE_IN)

		score_loss_tween.tween_property(
			digit,
			"rotation",
			deg_to_rad(spread * 25.0),
			shatter_duration
		).set_delay(hold_duration)

		score_loss_tween.tween_property(
			digit,
			"modulate:a",
			0.0,
			shatter_duration
		).set_delay(hold_duration)

		digit_x += digit_width

	score_label.modulate.a = 0.0

	score_loss_tween.tween_property(
		combo_label,
		"modulate:a",
		0.0,
		shatter_duration
	).set_delay(hold_duration)


func clear_score_loss_animation() -> void:
	if score_loss_tween != null:
		score_loss_tween.kill()
		score_loss_tween = null

	for digit in shattered_digits:
		if is_instance_valid(digit):
			digit.queue_free()

	shattered_digits.clear()

	score_label.position = score_start_position
	score_label.modulate = Color.WHITE
	combo_label.modulate = Color.WHITE

# ================================================================
# SCORE BANKING
# ================================================================

func bank_current_drift() -> void:
	if current_drift_score <= 0.0 or drift_invalidated:
		return

	var final_score: int = roundi(
		current_drift_score * combo_multiplier
	)

	total_score += final_score
	score_audio.play_score_banked()
	score_banked.emit(final_score)

	banked_score_label.text = "+%d" % final_score
	banked_score_label.visible = false

	total_label.add_theme_color_override(
		"font_color", COLOR_RISK_REWARD
	)

	total_label.pivot_offset = Vector2(
		0, total_label.size.y
	)

	var pop_tween: Tween = create_tween()

	pop_tween.tween_property(
		total_label, "scale", Vector2(1.2, 1.2), 0.12
	)

	pop_tween.tween_property(
		total_label, "scale", Vector2.ONE, 0.25
	)

	# Reset the current drift.
	current_drift_score = 0.0
	combo_multiplier = 1
	combo_timer = 0.0
	drift_duration = 0.0

	cancel_risk_bonus()

	await get_tree().create_timer(1.5).timeout

	banked_score_label.visible = false
	total_label.remove_theme_color_override("font_color")


# ================================================================
# COMBO QUALIFICATION
# ================================================================

func get_required_combo_duration() -> float:
	return minimum_combo_duration + (
		(combo_multiplier - 1) * combo_duration_increment
	)


# ================================================================
# RISK BONUS
# ================================================================

func update_risk_bonus(
	delta: float,
	scoring_delta: float,
	is_scoring: bool,
	in_danger_zone: bool
) -> void:
	risk_cooldown_timer = maxf(
		risk_cooldown_timer - delta,
		0.0
	)

	# Losing or ending the drift cancels the pending bonus.
	if drift_invalidated:
		cancel_risk_bonus()
		return

	if not is_scoring:
		if pending_risk_bonus > 0:
			show_risk_bonus(pending_risk_bonus)
			risk_cooldown_timer = risk_bonus_cooldown

		risk_duration = 0.0
		pending_risk_bonus = 0
		return

	if in_danger_zone:
		if risk_cooldown_timer > 0.0 or scoring_delta <= 0.0:
			return

		risk_duration += scoring_delta

		# Increase the bonus every qualifying interval.
		var bonus_steps: int = floori(
			risk_duration / maxf(minimum_risk_duration, 0.001)
		)

		var new_bonus: int = bonus_steps * risk_bonus_points

		if new_bonus > pending_risk_bonus:
			current_drift_score += new_bonus - pending_risk_bonus
			pending_risk_bonus = new_bonus
			show_pending_risk_bonus()

	else:
		# Successfully returned to the safe zone.
		if pending_risk_bonus > 0:
			risk_cooldown_timer = risk_bonus_cooldown
			show_risk_bonus(pending_risk_bonus)

		risk_duration = 0.0
		pending_risk_bonus = 0


# ================================================================
# PENDING RISK BONUS DISPLAY
# ================================================================

func show_pending_risk_bonus() -> void:
	if risk_bonus_tween != null:
		risk_bonus_tween.kill()

	risk_bonus_label.position = risk_bonus_start_position
	risk_bonus_label.modulate = Color.WHITE

	risk_bonus_label.text = "+%d RISK BONUS" % pending_risk_bonus
	risk_bonus_label.visible = true


# ================================================================
# SUCCESSFUL RISK BONUS ANIMATION
# ================================================================

func show_risk_bonus(bonus: int) -> void:
	if risk_bonus_tween != null:
		risk_bonus_tween.kill()

	risk_bonus_label.text = "+%d RISK BONUS" % bonus
	risk_bonus_label.position = risk_bonus_start_position
	risk_bonus_label.modulate = Color.WHITE

	risk_bonus_label.add_theme_color_override(
		"font_color", COLOR_RISK_REWARD
	)

	risk_bonus_label.visible = true

	risk_bonus_tween = create_tween()
	risk_bonus_tween.set_parallel(true)

	# Float upwards.
	risk_bonus_tween.tween_property(
		risk_bonus_label,
		"position:y",
		risk_bonus_start_position.y - 35.0,
		1.5
	)

	# Fade out.
	risk_bonus_tween.tween_property(
		risk_bonus_label,
		"modulate:a",
		0.0,
		0.6
	).set_delay(0.9)

	risk_bonus_tween.chain().tween_callback(
		risk_bonus_label.hide
	)


# ================================================================
# CANCEL PENDING RISK BONUS
# ================================================================

func cancel_risk_bonus() -> void:
	if pending_risk_bonus > 0:
		risk_bonus_label.hide()
		risk_cooldown_timer = risk_bonus_cooldown

	risk_duration = 0.0
	pending_risk_bonus = 0
