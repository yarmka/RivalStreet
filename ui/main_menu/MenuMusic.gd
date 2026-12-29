extends Node
## أغنية الواجهة الرئيسية: تشتغل على باص "Music" (يتحكم فيها شريط صوت الموسيقى في الإعدادات)، تتكرر بدون توقف،
## تدخل بنعومة (fade in) وتطلع بنعومة (fade out) أول ما تبدأ اللعبة، وترجع لما ترجع للقائمة.
## الملف: res://audio/music/menu_music.ogg (OGG Vorbis ~112kbps، بدل mp3 219kbps).

const PATH := "res://audio/music/menu_music.ogg"
const BUS := "Music"
const SILENT_DB := -60.0
const LEVEL_DB := -4.0      # مستوى الأغنية تحت باص الموسيقى (خفضه لو حسيتها عالية على أصوات الواجهة)
const FADE_IN := 1.6
const FADE_OUT := 0.7

const NODE_NAME := "MenuMusic"

var _player: AudioStreamPlayer
var _tween: Tween
var _wanted := false


## الأغنية تعيش تحت root: تشتغل من أول شاشة تحميل (Boot) وتكمل على القائمة وشاشة تحميل الماب. نفس العقدة تنعاد استخدامها.
static func ensure(tree: SceneTree) -> Node:
	var found := tree.root.get_node_or_null(NODE_NAME)
	if found != null:
		return found
	var m: Node = ResourceTrace.load_res("res://ui/main_menu/MenuMusic.gd").new()
	m.name = NODE_NAME
	tree.root.add_child(m)
	return m


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # القائمة تشتغل واللعبة متوقفة (paused): الأغنية لازم تكمل
	if not ResourceLoader.exists(PATH):
		push_warning("MenuMusic: " + PATH + " not found")
		return
	var stream := ResourceTrace.load_res(PATH) as AudioStream
	if stream == null:
		return
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	_player = AudioStreamPlayer.new()
	_player.name = "Player"
	_player.stream = stream
	_player.bus = BUS if AudioServer.get_bus_index(BUS) != -1 else "Master"
	_player.volume_db = SILENT_DB
	_player.finished.connect(func() -> void:   # احتياط لو اللوب ما اشتغل
		if _wanted:
			_player.play())
	add_child(_player)


## تشغيل بنعومة (من البداية أول مرة، وبعدها تكمل من حيث وقفت)
func fade_in() -> void:
	_wanted = true
	if _player == null:
		return
	if not _player.playing:
		_player.play(_player.get_playback_position() if _player.stream_paused else 0.0)
	_player.stream_paused = false
	_fade(LEVEL_DB, FADE_IN)


## إيقاف بنعومة (يوقف الأغنية مؤقتاً بعد الفيد، فما تستهلك شي أثناء اللعب)
func fade_out() -> void:
	_wanted = false
	if _player == null or not _player.playing:
		return
	_fade(SILENT_DB, FADE_OUT, func() -> void:
		if not _wanted:
			_player.stream_paused = true)


func _fade(to_db: float, t: float, done: Callable = Callable()) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_player, "volume_db", to_db, t)
	if done.is_valid():
		_tween.tween_callback(done)
