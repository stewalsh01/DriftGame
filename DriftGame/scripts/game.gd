extends Node3D

const GO_DISPLAY_TIME: float = 0.65
const GO_COLOR := Color("#63f078")

@export_group("Race Start Countdown")
@export var countdown_enabled: bool = true
@export_range(0.1, 10.0, 0.1, "or_greater", "suffix:s")
var countdown_duration: float = 3.0
@export_range(-60.0, 0.0, 0.5, "suffix:dB")
var countdown_sound_volume: float = -9.0

@onready var car: CharacterBody3D = $Car
@onready var countdown_label: Label = $HUD/RaceStartLabel
@onready var countdown_sound: AudioStreamPlayer = $HUD/RaceStartSound

var countdown_remaining: float = 0.0
var countdown_number: int = 0
var location_terrains: Array[Node] = []
var terrain_camera: Camera3D


func _enter_tree() -> void:
	var car = get_node("Car")
	car.selected_car = LocationSelection.selected_car


func _ready() -> void:
	set_physics_process(false)
	var selected_location: Node3D = LocationSelection.selected_location.instantiate()
	selected_location.name = "Location"
	add_child(selected_location)
	location_terrains = selected_location.find_children("*", "Terrain3D", true, false)
	set_process(not location_terrains.is_empty())
	update_terrain_camera()
	if "track_id" in selected_location:
		$LapManager.initialize_track(selected_location.track_id)
		$LapManager.initialize_trophies(selected_location)
	else:
		$HUD/TrophyContainer.hide()
		push_warning("Location has no track ID. Score saving disabled.")

	$TimeOfDayManager.apply_time_of_day(
			selected_location,
			LocationSelection.is_day
		)

	$TimeOfDayManager.apply_car_lights(LocationSelection.is_day)

	car.global_transform = selected_location.get_node("CarSpawn").global_transform

	var skid_marks = $SkidMarks
	skid_marks.grass_area = selected_location.get_node_or_null("GrassDetection01")
	$DriftScoring.grass_area = selected_location.get_node_or_null("GrassDetection01")
	
	skid_marks.road_path = selected_location.get_node_or_null("Racetrack/RoadPath")
	skid_marks.road_mesh = selected_location.get_node_or_null("Racetrack/RoadMesh")

	if skid_marks.road_mesh != null:
		skid_marks.road_width = skid_marks.road_mesh.road_width
	skid_marks.cache_kerb_surfaces()
	car.surface_detector = skid_marks

	var start_finish_line: Node3D = selected_location.get_node_or_null(
		"CarSpawn/StartFinishLine"
	)

	if start_finish_line == null:
		start_finish_line = selected_location.get_node_or_null(
			"StartFinishArch/StartFinishLine"
	)

	var is_track_mode: bool = start_finish_line != null
	
	$TrackProgress.initialize(
		car,
		skid_marks.road_path,
		start_finish_line,
		skid_marks.road_width
	)

	# Lap and time panel
	$HUD/LapInfoPanel.visible = is_track_mode
	$HUD/LapInfoBackground.visible = is_track_mode
	$HUD/LapInfoAccent.visible = is_track_mode

	# Lap score panel
	$HUD/ScoreInfoPanel.visible = is_track_mode
	$HUD/ScoreInfoBackground.visible = is_track_mode
	$HUD/ScoreInfoAccent.visible = is_track_mode

	# Free drift score
	$HUD/TotalScoreLabel.visible = not is_track_mode

	if start_finish_line != null:
		start_finish_line.car_crossed.connect(
			$LapManager._on_car_crossed
		)
	
	$DriftScoring.score_banked.connect($LapManager._on_score_banked)

	if is_track_mode and countdown_enabled and countdown_duration > 0.0:
		car.race_start_staged = true
		countdown_remaining = countdown_duration
		countdown_sound.volume_db = countdown_sound_volume
		show_countdown_number(ceili(countdown_remaining))
		set_physics_process(true)


func _process(_delta: float) -> void:
	update_terrain_camera()


func update_terrain_camera() -> void:
	var active_camera := get_viewport().get_camera_3d()
	if active_camera == null or active_camera == terrain_camera:
		return

	# Terrain3D keeps tracking its previous camera while that node is alive.
	for terrain: Terrain3D in location_terrains:
		terrain.set_camera(active_camera)
	terrain_camera = active_camera


func _physics_process(delta: float) -> void:
	countdown_remaining -= delta
	if car.race_start_staged:
		if countdown_remaining <= 0.0 or is_zero_approx(countdown_remaining):
			car.release_race_start()
			countdown_label.text = "GO!"
			countdown_label.add_theme_color_override("font_color", GO_COLOR)
			countdown_sound.pitch_scale = 1.5
			countdown_sound.play()
			countdown_remaining = GO_DISPLAY_TIME
		else:
			var number := ceili(snappedf(countdown_remaining, 0.000001))
			if number != countdown_number:
				show_countdown_number(number)
	elif countdown_remaining <= 0.0:
		countdown_label.hide()
		set_physics_process(false)


func show_countdown_number(number: int) -> void:
	countdown_number = number
	countdown_label.text = str(number)
	countdown_label.show()
	countdown_sound.play()
