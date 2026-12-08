extends Node

@export_category("Checkpoint Settings")

@export var checkpoint_spacing: float = 20.0
@export var checkpoint_grass_allowance: float = 15.0
@export var checkpoint_height: float = 10.0
@export var checkpoint_depth: float = 0.5
@export var show_debug_checkpoints: bool = false

var car: CharacterBody3D
var road_path: Path3D

var track_length: float = 0.0
var road_width: float = 0.0
var start_offset: float = 0.0
var direction_multiplier: float = 1.0

var checkpoints: Array[Area3D] = []
var next_checkpoint: int = 0

var enabled: bool = false
var lap_active: bool = false


# ================================================================
# INITIALIZATION
# ================================================================

func initialize(
	player_car: CharacterBody3D,
	path: Path3D,
	start_finish: Node3D,
	track_road_width: float
) -> void:
	car = player_car
	road_path = path
	road_width = track_road_width

	enabled = false
	lap_active = false
	direction_multiplier = 1.0

	if road_path == null or start_finish == null:
		return

	if road_path.curve == null:
		return

	track_length = road_path.curve.get_baked_length()

	if track_length <= 0.0:
		return

	start_offset = road_path.curve.get_closest_offset(
		road_path.to_local(start_finish.global_position)
	)

	var path_direction: Vector3 = get_path_direction(
		start_offset
	)

	var crossing_direction: Vector3 = (
		start_finish.global_transform.basis
		* start_finish.crossing_direction
	).normalized()

	if path_direction.dot(crossing_direction) < 0.0:
		direction_multiplier = -1.0

	generate_checkpoints()

	enabled = not checkpoints.is_empty()

	print("Track length: ", track_length)
	print("Road width: ", road_width)
	print("Checkpoint width: ", get_checkpoint_width())
	print("Checkpoints generated: ", checkpoints.size())


# ================================================================
# CHECKPOINT GENERATION
# ================================================================

func generate_checkpoints() -> void:
	for checkpoint in checkpoints:
		checkpoint.queue_free()

	checkpoints.clear()
	next_checkpoint = 0

	var checkpoint_count: int = maxi(
		2,
		ceili(track_length / maxf(checkpoint_spacing, 1.0))
	)

	var spacing: float = track_length / checkpoint_count

	for i in range(1, checkpoint_count):
		var offset: float = fposmod(
			start_offset
			+ spacing * i * direction_multiplier,
			track_length
		)

		create_checkpoint(offset, i - 1)


func create_checkpoint(
	offset: float,
	index: int
) -> void:
	var point: Vector3 = road_path.curve.sample_baked(
		offset
	)

	var direction: Vector3 = (
		get_path_direction(offset)
		* direction_multiplier
	)

	var checkpoint := Area3D.new()

	checkpoint.name = "Checkpoint_%02d" % (index + 1)

	# Detect the car without physically blocking it.
	checkpoint.collision_layer = 0
	checkpoint.collision_mask = car.collision_layer

	checkpoint.monitoring = true
	checkpoint.monitorable = false

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()

	shape.size = Vector3(
		get_checkpoint_width(),
		checkpoint_height,
		checkpoint_depth
	)

	collision.shape = shape
	checkpoint.add_child(collision)

	road_path.add_child(checkpoint)

	# Keep checkpoint dimensions independent of path scale.
	checkpoint.top_level = true

	var world_position: Vector3 = (
		road_path.to_global(point)
	)

	# Extend above and below the road surface.
	world_position.y += 1.0

	checkpoint.global_transform = Transform3D(
		Basis.looking_at(direction, Vector3.UP),
		world_position
	)

	checkpoint.body_entered.connect(
		_on_checkpoint_entered.bind(index, direction)
	)

	checkpoints.append(checkpoint)
	add_debug_mesh(checkpoint, shape)


# ================================================================
# PATH HELPERS
# ================================================================

func get_path_direction(offset: float) -> Vector3:
	var point_a: Vector3 = road_path.curve.sample_baked(
		fposmod(offset - 0.5, track_length)
	)

	var point_b: Vector3 = road_path.curve.sample_baked(
		fposmod(offset + 0.5, track_length)
	)

	var direction: Vector3 = (
		road_path.to_global(point_b)
		- road_path.to_global(point_a)
	)

	# Keep checkpoint gates upright, even on hills.
	direction.y = 0.0

	if direction.length_squared() < 0.0001:
		return Vector3.FORWARD

	return direction.normalized()


func get_checkpoint_width() -> float:
	return road_width + checkpoint_grass_allowance * 2.0


# ================================================================
# CHECKPOINT DETECTION
# ================================================================

func _on_checkpoint_entered(
	body: Node3D,
	index: int,
	direction: Vector3
) -> void:
	if not enabled or not lap_active:
		return

	if body != car:
		return

	# Checkpoints must be passed in sequence.
	if index != next_checkpoint:
		return

	var movement: Vector3 = car.velocity
	movement.y = 0.0

	# Ignore stationary cars.
	if movement.length() < 0.5:
		return

	# Check movement direction, not car rotation.
	if movement.dot(direction) <= 0.0:
		return

	next_checkpoint += 1


# ================================================================
# LAP MANAGEMENT
# ================================================================

func start_lap() -> void:
	next_checkpoint = 0
	lap_active = enabled


func is_lap_complete() -> bool:
	return (
		enabled
		and lap_active
		and next_checkpoint >= checkpoints.size()
	)

func add_debug_mesh(
	checkpoint: Area3D,
	shape: BoxShape3D
) -> void:
	if not show_debug_checkpoints:
		return

	var marker := MeshInstance3D.new()
	var mesh := BoxMesh.new()

	mesh.size = shape.size
	marker.mesh = mesh

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(1.0, 0.0, 0.0, 0.15)

	marker.material_override = material
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	checkpoint.add_child(marker)
