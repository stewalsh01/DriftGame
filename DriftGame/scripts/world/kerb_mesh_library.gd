@tool
extends Resource

@export_storage var meshes: Dictionary[String, ArrayMesh] = {}
@export_storage var shapes: Dictionary[String, ConcavePolygonShape3D] = {}


static func mesh_id(mesh: ArrayMesh, shape: ConcavePolygonShape3D = null) -> String:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	for surface in range(mesh.get_surface_count()):
		digest.update(var_to_bytes(mesh.surface_get_arrays(surface)))
		var material := mesh.surface_get_material(surface) as StandardMaterial3D
		digest.update(var_to_bytes([material.albedo_color, material.roughness]))
		if shape != null:
			digest.update(var_to_bytes(material.metallic))
	if shape != null:
		digest.update(var_to_bytes(shape.get_faces()))
	return digest.finish().hex_encode()
