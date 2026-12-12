@tool
extends MeshInstance3D

signal road_mesh_regenerated

const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
const KerbTerrainFitter = preload("res://DriftGame/scripts/world/kerb_terrain_fitter.gd")
const Kerb = preload("res://DriftGame/scripts/world/track_kerb.gd")
const Barrier = preload("res://DriftGame/scripts/world/track_barrier.gd")
const KerbMeshLibrary = preload("res://DriftGame/scripts/world/kerb_mesh_library.gd")

@export_tool_button("Generate Road") var generate_button = update_road

@export_range(2.0, 30.0, 0.5) var road_width: float = 12.0:
	set(value):
		road_width = value
		update_road()

@export_range(0.25, 5.0, 0.25) var sample_distance: float = 1.0:
	set(value):
		sample_distance = value
		update_road()

@export var road_height_offset: float = 0.05:
	set(value):
		road_height_offset = value
		update_road()

@export_group("Road Banking")

@export_range(-45.0, 45.0, 0.5, "degrees")
var banking_angle: float = 0.0:
	set(value):
		banking_angle = value
		update_road()

@export_group("Terrain Blending")

@export_range(1.0, 20.0, 0.5) var shoulder_width: float = 5.0

@export_range(0.0, 1.0, 0.05) var shoulder_smoothing: float = 1.0

@export_tool_button("Generate Terrain Shoulders")
var generate_shoulders_button = generate_terrain_shoulders

@export_tool_button("Fit Terrain to Kerbs")
var fit_kerb_terrain_button = fit_terrain_to_kerbs

## Original and last fitted heights by terrain vertex, saved for refitting after a move or removal.
@export_storage var kerb_terrain_fit: Dictionary[Vector2i, Vector2] = {}
@export_storage var kerb_mesh_library: KerbMeshLibrary
@export_storage var barrier_mesh_library: KerbMeshLibrary
@export_storage var generated_library_revision: String = ""

var pending_kerbs: KerbMeshLibrary
var pending_barriers: KerbMeshLibrary

var _bank_point_distances := PackedFloat32Array()
var _bank_curve_id: int = -1

func _rebuild_bank_cache(curve: Curve3D) -> void:
	_bank_point_distances.clear()
	_bank_curve_id = curve.get_instance_id()
	var length: float = curve.get_baked_length()
	var sample_count: int = maxi(100, ceili(length / 0.5))
	for i in range(curve.point_count):
		var target: Vector3 = curve.get_point_position(i)
		var best_distance := 0.0
		var best_difference := INF
		for j in range(sample_count + 1):
			var d: float = length * float(j) / float(sample_count)
			var difference: float = target.distance_squared_to(curve.sample_baked(d))
			if difference < best_difference:
				best_difference = difference
				best_distance = d
		_bank_point_distances.append(best_distance)

func _ready() -> void:
	var road_path: Path3D = get_node_or_null("../RoadPath") as Path3D

	if road_path != null and road_path.curve != null:
		if not road_path.curve.changed.is_connected(update_road):
			road_path.curve.changed.connect(update_road)

	#update_road()


func _validate_property(property: Dictionary) -> void:
	# Keep legacy external references readable, and derive new ones from the scene's file path.
	if property.name in [&"kerb_mesh_library", &"barrier_mesh_library"]:
		property.usage &= ~PROPERTY_USAGE_STORAGE


func get_generated_library(is_barrier: bool) -> KerbMeshLibrary:
	var current := barrier_mesh_library if is_barrier else kerb_mesh_library
	if current != null or owner == null or owner.scene_file_path.is_empty():
		return current
	var suffix := "_barriers.res" if is_barrier else "_kerbs.res"
	var path := owner.scene_file_path.get_basename() + suffix
	if ResourceLoader.exists(path):
		current = ResourceLoader.load(path) as KerbMeshLibrary
		if is_barrier:
			barrier_mesh_library = current
		else:
			kerb_mesh_library = current
	return current


func _notification(what: int) -> void:
	if what == NOTIFICATION_EDITOR_PRE_SAVE:
		prepare_generated_save()
	elif what == NOTIFICATION_EDITOR_POST_SAVE and owner != null:
		finish_generated_save(owner.scene_file_path)


func prepare_generated_save() -> void:
	pending_kerbs = collect_generated_meshes(Kerb.find_for_road(self))
	pending_barriers = collect_generated_meshes(Barrier.find_for_road(self))
	if (
		not pending_kerbs.meshes.is_empty() or not pending_barriers.meshes.is_empty()
		or kerb_mesh_library != null or barrier_mesh_library != null or not generated_library_revision.is_empty()
	):
		var kerb_ids := pending_kerbs.meshes.keys()
		var barrier_ids := pending_barriers.meshes.keys()
		kerb_ids.sort()
		barrier_ids.sort()
		generated_library_revision = JSON.stringify([kerb_ids, barrier_ids]).sha256_text()


func finish_generated_save(scene_path: String) -> void:
	var kerbs := pending_kerbs
	var barriers := pending_barriers
	pending_kerbs = null
	pending_barriers = null
	if kerbs == null or barriers == null or generated_library_revision.is_empty():
		return
	# Save As sets the path after the first write. Verify that write succeeded
	# before touching either library, especially when the old path is retained.
	var marker := 'generated_library_revision = "%s"' % generated_library_revision
	if scene_path.is_empty() or not FileAccess.get_file_as_string(scene_path).replace("\r", "").contains("\n" + marker + "\n"):
		return
	var kerb_path := scene_path.get_basename() + "_kerbs.res"
	var barrier_path := scene_path.get_basename() + "_barriers.res"
	var result := publish_generated_library(kerbs, kerb_path)
	if result == OK and FileAccess.file_exists(kerb_path):
		kerb_mesh_library = ResourceLoader.load(kerb_path) as KerbMeshLibrary
	elif result != OK:
		push_error("Kerb library could not be saved. Authored settings were saved. Retry saving the scene: " + error_string(result))
	result = publish_generated_library(barriers, barrier_path)
	if result == OK and FileAccess.file_exists(barrier_path):
		barrier_mesh_library = ResourceLoader.load(barrier_path) as KerbMeshLibrary
	elif result != OK:
		push_error("Barrier library could not be saved. Authored settings were saved. Retry saving the scene: " + error_string(result))


func collect_generated_meshes(nodes: Array) -> KerbMeshLibrary:
	var library := KerbMeshLibrary.new()
	for node in nodes:
		if owner != null and node.owner != owner:
			continue
		node.rebuild_preview()
		var preview := node.mesh as ArrayMesh
		if preview == null:
			node.baked_mesh_id = ""
			continue
		var shape: ConcavePolygonShape3D
		if node is Barrier:
			shape = node.generated_shape
		var id := KerbMeshLibrary.mesh_id(preview, shape)
		node.baked_mesh_id = id
		library.meshes[id] = preview
		if shape != null:
			library.shapes[id] = shape
	return library


func publish_generated_library(library: KerbMeshLibrary, path: String) -> Error:
	var current: KerbMeshLibrary
	if FileAccess.file_exists(path):
		current = ResourceLoader.load(path) as KerbMeshLibrary
		if current == null:
			return ERR_FILE_UNRECOGNIZED
	elif library.meshes.is_empty():
		return OK

	if current != null and current.meshes.size() == library.meshes.size() and current.shapes.size() == library.shapes.size():
		var same := true
		for id in library.meshes:
			if not current.meshes.has(id) or current.shapes.has(id) != library.shapes.has(id):
				same = false
				break
		if same:
			return OK

	# Publish only a complete binary. A failed write leaves the prior file intact.
	var staging := "%s.%s-%s" % [path.get_basename(), OS.get_process_id(), Time.get_ticks_usec()]
	var temporary := staging + ".saving.res"
	var backup := staging + ".backup.res"
	var result := ResourceSaver.save(library, temporary, ResourceSaver.FLAG_COMPRESS)
	if result == OK and current != null:
		var uid := ResourceLoader.get_resource_uid(path)
		if uid != ResourceUID.INVALID_ID:
			result = ResourceSaver.set_uid(temporary, uid)
	# Windows can remove the destination before a replacement rename succeeds.
	if result == OK and current != null:
		result = DirAccess.rename_absolute(path, backup)
	if result == OK:
		result = DirAccess.rename_absolute(temporary, path)
	if result != OK:
		if FileAccess.file_exists(backup) and DirAccess.rename_absolute(backup, path) != OK:
			push_error("The previous generated library is preserved at " + backup)
		if FileAccess.file_exists(temporary):
			DirAccess.remove_absolute(temporary)
		return result
	if FileAccess.file_exists(backup):
		DirAccess.remove_absolute(backup)
	library.take_over_path(path)
	return OK


func update_road() -> void:
	if not is_inside_tree():
		return

	var road_path: Path3D = get_node_or_null("../RoadPath") as Path3D
	var road_body: StaticBody3D = get_node_or_null(
		"../RoadCollision"
	) as StaticBody3D
	var collision_shape: CollisionShape3D = get_node_or_null(
		"../RoadCollision/CollisionShape3D"
	) as CollisionShape3D

	if road_path == null or road_path.curve == null:
		return

	var curve: Curve3D = road_path.curve

	if curve.point_count < 2:
		return

	var length: float = curve.get_baked_length()

	if length <= 0.0:
		return

	_rebuild_bank_cache(curve)

	var segment_count: int = maxi(
		3,
		ceili(length / sample_distance)
	)

	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	for i in range(segment_count + 1):
		var distance: float = length * float(i) / float(segment_count)

		var edges: Array[Vector3] = get_road_edges(
			road_path,
			distance
		)

		if edges.size() != 2:
			return

		var world_left: Vector3 = edges[0]
		var world_right: Vector3 = edges[1]

		vertices.append(to_local(world_left))
		vertices.append(to_local(world_right))

		uvs.append(Vector2(0.0, distance / TrackSurface.ROAD_UV_METRES))
		uvs.append(Vector2(road_width / TrackSurface.ROAD_UV_METRES, distance / TrackSurface.ROAD_UV_METRES))

		if i < segment_count:
			var base: int = i * 2

			indices.append_array([
				base, base + 2, base + 1,
				base + 1, base + 2, base + 3
			])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)

	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var generated_mesh := ArrayMesh.new()
	generated_mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES,
		arrays
	)

	mesh = generated_mesh

	# Use the same triangles for the road's collision.
	if collision_shape != null and road_body != null:
		var collision_vertices := PackedVector3Array()

		for index in indices:
			collision_vertices.append(vertices[index])

		var road_shape := ConcavePolygonShape3D.new()
		road_shape.set_faces(collision_vertices)

		# The collision body is a sibling of RoadMesh.
		# Convert vertices into the collision body's local space.
		if road_body.transform != transform:
			var transformed_vertices := PackedVector3Array()

			for vertex in collision_vertices:
				var world_vertex: Vector3 = to_global(vertex)
				transformed_vertices.append(road_body.to_local(world_vertex))

			road_shape.set_faces(transformed_vertices)

		collision_shape.shape = road_shape

	road_mesh_regenerated.emit()

func get_road_edges(
	road_path: Path3D,
	distance: float
) -> Array[Vector3]:
	var curve: Curve3D = road_path.curve
	var length: float = curve.get_baked_length()

	if length <= 0.0:
		return []

	var previous_distance: float = distance - sample_distance
	var next_distance: float = distance + sample_distance

	if curve.closed:
		previous_distance = fposmod(previous_distance, length)
		next_distance = fposmod(next_distance, length)
	else:
		previous_distance = clampf(previous_distance, 0.0, length)
		next_distance = clampf(next_distance, 0.0, length)

	var previous: Vector3 = curve.sample_baked(previous_distance)
	var next: Vector3 = curve.sample_baked(next_distance)

	var direction: Vector3 = next - previous
	direction.y = 0.0

	if direction.length_squared() < 0.000001:
		direction = Vector3.FORWARD
	else:
		direction = direction.normalized()

	var side := Vector3(
		-direction.z,
		0.0,
		direction.x
	)

	var centre: Vector3 = road_path.to_global(
		curve.sample_baked(distance)
	)
	centre.y += road_height_offset

	var bank: float = clampf(
		get_bank_at_distance(curve, distance),
		deg_to_rad(-45.0),
		deg_to_rad(45.0)
	)

	var bank_height: float = tan(bank) * road_width * 0.5

	var left: Vector3 = centre - side * road_width * 0.5
	var right: Vector3 = centre + side * road_width * 0.5

	left.y -= bank_height
	right.y += bank_height

	return [left, right]

func get_bank_at_distance(curve: Curve3D, distance: float) -> float:
	var base_bank: float = deg_to_rad(banking_angle)
	var count: int = curve.point_count
	if count < 2:
		return base_bank

	# Flat tracks need no distance lookup at all.
	var has_tilt := false
	for i in range(count):
		if absf(curve.get_point_tilt(i)) > 0.000001:
			has_tilt = true
			break
	if not has_tilt:
		return base_bank

	var length: float = curve.get_baked_length()
	if length <= 0.0:
		return base_bank

	if _bank_curve_id != curve.get_instance_id() or _bank_point_distances.size() != count:
		_rebuild_bank_cache(curve)

	var sample_at: float = clampf(distance, 0.0, length)
	for i in range(count):
		var next_index: int = i + 1
		var start_distance: float = _bank_point_distances[i]
		var end_distance: float
		if next_index >= count:
			if not curve.closed:
				break
			next_index = 0
			end_distance = length
		else:
			end_distance = _bank_point_distances[next_index]
		if sample_at >= start_distance and sample_at <= end_distance:
			var span: float = end_distance - start_distance
			if span <= 0.0001:
				return base_bank + curve.get_point_tilt(i)
			var blend: float = (sample_at - start_distance) / span
			blend = blend * blend * (3.0 - 2.0 * blend)
			return base_bank + lerp_angle(curve.get_point_tilt(i), curve.get_point_tilt(next_index), blend)
	return base_bank


func get_width_at_distance(_curve: Curve3D, _distance: float) -> float:
	return road_width


func fit_terrain_to_kerbs() -> void:
	if not Engine.is_editor_hint():
		return
	var terrain := get_node_or_null("../../Terrain3D") as Terrain3D
	if terrain == null or terrain.data == null:
		push_warning("Fit Terrain to Kerbs requires this location's Terrain3D node.")
		return
	var fit := KerbTerrainFitter.plan(self, terrain, kerb_terrain_fit)
	if fit.after.is_empty() and fit.fitted == kerb_terrain_fit:
		return

	var undo := EditorInterface.get_editor_undo_redo()
	undo.create_action("Fit Terrain to Kerbs", UndoRedo.MERGE_DISABLE, self)
	undo.add_do_method(self, &"apply_kerb_terrain_fit", fit.after, fit.fitted)
	undo.add_undo_method(self, &"apply_kerb_terrain_fit", fit.before, kerb_terrain_fit)
	undo.commit_action()


func apply_kerb_terrain_fit(heights: Dictionary[Vector2i, float], fitted: Dictionary[Vector2i, Vector2]) -> void:
	if not Engine.is_editor_hint():
		return
	var terrain := get_node_or_null("../../Terrain3D") as Terrain3D
	if terrain != null and terrain.data != null:
		KerbTerrainFitter.apply_heights(terrain, heights)
		kerb_terrain_fit = fitted


func generate_terrain_shoulders() -> void:
	if not Engine.is_editor_hint():
		return

	var road_path := get_node_or_null("../RoadPath") as Path3D
	var terrain := get_node_or_null("../../Terrain3D") as Terrain3D

	if road_path == null or road_path.curve == null or terrain == null:
		push_error("RoadPath or Terrain3D not found.")
		return

	var curve: Curve3D = road_path.curve
	var length: float = curve.get_baked_length()

	if length <= 0.0:
		return

	_rebuild_bank_cache(curve)

	var data: Terrain3DData = terrain.data
	var half_width: float = road_width * 0.5
	var total_width: float = half_width + shoulder_width
	var segment_count: int = maxi(3, ceili(length / sample_distance))

	# Sample the road centreline in world coordinates.
	var road_points: Array[Vector3] = []
	var road_left_edges: Array[Vector3] = []
	var road_right_edges: Array[Vector3] = []

	# Sample the exact same road edges used by the road mesh.
	for i in range(segment_count + 1):
		var distance: float = length * float(i) / float(segment_count)

		var edges: Array[Vector3] = get_road_edges(
			road_path,
			distance
		)

		if edges.size() != 2:
			return

		var left: Vector3 = edges[0]
		var right: Vector3 = edges[1]

		road_left_edges.append(left)
		road_right_edges.append(right)
		road_points.append((left + right) * 0.5)

	# Find terrain pixels inside the road and shoulder area.
	var affected_pixels: Dictionary = {}

	for i in range(segment_count):
		var start: Vector3 = road_points[i]
		var finish: Vector3 = road_points[i + 1]

		var min_x: int = floori(minf(start.x, finish.x) - total_width - 1.0)
		var max_x: int = ceili(maxf(start.x, finish.x) + total_width + 1.0)
		var min_z: int = floori(minf(start.z, finish.z) - total_width - 1.0)
		var max_z: int = ceili(maxf(start.z, finish.z) + total_width + 1.0)

		for x in range(min_x, max_x + 1):
			for z in range(min_z, max_z + 1):
				affected_pixels[Vector2i(x, z)] = true

	var changes: Dictionary = {}

	for pixel: Vector2i in affected_pixels:
		var position_2d := Vector2(float(pixel.x), float(pixel.y))
		var nearest_distance: float = INF
		var nearest_side: float = 0.0
		var nearest_left: Vector3 = Vector3.ZERO
		var nearest_right: Vector3 = Vector3.ZERO

		# Find the closest point on any road segment.
		for i in range(segment_count):
			var start: Vector3 = road_points[i]
			var finish: Vector3 = road_points[i + 1]

			var a := Vector2(start.x, start.z)
			var b := Vector2(finish.x, finish.z)
			var segment := b - a

			var t: float = 0.0

			if segment.length_squared() > 0.000001:
				t = clampf(
					(position_2d - a).dot(segment) / segment.length_squared(),
					0.0,
					1.0
				)

			var nearest := a.lerp(b, t)
			var distance_to_road: float = position_2d.distance_to(nearest)

			if distance_to_road < nearest_distance:
				nearest_distance = distance_to_road

				nearest_left = road_left_edges[i].lerp(road_left_edges[i + 1], t)
				nearest_right = road_right_edges[i].lerp(road_right_edges[i + 1], t)

				if segment.length_squared() > 0.000001:
					nearest_side = segment.cross(position_2d - nearest) / segment.length()
				else:
					nearest_side = 0.0

		if nearest_distance > total_width:
			continue

		var terrain_position := Vector3(
			float(pixel.x),
			0.0,
			float(pixel.y)
		)

		var original_height: float = data.get_height(terrain_position)

		if is_nan(original_height):
			continue

		# Match the road's banked surface at this lateral position.
		# Calculate the height directly from the road's actual edges.
		var lateral_progress: float = clampf(
			(nearest_side + half_width) / road_width,
			0.0,
			1.0
		)

		var road_surface_height: float = lerpf(
			nearest_left.y,
			nearest_right.y,
			lateral_progress
		)

		var edge_progress: float = clampf(
			nearest_distance / half_width,
			0.0,
			1.0
		)

		var bank_angle: float = atan2(
			nearest_right.y - nearest_left.y,
			road_width
		)

		var bank_strength: float = clampf(
			absf(bank_angle) / deg_to_rad(25.0),
			0.0,
			1.0
		)

		# No edge clearance on flat roads.
		# Increase to 2 cm on heavily banked sections.
		var edge_clearance: float = lerpf(
			0.0,
			0.04,
			bank_strength
		)

		var clearance: float = lerpf(
			0.10,
			edge_clearance,
			edge_progress
		)

		# Additional clearance beneath steep banking.
		clearance += 0.03 * bank_strength * (1.0 - edge_progress)

		var target_height: float = road_surface_height - clearance

		var weight: float = 1.0

		if nearest_distance > half_width:
			var blend: float = clampf(
				(nearest_distance - half_width) / shoulder_width,
				0.0,
				1.0
			)

			var smooth_blend: float = blend * blend * (3.0 - 2.0 * blend)
			blend = lerpf(blend, smooth_blend, shoulder_smoothing)
			weight = 1.0 - blend

		changes[pixel] = lerpf(original_height, target_height, weight)

	# Apply each terrain pixel exactly once.
	for pixel: Vector2i in changes:
		data.set_height(
			Vector3(float(pixel.x), 0.0, float(pixel.y)),
			changes[pixel]
		)

	data.update_maps()

	print("Terrain shoulders generated: ", changes.size(), " pixels")
