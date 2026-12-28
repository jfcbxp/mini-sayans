@tool
extends EditorPlugin
## Registra o export plugin que inclui ShinobiNotifications.aar no APK.
## Requer build Gradle (export_presets.cfg: use_gradle_build=true) —
## sem Gradle o Godot não consegue mesclar código/manifest de plugin.

var _export_plugin: EditorExportPlugin

func _enter_tree() -> void:
	_export_plugin = preload("res://addons/shinobi_notifications/export_plugin.gd").new()
	add_export_plugin(_export_plugin)

func _exit_tree() -> void:
	remove_export_plugin(_export_plugin)
	_export_plugin = null
