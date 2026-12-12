extends RefCounted


static func reference_frame(node: Node3D) -> Transform3D:
	# Generate in a fixed frame so the previous preview's pivot cannot shift the next one.
	var parent := node.get_parent_node_3d()
	var origin := parent.global_position if parent != null and not node.top_level else Vector3.ZERO
	return Transform3D(node.global_basis, origin)


static func centered_mesh(source: ArrayMesh, centre: Vector3) -> ArrayMesh:
	var result := ArrayMesh.new()
	for surface in range(source.get_surface_count()):
		var arrays := source.surface_get_arrays(surface)
		arrays[Mesh.ARRAY_VERTEX] = shifted_vertices(arrays[Mesh.ARRAY_VERTEX], centre)
		result.add_surface_from_arrays(source.surface_get_primitive_type(surface), arrays)
		result.surface_set_material(surface, source.surface_get_material(surface))
	return result


static func centered_shape(source: ConcavePolygonShape3D, centre: Vector3) -> ConcavePolygonShape3D:
	var result := ConcavePolygonShape3D.new()
	result.backface_collision = source.backface_collision
	result.set_faces(shifted_vertices(source.get_faces(), centre))
	return result


static func shifted_vertices(vertices: PackedVector3Array, centre: Vector3) -> PackedVector3Array:
	for i in range(vertices.size()):
		vertices[i] -= centre
	return vertices
