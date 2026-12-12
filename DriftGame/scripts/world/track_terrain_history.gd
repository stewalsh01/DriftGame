@tool
extends Resource

@export_storage var shoulders: Dictionary[Vector2i, Vector2] = {}
@export_storage var kerbs: Dictionary[Vector2i, Vector2] = {}
@export_storage var kerb_footprints: Dictionary = {}


func revision() -> String:
	var encoded := PackedByteArray()
	for layer in [shoulders, kerbs]:
		var keys: Array = layer.keys()
		keys.sort()
		encoded.append_array(var_to_bytes(keys))
		for key in keys:
			encoded.append_array(var_to_bytes(layer[key]))
	var hash_context := HashingContext.new()
	if not kerb_footprints.is_empty():
		var names := kerb_footprints.keys()
		names.sort()
		for name in names:
			encoded.append_array(var_to_bytes([name, kerb_footprints[name]]))
	hash_context.start(HashingContext.HASH_SHA256)
	hash_context.update(encoded)
	return hash_context.finish().hex_encode()
