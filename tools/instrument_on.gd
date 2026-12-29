@tool
extends EditorScript
## Turns ON per-script timing (section [7] of the performance recording). Run: File -> Run (Ctrl+Shift+X) while this script is open.
## Save everything first (File -> Save All). Undo with tools/instrument_off.gd.

const Lib = preload("res://tools/InstrumentLib.gd")


func _run() -> void:
	Lib.run(false)
