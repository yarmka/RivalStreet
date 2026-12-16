@tool
extends EditorPlugin

const ExportPlugin = preload("res://addons/rivalstreet_updater/export_plugin.gd")

var _export: EditorExportPlugin


func _enter_tree() -> void:
	_export = ExportPlugin.new()
	add_export_plugin(_export)


func _exit_tree() -> void:
	if _export != null:
		remove_export_plugin(_export)
		_export = null
