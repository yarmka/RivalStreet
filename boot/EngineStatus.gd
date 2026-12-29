extends RefCounted
## Which engine does the maths of a map: "Rust" (native library) or "GDScript" (twin). Maps write it, ui/EngineBadge.gd shows it to the admin.
## Example: EngineStatus.put("الأرض", "Rust")

static var items: Dictionary = {}   # label -> "Rust" / "GDScript" / "Rust (قديم)"


static func put(label: String, engine: String) -> void:
	items[label] = engine


static func clear() -> void:
	items.clear()
