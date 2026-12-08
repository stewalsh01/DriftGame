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
