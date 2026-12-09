extends Node

const CarVisualSettings = preload(
    "res://DriftGame/scripts/car/car_visual_settings.gd"
)

# ================================================================
# WHEELS
# ================================================================

@export_category("Visual Wheels")

@export var wheel_steer_angle: float = 25.0
@export var wheel_steer_speed: float = 10.0
@export var wheel_radius: float = 0.30

@export_category("Visual Body Roll")

@export var body_roll_enabled: bool = true
@export_range(0.0, 10.0, 0.1, "suffix:°")
var body_roll_max_degrees: float = 4.0
@export_range(0.1, 30.0, 0.1)
var body_roll_response: float = 8.0
@export_range(0.1, 100.0, 0.1, "or_greater")
var full_roll_acceleration: float = 18.0

const ROLL_TELEPORT_DISTANCE: float = 1.0

var body_roll_pivot: Node3D
var body_roll_rest_basis: Basis
var body_roll_angle: float = 0.0
var roll_has_velocity_sample: bool = false
var roll_previous_velocity: Vector3
var roll_previous_position: Vector3

var visual_config: Dictionary
var car_model: Node3D

var front_left_steer: Node3D
var front_right_steer: Node3D

var front_left_spin: Array[Node3D] = []
var front_right_spin: Array[Node3D] = []
var rear_left_spin: Array[Node3D] = []
var rear_right_spin: Array[Node3D] = []

@onready var car: CharacterBody3D = get_parent()

var front_wheel_spin: float = 0.0
var rear_wheel_spin: float = 0.0


# ================================================================
# UPDATE WHEELS
# ================================================================

func update_wheels(
	delta: float,
	steering_input: float,
	forward_speed: float,
	handbrake: bool = false
) -> void:
	update_wheel_steering(
		delta,
		steering_input
	)

	update_wheel_rotation(
		delta,
		forward_speed,
		handbrake
	)


# ================================================================
# WHEEL STEERING
# ================================================================


func update_wheel_steering(delta: float, steering_input: float) -> void:
	if front_left_steer == null or front_right_steer == null:
		return

	var target_angle: float = deg_to_rad(-wheel_steer_angle * steering_input)
	var steer_weight: float = clampf(wheel_steer_speed * delta, 0.0, 1.0)

	if car.selected_car == 3:
		target_angle = deg_to_rad(-18.0 * steering_input)
		steer_weight = clampf(5.0 * delta, 0.0, 1.0)

	if car.selected_car == 3:
		# Subaru: corrected steering directions
		front_left_steer.rotation.z = lerp_angle(
			front_left_steer.rotation.z,
			target_angle,
			steer_weight
		)
		front_right_steer.rotation.z = lerp_angle(
			front_right_steer.rotation.z,
			-target_angle,
			steer_weight
		)

	elif visual_config["steer_axis"] == "z":
		front_left_steer.rotation.z = lerp_angle(
			front_left_steer.rotation.z,
			target_angle,
			steer_weight
		)
		front_right_steer.rotation.z = lerp_angle(
			front_right_steer.rotation.z,
			target_angle,
			steer_weight
		)

	else:
		front_left_steer.rotation.y = lerp_angle(
			front_left_steer.rotation.y,
			target_angle,
			steer_weight
		)
		front_right_steer.rotation.y = lerp_angle(
			front_right_steer.rotation.y,
			target_angle,
			steer_weight
		)


# ================================================================
# WHEEL ROTATION
# ================================================================

func update_wheel_rotation(
	delta: float,
	forward_speed: float,
	handbrake: bool = false
) -> void:
	var spin_amount: float = (
		forward_speed
		/ wheel_radius
		* delta
	)

	front_wheel_spin += spin_amount

	if not handbrake:
		rear_wheel_spin += spin_amount

	for wheel: Node3D in front_left_spin:
		wheel.rotation.x = front_wheel_spin

	for wheel: Node3D in front_right_spin:
		wheel.rotation.x = front_wheel_spin

	for wheel: Node3D in rear_left_spin:
		wheel.rotation.x = rear_wheel_spin

	for wheel: Node3D in rear_right_spin:
		wheel.rotation.x = rear_wheel_spin


# ================================================================
# LIGHTS
# ================================================================

@export_category("Rear Lights")
@export var tail_light_energy: float = 0.4
@export var brake_light_energy: float = 2.0

var brake_lights: Array[Node3D] = []
var headlights: Array[SpotLight3D] = []


# ================================================================
# READY
# ================================================================

func _ready() -> void:
	if car.selected_car != 2 and car.selected_car != 3:
		car.selected_car = 3

	visual_config = CarVisualSettings.get_car(
		car.selected_car
	)

	car_model = get_parent().find_child(
		visual_config["model_node"],
		true,
		false
	) as Node3D
	
	if car_model == null:
		push_error("Car model not found: " + str(visual_config["model_node"]))
		return
	
	for model_name: String in [
		"Car2",
		"Subaru_BRZ_Optimised"
	]:
		var model: Node3D = car.find_child(
			model_name,
			false,
			false
		) as Node3D

		if model != null:
			model.visible = model == car_model

	front_left_steer = find_visual_node(
		visual_config["front_left_steer"]
	)

	front_right_steer = find_visual_node(
		visual_config["front_right_steer"]
	)

	front_left_spin = find_visual_nodes(
		visual_config["front_left_spin"]
	)

	front_right_spin = find_visual_nodes(
		visual_config["front_right_spin"]
	)

	rear_left_spin = find_visual_nodes(
		visual_config["rear_left_spin"]
	)

	rear_right_spin = find_visual_nodes(
		visual_config["rear_right_spin"]
	)

	brake_lights = find_visual_nodes(
		visual_config["brake_lights"]
	)
	
	for node: Node3D in find_visual_nodes(visual_config["headlights"]):
		if node is SpotLight3D:
			headlights.append(node)

	set_brake_lights(false)

	if car.selected_car == 3:
		var rear_lights := car_model.find_child(
			"SUBARU_BRZ_TS_rear_lights", true, false
		) as MeshInstance3D

		if rear_lights != null:
			var material := rear_lights.get_active_material(3)

			if material is BaseMaterial3D:
				subaru_brake_material = material.duplicate()
				rear_lights.set_surface_override_material(
					3, subaru_brake_material
				)

				subaru_brake_material.emission_enabled = true
				subaru_brake_material.emission = Color("#FF2020")

	setup_body_roll.call_deferred()


func setup_body_roll() -> void:
	var wheel_roots: Array[Node3D] = []
	for wheel_name: String in visual_config.get("body_roll_wheel_roots", []):
		var wheel := find_visual_node(wheel_name)
		if wheel == null:
			push_warning("Body roll wheel branch missing: " + wheel_name)
			return
		wheel_roots.append(wheel)

	if wheel_roots.is_empty():
		return

	body_roll_pivot = Node3D.new()
	body_roll_pivot.name = "BodyRollPivot"
	car_model.add_child(body_roll_pivot)
	# Use the car's axes even when the imported model is rotated or scaled.
	body_roll_rest_basis = car_model.global_basis.inverse() * car.global_basis
	body_roll_pivot.basis = body_roll_rest_basis

	for visual: Node in car_model.find_children("*", "Node3D", true, false):
		if visual is MeshInstance3D or visual is Light3D:
			move_body_roll_visual(visual, wheel_roots)


func move_body_roll_visual(visual: Node3D, wheel_roots: Array[Node3D]) -> void:
	if body_roll_pivot.is_ancestor_of(visual):
		return

	for wheel: Node3D in wheel_roots:
		if visual == wheel or wheel.is_ancestor_of(visual) or visual.is_ancestor_of(wheel):
			return

	var rest_transform := (
		body_roll_pivot.global_transform.affine_inverse() * visual.global_transform
	)
	visual.reparent(body_roll_pivot, false)
	visual.transform = rest_transform


func update_body_roll(delta: float, movement_velocity: Vector3) -> void:
	if body_roll_pivot == null:
		return

	if not body_roll_enabled:
		body_roll_angle = 0.0
		body_roll_pivot.basis = body_roll_rest_basis
		roll_has_velocity_sample = false
		return

	movement_velocity.y = 0.0
	# Detect pose changes outside move_and_slide without counting the tick's travel.
	var movement_start := car.global_position - car.get_position_delta()
	var teleported := roll_has_velocity_sample and (
		movement_start.distance_to(roll_previous_position) > ROLL_TELEPORT_DISTANCE
	)
	# Drop contact impulses and resume with a fresh velocity sample.
	var can_sample := car.is_on_floor() and not car.is_on_wall() and not car.is_on_ceiling()
	var target_roll: float = 0.0

	if teleported:
		body_roll_angle = 0.0
	elif can_sample and roll_has_velocity_sample:
		var right := Vector3.UP.cross(car.get_forward())
		var lateral_acceleration := (movement_velocity - roll_previous_velocity).dot(right) / delta
		target_roll = deg_to_rad(body_roll_max_degrees) * clampf(
			lateral_acceleration / full_roll_acceleration, -1.0, 1.0
		)

	roll_previous_position = car.global_position
	roll_previous_velocity = movement_velocity
	roll_has_velocity_sample = can_sample and not teleported

	var weight := 1.0 - exp(-body_roll_response * delta)
	body_roll_angle = lerpf(body_roll_angle, target_roll, weight)
	body_roll_pivot.basis = body_roll_rest_basis * Basis(Vector3.BACK, body_roll_angle)


func find_visual_node(node_name: String) -> Node3D:
	if car_model == null or node_name.is_empty():
		return null

	return car_model.find_child(
		node_name,
		true,
		false
	) as Node3D


func find_visual_nodes(node_names: Array) -> Array[Node3D]:
	var nodes: Array[Node3D] = []

	for node_name: String in node_names:
		var visual_node: Node3D = find_visual_node(
			node_name
		)

		if visual_node != null:
			nodes.append(visual_node)

	return nodes


# ================================================================
# BRAKE LIGHTS
# ================================================================
var subaru_brake_material: BaseMaterial3D

func set_brake_lights(enabled: bool) -> void:
	for brake_light: Node3D in brake_lights:
		if brake_light is Light3D:
			brake_light.visible = enabled or not LocationSelection.is_day
			brake_light.light_energy = (
				brake_light_energy if enabled else tail_light_energy
			)

	# Subaru BRZ rear-light material
	if car.selected_car == 3 and subaru_brake_material != null:
		subaru_brake_material.emission_energy_multiplier = (
			10.0 if enabled
			else 2.5 if not LocationSelection.is_day
			else 0.0
		)
