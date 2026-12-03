extends Node

@export var minimum_speed: float = 3.0
@export var wrong_way_duration: float = 2.0
@export var direction_threshold: float = -0.3

var road_path: Path3D
var start_finish: Node3D

var direction_multiplier: float = 1.0
var wrong_way_timer: float = 0.0
var wrong_way: bool = false
var enabled: bool = false


func _ready() -> void:
	call_deferred("setup")


func setup() -> void:
	road_path = get_tree().get_first_node_in_group(
		"track_direction_path"
	) as Path3D

	start_finish = get_tree().get_first_node_in_group(
		"track_start_finish"
	) as Node3D

	if road_path == null or start_finish == null:
		return

	if road_path.curve == null:
		return

	if road_path.curve.get_baked_length() <= 0.0:
		return

	var track_direction: Vector3 = get_track_direction(
		start_finish.global_position
	)

	var crossing_direction: Vector3 = (
		start_finish.global_transform.basis
		* start_finish.crossing_direction
	).normalized()

	if track_direction.dot(crossing_direction) < 0.0:
		direction_multiplier = -1.0

	enabled = true


func get_track_direction(world_position: Vector3) -> Vector3:
	var curve: Curve3D = road_path.curve
	var local_position: Vector3 = road_path.to_local(world_position)

	var offset: float = curve.get_closest_offset(local_position)
	var length: float = curve.get_baked_length()

	var point_a: Vector3 = curve.sample_baked(
		fposmod(offset - 1.0, length)
	)

	var point_b: Vector3 = curve.sample_baked(
		fposmod(offset + 1.0, length)
	)

	var direction: Vector3 = (
		road_path.global_transform.basis
		* (point_b - point_a)
	)

	direction.y = 0.0

	return direction.normalized() * direction_multiplier


func update_direction(car: CharacterBody3D, delta: float) -> void:
	if not enabled:
		wrong_way = false
		return

	var movement: Vector3 = car.get_horizontal_velocity()

	if movement.length() < minimum_speed:
		wrong_way_timer = 0.0
		return

	var track_direction: Vector3 = get_track_direction(
		car.global_position
	)

	var alignment: float = movement.normalized().dot(
		track_direction
	)

	if alignment < direction_threshold:
		wrong_way_timer += delta

		if wrong_way_timer >= wrong_way_duration:
			wrong_way = true
	else:
		wrong_way_timer = 0.0
		wrong_way = false


func is_wrong_way() -> bool:
	return wrong_way
