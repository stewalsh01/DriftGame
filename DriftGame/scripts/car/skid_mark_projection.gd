extends RefCounted

const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
const SURFACE_LIFT: float = 0.004
const EPSILON: float = 0.000001


static func project_faces(
	remaining: Array[PackedVector2Array], faces: Array[TrackSurface.Face],
	centre: Vector2, height_range: Vector2, projected: Array[PackedVector3Array]
) -> Array[PackedVector2Array]:
	for face in faces:
		var height := face.height_at(centre)
		if height < height_range.x or height > height_range.y:
			continue
		var next_remaining: Array[PackedVector2Array] = []
		for polygon in remaining:
			var inside := polygon
			var outside: Array[PackedVector2Array] = []
			# Clip against each edge, retaining the convex pieces outside the face.
			for i in range(3):
				var split := split_polygon(inside, face.footprint[i], face.footprint[(i + 1) % 3])
				inside = split[0]
				if split[1].size() >= 3:
					outside.append(split[1])
				if inside.size() < 3:
					break
			if inside.size() < 3 or polygon_area(inside) <= EPSILON:
				next_remaining.append(polygon)
				continue
			var patch := PackedVector3Array()
			for point in inside:
				patch.append(Vector3(point.x, face.height_at(point) + SURFACE_LIFT, point.y))
			projected.append(patch)
			next_remaining.append_array(outside)
		remaining = next_remaining
		if remaining.is_empty():
			break
	return remaining


static func split_polygon(
	polygon: PackedVector2Array, start: Vector2, finish: Vector2
) -> Array[PackedVector2Array]:
	var inside := PackedVector2Array()
	var outside := PackedVector2Array()
	var edge := finish - start
	var previous := polygon[-1]
	var previous_side := edge.cross(previous - start)
	for point in polygon:
		var side := edge.cross(point - start)
		if (side >= 0.0) != (previous_side >= 0.0):
			var crossing := previous.lerp(point, previous_side / (previous_side - side))
			inside.append(crossing)
			outside.append(crossing)
		if side >= 0.0:
			inside.append(point)
		else:
			outside.append(point)
		previous = point
		previous_side = side
	return [inside, outside]


static func polygon_area(polygon: PackedVector2Array) -> float:
	var area := 0.0
	for i in range(1, polygon.size() - 1):
		area += (polygon[i] - polygon[0]).cross(polygon[i + 1] - polygon[0])
	return absf(area) * 0.5
