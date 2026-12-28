@tool
extends EditorExportPlugin
## Inclui o AAR do plugin no build Android (Gradle). Permissões, receivers
## e o registro do plugin vão no AndroidManifest.xml dentro do próprio AAR
## (mesclado pelo Gradle), por isso não há manifest contents aqui.

func _get_name() -> String:
	return "ShinobiNotifications"

func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid

func _get_android_libraries(_platform: EditorExportPlatform,
		_debug: bool) -> PackedStringArray:
	return PackedStringArray([
		"res://addons/shinobi_notifications/ShinobiNotifications.aar"])

func _get_android_dependencies(_platform: EditorExportPlatform,
		_debug: bool) -> PackedStringArray:
	return PackedStringArray([
		"com.google.firebase:firebase-messaging:24.1.0"])
