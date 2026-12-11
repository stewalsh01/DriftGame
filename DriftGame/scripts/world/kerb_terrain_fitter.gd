@tool
extends RefCounted

const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
const Kerb = preload("res://DriftGame/scripts/world/track_kerb.gd")
const CLEARANCE: float = 0.045
const HEIGHT_EPSILON: float = 0.0001


static func plan(road: MeshInstance3D, terrain: Terrain3D, previous: Dictionary[Vector2i, Vector2]) -> Dictionary:
	var footprint := TrackSurface.new()
	for kerb in Kerb.find_for_road(road):
		footprint.add_mesh(kerb, kerb.build_kerb_mesh(true))
	var asphalt := TrackSurface.new()
	if not footprint.faces.is_empty():
		asphalt.add_mesh(road, road.mesh)
	var spacing := terrain.get_vertex_spacing()
	var support := spacing * 1.42
	var reach := support + spacing * 2.0
	var nearest := find_nearby_vertices(footprint.faces, spacing, reach)
	var affected: Dictionary = nearest.duplicate()
	affected.merge(previous)

	var before: Dictionary[Vector2i, float] = {}
	var after: Dictionary[Vector2i, float] = {}
	var fitted: Dictionary[Vector2i, Vector2] = {}
	for key: Vector2i in affected:
		var point := Vector2(key) * spacing
		var world := Vector3(point.x, 0.0, point.y)
		var current := terrain.data.get_height(world)
		if is_nan(current):
			continue
		var last: Vector2 = previous.get(key, Vector2(current, current))
		# Preserve independent terrain edits made since the last fit.
		var original := last.x if absf(current - last.y) < HEIGHT_EPSILON else current
		var height := original
		if nearest.has(key):
			var sample: Vector2 = nearest[key]
			var weight := 1.0 - smoothstep(support, reach, sqrt(sample.x))
			var target := sample.y - CLEARANCE
			var road_face := asphalt.sample(Vector3(world.x, original, world.z), 2.0)
			if road_face != null:
				# Terrain beneath asphalt can be cleared, but never raised into the road.
				target = minf(original, minf(target, road_face.height_at(point) - CLEARANCE))
			height = lerpf(original, target, weight)
			if absf(height - original) >= HEIGHT_EPSILON:
				fitted[key] = Vector2(original, height)
			else:
				height = original
		if absf(height - current) >= HEIGHT_EPSILON:
			before[key] = current
			after[key] = height
	return {"before": before, "after": after, "fitted": fitted}


static func find_nearby_vertices(
	faces: Array[TrackSurface.Face], spacing: float, reach: float
) -> Dictionary[Vector2i, Vector2]:
	var nearest: Dictionary[Vector2i, Vector2] = {}
	var reach_squared := reach * reach
	for face in faces:
		var bounds := face.bounds().grow(reach)
		var first := Vector2i((bounds.position / spacing).ceil())
		var last := Vector2i((bounds.end / spacing).floor())
		for x in range(first.x, last.x + 1):
			for z in range(first.y, last.y + 1):
				var key := Vector2i(x, z)
				var point := Vector2(key) * spacing
				var distance := face.distance_squared_to(point)
				if distance >= reach_squared:
					continue
				var height := face.height_at(point)
				var old: Vector2 = nearest.get(key, Vector2(INF, INF))
				if distance < old.x or (is_equal_approx(distance, old.x) and height < old.y):
					nearest[key] = Vector2(distance, height)
	return nearest


static func apply_heights(terrain: Terrain3D, heights: Dictionary[Vector2i, float]) -> void:
	if heights.is_empty():
		return
	var spacing := terrain.get_vertex_spacing()
	var regions: Dictionary[Vector2i, bool] = {}
	for key in heights:
		var world := Vector3(key.x * spacing, 0.0, key.y * spacing)
		terrain.data.set_height(world, heights[key])
		regions[terrain.data.get_region_location(world)] = true
	for region in regions:
		terrain.data.set_region_modified(region, true)
	terrain.data.update_maps(Terrain3DRegion.TYPE_HEIGHT)
	var collision := terrain.get_collision()
	if collision != null and collision.is_enabled():
		collision.update(true)
