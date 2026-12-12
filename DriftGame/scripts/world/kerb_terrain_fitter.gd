@tool
extends RefCounted

const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
static func shape_terrain(
	footprint: TrackSurface, asphalt: TrackSurface, spacing: float, clearance: float,
	base_height: Callable, heights: Dictionary[Vector2i, float], preserve_verge: bool
) -> void:
	var support := 0.0 if preserve_verge else spacing * 1.42
	var reach := spacing * 1.42 if preserve_verge else support + spacing * 2.0
	var nearest := find_nearby_vertices(footprint.faces, spacing, reach, preserve_verge)
	for key in nearest:
		var point := Vector2(key) * spacing
		var world := Vector3(point.x, 0.0, point.y)
		var original: float = base_height.call(key)
		if not is_finite(original):
			continue
		var sample: Vector2 = nearest[key]
		var weight := 1.0 - smoothstep(support, reach, sqrt(sample.x))
		var target := sample.y - clearance
		var road_face := asphalt.sample(Vector3(world.x, original, world.z), INF)
		if road_face != null:
			if preserve_verge:
				continue
			target = minf(original, minf(target, road_face.height_at(point) - clearance))
		heights[key] = lerpf(original, target, weight)


static func find_nearby_vertices(
	faces: Array[TrackSurface.Face], spacing: float, reach: float, preserve_verge: bool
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
				var closest := face.closest_point(point)
				var distance := closest.distance_squared_to(point)
				if distance >= reach_squared:
					continue
				# In a generated verge, ease in from the actual kerb edge.
				# Extending a steep triangle's plane can cut into the verge.
				var height := face.height_at(closest if preserve_verge else point)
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
