@tool
class_name TrackBarrier
extends MeshInstance3D

const RoadStrip = preload("res://DriftGame/scripts/world/road_strip.gd")
const Pivot = preload("res://DriftGame/scripts/world/generated_track_pivot.gd")
const EPSILON: float = 0.0001
const POST_EMBED_DEPTH: float = 0.08
# Coordinates are rail depth and height as fractions of the Inspector settings.
const RAIL_PROFILE := [
	Vector2(0.19, 0.48), Vector2(0.0, 0.57), Vector2(0.0, 0.62),
	Vector2(0.57, 0.69), Vector2(0.57, 0.74), Vector2(0.0, 0.83),
	Vector2(0.0, 0.89), Vector2(0.19, 1.0), Vector2(0.48, 1.0),
	Vector2(1.0, 0.90), Vector2(1.0, 0.55), Vector2(0.48, 0.48),
]
const COLLISION_PROFILE := [Vector2(0.0, 0.0), Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0)]

enum TrackSide { LEFT, RIGHT }

@export var road_mesh: MeshInstance3D:
	set(value):
		disconnect_sources()
		road_mesh = value
		if is_node_ready() and Engine.is_editor_hint():
			connect_sources()
		queue_rebuild()
@export_range(0.0, 1000.0, 0.1, "or_greater", "suffix:m")
var start_distance: float = 0.0:
	set(value):
		start_distance = value
		queue_rebuild()
@export_range(0.1, 200.0, 0.1, "or_greater", "suffix:m")
var barrier_length: float = 24.0:
	set(value):
		barrier_length = value
		queue_rebuild()
@export var track_side: TrackSide = TrackSide.LEFT:
	set(value):
		track_side = value
		queue_rebuild()
@export_range(0.0, 25.0, 0.05, "or_greater", "suffix:m")
var road_edge_offset: float = 2.5:
	set(value):
		road_edge_offset = value
		queue_rebuild()
@export_range(0.2, 2.0, 0.01, "suffix:m")
var barrier_height: float = 0.75:
	set(value):
		barrier_height = value
		queue_rebuild()
@export_range(0.04, 0.6, 0.01, "suffix:m")
var barrier_thickness: float = 0.15:
	set(value):
		barrier_thickness = value
		queue_rebuild()
@export_range(0.5, 10.0, 0.1, "suffix:m")
var support_post_spacing: float = 2.0:
	set(value):
		support_post_spacing = value
		queue_rebuild()
@export_range(0.05, 0.5, 0.01, "suffix:m")
var support_post_width: float = 0.12:
	set(value):
		support_post_width = value
		queue_rebuild()
@export_range(0.1, 2.0, 0.05, "suffix:m")
var mesh_resolution: float = 0.5:
	set(value):
		mesh_resolution = value
		queue_rebuild()
@export var follow_terrain: bool = true:
	set(value):
		follow_terrain = value
		queue_rebuild()
@export_color_no_alpha var metal_colour: Color = Color("#b6bbc2"):
	set(value):
		metal_colour = value
		queue_rebuild()

@export var collision_enabled: bool = true:
	set(value):
		collision_enabled = value
		update_collider()
@export_tool_button("Rebuild Barrier") var rebuild_button = queue_rebuild

@export_storage var baked_mesh_id: String = ""
@export_storage var pivot_centered: bool = false
@export_storage var generated_shape: ConcavePolygonShape3D

var rebuild_queued: bool = false
var watched_terrain: Terrain3DData
var collider: CollisionShape3D
var updating_pivot: bool = false


func _ready() -> void:
	if mesh == null and not baked_mesh_id.is_empty() and is_instance_valid(road_mesh) and road_mesh.has_method("get_generated_library"):
		var library = road_mesh.get_generated_library(true)
		if library != null:
			mesh = library.meshes.get(baked_mesh_id)
			generated_shape = library.shapes.get(baked_mesh_id)
	if Engine.is_editor_hint() and mesh is ArrayMesh and generated_shape != null and not pivot_centered:
		apply_centered_geometry({"mesh": mesh, "shape": generated_shape}, global_transform)
	update_collider()
	if Engine.is_editor_hint():
		connect_sources()
		set_notify_local_transform(true)
		if mesh == null:
			queue_rebuild()


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED and not updating_pivot:
		queue_rebuild()


func _validate_property(property: Dictionary) -> void:
	if property.name in [&"mesh", &"generated_shape"]:
		property.usage &= ~PROPERTY_USAGE_STORAGE


func get_terrain() -> Terrain3D:
	if not is_instance_valid(road_mesh) or road_mesh.get_parent() == null:
		return null
	return road_mesh.get_node_or_null("../../Terrain3D") as Terrain3D


func connect_sources() -> void:
	if is_instance_valid(road_mesh) and road_mesh.has_signal("road_mesh_regenerated"):
		if not road_mesh.is_connected("road_mesh_regenerated", queue_rebuild):
			road_mesh.connect("road_mesh_regenerated", queue_rebuild)
	var terrain := get_terrain()
	if terrain != null and terrain.data != null:
		watched_terrain = terrain.data
		if not watched_terrain.height_maps_changed.is_connected(on_terrain_changed):
			watched_terrain.height_maps_changed.connect(on_terrain_changed)


func disconnect_sources() -> void:
	if is_instance_valid(road_mesh) and road_mesh.is_connected("road_mesh_regenerated", queue_rebuild):
		road_mesh.disconnect("road_mesh_regenerated", queue_rebuild)
	if watched_terrain != null and watched_terrain.height_maps_changed.is_connected(on_terrain_changed):
		watched_terrain.height_maps_changed.disconnect(on_terrain_changed)
	watched_terrain = null


func on_terrain_changed() -> void:
	if follow_terrain:
		queue_rebuild()


func queue_rebuild() -> void:
	if not Engine.is_editor_hint() or not is_node_ready() or rebuild_queued:
		return
	rebuild_queued = true
	rebuild_preview.call_deferred()


func rebuild_preview() -> void:
	if not rebuild_queued:
		return
	rebuild_queued = false
	if is_inside_tree():
		var frame := Pivot.reference_frame(self)
		apply_centered_geometry(build_geometry(frame.affine_inverse()), frame)
		update_collider()
		update_configuration_warnings()


func apply_centered_geometry(geometry: Dictionary, frame: Transform3D) -> void:
	if geometry.is_empty():
		mesh = null
		generated_shape = null
		return
	var centre: Vector3 = geometry.mesh.get_aabb().get_center()
	mesh = Pivot.centered_mesh(geometry.mesh, centre)
	generated_shape = Pivot.centered_shape(geometry.shape, centre)
	updating_pivot = true
	global_position = frame * centre
	updating_pivot = false
	pivot_centered = true


func update_collider() -> void:
	if not is_node_ready():
		return
	if (not collision_enabled or generated_shape == null) and collider == null:
		return
	if collider == null:
		var body := StaticBody3D.new()
		body.name = "BarrierCollision"
		add_child(body)
		collider = CollisionShape3D.new()
		body.add_child(collider)
	collider.shape = generated_shape if collision_enabled else null


func _get_configuration_warnings() -> PackedStringArray:
	if not is_instance_valid(road_mesh) or road_mesh == self:
		return ["Assign this Racetrack's generated RoadMesh."]
	if mesh == null and not rebuild_queued:
		return ["No barrier mesh. Check its road distance and the terrain coverage at its offset."]
	return []


static func find_for_road(source: MeshInstance3D) -> Array[TrackBarrier]:
	var barriers: Array[TrackBarrier] = []
	for node in source.get_parent().find_children("*", "MeshInstance3D", true, false):
		if node is TrackBarrier and node.road_mesh == source:
			barriers.append(node)
	return barriers


func build_geometry(world_to_local: Variant = null) -> Dictionary:
	if road_mesh == self:
		return {}
	var road := RoadStrip.read(road_mesh)
	if road == null:
		return {}
	var terrain := get_terrain() if follow_terrain else null
	if follow_terrain and (terrain == null or terrain.data == null):
		return {}

	var first := fposmod(start_distance, road.length) if road.closed else clampf(start_distance, 0.0, road.length)
	var length := minf(barrier_length, road.length if road.closed else road.length - first)
	if length <= EPSILON:
		return {}
	var loop := road.closed and is_equal_approx(length, road.length)
	var steps := maxi(1, ceili(length / maxf(0.1, mesh_resolution)))
	var centres := PackedVector3Array()
	var axes := PackedVector3Array()
	var post_path_length := 0.0
	for i in range(steps + 1):
		var distance := first + length * float(i) / float(steps)
		var frame := sample_frame(road, distance, terrain)
		if is_nan(frame[0].y):
			return {}
		if not centres.is_empty():
			var step := frame[0] - centres[-1]
			post_path_length += Vector2(step.x, step.z).length()
		centres.append(frame[0])
		axes.append(frame[1])

	var material := StandardMaterial3D.new()
	material.albedo_color = metal_colour
	material.metallic = 0.8
	material.roughness = 0.38
	var inverse: Transform3D = global_transform.affine_inverse() if world_to_local == null else world_to_local

	var rail := sweep(centres, axes, PackedVector2Array(RAIL_PROFILE), loop, inverse)
	rail.set_material(material)
	rail.generate_normals()
	rail.index()
	var generated := rail.commit()
	if not append_posts(generated, material, centres, axes, terrain, post_path_length, inverse):
		return {}

	# Use the same rows for the visible rail and its simplified collision envelope.
	var wall := sweep(centres, axes, PackedVector2Array(COLLISION_PROFILE), loop, inverse, POST_EMBED_DEPTH)
	var shape := wall.commit().create_trimesh_shape()
	return {"mesh": generated, "shape": shape}


func sample_frame(road: RoadStrip.Data, distance: float, terrain: Terrain3D) -> PackedVector3Array:
	var edges := RoadStrip.sample_edges(road.vertices, road.spacing, road.length, road.closed, distance)
	var edge := road_mesh.to_global(edges[track_side])
	var opposite := road_mesh.to_global(edges[1 - track_side])
	var outward := Vector3(edge.x - opposite.x, 0.0, edge.z - opposite.z).normalized()
	var centre := edge + outward * road_edge_offset
	if terrain != null:
		centre.y = terrain.data.get_height(centre)
	return PackedVector3Array([centre, outward])


func sweep(
	centres: PackedVector3Array, outward: PackedVector3Array, profile: PackedVector2Array,
	loop: bool, inverse: Transform3D, bottom_depth: float = 0.0
) -> SurfaceTool:
	var strip := SurfaceTool.new()
	strip.begin(Mesh.PRIMITIVE_TRIANGLES)
	var previous := section(centres[0], outward[0], profile, bottom_depth)
	var last := centres.size() - 1
	if not loop:
		append_cap(strip, previous, profile, centres[0] - centres[1], inverse)
	for i in range(1, centres.size()):
		var ring := section(centres[i], outward[i], profile, bottom_depth)
		for j in range(profile.size()):
			var k := (j + 1) % profile.size()
			strip.set_smooth_group(j)
			append_triangle(strip, previous[j], ring[j], previous[k], track_side == TrackSide.LEFT, inverse)
			append_triangle(strip, previous[k], ring[j], ring[k], track_side == TrackSide.LEFT, inverse)
		previous = ring
	if not loop:
		append_cap(strip, previous, profile, centres[last] - centres[last - 1], inverse)
	return strip


func section(
	centre: Vector3, outward: Vector3, profile: PackedVector2Array, bottom_depth: float
) -> PackedVector3Array:
	var ring := PackedVector3Array()
	for point in profile:
		var y := point.y * barrier_height if point.y > 0.0 else -bottom_depth
		ring.append(centre + outward * point.x * barrier_thickness + Vector3.UP * y)
	return ring


func append_cap(strip: SurfaceTool, ring: PackedVector3Array, profile: PackedVector2Array, normal: Vector3, inverse: Transform3D) -> void:
	strip.set_smooth_group(-1)
	var triangles := Geometry2D.triangulate_polygon(profile)
	for i in range(0, triangles.size(), 3):
		var a := ring[triangles[i]]
		var b := ring[triangles[i + 1]]
		var c := ring[triangles[i + 2]]
		append_triangle(strip, a, b, c, (c - a).cross(b - a).dot(normal) < 0.0, inverse)


func append_triangle(strip: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, flip: bool, inverse: Transform3D) -> void:
	strip.add_vertex(inverse * a)
	strip.add_vertex(inverse * (c if flip else b))
	strip.add_vertex(inverse * (b if flip else c))


func append_posts(
	generated: ArrayMesh, material: StandardMaterial3D, centres: PackedVector3Array,
	axes: PackedVector3Array, terrain: Terrain3D, path_length: float, inverse: Transform3D
) -> bool:
	var posts := SurfaceTool.new()
	posts.begin(Mesh.PRIMITIVE_TRIANGLES)
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var interval := maxf(0.5, support_post_spacing)
	var walked := 0.0
	var next_post := minf(interval, path_length) * 0.5
	var count := 0
	for i in range(1, centres.size()):
		var previous := centres[i - 1]
		var current := centres[i]
		var run := Vector2(current.x - previous.x, current.z - previous.z).length()
		while run > EPSILON and next_post <= walked + run:
			var weight := (next_post - walked) / run
			var axis := axes[i - 1].lerp(axes[i], weight).normalized()
			var beam := previous.lerp(current, weight)
			var foot := beam + axis * (barrier_thickness + support_post_width * 0.5)
			if terrain != null:
				foot.y = terrain.data.get_height(foot)
				if is_nan(foot.y):
					return false
			foot.y -= POST_EMBED_DEPTH
			var post_length := beam.y + barrier_height * 0.92 - foot.y
			if post_length > POST_EMBED_DEPTH:
				var basis := Basis(axis, Vector3.UP, axis.cross(Vector3.UP))
				basis = basis.scaled_local(Vector3(support_post_width, post_length, support_post_width))
				posts.append_from(box, 0, inverse * Transform3D(basis, foot + Vector3.UP * post_length * 0.5))
				count += 1
			next_post += interval
		walked += run
	if count > 0:
		posts.set_material(material)
		posts.commit(generated)
	return true
