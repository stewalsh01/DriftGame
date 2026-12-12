extends RefCounted

const ROAD_UV_METRES: float = 20.0
const CELL_SIZE: float = 2.0
const EDGE_EPSILON: float = 0.00001

class Face:
	var footprint: PackedVector2Array
	var origin: Vector3
	var normal: Vector3

	func _init(a: Vector3, b: Vector3, c: Vector3) -> void:
		origin = a
		footprint = PackedVector2Array([Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z)])
		# Godot's front faces use clockwise winding.
		normal = (c - a).cross(b - a).normalized()

	func height_at(point: Vector2) -> float:
		return origin.y - (normal.x * (point.x - origin.x) + normal.z * (point.y - origin.z)) / normal.y

	func contains(point: Vector2) -> bool:
		for i in range(3):
			var start := footprint[i]
			var finish := footprint[(i + 1) % 3]
			if (finish - start).cross(point - start) < -EDGE_EPSILON:
				return false
		return true

	func bounds() -> Rect2:
		return Rect2(footprint[0], Vector2.ZERO).expand(footprint[1]).expand(footprint[2])

	func closest_point(point: Vector2) -> Vector2:
		if contains(point):
			return point
		var result := footprint[0]
		var distance := INF
		for i in range(3):
			var closest := Geometry2D.get_closest_point_to_segment(point, footprint[i], footprint[(i + 1) % 3])
			var difference := closest.distance_squared_to(point)
			if difference < distance:
				result = closest
				distance = difference
		return result


var faces: Array[Face] = []
var cells: Dictionary[Vector2i, PackedInt32Array] = {}


func add_mesh(source: MeshInstance3D, surface_mesh: Mesh) -> void:
	if surface_mesh == null:
		return
	var vertices := surface_mesh.get_faces()
	for i in range(0, vertices.size(), 3):
		var face := Face.new(source.to_global(vertices[i]), source.to_global(vertices[i + 1]), source.to_global(vertices[i + 2]))
		if face.normal.y <= EDGE_EPSILON:
			continue
		var index := faces.size()
		faces.append(face)
		var bounds := face.bounds().grow(EDGE_EPSILON)
		var first := Vector2i((bounds.position / CELL_SIZE).floor())
		var last := Vector2i((bounds.end / CELL_SIZE).floor())
		for x in range(first.x, last.x + 1):
			for z in range(first.y, last.y + 1):
				var cell := Vector2i(x, z)
				var entries: PackedInt32Array = cells.get(cell, PackedInt32Array())
				entries.append(index)
				cells[cell] = entries


func sample(position: Vector3, vertical_range: float) -> Face:
	var point := Vector2(position.x, position.z)
	var cell := Vector2i((point / CELL_SIZE).floor())
	var best: Face
	var closest := vertical_range
	for index in cells.get(cell, PackedInt32Array()):
		var face := faces[index]
		if face.contains(point):
			var distance := absf(face.height_at(point) - position.y)
			if distance <= closest:
				best = face
				closest = distance
	return best


func faces_in(bounds: Rect2) -> Array[Face]:
	var first := Vector2i((bounds.position / CELL_SIZE).floor())
	var last := Vector2i((bounds.end / CELL_SIZE).floor())
	var seen: Dictionary[int, bool] = {}
	var result: Array[Face] = []
	for x in range(first.x, last.x + 1):
		for z in range(first.y, last.y + 1):
			for index in cells.get(Vector2i(x, z), PackedInt32Array()):
				if not seen.has(index) and faces[index].bounds().intersects(bounds, true):
					seen[index] = true
					result.append(faces[index])
	return result
