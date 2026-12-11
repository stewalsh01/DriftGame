@tool
extends Resource

@export_storage var meshes: Dictionary[String, ArrayMesh] = {}


static func mesh_id(mesh: ArrayMesh) -> String:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	for surface in range(mesh.get_surface_count()):
		digest.update(var_to_bytes(mesh.surface_get_arrays(surface)))
		var material := mesh.surface_get_material(surface) as StandardMaterial3D
		digest.update(var_to_bytes([material.albedo_color, material.roughness]))
	return digest.finish().hex_encode()
