extends RefCounted


# ================================================================
# SHARED SETTINGS
# ================================================================

const SHARED := {
	# Movement
	"friction": 7.0,
	"coast_deceleration": 2.0,

	# Steering
	"low_speed_steering": 1.5,
	"high_speed_steering": 1.05,
	"min_steering_speed": 0.5,
	"normal_grip": 8.0,

	# Drifting
	"drift_entry_speed": 5.0,
	"drift_entry_steering": 0.25,
	"drift_grip": 1.5,
	"drift_tightening_grip": 2.5,
	"drift_steering": 1.3,
	"drift_throttle_rotation": 0.45,
	"drift_exit_angle": 8.0,
	"drift_exit_speed": 2.2,
	"handbrake_drift_grip": 0.7,

	# Wheelspin
	"wheelspin_entry_rpm": 5000.0,
	"wheelspin_exit_rpm": 3500.0,
	"wheelspin_grip": 2.0,
	"wheelspin_steering": 1.1,
	"chain_drift_angle": 12.0,
	"wheelspin_min_throttle": 0.4,
	"wheelspin_max_time": 1.5,

	# Launch
	"launch_hold_max_speed": 0.8,
	"launch_min_rpm": 4500.0,
	"launch_target_rpm": 8000.0,
	"launch_acceleration_multiplier": 1.35,
	"launch_wheelspin_time": 3.5,

	# RPM
	"idle_rpm": 900.0,
	"max_rpm": 8000.0,
	"rpm_response": 6.0,
	"throttle_rpm_boost": 1200.0,
	"drift_rpm_boost": 800.0,
	"wheelspin_rpm_boost": 1400.0
}


# ================================================================
# CAR TEMPLATE
# ================================================================

const CAR_TEMPLATE := {
	"name": "New Car",
	"engine_sound": 1,
	
	"brake_force": 16.0,
	"high_speed_brake_force": 10.0,
	
	"handbrake_force": 7.0,
	"high_speed_handbrake_force": 4.0,

	"acceleration": 5.0,
	"reverse_acceleration": 7.0,

	# Keep 5 values for gears 1-5.
	"gear_acceleration": [
		7.0,
		5.0,
		3.5,
		2.5,
		1.5
	],

	"gear_max_speed": [
		5.0,
		10.5,
		14.5,
		18.5,
		22.5
	],

	"max_speed": 14.0,
	"max_reverse_speed": 6.0
}


# ================================================================
# CAR 2
# ================================================================

const CAR_2 := {
	"name": "Car 2 - Test",
	"engine_sound": 1,
	
	"brake_force": 16.0,
	"high_speed_brake_force": 10.0,
	
	"handbrake_force": 7.0,
	"high_speed_handbrake_force": 4.0,

	"acceleration": 5.0,
	"reverse_acceleration": 7.0,

	# Keep 5 values for gears 1-5.
	"gear_acceleration": [
		12.0,
		10.0,
		8.0,
		6.0,
		5.0
	],

	"gear_max_speed": [
		7.0,
		14.0,
		20.0,
		26.0,
		32.0
	],

	"max_speed": 14.0,
	"max_reverse_speed": 6.0
}



# ================================================================
# CAR 3 - SUBARU BRZ
# ================================================================

const CAR_3 := {
	"name": "Subaru BRZ",
	"engine_sound": 1,

	# Movement
	"friction": 7.0,
	"coast_deceleration": 1.8,

	# Steering
	"low_speed_steering": 1.4,
	"high_speed_steering": 0.95,
	"normal_grip": 8.5,

	# Drifting
	"drift_grip": 1.1,
	"drift_tightening_grip": 2.8,
	"drift_steering": 1.5,
	"drift_throttle_rotation": 0.55,

	# Braking
	"brake_force": 18.0,
	"high_speed_brake_force": 12.0,

	"handbrake_force": 7.0,
	"high_speed_handbrake_force": 4.0,

	# Acceleration
	"acceleration": 6.0,
	"reverse_acceleration": 7.5,

	"gear_acceleration": [
		11.0,
		9.5,
		8.0,
		6.5,
		4.5
	],

	"gear_max_speed": [
		7.0,
		14.0,
		20.0,
		28.0,
		40.0
	],

	"max_speed": 15.0,
	"max_reverse_speed": 7.0
}


# ================================================================
# TUNING PRESETS
# ================================================================

enum TuningPreset {
	ORIGINAL,
	DRIFT,
	RACE
}

const TUNING_PRESETS := {
	TuningPreset.ORIGINAL: {},

	TuningPreset.DRIFT: {
		"gear_acceleration_multiplier": 1.10,
		"gear_speed_multiplier": 1.0,
		"normal_grip_multiplier": 0.90,
		"drift_grip_multiplier": 0.80,
		"drift_rotation_multiplier": 1.20
	},

	TuningPreset.RACE: {
		"gear_acceleration_multiplier": 1.40,
		"gear_speed_multiplier": 1.30,
		"normal_grip_multiplier": 1.25,
		"drift_grip_multiplier": 1.40,
		"drift_rotation_multiplier": 0.90
	}
}


# ================================================================
# GET CAR SETTINGS
# ================================================================



static func get_car(
	car_number: int,
	tuning_preset: int = TuningPreset.ORIGINAL
) -> Dictionary:
	var car: Dictionary

	match car_number:
		2:
			car = CAR_2.duplicate(true)
		3:
			car = CAR_3.duplicate(true)
		_:
			push_warning("Unknown car number: %d" % car_number)
			car = CAR_3.duplicate(true)


	car.merge(SHARED)

	if tuning_preset == TuningPreset.ORIGINAL:
		return car

	if not TUNING_PRESETS.has(tuning_preset):
		push_warning("Unknown tuning preset: %d" % tuning_preset)
		return car

	var tuning: Dictionary = TUNING_PRESETS[tuning_preset]

	for i in range(car["gear_acceleration"].size()):
		car["gear_acceleration"][i] *= tuning["gear_acceleration_multiplier"]

	for i in range(car["gear_max_speed"].size()):
		car["gear_max_speed"][i] *= tuning["gear_speed_multiplier"]

	car["max_speed"] *= tuning["gear_speed_multiplier"]
	car["normal_grip"] *= tuning["normal_grip_multiplier"]
	car["drift_grip"] *= tuning["drift_grip_multiplier"]
	car["drift_throttle_rotation"] *= tuning["drift_rotation_multiplier"]

	return car
