@tool
extends RefCounted

const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
const EPSILON: float = 0.0001
const CORNERS: Array[Vector2i] = [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.ONE, Vector2i.DOWN]


static func enforce(
	surface: TrackSurface, spacing: float, clearance: float,
	read_height: Callable, heights: Dictionary[Vector2i, float],
	limit: Dictionary = {}, asphalt: TrackSurface = null
) -> void:

	var allowed_cells: Dictionary[Vector2i, bool] = {}
	for key: Vector2i in limit:
		for corner in CORNERS:
			allowed_cells[key - corner] = true
	for face in surface.faces:
		var bounds := face.bounds()
		var first := Vector2i((bounds.position / spacing).floor())
		var last := Vector2i((bounds.end / spacing).ceil()) - Vector2i.ONE
		for x in range(first.x, last.x + 1):
			for z in range(first.y, last.y + 1):
				var cell := Vector2i(x, z)
				if not allowed_cells.is_empty() and not allowed_cells.has(cell):
					continue
				enforce_cell(face, cell, spacing, clearance, read_height, heights, asphalt)


static func enforce_cell(
	face: TrackSurface.Face, cell: Vector2i, spacing: float, clearance: float,
	read_height: Callable, heights: Dictionary[Vector2i, float], asphalt: TrackSurface
) -> void:
	var points := PackedVector2Array()
	var excess := PackedFloat64Array()
	var origin := Vector2(cell) * spacing
	for corner in CORNERS:
		var key := cell + corner
		var point := Vector2(key) * spacing
		var current: float = heights[key] if heights.has(key) else read_height.call(key)
		if not is_finite(current):
			return
		points.append(point)
		excess.append(current - face.height_at(point) + clearance)
	if maxf(maxf(excess[0], excess[1]), maxf(excess[2], excess[3])) <= EPSILON:
		return

	# Check the overlap, not just vertices directly underneath the pavement.
	# A heightmap sample outside the edge can still lift the terrain over it.
	var overlaps := Geometry2D.intersect_polygons(points, face.footprint)
	if asphalt != null and not overlaps.is_empty():
		# The asphalt already protects shared cells. A buried kerb lip must
		# not lower the ground under a higher paved surface.
		for road_face in asphalt.faces_in(Rect2(origin, Vector2.ONE * spacing)):
			var exposed: Array[PackedVector2Array] = []
			for overlap in overlaps:
				exposed.append_array(Geometry2D.clip_polygons(overlap, road_face.footprint))
			overlaps = exposed
			if overlaps.is_empty():
				return
	for overlap in overlaps:
		var local := PackedVector2Array()
		for point in overlap:
			local.append((point - origin) / spacing)
		var intrusion := max_excess(local, excess)
		if intrusion <= EPSILON:
			continue
		# Find the smallest correction along this set of offending samples.
		# Fully clamping every supporting corner can dig a trough outside a
		# banked edge even where only a small fraction of its cell overlaps.
		var low := 0.0
		var high := 1.0
		var trial := excess.duplicate()
		var reductions := excess.duplicate()
		for i in range(CORNERS.size()):
			reductions[i] = maxf(excess[i], 0.0)
		if asphalt != null:
			# Preserve support under the asphalt when a shared kerb cell can
			# be cleared by cutting its roadside samples alone.
			var roadside := reductions.duplicate()
			for i in range(CORNERS.size()):
				var sample := Vector3(points[i].x, 0.0, points[i].y)
				if asphalt.sample(sample, INF) != null:
					roadside[i] = 0.0
				trial[i] = excess[i] - roadside[i]
			if max_excess(local, trial) <= EPSILON * 0.25:
				reductions = roadside
		# A narrow sliver may be millimetres too high while its extended
		# plane is metres below a corner. Bound the cut by the measured intrusion.
		var largest := maxf(maxf(reductions[0], reductions[1]), maxf(reductions[2], reductions[3]))
		if largest > maxf(0.08, intrusion * 3.0):
			for i in range(CORNERS.size()):
				reductions[i] = minf(reductions[i], intrusion)
				trial[i] = excess[i] - reductions[i]
			var residual := maxf(0.0, max_excess(local, trial))
			for i in range(CORNERS.size()):
				reductions[i] += residual
		for _step in range(12):
			var amount := (low + high) * 0.5
			for i in range(CORNERS.size()):
				trial[i] = excess[i] - reductions[i] * amount
			if max_excess(local, trial) > EPSILON * 0.25:
				low = amount
			else:
				high = amount
		for i in range(CORNERS.size()):
			if reductions[i] > 0.0:
				excess[i] -= reductions[i] * high
				heights[cell + CORNERS[i]] = face.height_at(points[i]) - clearance + excess[i]
	return


static func max_excess(polygon: PackedVector2Array, h: PackedFloat64Array) -> float:
	var worst := -INF
	for i in range(polygon.size()):
		var a := polygon[i]
		var b := polygon[(i + 1) % polygon.size()]
		# Terrain3D height queries are bilinear. Check both rendered triangle
		# splits too, including where a diagonal intersects the clipping edge.
		worst = maxf(worst, maxf(triangle_rise(a, h), bilinear_rise(a, h)))
		for diagonal in [0, 1]:
			var start := Vector2.ZERO if diagonal == 0 else Vector2.RIGHT
			var finish := Vector2.ONE if diagonal == 0 else Vector2.DOWN
			var crossing: Variant = Geometry2D.segment_intersects_segment(a, b, start, finish)
			if crossing is Vector2:
				worst = maxf(worst, triangle_rise(crossing, h))
		# Bilinear interpolation along an oblique edge is a quadratic.
		var first := bilinear_rise(a, h)
		var last := bilinear_rise(b, h)
		var curvature := 2.0 * (first + last - 2.0 * bilinear_rise(a.lerp(b, 0.5), h))
		if curvature < -EPSILON:
			var peak := -(last - first - curvature) / (2.0 * curvature)
			if peak > 0.0 and peak < 1.0:
				worst = maxf(worst, bilinear_rise(a.lerp(b, peak), h))
	return worst


static func bilinear_rise(p: Vector2, h: PackedFloat64Array) -> float:
	return lerpf(lerpf(h[0], h[1], p.x), lerpf(h[3], h[2], p.x), p.y)


static func triangle_rise(p: Vector2, h: PackedFloat64Array) -> float:
	var main: float
	if p.x >= p.y:
		main = (1.0 - p.x) * h[0] + (p.x - p.y) * h[1] + p.y * h[2]
	else:
		main = (1.0 - p.y) * h[0] + (p.y - p.x) * h[3] + p.x * h[2]
	var other: float
	if p.x + p.y <= 1.0:
		other = (1.0 - p.x - p.y) * h[0] + p.x * h[1] + p.y * h[3]
	else:
		other = (1.0 - p.y) * h[1] + (p.x + p.y - 1.0) * h[2] + (1.0 - p.x) * h[3]
	return maxf(main, other)
