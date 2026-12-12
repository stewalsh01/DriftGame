@tool
extends RefCounted

const RoadStrip = preload("res://DriftGame/scripts/world/road_strip.gd")
const TrackSurface = preload("res://DriftGame/scripts/world/track_surface_mesh.gd")
const History = preload("res://DriftGame/scripts/world/track_terrain_history.gd")
const Clearance = preload("res://DriftGame/scripts/world/track_terrain_clearance.gd")
const Shoulders = preload("res://DriftGame/scripts/world/track_terrain_shoulders.gd")
const Kerb = preload("res://DriftGame/scripts/world/track_kerb.gd")
const KerbTerrainFitter = preload("res://DriftGame/scripts/world/kerb_terrain_fitter.gd")
const EPSILON: float = 0.0001

enum Action { SHOULDERS, CLEARANCE, KERBS, RESTORE }

var terrain: Terrain3D
var settings: Dictionary = {}
var spacing: float
var original: Dictionary[Vector2i, float] = {}


func plan(road: MeshInstance3D, source: Terrain3D, previous: History, action: Action) -> Dictionary:
	terrain = source
	spacing = terrain.get_vertex_spacing()
	if action == Action.RESTORE:
		return plan_restoration(previous)
	var ranges := {
		"road_clearance": Vector2(0, 0.2),
		"left_verge_width": Vector2(0, 20), "right_verge_width": Vector2(0, 20),
		"left_verge_cross_slope": Vector2(-15, 15), "right_verge_cross_slope": Vector2(-15, 15),
		"shoulder_width": Vector2(1, 20), "shoulder_smoothing": Vector2(0, 1),
		"blend_slope_target": Vector2(0, 45),
	}
	for property in ranges:
		var value: Variant = road.get(property)
		if typeof(value) != TYPE_FLOAT or not is_finite(value) or value < ranges[property].x or value > ranges[property].y:
			push_error("Invalid terrain setting %s = %s. Recheck the Inspector before generating." % [property, value])
			return {}
		settings[property] = value
	settings.make_read_only()
	var strip := RoadStrip.read(road)
	if strip == null:
		push_warning("Generate or load a valid road mesh before editing its terrain.")
		return {}
	var asphalt := TrackSurface.new()
	asphalt.add_mesh(road, road.mesh)
	var kerb_seats := TrackSurface.new()
	var kerb_tops := TrackSurface.new()
	var footprints := {}
	for kerb in Kerb.find_for_road(road):
		var mesh := kerb.build_kerb_mesh(false, null, true)
		if mesh == null:
			continue
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(var_to_bytes([kerb.global_transform, mesh.get_faces(), settings.road_clearance]))
		var first_face := kerb_tops.faces.size()
		kerb_tops.add_mesh(kerb, mesh)
		var tiles := {}
		for i in range(first_face, kerb_tops.faces.size()):
			var bounds := kerb_tops.faces[i].bounds().grow(spacing * 4.9)
			var first := Vector2i((bounds.position / (spacing * 2.0)).floor())
			var last := Vector2i((bounds.end / (spacing * 2.0)).floor())
			for x in range(first.x, last.x + 1):
				for z in range(first.y, last.y + 1):
					tiles[Vector2i(x, z)] = true
		footprints[str(road.get_path_to(kerb))] = [digest.finish().hex_encode(), tiles.keys()]
		if action != Action.CLEARANCE:
			kerb_seats.add_mesh(kerb, kerb.build_kerb_mesh(true, null, true))

	var history := History.new()
	history.shoulders.assign(previous.shoulders)
	history.kerbs.assign(previous.kerbs)
	history.kerb_footprints = previous.kerb_footprints if action == Action.CLEARANCE else footprints
	var changed_tiles := {}
	var local_fit := action == Action.KERBS and not previous.kerb_footprints.is_empty()
	if local_fit:
		for collection in [previous.kerb_footprints, footprints]:
			for key in collection:
				if previous.kerb_footprints.get(key) != footprints.get(key):
					for tile in collection[key][1]:
						changed_tiles[tile] = true
		if changed_tiles.is_empty():
			return {"before": {}, "after": {}, "history": previous}
	var heights: Dictionary[Vector2i, float] = {}
	var clearance: float = settings.road_clearance
	if action == Action.CLEARANCE:
		Clearance.enforce(asphalt, spacing, clearance, read_height, heights)
		var road_only := heights.duplicate()
		Clearance.enforce(kerb_tops, spacing, clearance, read_height, heights, {}, asphalt)
		for key in heights:
			var current := read_height(key)
			var base := restore_height(current, previous.kerbs, key)
			if road_only.has(key):
				var road_height: float = road_only[key]
				if base > road_height:
					var baseline := restore_height(base, previous.shoulders, key)
					store_height(history.shoulders, key, baseline, road_height)
					base = road_height
			store_height(history.kerbs, key, base, heights[key])
	else:
		# The kerb layer is always restored first, so shoulder regeneration
		# never takes a previous kerb fitting as part of the underlying ground.
		var without_kerbs := func(key: Vector2i) -> float:
			return restore_height(read_height(key), previous.kerbs, key)
		undo_layer(heights, previous.kerbs, read_height)
		if action == Action.SHOULDERS:
			var base_height := func(key: Vector2i) -> float:
				return restore_height(without_kerbs.call(key), previous.shoulders, key)
			undo_layer(heights, previous.shoulders, without_kerbs)
			var roadside := Shoulders.plan(road, strip, asphalt, spacing, base_height, settings)
			if roadside.is_empty():
				push_error("No roadside terrain vertices were found. Check the road mesh, terrain coverage and settings.")
				return {}
			heights.merge(roadside, true)
			Shoulders.seat_asphalt(asphalt, spacing, clearance, read_height, heights)
			Clearance.enforce(asphalt, spacing, clearance, read_height, heights)
			history.shoulders.clear()
			for key in heights:
				store_height(history.shoulders, key, base_height.call(key), heights[key])

		var paved_base := heights.duplicate()
		var paved_height := func(key: Vector2i) -> float:
			return paved_base[key] if paved_base.has(key) else read_height(key)
		var seat_edits: Dictionary[Vector2i, float] = {}
		KerbTerrainFitter.shape_terrain(
			kerb_seats, asphalt, spacing, clearance, paved_height, seat_edits,
			action == Action.SHOULDERS or not history.shoulders.is_empty()
		)
		heights.merge(seat_edits, true)
		if not seat_edits.is_empty():
			# Interpolation can carry a raised seat sample under the asphalt.
			Clearance.enforce(asphalt, spacing, clearance, read_height, heights, seat_edits)
		Clearance.enforce(kerb_tops, spacing, clearance, read_height, heights, {}, asphalt)
		history.kerbs.clear()
		for key in heights:
			store_height(history.kerbs, key, paved_height.call(key), heights[key])

	var before: Dictionary[Vector2i, float] = {}
	var after: Dictionary[Vector2i, float] = {}
	for key in heights:
		if local_fit and not changed_tiles.has(Vector2i((Vector2(key) / 2.0).floor())):
			if previous.kerbs.has(key):
				history.kerbs[key] = previous.kerbs[key]
			else:
				history.kerbs.erase(key)
			continue
		var current := read_height(key)
		if absf(heights[key] - current) >= EPSILON:
			before[key] = current
			after[key] = heights[key]
	return {"before": before, "after": after, "history": history}


func read_height(key: Vector2i) -> float:
	if not original.has(key):
		original[key] = terrain.data.get_height(Vector3(key.x * spacing, 0.0, key.y * spacing))
	return original[key]


static func undo_layer(heights: Dictionary[Vector2i, float], layer: Dictionary[Vector2i, Vector2], read: Callable) -> void:
	for key in layer:
		var current: float = read.call(key)
		if absf(current - layer[key].y) < EPSILON:
			heights[key] = layer[key].x


static func restore_height(current: float, layer: Dictionary[Vector2i, Vector2], key: Vector2i) -> float:
	if layer.has(key) and absf(current - layer[key].y) < EPSILON:
		return layer[key].x
	return current


static func store_height(layer: Dictionary[Vector2i, Vector2], key: Vector2i, base: float, result: float) -> void:
	if absf(result - base) >= EPSILON:
		layer[key] = Vector2(base, result)
	else:
		layer.erase(key)

func plan_restoration(previous: History) -> Dictionary:
	var before: Dictionary[Vector2i, float] = {}
	var after: Dictionary[Vector2i, float] = {}
	var keys := previous.shoulders.duplicate()
	keys.merge(previous.kerbs, true)
	for key in keys:
		var current := read_height(key)
		if not is_finite(current):
			continue
		if previous.kerbs.has(key) and absf(previous.kerbs[key].y - current) >= EPSILON:
			continue
		var underlying := restore_height(current, previous.kerbs, key)
		var baseline := restore_height(underlying, previous.shoulders, key)
		if absf(current - baseline) >= EPSILON:
			before[key] = current
			after[key] = baseline
	return {"before": before, "after": after, "history": History.new()}
