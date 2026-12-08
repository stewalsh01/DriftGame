extends Node

const SAVE_PATH: String = "user://save_data.json"
const SCHEMA_VERSION: int = 1

var save_data: Dictionary = {}


# ================================================================
# INITIALIZATION
# ================================================================

func _ready() -> void:
	load_game()


# ================================================================
# DEFAULT SAVE DATA
# ================================================================

func create_default_save() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"user": {
			"local_user_id": generate_user_id(),
			"online_user_id": null,
			"display_name": "Player"
		},
		"progression": {
			"tracks": {}
		}
	}


func generate_user_id() -> String:
	var crypto = Crypto.new()
	return crypto.generate_random_bytes(16).hex_encode()


# ================================================================
# LOADING
# ================================================================

func load_game() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		save_data = create_default_save()
		save_game()
		print("New player save created")
		return

	var file = FileAccess.open(SAVE_PATH, FileAccess.READ)

	if file == null:
		push_error("Unable to open save file")
		return

	var json = JSON.new()
	var result = json.parse(file.get_as_text())
	file.close()

	if result != OK or not json.data is Dictionary:
		push_error("Invalid save file")
		return

	save_data = json.data

	print("Player save loaded")


# ================================================================
# SAVING
# ================================================================

func save_game() -> bool:
	var file = FileAccess.open(SAVE_PATH, FileAccess.WRITE)

	if file == null:
		push_error("Unable to write save file")
		return false

	file.store_string(JSON.stringify(save_data, "\t"))
	file.close()

	return true


func get_best_lap_score(track_id: String) -> int:
	if track_id.is_empty():
		return 0

	var tracks: Dictionary = save_data["progression"]["tracks"]
	var track_data: Dictionary = tracks.get(track_id, {})

	return int(track_data.get("best_lap_score", 0))


func update_best_lap_score(track_id: String, score: int) -> bool:
	if track_id.is_empty():
		return false

	if score <= get_best_lap_score(track_id):
		return false

	var tracks: Dictionary = save_data["progression"]["tracks"]

	if not tracks.has(track_id):
		tracks[track_id] = {}

	tracks[track_id]["best_lap_score"] = score

	return save_game()


func reset_high_scores() -> bool:
	var tracks: Dictionary = save_data["progression"]["tracks"]

	for track_id in tracks:
		tracks[track_id]["best_lap_score"] = 0

	return save_game()
