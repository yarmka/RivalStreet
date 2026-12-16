@tool
extends EditorExportPlugin
## عند تصدير أندرويد:
##  - يضيف صلاحيات التثبيت والإشعارات للـ manifest
##  - يسجّل بلقن RivalStreetUpdater
##  - يضيف FileProvider (لتثبيت الـ APK اللي حمّلته اللعبة) ويكتب ملف مساراته
##  - يسجّل خدمة التحميل (Foreground Service) ويضيف صلاحياتها
##  - ينسخ ملفات الجافا إلى android/build/src (يحتاج Android Build Template مثبّت)

const SRC_DIR := "res://android/rivalstreet_updater_src"
const FILES := ["RivalStreetUpdater.java", "RivalStreetDownloadService.java"]
const DST_DIR := "res://android/build/src/main/java/com/rivalstreet/updater"


func _get_name() -> String:
	return "RivalStreetUpdater"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _get_android_manifest_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	return "<uses-permission android:name=\"android.permission.REQUEST_INSTALL_PACKAGES\"/>\n<uses-permission android:name=\"android.permission.POST_NOTIFICATIONS\"/>\n<uses-permission android:name=\"android.permission.FOREGROUND_SERVICE\"/>\n<uses-permission android:name=\"android.permission.FOREGROUND_SERVICE_DATA_SYNC\"/>\n<uses-permission android:name=\"android.permission.WAKE_LOCK\"/>\n"


func _get_android_manifest_application_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	var t := "<meta-data android:name=\"org.godotengine.plugin.v2.RivalStreetUpdater\" android:value=\"com.rivalstreet.updater.RivalStreetUpdater\"/>\n"
	# FileProvider: يعطي مثبّت أندرويد صلاحية قراءة ملف الـ APK اللي حمّلته اللعبة
	t += "<provider android:name=\"androidx.core.content.FileProvider\" android:authorities=\"${applicationId}.rivalstreetfileprovider\" android:exported=\"false\" android:grantUriPermissions=\"true\"><meta-data android:name=\"android.support.FILE_PROVIDER_PATHS\" android:resource=\"@xml/rivalstreet_update_paths\"/></provider>\n"
	# خدمة التحميل (تكمل والعبة بالخلفية وتعرض إشعار التقدم)
	t += "<service android:name=\"com.rivalstreet.updater.RivalStreetDownloadService\" android:exported=\"false\" android:foregroundServiceType=\"dataSync\"/>\n"
	return t


func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://android/build")):
		push_error("RivalStreetUpdater: ثبّت Android Build Template أولاً (Project > Install Android Build Template) وفعّل Use Gradle Build.")
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DST_DIR))
	for fn in FILES:
		var text := FileAccess.get_file_as_string(SRC_DIR + "/" + fn)
		if text.is_empty():
			push_error("RivalStreetUpdater: ما لقيت " + fn)
			return
		var f := FileAccess.open(DST_DIR + "/" + fn, FileAccess.WRITE)
		if f == null:
			push_error("RivalStreetUpdater: تعذر كتابة " + fn + " في android/build")
			return
		f.store_string(text)
		f.close()
	# مسارات الـ FileProvider
	var xml_dir := "res://android/build/res/xml"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(xml_dir))
	var x := FileAccess.open(xml_dir + "/rivalstreet_update_paths.xml", FileAccess.WRITE)
	if x != null:
		x.store_string("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<paths>\n    <external-files-path name=\"downloads\" path=\"Download/\"/>\n</paths>\n")
		x.close()
