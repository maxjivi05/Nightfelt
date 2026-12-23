@tool
extends EditorPlugin

var _android: AndroidPush


func _enter_tree() -> void:
	_android = AndroidPush.new()
	add_export_plugin(_android)


func _exit_tree() -> void:
	remove_export_plugin(_android)
	_android = null


class AndroidPush extends EditorExportPlugin:
	const LIBRARY := "invite_push/bin/invite_push.aar"
	const TRANSPORT := "com.google.android.datatransport.runtime."
	const DROPPED := {
		"service": [TRANSPORT + "backends.TransportBackendDiscovery", TRANSPORT + "scheduling.jobscheduling.JobInfoSchedulerService"],
		"receiver": [TRANSPORT + "scheduling.jobscheduling.AlarmManagerSchedulerBroadcastReceiver"],
	}

	func _get_name() -> String:
		return "InvitePush"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _built() -> bool:
		return FileAccess.file_exists("res://addons/" + LIBRARY)

	func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray([LIBRARY]) if _built() else PackedStringArray()

	func _get_android_dependencies(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		var config := ConfigFile.new()
		if not _built() or config.load("res://addons/invite_push/plugin.cfg") != OK:
			return PackedStringArray()
		return PackedStringArray([config.get_value("android", "firebase")])

	func _get_android_manifest_application_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		if not _built():
			return ""
		var out := '<service android:name="com.google.firebase.components.ComponentDiscoveryService">'
		out += '<meta-data android:name="com.google.firebase.components:com.google.firebase.datatransport.TransportRegistrar" tools:node="remove" /></service>'
		for kind in DROPPED:
			for title in DROPPED[kind]:
				out += '<%s android:name="%s" tools:node="remove" />' % [kind, title]
		return out
