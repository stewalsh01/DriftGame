@tool
extends MeshInstance3D

signal road_mesh_regenerated

const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
const KerbTerrainFitter = preload("res://DriftGame/scripts/world/kerb_terrain_fitter.gd")
const Kerb = preload("res://DriftGame/scripts/world/track_kerb.gd")
const Barrier = preload("res://DriftGame/scripts/world/track_barrier.gd")
const KerbMeshLibrary = preload("res://DriftGame/scripts/world/kerb_mesh_library.gd")
const TerrainEditor = preload("res://DriftGame/scripts/world/track_terrain_editor.gd")
const TerrainHistory = preload("res://DriftGame/scripts/world/track_terrain_history.gd")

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

## Persistent authored overrides. Inspector accessors also read the defaults
## when a tool script is reloaded into an existing scene.
@export_storage var terrain_setting_overrides: Dictionary = {}

@export_group("Terrain Blending")

@export_range(0.0, 0.2, 0.005, "suffix:m") var road_clearance: float = 0.04:
	get:
		return terrain_setting_overrides.get(&"road_clearance", 0.04)
	set(value):
		terrain_setting_overrides[&"road_clearance"] = value
@export_range(0.0, 20.0, 0.25, "suffix:m") var left_verge_width: float = 4.0:
	get:
		return terrain_setting_overrides.get(&"left_verge_width", 4.0)
	set(value):
		terrain_setting_overrides[&"left_verge_width"] = value
@export_range(0.0, 20.0, 0.25, "suffix:m") var right_verge_width: float = 4.0:
	get:
		return terrain_setting_overrides.get(&"right_verge_width", 4.0)
	set(value):
		terrain_setting_overrides[&"right_verge_width"] = value
@export_range(-15.0, 15.0, 0.5, "degrees") var left_verge_cross_slope: float = 0.0:
	get:
		return terrain_setting_overrides.get(&"left_verge_cross_slope", 0.0)
	set(value):
		terrain_setting_overrides[&"left_verge_cross_slope"] = value
@export_range(-15.0, 15.0, 0.5, "degrees") var right_verge_cross_slope: float = 0.0:
	get:
		return terrain_setting_overrides.get(&"right_verge_cross_slope", 0.0)
	set(value):
		terrain_setting_overrides[&"right_verge_cross_slope"] = value
## Base blend width measured from the outside edge of each verge.
@export_range(1.0, 20.0, 0.5, "suffix:m") var shoulder_width: float = 12.0:
	get:
		return terrain_setting_overrides.get(&"shoulder_width", 12.0)
	set(value):
		terrain_setting_overrides[&"shoulder_width"] = value
@export_range(0.0, 1.0, 0.05) var shoulder_smoothing: float = 1.0:
	get:
		return terrain_setting_overrides.get(&"shoulder_smoothing", 1.0)
	set(value):
		terrain_setting_overrides[&"shoulder_smoothing"] = value
## Slope target for widening the blend where space permits. Zero disables widening.
@export_range(0.0, 45.0, 0.5, "degrees") var blend_slope_target: float = 18.0:
	get:
		return terrain_setting_overrides.get(&"blend_slope_target", 18.0)
	set(value):
		terrain_setting_overrides[&"blend_slope_target"] = value

@export_tool_button("Generate Terrain Shoulders")
var generate_shoulders_button = generate_terrain_shoulders

@export_tool_button("Enforce Road Clearance")
var enforce_clearance_button = enforce_road_clearance

@export_tool_button("Fit Terrain to Kerbs")
var fit_kerb_terrain_button = fit_terrain_to_kerbs

@export_tool_button("Restore Terrain Before Generation")
var restore_terrain_button = restore_terrain_before_generation

@export_tool_button("Clear Kerb Restoration Data")
var clear_kerb_history_button = clear_kerb_restoration_data

## Legacy kerb snapshot, migrated to external history on the first terrain edit.
@export_storage var kerb_terrain_fit: Dictionary[Vector2i, Vector2] = {}
@export_storage var terrain_history_revision: String = ""
@export_storage var kerb_mesh_library: KerbMeshLibrary
@export_storage var barrier_mesh_library: KerbMeshLibrary
@export_storage var generated_library_revision: String = ""

var pending_kerbs: KerbMeshLibrary
var pending_barriers: KerbMeshLibrary
var terrain_history: TerrainHistory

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
		if not terrain_history_revision.is_empty():
			get_terrain_history()
		prepare_generated_save()
	elif what == NOTIFICATION_EDITOR_POST_SAVE and owner != null:
		finish_generated_save(owner.scene_file_path)
		save_terrain_history(owner.scene_file_path)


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

	return publish_binary(library, path, current != null)


func publish_binary(resource: Resource, path: String, replace_existing: bool) -> Error:
	# Publish only a complete binary. A failed write leaves the prior file intact.
	var staging := "%s.%s-%s" % [path.get_basename(), OS.get_process_id(), Time.get_ticks_usec()]
	var temporary := staging + ".saving.res"
	var backup := staging + ".backup.res"
	var result := ResourceSaver.save(resource, temporary, ResourceSaver.FLAG_COMPRESS)
	if result == OK and replace_existing:
		var uid := ResourceLoader.get_resource_uid(path)
		if uid != ResourceUID.INVALID_ID:
			result = ResourceSaver.set_uid(temporary, uid)
	# Windows can remove the destination before a replacement rename succeeds.
	if result == OK and replace_existing:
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
	resource.take_over_path(path)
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


func generate_terrain_shoulders() -> void:
	edit_terrain("Generate Terrain Shoulders", TerrainEditor.Action.SHOULDERS)


func enforce_road_clearance() -> void:
	edit_terrain("Enforce Road Clearance", TerrainEditor.Action.CLEARANCE)


func fit_terrain_to_kerbs() -> void:
	edit_terrain("Fit Terrain to Kerbs", TerrainEditor.Action.KERBS)


func restore_terrain_before_generation() -> void:
	edit_terrain("Restore Terrain Before Generation", TerrainEditor.Action.RESTORE)


func clear_kerb_restoration_data() -> void:
	if not Engine.is_editor_hint():
		return
	var history := get_terrain_history()
	if history == null or history.kerbs.is_empty():
		return
	var cleared := TerrainHistory.new()
	cleared.shoulders.assign(history.shoulders)
	commit_terrain_edit("Clear Kerb Restoration Data", {}, {}, history, cleared)


func edit_terrain(label: String, action: TerrainEditor.Action) -> void:
	if not Engine.is_editor_hint():
		return
	var terrain := get_node_or_null("../../Terrain3D") as Terrain3D
	if terrain == null or terrain.data == null:
		push_warning(label + " requires this location's Terrain3D node.")
		return
	var history := get_terrain_history()
	if history == null:
		return
	var planner := TerrainEditor.new()
	var plan := planner.plan(self, terrain, history, action)
	if plan.is_empty():
		return
	print("%s: %d terrain vertices changed. %s" % [label, plan.after.size(), planner.settings])
	if (plan.after.is_empty() and plan.history.shoulders == history.shoulders
		and plan.history.kerbs == history.kerbs and plan.history.kerb_footprints == history.kerb_footprints):
		return
	commit_terrain_edit(label, plan.before, plan.after, history, plan.history)


func commit_terrain_edit(
	label: String, before: Dictionary[Vector2i, float], after: Dictionary[Vector2i, float],
	previous: TerrainHistory, updated: TerrainHistory
) -> void:
	var undo := EditorInterface.get_editor_undo_redo()
	undo.create_action(label, UndoRedo.MERGE_DISABLE, self)
	undo.add_do_method(self, &"apply_terrain_edit", after, updated)
	undo.add_undo_method(self, &"apply_terrain_edit", before, previous)
	undo.commit_action()


func apply_terrain_edit(heights: Dictionary[Vector2i, float], history: TerrainHistory) -> void:
	if not Engine.is_editor_hint():
		return
	if not heights.is_empty():
		var terrain := get_node_or_null("../../Terrain3D") as Terrain3D
		if terrain == null or terrain.data == null:
			return
		KerbTerrainFitter.apply_heights(terrain, heights)
	terrain_history = history
	terrain_history_revision = history.revision()
	kerb_terrain_fit = {}


func get_terrain_history() -> TerrainHistory:
	if terrain_history != null:
		return terrain_history
	if not terrain_history_revision.is_empty():
		var scene_path := owner.scene_file_path if owner != null else ""
		if not scene_path.is_empty():
			var path := terrain_history_path(scene_path)
			if ResourceLoader.exists(path):
				var history := ResourceLoader.load(path) as TerrainHistory
				if history != null and history.revision() == terrain_history_revision:
					terrain_history = history
					return history
		push_error("Track terrain restoration data is missing or does not match this scene. Restore its terrain fit resource before editing.")
		return null
	var legacy := TerrainHistory.new()
	legacy.kerbs.assign(kerb_terrain_fit)
	return legacy


func terrain_history_path(scene_path: String) -> String:
	return scene_path.get_basename() + "_terrain_fit.res"


func save_terrain_history(scene_path: String) -> void:
	# Use the saved scene's final path, including when using Save As.
	# Skip ordinary saves when there is no history or the binary matches.
	if terrain_history_revision.is_empty() or scene_path.is_empty():
		return
	var marker := 'terrain_history_revision = "%s"' % terrain_history_revision
	if not FileAccess.get_file_as_string(scene_path).replace("\r", "").contains("\n" + marker + "\n"):
		return
	var path := terrain_history_path(scene_path)
	var exists := FileAccess.file_exists(path)
	if exists:
		var stored := ResourceLoader.load(path) as TerrainHistory
		if stored == null:
			push_error("Cannot replace an unrecognised terrain restoration resource at " + path)
			return
		if stored.revision() == terrain_history_revision:
			return
	# On Save As, load from the original path before writing to the destination.
	if terrain_history == null:
		push_error("Terrain restoration data was unavailable for this save. Reopen the original scene before trying again.")
		return
	# Save a new resource so the open scene's undo history keeps its own copy.
	var output := TerrainHistory.new()
	output.shoulders.assign(terrain_history.shoulders)
	output.kerbs.assign(terrain_history.kerbs)
	output.kerb_footprints.assign(terrain_history.kerb_footprints)
	var result := publish_binary(output, path, exists)
	if result != OK:
		push_error("Could not save terrain restoration data. Keep the scene open and retry saving: " + error_string(result))
