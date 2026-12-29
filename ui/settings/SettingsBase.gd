extends CanvasLayer
## الثوابت والمتغيرات والإشارات المشتركة

signal opened
signal closed

const GS = preload("res://ui/GameSettings.gd")
const UI = preload("res://ui/UIKit.gd")
const Icons = preload("res://ui/Icons.gd")
const UiSfx = preload("res://ui/UiSfx.gd")
const PP = preload("res://ui/PlayerProfile.gd")

const BG := Color(0.055, 0.062, 0.08, 1.0)
const SIDEBAR := Color(0.085, 0.095, 0.12, 1.0)

const TABS: Array[Dictionary] = [
	{"id": "graphics", "title": "الرسوميات", "icon": "ref_graphics"},
	{"id": "audio", "title": "الصوت", "icon": "ref_audio"},
	{"id": "controls", "title": "التحكم", "icon": "ref_controls"},
	{"id": "game", "title": "اللعبة", "icon": "ref_game"},
	{"id": "errors", "title": "الأخطاء", "icon": "ref_errors"},
]

var _open: bool = false
var _root: Control
var _content_holder: Control
var _pages: Dictionary = {}          # tab id -> Control
var _tab_buttons: Dictionary = {}    # tab id -> Button
var _refreshers: Array[Callable] = []
var _current_tab: String = "graphics"
var _preset_buttons: Array[Button] = []
var _preview_panel: Control
var _preview_view: SubViewport
var _preview_cam: Camera3D
var _preview_info: Label
var _preview_angle: float = 0.6
var _dirty_time: float = -1.0
var _reset_armed: float = 0.0
var _reset_button: Button
var _disabled_3d: bool = false
var _dev_nodes: Array[Control] = []   # shown only to the player named "yarm" (PP.is_dev): the performance tests
var _admin_box: VBoxContainer # "المسؤول" section of the game tab: shown only to admins
var _admin_npc_toggle: CheckButton

# touch layer (the project turns off emulate_mouse_from_touch, so sliders / scrolling get their own touch handling)
const TAP_SLOP: float = 14.0
var _t_index: int = -1
var _t_start: Vector2 = Vector2.ZERO
var _t_mode: int = 0 # 0 = undecided (tap), 1 = slider drag, 2 = scroll, 3 = ignore
var _t_slider: HSlider
var _t_button: BaseButton
var _t_scroll: ScrollContainer
var _t_scroll_from: int = 0
var _fling: float = 0.0
var _fling_scroll: ScrollContainer
var _prev_blocked: bool = false
var _game_locked: bool = false
var _skip_anim: bool = false   # true while open() picks the first tab: no page transition

# overlays
var _fps_layer: CanvasLayer
var _fps_label: Control
var _vignette_layer: CanvasLayer
var _vignette_rect: TextureRect
var _fps_vp: SubViewport
var _fps_shown: Dictionary = {}
var _cine: CinematicFilter
var _dyn_timer: float = 0.0
var _dyn_scale: float = 1.0
