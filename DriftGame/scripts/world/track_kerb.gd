@tool
class_name TrackKerb
extends MeshInstance3D

const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
const DISTANCE_EPSILON: float = 0.0001
const END_TAPER_LENGTH: float = 0.45
const SKIRT_DEPTH: float = 0.18

enum TrackSide { LEFT, RIGHT }

@export_storage var baked_mesh_id: String = ""

@export var road_mesh: MeshInstance3D:
	set(value):
		if is_node_ready() and Engine.is_editor_hint():
			disconnect_road()
		road_mesh = value
		if is_node_ready() and Engine.is_editor_hint():
			connect_road()
		queue_rebuild()

@export_group("Placement")

## Distance along the road centreline, in the path's direction.
@export_range(0.0, 1000.0, 0.1, "or_greater", "suffix:m")
var start_distance: float = 0.0:
	set(value):
		start_distance = value
		queue_rebuild()
@export_range(0.1, 200.0, 0.1, "or_greater", "suffix:m")
var kerb_length: float = 26.0:
	set(value):
		kerb_length = value
		queue_rebuild()
@export var track_side: TrackSide = TrackSide.LEFT:
	set(value):
		track_side = value
		queue_rebuild()
@export_range(0.1, 3.0, 0.05, "suffix:m")
var width: float = 0.75:
	set(value):
		width = value
		queue_rebuild()
@export_range(0.0, 0.25, 0.01, "suffix:m")
var height: float = 0.06:
	set(value):
		height = value
		queue_rebuild()
## Zero joins the asphalt edge. Positive values move the kerb outward.
@export_range(0.0, 3.0, 0.01, "suffix:m")
var road_edge_offset: float = 0.0:
	set(value):
		road_edge_offset = value
		queue_rebuild()

@export_group("Stripes")

@export_range(0.1, 10.0, 0.1, "suffix:m")
var red_segment_length: float = 1.2:
	set(value):
		red_segment_length = value
		queue_rebuild()
@export_range(0.1, 10.0, 0.1, "suffix:m")
var white_segment_length: float = 1.2:
	set(value):
		white_segment_length = value
		queue_rebuild()
@export_color_no_alpha var red_color: Color = Color("#c63a34"):
	set(value):
		red_color = value
		queue_rebuild()
@export_color_no_alpha var white_color: Color = Color("#ece9e1"):
	set(value):
		white_color = value
		queue_rebuild()

@export_group("Mesh")

## Maximum spacing between samples along the road.
@export_range(0.05, 2.0, 0.05, "suffix:m")
var mesh_resolution: float = 0.25:
	set(value):
		mesh_resolution = value
		queue_rebuild()
@export_tool_button("Rebuild Kerb") var rebuild_button = queue_rebuild

var rebuild_queued: bool = false
var baked_mesh: ArrayMesh


func _ready() -> void:
	if mesh == null and not baked_mesh_id.is_empty() and is_instance_valid(road_mesh):
		var library = road_mesh.get("kerb_mesh_library")
		if library != null:
			baked_mesh = library.meshes.get(baked_mesh_id)
			mesh = baked_mesh
	if Engine.is_editor_hint():
		connect_road()
		set_notify_local_transform(true)
		if mesh == null:
			queue_rebuild()


func _validate_property(property: Dictionary) -> void:
	if property.name == &"mesh" and baked_mesh != null and mesh == baked_mesh:
		property.usage &= ~PROPERTY_USAGE_STORAGE


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		queue_rebuild()


func connect_road() -> void:
	if is_instance_valid(road_mesh) and road_mesh.has_signal("road_mesh_regenerated"):
		if not road_mesh.is_connected("road_mesh_regenerated", queue_rebuild):
			road_mesh.connect("road_mesh_regenerated", queue_rebuild)


func disconnect_road() -> void:
	if is_instance_valid(road_mesh) and road_mesh.is_connected("road_mesh_regenerated", queue_rebuild):
		road_mesh.disconnect("road_mesh_regenerated", queue_rebuild)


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
		mesh = build_kerb_mesh()
		update_configuration_warnings()


func _get_configuration_warnings() -> PackedStringArray:
	if not is_instance_valid(road_mesh) or road_mesh == self:
		return ["Assign the generated RoadMesh in this Racetrack."]
	if mesh == null and not rebuild_queued:
		return ["No kerb mesh. Check that the road is generated and the placement is on the road."]
	return []


static func find_for_road(source: MeshInstance3D) -> Array[TrackKerb]:
	var kerbs: Array[TrackKerb] = []
	for node in source.get_parent().find_children("*", "MeshInstance3D", true, false):
		if node is TrackKerb and node.road_mesh == source:
			kerbs.append(node)
	return kerbs


func build_kerb_mesh(flat_top: bool = false) -> ArrayMesh:
	if not is_instance_valid(road_mesh) or road_mesh == self:
		return null
	if road_mesh.mesh == null or road_mesh.mesh.get_surface_count() != 1:
		return null

	var road_arrays := road_mesh.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = road_arrays[Mesh.ARRAY_VERTEX]
	var uvs := road_arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array
	var indices := road_arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
	# The shared road generator emits left/right pairs at evenly spaced track distances.
	var row_count := floori(vertices.size() * 0.5)
	if row_count < 2 or vertices.size() % 2 != 0 or uvs.size() != vertices.size():
		return null
	if indices.size() != (row_count - 1) * 6 or indices[0] != 0 or indices[1] != 2 or indices[2] != 1:
		return null
	var road_length := uvs[-1].y * TrackSurface.ROAD_UV_METRES
	if road_length <= DISTANCE_EPSILON:
		return null
	var closed := vertices[0].is_equal_approx(vertices[-2]) and vertices[1].is_equal_approx(vertices[-1])
	var first := fposmod(start_distance, road_length) if closed else clampf(start_distance, 0.0, road_length)
	var length := minf(kerb_length, road_length if closed else road_length - first)
	if length <= DISTANCE_EPSILON:
		return null
	var full_loop := closed and is_equal_approx(length, road_length)

	var strips: Array[SurfaceTool] = [SurfaceTool.new(), SurfaceTool.new()]
	var colors: Array[Color] = [red_color, white_color]
	var stripe_lengths: Array[float] = [maxf(0.1, red_segment_length), maxf(0.1, white_segment_length)]
	for i in range(strips.size()):
		var material := StandardMaterial3D.new()
		material.albedo_color = colors[i]
		material.roughness = 0.85
		strips[i].begin(Mesh.PRIMITIVE_TRIANGLES)
		strips[i].set_material(material)

	var row_spacing := road_length / (row_count - 1)
	var taper := minf(END_TAPER_LENGTH, length * 0.5)
	var end := first + length
	var distance := first
	var stripe := 0
	var stripe_end := minf(end, first + stripe_lengths[stripe])
	var spacing := maxf(0.05, mesh_resolution)
	var profile := sample_profile(vertices, row_spacing, road_length, closed, distance, float(full_loop and not flat_top))
	if not full_loop:
		strips[0].set_smooth_group(-1)
		append_triangle(strips[0], profile[0], profile[2], profile[3])
	while distance < end - DISTANCE_EPSILON:
		# Preserve baked edge corners even when the preview mesh uses larger steps.
		var next_row := (floorf((distance + DISTANCE_EPSILON) / row_spacing) + 1.0) * row_spacing
		var next := minf(stripe_end, minf(next_row, distance + spacing))
		var fade := 1.0 if full_loop else smoothstep(0.0, taper, minf(next - first, end - next))
		if flat_top:
			fade = 0.0
		var next_profile := sample_profile(vertices, row_spacing, road_length, closed, next, fade)
		for face in range(profile.size() - 1):
			append_face(strips[stripe], profile, next_profile, face)
		if not full_loop and next >= end - DISTANCE_EPSILON:
			strips[stripe].set_smooth_group(-1)
			append_triangle(strips[stripe], next_profile[0], next_profile[3], next_profile[2])
		profile = next_profile
		distance = next
		if distance >= stripe_end - DISTANCE_EPSILON:
			stripe = 1 - stripe
			stripe_end = minf(end, stripe_end + stripe_lengths[stripe])

	var generated := ArrayMesh.new()
	var surface_count := 2 if length > stripe_lengths[0] + DISTANCE_EPSILON else 1
	for i in range(surface_count):
		var strip := strips[i]
		strip.generate_normals()
		strip.index()
		strip.commit(generated)
	return generated if generated.get_surface_count() > 0 else null


func sample_profile(
	vertices: PackedVector3Array, row_spacing: float, road_length: float,
	closed: bool, distance: float, fade: float
) -> PackedVector3Array:
	var along := fposmod(distance, road_length) if closed else clampf(distance, 0.0, road_length)
	var row := along / row_spacing
	var pair := mini(floori(row) * 2, vertices.size() - 4)
	var weight := row - pair * 0.5
	var left := vertices[pair].lerp(vertices[pair + 2], weight)
	var right := vertices[pair + 1].lerp(vertices[pair + 3], weight)
	var edge := road_mesh.to_global(left if track_side == TrackSide.LEFT else right)
	var opposite := road_mesh.to_global(right if track_side == TrackSide.LEFT else left)
	var across := edge - opposite
	var outward := across / maxf(Vector2(across.x, across.z).length(), DISTANCE_EPSILON)
	var inner := edge + outward * road_edge_offset
	var outer := inner + outward * width
	var local_inner := to_local(inner)
	return PackedVector3Array([
		local_inner,
		to_local(inner + outward * width * 0.65 + Vector3.UP * height * fade),
		to_local(outer),
		to_local(outer - Vector3.UP * SKIRT_DEPTH),
		local_inner,
	])


func append_face(strip: SurfaceTool, start: PackedVector3Array, end: PackedVector3Array, face: int) -> void:
	strip.set_smooth_group(face)
	var a := start[face]
	var b := end[face]
	var c := start[face + 1]
	var d := end[face + 1]
	if a != c:
		append_triangle(strip, a, b, c)
	if b != d:
		append_triangle(strip, c, b, d)


func append_triangle(strip: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	strip.add_vertex(a)
	strip.add_vertex(c if track_side == TrackSide.LEFT else b)
	strip.add_vertex(b if track_side == TrackSide.LEFT else c)
