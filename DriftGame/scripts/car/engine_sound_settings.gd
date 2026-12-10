extends RefCounted

const EngineSoundProfile = preload("res://DriftGame/scripts/car/engine_sound_profile.gd")
const MAZDA_RX7 = preload("res://DriftGame/assets/audio/engine/mazda_rx7/engine_profile.tres")
const SUBARU_BRZ = preload("res://DriftGame/assets/audio/engine/subaru_brz/engine_profile.tres")


static func get_engine(car_number: int) -> EngineSoundProfile:
	match car_number:
		2:
			return MAZDA_RX7
		_:
			return SUBARU_BRZ
