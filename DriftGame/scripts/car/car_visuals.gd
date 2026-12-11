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

@export_category("Visual Body Pitch")

@export var body_pitch_enabled: bool = true
@export_range(0.0, 10.0, 0.1, "suffix:°")
var maximum_acceleration_pitch: float = 1.5
@export_range(0.0, 10.0, 0.1, "suffix:°")
var maximum_braking_pitch: float = 3.0
@export_range(0.1, 30.0, 0.1)
var body_pitch_response: float = 6.0
@export_range(0.1, 30.0, 0.1)
var body_pitch_recovery_response: float = 3.0
@export_range(0.1, 100.0, 0.1, "or_greater")
var acceleration_for_full_pitch: float = 6.0
@export_range(0.1, 100.0, 0.1, "or_greater")
var braking_deceleration_for_full_pitch: float = 10.0
@export_range(0.0, 1.0, 0.01)
var sustained_pitch_fraction: float = 0.2

@export_category("Terrain Vibration")

@export var terrain_vibration_enabled: bool = true
## At 1.0, the offset is bounded by 1 cm vertically and 0.25 degrees per axis.
@export_range(0.0, 3.0, 0.05)
var vibration_intensity: float = 1.25
@export_range(0.5, 15.0, 0.1, "suffix:Hz")
var vibration_frequency: float = 7.0
## Ground speed at which vibration reaches full strength.
@export_range(5.0, 150.0, 1.0, "suffix:km/h")
var vibration_speed_sensitivity: float = 45.0

const BODY_TELEPORT_DISTANCE: float = 1.0
const VIBRATION_MIN_SPEED_KMH: float = 3.0

var body_roll_pivot: Node3D
var body_roll_rest_basis: Basis
var body_pivot_rest_position: Vector3
var body_pivot_rest_transform: Transform3D
var body_roll_angle: float = 0.0
var body_pitch_angle: float = 0.0
var filtered_pitch: float = 0.0
var settled_pitch: float = 0.0
var roll_was_enabled: bool = false
var has_body_velocity_sample: bool = false
var previous_body_velocity: Vector3
var previous_body_position: Vector3
var terrain_noise := FastNoiseLite.new()
var terrain_noise_position: float = 0.0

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
	if reverse_light_assembly != null:
		reverse_light_assembly.visible = car.current_gear == -1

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

@export_category("Reverse Lights")
@export_range(0.0, 3.0, 0.05)
var reverse_light_intensity: float = 0.5
@export_range(0.2, 8.0, 0.1, "suffix:m")
var reverse_light_range: float = 3.0
@export_range(0.0, 1.5, 0.05)
var reverse_light_glow: float = 0.25

var reverse_light_assembly: Node3D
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
	body_pivot_rest_position = body_roll_pivot.position
	body_pivot_rest_transform = car.global_transform.affine_inverse() * body_roll_pivot.global_transform
	terrain_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	terrain_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	terrain_noise.frequency = 1.0

	for visual: Node in car_model.find_children("*", "Node3D", true, false):
		if visual is MeshInstance3D or visual is Light3D:
			move_body_roll_visual(visual, wheel_roots)

	setup_reverse_lights()


func setup_reverse_lights() -> void:
	var positions: Array = visual_config.get("reverse_light_positions", [])
	if positions.is_empty():
		return

	reverse_light_assembly = Node3D.new()
	reverse_light_assembly.name = "ReverseLights"
	reverse_light_assembly.visible = car.current_gear == -1
	# Placement uses the car's rest frame regardless of the imported model's scale or rotation.
	reverse_light_assembly.transform = body_pivot_rest_transform.affine_inverse()
	body_roll_pivot.add_child(reverse_light_assembly)

	var lens_size: Vector2 = visual_config["reverse_light_lens_size"]
	var outward_angle: float = visual_config.get("reverse_light_outward_angle", 0.0)
	var lens_mesh := SphereMesh.new()
	lens_mesh.radial_segments = 16
	lens_mesh.rings = 8
	var lens_material := StandardMaterial3D.new()
	lens_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lens_material.albedo_color = Color(0.88, 0.90, 0.94)
	lens_material.emission_enabled = true
	lens_material.emission = Color.WHITE
	lens_material.emission_energy_multiplier = reverse_light_glow
	lens_mesh.material = lens_material

	for position: Vector3 in positions:
		var mount := Node3D.new()
		mount.name = "Right" if position.x > 0.0 else "Left"
		mount.position = position
		mount.rotation_degrees.y = -signf(position.x) * outward_angle
		reverse_light_assembly.add_child(mount)

		var lens := MeshInstance3D.new()
		lens.name = "Lens"
		lens.mesh = lens_mesh
		lens.scale = Vector3(lens_size.x, lens_size.y, 0.006)
		lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mount.add_child(lens)

		var light := SpotLight3D.new()
		light.name = "ReverseLight"
		light.position.z = -0.01
		light.rotation_degrees.x = -12.0
		light.light_energy = reverse_light_intensity
		light.spot_range = reverse_light_range
		light.spot_angle = 40.0
		mount.add_child(light)


func get_visual_body_transform() -> Transform3D:
	if body_roll_pivot == null:
		return car.global_transform

	# Return the car's frame at rest, carried along by the full motion of the body pivot.
	return body_roll_pivot.global_transform * body_pivot_rest_transform.affine_inverse()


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


func update_body_attitude(delta: float, movement_velocity: Vector3) -> void:
	if body_roll_pivot == null:
		return

	if not body_roll_enabled and not body_pitch_enabled:
		body_roll_angle = 0.0
		reset_body_pitch()
		roll_was_enabled = false
		has_body_velocity_sample = false
		return

	movement_velocity.y = 0.0
	# Detect pose changes outside move_and_slide without counting the tick's travel.
	var movement_start := car.global_position - car.get_position_delta()
	var teleported := has_body_velocity_sample and (
		movement_start.distance_to(previous_body_position) > BODY_TELEPORT_DISTANCE
	)
	# Drop contact impulses and resume with a fresh velocity sample.
	var can_sample := car.is_on_floor() and not car.is_on_wall() and not car.is_on_ceiling()
	var target_roll: float = 0.0
	var requested_pitch: float = 0.0

	if teleported:
		body_roll_angle = 0.0
		reset_body_pitch()
	elif can_sample and has_body_velocity_sample:
		var forward: Vector3 = car.get_forward()
		var velocity_change := movement_velocity - previous_body_velocity
		if body_roll_enabled and roll_was_enabled:
			var right := Vector3.UP.cross(forward)
			var lateral_acceleration := velocity_change.dot(right) / delta
			target_roll = deg_to_rad(body_roll_max_degrees) * clampf(
				lateral_acceleration / full_roll_acceleration, -1.0, 1.0
			)
		if body_pitch_enabled:
			requested_pitch = get_requested_pitch(
				velocity_change.dot(forward) / delta,
				previous_body_velocity.dot(forward)
			)

	previous_body_position = car.global_position
	previous_body_velocity = movement_velocity
	has_body_velocity_sample = can_sample and not teleported
	roll_was_enabled = body_roll_enabled

	if body_roll_enabled:
		var weight := 1.0 - exp(-body_roll_response * delta)
		body_roll_angle = lerpf(body_roll_angle, target_roll, weight)
	else:
		body_roll_angle = 0.0

	if body_pitch_enabled:
		update_body_pitch(delta, requested_pitch)
	else:
		reset_body_pitch()


func update_bodywork_transform(delta: float, grass_strength: float, speed_kmh: float) -> void:
	if body_roll_pivot == null:
		return

	var body_basis := body_roll_rest_basis * Basis(Vector3.BACK, body_roll_angle)
	if body_pitch_angle != 0.0:
		body_basis *= Basis(Vector3.RIGHT, body_pitch_angle)
	var body_position := body_pivot_rest_position

	if terrain_vibration_enabled and grass_strength > 0.0 and speed_kmh > VIBRATION_MIN_SPEED_KMH:
		var strength := vibration_intensity * grass_strength * smoothstep(
			VIBRATION_MIN_SPEED_KMH, vibration_speed_sensitivity, speed_kmh
		)
		terrain_noise_position += delta * vibration_frequency
		var lift := terrain_noise.get_noise_2d(terrain_noise_position, 0.0) * 0.01 * strength
		var angle_scale := deg_to_rad(0.25) * strength
		var pitch := terrain_noise.get_noise_2d(terrain_noise_position, 31.0) * angle_scale
		var roll := terrain_noise.get_noise_2d(terrain_noise_position, 67.0) * angle_scale
		body_position += body_roll_rest_basis * Vector3(0.0, lift, 0.0)
		body_basis *= Basis(Vector3.BACK, roll) * Basis(Vector3.RIGHT, pitch)

	body_roll_pivot.transform = Transform3D(body_basis, body_position)


func get_requested_pitch(longitudinal_acceleration: float, prior_forward_speed: float) -> float:
	var braking := longitudinal_acceleration * prior_forward_speed < 0.0
	var max_degrees := maximum_braking_pitch if braking else maximum_acceleration_pitch
	var sensitivity := (
		braking_deceleration_for_full_pitch if braking else acceleration_for_full_pitch
	)
	return -deg_to_rad(max_degrees) * clampf(longitudinal_acceleration / sensitivity, -1.0, 1.0)


func update_body_pitch(delta: float, requested_pitch: float) -> void:
	# Smooth brief acceleration changes before applying the weight transfer.
	var input_weight := 1.0 - exp(-2.0 * body_pitch_response * delta)
	var recovery_weight := 1.0 - exp(-body_pitch_recovery_response * delta)
	filtered_pitch = lerpf(filtered_pitch, requested_pitch, input_weight)
	settled_pitch = lerpf(settled_pitch, filtered_pitch, recovery_weight)

	# Reduce sustained pitch without turning recovery into a lean in the opposite direction.
	var direction := signf(filtered_pitch)
	var settled_magnitude := maxf(settled_pitch * direction, 0.0)
	var target_magnitude := maxf(
		absf(filtered_pitch) - settled_magnitude * (1.0 - sustained_pitch_fraction),
		0.0
	)
	var target_pitch := direction * target_magnitude
	var weight := recovery_weight
	if absf(target_pitch) > absf(body_pitch_angle):
		weight = 1.0 - exp(-body_pitch_response * delta)
	body_pitch_angle = lerpf(body_pitch_angle, target_pitch, weight)


func reset_body_pitch() -> void:
	body_pitch_angle = 0.0
	filtered_pitch = 0.0
	settled_pitch = 0.0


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
