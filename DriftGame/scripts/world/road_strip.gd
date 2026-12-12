extends RefCounted

const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
const EPSILON: float = 0.0001

class Data:
	var vertices: PackedVector3Array
	var length: float
	var spacing: float
	var closed: bool


static func read(road: MeshInstance3D) -> Data:
	if not is_instance_valid(road) or road.mesh == null or road.mesh.get_surface_count() != 1:
		return null
	var arrays := road.mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs := arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array
	var indices := arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
	# RoadGenerator stores each sample as a left/right pair at even intervals.
	var rows := floori(points.size() * 0.5)
	if rows < 2 or points.size() % 2 != 0 or uvs.size() != points.size():
		return null
	if indices.size() != (rows - 1) * 6 or indices[0] != 0 or indices[1] != 2 or indices[2] != 1:
		return null
	var road_length := uvs[-1].y * TrackSurface.ROAD_UV_METRES
	if road_length <= EPSILON:
		return null
	var strip := Data.new()
	strip.vertices = points
	strip.length = road_length
	strip.spacing = road_length / (rows - 1)
	strip.closed = points[0].is_equal_approx(points[-2]) and points[1].is_equal_approx(points[-1])
	return strip


static func sample_edges(
	points: PackedVector3Array, row_spacing: float, road_length: float, is_closed: bool, distance: float
) -> Array[Vector3]:
	var along := fposmod(distance, road_length) if is_closed else clampf(distance, 0.0, road_length)
	var row := along / row_spacing
	var pair := mini(floori(row) * 2, points.size() - 4)
	var weight := row - pair * 0.5
	return [points[pair].lerp(points[pair + 2], weight), points[pair + 1].lerp(points[pair + 3], weight)]
