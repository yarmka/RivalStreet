extends Node
## RivalStreet proximity voice chat.
## - Mic button (TouchControls "mic") is PUSH-TO-TALK: hold = record, release = the microphone is closed.
## - Voice is only sent to players within SEND_RANGE and is heard within HEAR_RANGE (10 m).
## - Volume is full close up and fades smoothly towards 0 at HEAR_RANGE.
## Audio: 16 kHz / 16-bit mono, 40 ms packets, simple noise gate (only sends while you talk).

const HEAR_RANGE := 10.0
const FULL_VOLUME_RANGE := 2.5      # inside this distance: full volume
const SEND_RANGE := 12.0            # sender skips peers farther than this (saves bandwidth)
const RATE := 16000
const PACKET_SAMPLES := 640         # 40 ms
const GATE_THRESHOLD := 0.02
const GATE_HANG := 0.35
const CAP_BUS := "VoiceCapture"

var mic_on := false
var speaking := false

var _cap: AudioEffectCapture
var _mic_player: AudioStreamPlayer
var _acc := PackedFloat32Array()
var _src_pos := 0.0
var _hang := 0.0
var _touch: Node
var _lan: Node
var _players: Dictionary = {}      # peer id -> AudioStreamPlayer3D
var _speak_t: Dictionary = {}      # peer id -> seconds left of "speaking"
var _hud: CanvasLayer
var _label: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("voice_chat")
	_lan = get_parent()
	_build_hud()


func _build_hud() -> void:
	_hud = CanvasLayer.new()
	_hud.layer = 19
	add_child(_hud)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 22)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_label.add_theme_constant_override("outline_size", 6)
	_label.position = Vector2(24, 120)
	_label.visible = false
	_hud.add_child(_label)


func _process(delta: float) -> void:
	_connect_touch()
	if mic_on:
		_capture(delta)
	_update_hud(delta)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if mic_on:
			set_mic(false)   # release the microphone whenever the app goes to the background


func _connect_touch() -> void:
	if _touch != null and is_instance_valid(_touch):
		return
	var found := get_tree().get_nodes_in_group("touch_controls")
	if found.is_empty():
		return
	_touch = found[0]
	if not _touch.button_pressed.is_connected(_on_hud_button):
		_touch.button_pressed.connect(_on_hud_button)
	if not _touch.button_released.is_connected(_on_hud_button_released):
		_touch.button_released.connect(_on_hud_button_released)


## Push-to-talk: the microphone is open ONLY while the mic button is held down, and fully closed again on release.
func _on_hud_button(id: String) -> void:
	if id == "mic":
		set_mic(true)


func _on_hud_button_released(id: String) -> void:
	if id == "mic":
		set_mic(false)


func set_mic(on: bool) -> void:
	if on == mic_on:
		return
	if on:
		# the permission is asked ONLY here, when the player taps the mic button (never at startup)
		if not _has_mic_permission():
			_ask_mic_permission()
			return
		if not _lan.get("in_room"):
			_notify("المايك يعمل داخل الروم الأونلاين فقط")
			return
		if not _start_mic():
			_notify("تعذر تشغيل المايك — تأكد من إذن الميكروفون")
			return
		mic_on = true
		pass   # no chat spam on every press: the HUD label shows the mic state
	else:
		_stop_mic()
		mic_on = false
		speaking = false


func _notify(t: String) -> void:
	var chat := get_tree().get_first_node_in_group("chat_system")
	if chat != null and chat.has_method("system_message"):
		chat.call("system_message", t)


func _has_mic_permission() -> bool:
	if OS.get_name() != "Android":
		return true
	return "android.permission.RECORD_AUDIO" in OS.get_granted_permissions() or "RECORD_AUDIO" in OS.get_granted_permissions()


func _ask_mic_permission() -> void:
	_notify("يحتاج المايك إلى إذن تسجيل الصوت")
	if not get_tree().on_request_permissions_result.is_connected(_on_permission_result):
		get_tree().on_request_permissions_result.connect(_on_permission_result)
	OS.request_permission("RECORD_AUDIO")


func _on_permission_result(permission: String, granted: bool) -> void:
	if not permission.ends_with("RECORD_AUDIO"):
		return
	if granted:
		_notify("تم تفعيل الإذن — اضغط مطولاً على المايك وتكلم")   # push-to-talk: nothing records until the button is held
	else:
		_notify("تم رفض إذن الميكروفون — فعّله من إعدادات التطبيق")


func _start_mic() -> bool:
	if not _has_mic_permission():
		return false
	if AudioServer.get_input_device_list().size() == 0:
		return false
	var idx := AudioServer.get_bus_index(CAP_BUS)
	if idx == -1:
		AudioServer.add_bus()
		idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, CAP_BUS)
		AudioServer.set_bus_mute(idx, true)   # never play our own mic back
		_cap = AudioEffectCapture.new()
		_cap.buffer_length = 0.5
		AudioServer.add_bus_effect(idx, _cap)
	else:
		_cap = AudioServer.get_bus_effect(idx, 0) as AudioEffectCapture
	if _cap == null:
		return false
	if _mic_player == null:
		_mic_player = AudioStreamPlayer.new()
		_mic_player.stream = AudioStreamMicrophone.new()
		_mic_player.bus = CAP_BUS
		add_child(_mic_player)
	_mic_player.play()
	_acc.clear()
	_src_pos = 0.0
	return true


func _stop_mic() -> void:
	# stop AND free the microphone player so the OS sees the mic as released (the Android mic indicator goes off)
	if _mic_player != null:
		_mic_player.stop()
		_mic_player.queue_free()
		_mic_player = null
	_acc.clear()
	_hang = 0.0


func _capture(delta: float) -> void:
	if _cap == null:
		return
	var n := _cap.get_frames_available()
	if n <= 0:
		return
	var frames := _cap.get_buffer(n)
	var step := float(AudioServer.get_mix_rate()) / float(RATE)
	# downsample (box average) to 16 kHz mono
	var sum := 0.0
	var cnt := 0
	for f in frames:
		sum += (f.x + f.y) * 0.5
		cnt += 1
		_src_pos += 1.0
		if _src_pos >= step:
			_src_pos -= step
			_acc.append(sum / float(cnt))
			sum = 0.0
			cnt = 0
	while _acc.size() >= PACKET_SAMPLES:
		var chunk := _acc.slice(0, PACKET_SAMPLES)
		_acc = _acc.slice(PACKET_SAMPLES)
		_send_chunk(chunk)


func _send_chunk(chunk: PackedFloat32Array) -> void:
	var peak := 0.0
	for s in chunk:
		peak = maxf(peak, absf(s))
	if peak > GATE_THRESHOLD:
		_hang = GATE_HANG
	else:
		_hang -= float(PACKET_SAMPLES) / float(RATE)
	speaking = _hang > 0.0
	if not speaking:
		return
	var bytes := PackedByteArray()
	bytes.resize(PACKET_SAMPLES * 2)
	for i in range(PACKET_SAMPLES):
		bytes.encode_s16(i * 2, int(clampf(chunk[i], -1.0, 1.0) * 32000.0))
	var me := get_tree().get_first_node_in_group("player") as Node3D
	if me == null:
		return
	var avatars: Dictionary = _lan.get("_avatars")
	for pid in avatars:
		var av: Node3D = avatars[pid]
		if not is_instance_valid(av):
			continue
		if av.global_position.distance_to(me.global_position) <= SEND_RANGE:
			_voice.rpc_id(pid, bytes)


@rpc("any_peer", "call_remote", "unreliable", 10)   # its own channel (3 belongs to the citizens snapshots)
func _voice(bytes: PackedByteArray) -> void:
	var id := multiplayer.get_remote_sender_id()
	var avatars: Dictionary = _lan.get("_avatars")
	var av: Node3D = avatars.get(id)
	var me := get_tree().get_first_node_in_group("player") as Node3D
	if av == null or not is_instance_valid(av) or me == null:
		return
	var d := av.global_position.distance_to(me.global_position)
	if d >= HEAR_RANGE:
		return
	var p := _get_player(id, av)
	# smooth fade: full volume up close, then quadratic fade to silence at HEAR_RANGE
	var t := clampf((d - FULL_VOLUME_RANGE) / (HEAR_RANGE - FULL_VOLUME_RANGE), 0.0, 1.0)
	var gain := (1.0 - t) * (1.0 - t)
	p.volume_db = linear_to_db(maxf(gain, 0.0001))
	var pb := p.get_stream_playback() as AudioStreamGeneratorPlayback
	if pb == null:
		return
	var count := bytes.size() / 2
	if pb.get_frames_available() < count:
		return   # buffer full: drop to stay in sync
	for i in range(count):
		var v := float(bytes.decode_s16(i * 2)) / 32768.0
		pb.push_frame(Vector2(v, v))
	_speak_t[id] = 0.4


func _get_player(id: int, av: Node3D) -> AudioStreamPlayer3D:
	var p: AudioStreamPlayer3D = _players.get(id)
	if p != null and is_instance_valid(p) and p.get_parent() == av:
		return p
	p = AudioStreamPlayer3D.new()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = RATE
	gen.buffer_length = 0.4
	p.stream = gen
	p.bus = "Voice" if AudioServer.get_bus_index("Voice") != -1 else "Master"
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED   # we control the fade ourselves
	p.max_distance = 0.0
	p.position = Vector3(0, 1.6, 0)
	av.add_child(p)
	p.play()
	_players[id] = p
	return p


func peer_left(id: int) -> void:
	var p: AudioStreamPlayer3D = _players.get(id)
	if p != null and is_instance_valid(p):
		p.queue_free()
	_players.erase(id)
	_speak_t.erase(id)


func reset() -> void:
	set_mic(false)
	for id in _players.keys():
		peer_left(id)


func _update_hud(delta: float) -> void:
	for id in _speak_t.keys():
		_speak_t[id] = float(_speak_t[id]) - delta
		if float(_speak_t[id]) <= 0.0:
			_speak_t.erase(id)
	var lines: Array[String] = []
	if mic_on:
		lines.append(("● أنت تتحدث" if speaking else "● المايك شغال"))
	var names: Dictionary = _lan.get("_names")
	for id in _speak_t:
		lines.append("◀ " + String(names.get(id, "لاعب")))
	_label.visible = not lines.is_empty()
	_label.text = "\n".join(lines)
	_label.add_theme_color_override("font_color", Color(0.4, 1.0, 0.5) if speaking or not _speak_t.is_empty() else Color(0.8, 0.8, 0.8))
