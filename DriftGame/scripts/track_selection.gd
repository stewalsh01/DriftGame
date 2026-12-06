
extends Control

signal track_selected(track_scene: PackedScene)

const TRACKS = [
	{
		"scene": preload("res://DriftGame/scenes/location_ravenhill_circuit.tscn"),
		"texture": preload("res://DriftGame/assets/menu/tracks/demo_track.png")
	},
	{
		"scene": preload("res://DriftGame/scenes/location_oval_track.tscn"),
		"texture": preload("res://DriftGame/assets/menu/tracks/oval_track.png")
	},
	{
		"scene": preload("res://DriftGame/scenes/location_drift_yard.tscn"),
		"texture": preload("res://DriftGame/assets/menu/tracks/drift_yard.png")
	}
]

# NODE REFERENCES

@onready var track_name_label: Label = $TrackNavigation/TrackName
@onready var track_preview: TextureRect = $TrackPreview

@onready var previous_track_button: Button = $TrackNavigation/PreviousTrackButton
@onready var next_track_button: Button = $TrackNavigation/NextTrackButton

@onready var previous_time_button: Button = $TimeOfDaySelection/PreviousTimeButton
@onready var time_of_day_label: Label = $TimeOfDaySelection/TimeOfDayButton
@onready var next_time_button: Button = $TimeOfDaySelection/NextTimeButton

@onready var menu_select_sound: AudioStreamPlayer = $"../MenuSelectSound"
@onready var start_button: Button = $StartButton

@onready var progression_panel: Control = $ProgressionPanel
@onready var personal_best_value: Label = $ProgressionPanel/ProgressionRow/PersonalBestSection/PersonalBestValue

@onready var bronze_trophy: VBoxContainer = $ProgressionPanel/ProgressionRow/BronzeTrophy
@onready var silver_trophy: VBoxContainer = $ProgressionPanel/ProgressionRow/SilverTrophy
@onready var gold_trophy: VBoxContainer = $ProgressionPanel/ProgressionRow/GoldTrophy

const TROPHY_LOCKED: Color = Color("#252525")
const TROPHY_BRONZE: Color = Color("#CD7F32")
const TROPHY_SILVER: Color = Color("#C0C0C0")
const TROPHY_GOLD: Color = Color("#FFD700")

var selected_track_index: int = 0


func _ready() -> void:
	_update_track_preview()
	_update_time_of_day_display()


# TRACK SELECTION

func _update_track_preview() -> void:
	var track = TRACKS[selected_track_index]
	var scene_state: SceneState = track["scene"].get_state()
	var config: Dictionary = {}

	track_preview.texture = track["texture"]

	for i in range(scene_state.get_node_property_count(0)):
		var property_name = scene_state.get_node_property_name(0, i)
		config[property_name] = scene_state.get_node_property_value(0, i)

	track_name_label.text = str(
		config.get("display_name", "UNKNOWN TRACK")
	).to_upper()

	_update_progression(config)


func _on_next_track_button_pressed() -> void:
	_change_track(1)


func _on_previous_track_button_pressed() -> void:
	_change_track(-1)


func _change_track(direction: int) -> void:
	selected_track_index = (
		selected_track_index + direction + TRACKS.size()
	) % TRACKS.size()

	_update_track_preview()


# TIME OF DAY

func _update_time_of_day_display() -> void:
	time_of_day_label.text = "DAY" if LocationSelection.is_day else "NIGHT"


func _change_time_of_day() -> void:
	LocationSelection.is_day = not LocationSelection.is_day

	_update_time_of_day_display()


func _on_previous_time_button_pressed() -> void:
	_change_time_of_day()


func _on_next_time_button_pressed() -> void:
	_change_time_of_day()


# MOUSE HOVER

func _on_next_track_button_mouse_entered() -> void:
	next_track_button.grab_focus()


func _on_previous_track_button_mouse_entered() -> void:
	previous_track_button.grab_focus()


func _on_back_button_mouse_entered() -> void:
	$BackButton.grab_focus()


func _on_previous_time_button_mouse_entered() -> void:
	previous_time_button.grab_focus()


func _on_next_time_button_mouse_entered() -> void:
	next_time_button.grab_focus()


func _on_start_button_mouse_entered() -> void:
	start_button.grab_focus()


func _on_start_button_pressed() -> void:
	var track_scene: PackedScene = TRACKS[selected_track_index]["scene"]
	track_selected.emit(track_scene)


func _update_progression(config: Dictionary) -> void:
	var track_id: String = config.get("track_id", "")
	var best_score: int = SaveManager.get_best_lap_score(track_id)

	var bronze_score: int = config.get("bronze_score", 0)
	var silver_score: int = config.get("silver_score", 0)
	var gold_score: int = config.get("gold_score", 0)

	personal_best_value.text = str(best_score)

	progression_panel.visible = (
		bronze_score > 0
		or silver_score > 0
		or gold_score > 0
	)

	_update_trophy(bronze_trophy, bronze_score, best_score, TROPHY_BRONZE)
	_update_trophy(silver_trophy, silver_score, best_score, TROPHY_SILVER)
	_update_trophy(gold_trophy, gold_score, best_score, TROPHY_GOLD)


func _update_trophy(
	trophy: VBoxContainer,
	target: int,
	best_score: int,
	unlocked_color: Color
) -> void:
	trophy.visible = target > 0

	var trophy_icon: TextureRect = trophy.get_node("TrophyIcon")
	var target_label: Label = trophy.get_node("TargetLabel")

	target_label.text = str(target)

	var unlocked: bool = target > 0 and best_score >= target

	trophy_icon.modulate = unlocked_color if unlocked else TROPHY_LOCKED
	target_label.modulate = Color.WHITE
