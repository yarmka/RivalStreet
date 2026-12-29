@tool
extends EditorScript
## Turns OFF per-script timing: puts every _process / _physics_process back. Run: File -> Run (Ctrl+Shift+X) while this script is open.

const Lib = preload("res://tools/InstrumentLib.gd")


func _run() -> void:
	Lib.run(true)
