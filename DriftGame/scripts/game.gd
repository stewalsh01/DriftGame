extends Node3D


func _enter_tree() -> void:
	var car = get_node("Car")
	car.selected_car = LocationSelection.selected_car


func _ready() -> void:
	var selected_location: Node3D = LocationSelection.selected_location.instantiate()
	selected_location.name = "Location"
	add_child(selected_location)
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

	var car: CharacterBody3D = $Car
	car.global_transform = selected_location.get_node("CarSpawn").global_transform

	var skid_marks = $SkidMarks
	skid_marks.grass_area = selected_location.get_node_or_null("GrassDetection01")
	$DriftScoring.grass_area = selected_location.get_node_or_null("GrassDetection01")
	
	skid_marks.road_path = selected_location.get_node_or_null("Racetrack/RoadPath")
	skid_marks.road_mesh = selected_location.get_node_or_null("Racetrack/RoadMesh")

	if skid_marks.road_mesh != null:
		skid_marks.road_width = skid_marks.road_mesh.road_width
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
