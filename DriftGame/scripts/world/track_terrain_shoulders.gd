@tool
extends RefCounted

const RoadStrip = preload("res://DriftGame/scripts/world/road_strip.gd")
const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")


static func plan(
	road: MeshInstance3D, strip: RoadStrip.Data, asphalt: TrackSurface,
	spacing: float, base_height: Callable, settings: Dictionary
) -> Dictionary[Vector2i, float]:
	var candidates: Dictionary[Vector2i, Vector3] = {}
	var verge_distances: Dictionary[Vector2i, float] = {}
	var kerbs := TrackKerb.find_for_road(road)
	for side in range(2):
		var width: float = settings.left_verge_width if side == 0 else settings.right_verge_width
		var degrees: float = settings.left_verge_cross_slope if side == 0 else settings.right_verge_cross_slope
		var cross_slope := tan(deg_to_rad(degrees))
		var edges := PackedVector3Array()
		var outward := PackedVector2Array()
		var blend_widths := PackedFloat32Array()
		var verge_ends := PackedFloat32Array()
		var banks := PackedFloat32Array()
		for i in range(side, strip.vertices.size(), 2):
			var edge := road.to_global(strip.vertices[i])
			var other := road.to_global(strip.vertices[i + 1 - 2 * side])
			var direction := Vector2(edge.x - other.x, edge.z - other.z).normalized()
			var bank := (edge.y - other.y) / maxf(Vector2(edge.x - other.x, edge.z - other.z).length(), 0.001)
			banks.append(bank)
			var station := floori(i / 2.0) * strip.spacing
			var kerb_extent := 0.0
			for kerb in kerbs:
				var along := station - kerb.start_distance
				if strip.closed:
					along = fposmod(along, strip.length)
				if kerb.track_side == side and along >= 0.0 and along <= kerb.kerb_length:
					kerb_extent = maxf(kerb_extent, kerb.road_edge_offset + kerb.width)
			verge_ends.append(width + kerb_extent)
			edges.append(edge)
			outward.append(direction)
			var outer_height := edge.y + kerb_extent * bank + width * cross_slope
			blend_widths.append(get_blend_width(settings, edge, direction, width + kerb_extent, outer_height, spacing, base_height))
		for i in range(edges.size() - 1):
			var a := edges[i]
			var b := edges[i + 1]
			for band in range(2):
				var inner_a := 0.0 if band == 0 else verge_ends[i]
				var inner_b := 0.0 if band == 0 else verge_ends[i + 1]
				var start := Vector2(a.x, a.z) + outward[i] * inner_a
				var finish := Vector2(b.x, b.z) + outward[i + 1] * inner_b
				var reach_a := verge_ends[i] if band == 0 else blend_widths[i]
				var reach_b := verge_ends[i + 1] if band == 0 else blend_widths[i + 1]
				var outer_a := start + outward[i] * reach_a
				var outer_b := finish + outward[i + 1] * reach_b
				var bounds := Rect2(start, Vector2.ZERO).expand(finish)
				bounds = bounds.expand(outer_a).expand(outer_b)
				var first := Vector2i((bounds.position / spacing).floor())
				var last := Vector2i((bounds.end / spacing).ceil())
				for x in range(first.x, last.x + 1):
					for z in range(first.y, last.y + 1):
						var key := Vector2i(x, z)
						var point := Vector2(key) * spacing
						# Interpolate along the same cross-sections as the road.
						# A nearest edge can select a different elevation on a bend.
						var uv := triangle_weights(point, start, finish, outer_a)
						var t := uv.x
						var distance := uv.y * reach_a
						if uv.x < 0.0:
							uv = triangle_weights(point, outer_b, outer_a, finish)
							if uv.x < 0.0:
								continue
							t = 1.0 - uv.x
							distance = uv.x * reach_a + (1.0 - uv.x - uv.y) * reach_b
						distance += lerpf(inner_a, inner_b, t)
						var verge_end := lerpf(verge_ends[i], verge_ends[i + 1], t)
						var blend_width := lerpf(blend_widths[i], blend_widths[i + 1], t)
						if distance >= verge_end + blend_width:
							continue
						var blend := clampf((distance - verge_end) / blend_width, 0.0, 1.0)
						var weight := 1.0 - lerpf(blend, smoothstep(0.0, 1.0, blend), settings.shoulder_smoothing)
						var old: Vector3 = candidates.get(key, Vector3(INF, 0.0, 0.0))
						# Keep a nearby track's flat verge clear of the blend.
						if (old.z == 1.0 and weight < 1.0) or (distance >= old.x and (weight < 1.0 or old.z == 1.0)):
							continue
						var extent := maxf(0.0, verge_end - width)
						var height := lerpf(a.y, b.y, t) + minf(distance, extent) * lerpf(banks[i], banks[i + 1], t)
						height += clampf(distance - extent, 0.0, width) * cross_slope
						candidates[key] = Vector3(distance, height, weight)
						verge_distances[key] = distance - extent

	var result: Dictionary[Vector2i, float] = {}
	for key in candidates:
		var original: float = base_height.call(key)
		if not is_finite(original):
			continue
		var point := Vector2(key) * spacing
		if asphalt.sample(Vector3(point.x, original, point.y), INF) != null:
			continue
		var candidate: Vector3 = candidates[key]
		result[key] = lerpf(original, candidate.y, candidate.z)
	# Keep the pavement and inner verge pinned. Where two grades compete,
	# allow the outer verge to give up width before creating a vertical step.
	var slope_step := tan(deg_to_rad(settings.blend_slope_target)) * spacing
	var boundary: Dictionary[Vector2i, float] = {}
	for iteration in range(48 if slope_step > 0.0 else 4):
		var smooth := result.duplicate()
		var largest_change := 0.0
		for key in result:
			var weight := candidates[key].z
			var mobility := smoothstep(spacing, 2.5 * spacing, verge_distances[key])
			if weight >= 1.0 and (mobility <= 0.0 or slope_step <= 0.0):
				continue
			var total: float = result[key] * 2.0
			var count := 2
			var lower := -INF
			var upper := INF
			for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var neighbour: Vector2i = key + offset
				if not result.has(neighbour) and not boundary.has(neighbour):
					var pos := Vector2(neighbour) * spacing
					var face := asphalt.sample(Vector3(pos.x, 0.0, pos.y), INF)
					boundary[neighbour] = face.height_at(pos) - settings.road_clearance if face != null else base_height.call(neighbour)
				var height: float = result[neighbour] if result.has(neighbour) else boundary[neighbour]
				if is_finite(height):
					total += height
					count += 1
					lower = maxf(lower, height - slope_step)
					upper = minf(upper, height + slope_step)
			var target: float = result[key]
			if iteration < 4:
				target = lerpf(target, total / count, 4.0 * weight * (1.0 - weight))
			if slope_step > 0.0:
				var graded := clampf(target, lower, upper) if lower <= upper else (lower + upper) * 0.5
				target = lerpf(target, graded, 0.75 * mobility)
			smooth[key] = target
			largest_change = maxf(largest_change, absf(target - result[key]))
		result = smooth
		if largest_change < 0.0001:
			break
	return result


static func triangle_weights(point: Vector2, a: Vector2, b: Vector2, c: Vector2) -> Vector2:
	var axis := b - a
	var across := c - a
	var area := axis.cross(across)
	if absf(area) > 0.000001:
		var offset := point - a
		var u := offset.cross(across) / area
		var v := axis.cross(offset) / area
		if u >= -0.00001 and v >= -0.00001 and u + v <= 1.00001:
			return Vector2(maxf(u, 0.0), maxf(v, 0.0))
	return Vector2(-1, -1)


static func get_blend_width(
	settings: Dictionary, edge: Vector3, direction: Vector2, width: float,
	verge_height: float, spacing: float, base_height: Callable
) -> float:
	var blend_width: float = settings.shoulder_width
	if settings.blend_slope_target <= 0.0:
		return blend_width
	var outer := Vector2(edge.x, edge.z) + direction * (width + blend_width)
	var ground: float = base_height.call(Vector2i((outer / spacing).round()))
	if not is_finite(ground):
		return blend_width
	# Smoothstep has a steeper midpoint than a linear blend. Treat this
	# as a slope target, with limited widening to preserve landscaping.
	var smoothing_factor: float = 1.0 + 0.5 * settings.shoulder_smoothing
	var needed := absf(ground - verge_height) * smoothing_factor / tan(deg_to_rad(settings.blend_slope_target))
	return clampf(needed, blend_width, maxf(48.0, blend_width))


static func seat_asphalt(
	asphalt: TrackSurface, spacing: float, clearance: float, read_height: Callable,
	heights: Dictionary[Vector2i, float]
) -> void:
	var pavement: Dictionary[Vector2i, float] = {}
	for face in asphalt.faces:
		var bounds := face.bounds()
		var first := Vector2i((bounds.position / spacing).ceil())
		var last := Vector2i((bounds.end / spacing).floor())
		for x in range(first.x, last.x + 1):
			for z in range(first.y, last.y + 1):
				var key := Vector2i(x, z)
				var point := Vector2(key) * spacing
				if not face.contains(point) or not is_finite(read_height.call(key)):
					continue
				var target := face.height_at(point) - clearance
				pavement[key] = minf(pavement.get(key, INF), target)
	# Join the banked road to its verge on both sides of the heightmap edge
	# cell, including where the existing ground sits far below the asphalt.
	heights.merge(pavement, true)
