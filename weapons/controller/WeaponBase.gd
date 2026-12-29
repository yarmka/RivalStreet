extends Node
## الثوابت والمتغيرات والإشارات المشتركة

const WeaponDB = preload("res://ui/WeaponDB.gd")
const WeaponSfx = preload("res://ui/WeaponSfx.gd")
const GS = preload("res://ui/GameSettings.gd")
const DamageIndicator = preload("res://ui/DamageIndicator.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")
const HitBox = preload("res://weapons/HitBox.gd")
static var MODEL: PackedScene = (load("res://assets/weapons/m4_fps.glb") if ResourceLoader.exists("res://assets/weapons/m4_fps.glb") else null)
static var RPG_MODEL: PackedScene = (load("res://assets/weapons/rpg7.glb") if ResourceLoader.exists("res://assets/weapons/rpg7.glb") else null)
const RpgGrip = preload("res://weapons/RpgGrip.gd")
const SniperGrip = preload("res://weapons/SniperGrip.gd")
const ShotgunGrip = preload("res://weapons/ShotgunGrip.gd")
const UziGrip = preload("res://weapons/UziGrip.gd")
const AkmGrip = preload("res://weapons/AkmGrip.gd")
## AKM: full auto 7.62 rifle, heavier than the M4 (more damage, more recoil, slower). Model: assets/weapons/akm.glb (CC-BY, gangbear777, see docs/AKM_AR.md).
const AKM_PATH := "res://assets/weapons/akm.glb"
const AKM_INTERVAL := 0.105           # s between bullets (~570 rounds/min; the M4 is 0.09)
const AKM_DMG_MUL := 1.25             # damage of one AKM bullet relative to an M4 bullet (7.62 x 39 vs 5.56)
const AKM_RELOAD_TIME := 2.3
const AKM_RECOIL_PITCH := 0.015
const AKM_SCREEN_SHAKE := 0.014
## Uzi: full auto, very fast. Model: assets/weapons/uzi.glb (CC-BY, kuszoid).
const UZI_PATH := "res://assets/weapons/uzi.glb"
const UZI_INTERVAL := 0.06            # s between bullets (1000 rounds/min; the M4 is 0.09)
const UZI_DMG_MUL := 0.75             # damage of one Uzi bullet relative to an M4 bullet
const UZI_RELOAD_TIME := 1.7
const UZI_RECOIL_PITCH := 0.006
const UZI_SCREEN_SHAKE := 0.006
const GameSfx = preload("res://audio/GameSfx.gd")
## Shotgun (Benelli M4): pump action, one shell per press = SHOTGUN_PELLETS pellets in a cone. Model: assets/weapons/benelli_m4.glb (CC-BY, see docs).
const SHOTGUN_PATH := "res://assets/weapons/benelli_m4.glb"
const SHOTGUN_PELLETS := 8
const SHOTGUN_SPREAD_DEG := 2.5       # half angle of the pellet cone
const SHOTGUN_DMG_MUL := 0.55         # each pellet does the same damage as one M4 bullet (4 pellets = 4 M4 bullets per shot)
const SHOTGUN_RANGE := 55.0
const SHOTGUN_COOLDOWN := 0.85        # pump time between shots
const SHOTGUN_RELOAD_TIME := 2.6
const SHOTGUN_RECOIL_PITCH := 0.075
const SHOTGUN_SCREEN_SHAKE := 0.07
const PistolGrip = preload("res://weapons/PistolGrip.gd")
const ScopeFx = preload("res://weapons/ScopeFx.gd")
static var SNIPER_MODEL: PackedScene = (load("res://assets/weapons/sniper_m82.glb") if ResourceLoader.exists("res://assets/weapons/sniper_m82.glb") else null)
## Beretta 92: loaded on first use (load, not preload), so the game start is not slowed by it.
const BERETTA_PATH := "res://assets/weapons/beretta.glb"
## Sniper (Barrett M82): aiming = scope mode. One shot per press, bolt cooldown, long reload, big recoil, big damage.
const SNIPER_DMG_MUL := 4.0
const SNIPER_COOLDOWN := 1.25
const SNIPER_RELOAD_TIME := 3.2
const SNIPER_RECOIL_PITCH := 0.05
const SNIPER_SCREEN_SHAKE := 0.10
## Beretta 92: semi-auto (one round per trigger press), light recoil, brass ejected to the right.
const PISTOL_INTERVAL := 0.14        # shortest time between two presses (s)
const PISTOL_RECOIL_PITCH := 0.016
const PISTOL_SCREEN_SHAKE := 0.014
const PISTOL_EJECT_BACK := 0.07      # ejection port: metres behind the muzzle
const ZOOM_MIN := 2.0
const ZOOM_MAX := 50.0
## scope controls (reference 1600x720, anchored left): zoom bar and night-vision button
const ZOOM_BAR_X := 300.0
const ZOOM_BAR_Y0 := 230.0
const ZOOM_BAR_Y1 := 520.0
const NV_BTN := [Vector2(300, 150), 46.0]
const Rocket = preload("res://weapons/Rocket.gd")
const Bullet = preload("res://weapons/Bullet.gd")
const SkullIcon = preload("res://ui/SkullIcon.gd")
const SKULL_TIME := 1.1   # s the broken-skull marker stays on screen after a headshot on a player
const ExplosionFx = preload("res://weapons/ExplosionFx.gd")
## RPG: one rocket per load, long reload, very hard recoil (pitch kick + camera shake + body shoved back by the back-blast).
const RPG_RELOAD_TIME := 2.8
const RPG_RECOIL_PITCH := 0.065
const RPG_SCREEN_SHAKE := 0.16
const RPG_BODY_KICK := 3.2          # weapon_kick: the torso leans back (normal rifle shot = 0.6)
const RPG_BACK_PUSH := 9.0          # m/s the player is pushed backwards (decays in about half a second)
## الأسلحة التي يتحكم فيها هذا السكربت. RPG: ماسك فقط (بدون إطلاق ولا تلقيم).
const WEAPON_IDS: Array[String] = ["m4", "rpg", "sniper", "pistol", "shotgun", "uzi", "akm"]  # الأسلحة التي لها موديل؛ "pistol" = Beretta 92 (خانة WeaponDB الأولى)
const CFG := "user://weapon_tuning.cfg"
const TUNE_VERSION := 3
const ANIMS: Array[String] = ["Draw", "Reload", "Fire", "Reload_Empty", "Holster", "Rack"]
## مقاطع وضعية البندقية (جسم اللاعب): تستبدل مقاطع المشي/الجري/الوقوف عند حمل السلاح وترجع عند إخفائه.
const USE_RIFLE_ANIMS := true
const RIFLE_CLIPS := {"idle": "Rifle_Idle", "walk": "@walk", "slow_run": "@slow_run", "fast_run": "@fast_run",
		"crouch_idle": "Idle_Crouching", "sneak_walk": "Rifle_Crouch_Walk", "jump": "@jump", "run_jump": "@run_jump"}
## مقاطع إضافية: تصويب (بعد الإطلاق)، إطلاق، توقف بعد الجري، قفز.
## الجري والمشي فقط إجباريان؛ باقي المقاطع اختيارية (إذا غابت يبقى المقطع العادي) أو لها بديل موجود.
const GUN_MAX_YAW_FROM_BODY := 0.8   # rad
const REQUIRED_RIFLE_CLIPS: Array[String] = ["Walk_With_Rifle", "Rifle_Run"]
const RIFLE_FALLBACK := {"Idle_Crouching": "Idle_Crouching_Aiming", "Rifle_Crouch_Walk": "Walk_Crouching_Forward_Right"}
const EXTRA_CLIPS: Array[String] = ["Rifle_Aiming_Idle", "Firing_Rifle", "Rifle_Jump",
		"Rifle_Stand_To_Kneel", "Rifle_Kneel_To_Stand"]
const KNEEL_ANIM_SPEED := 1.25 # سرعة انتقال الوقوف <-> الركوع
const JUMP_AIR := {"@jump": 0.71, "@run_jump": 0.60} # نفس مدة الطيران في Player.JUMP_CLIP_AIR_TIME
const FIRE_INTERVAL := 0.09 # ثانية بين الطلقات عند الضغط المستمر
## أزرار الشاشة (إحداثيات مرجعية 1600×720 مثل TouchControls): [المركز، نصف القطر، الاتجاه]
const BTN_ACT_R := [Vector2(1290, 395), 75.0, "r"]  # إطلاق (وقت التصويب) / تلقيم (بدونه)
const BTN_AIM := [Vector2(1472, 395), 75.0, "r"]    # تبديل وضع التصويب
const BTN_ACT_L := [Vector2(100, 232), 75.0, "l"]   # نفس زر الإطلاق/التلقيم لليد اليسرى
const DAMAGE := 18.0
const RANGE := 150.0
const SNIPER_RANGE := 600.0   # the sniper reaches far (it used to stop at 150 m like the rifle: nothing happened at long range)
## ضرر الطلقة حسب المكان: الرأس الأخطر، الصدر/البطن متوسط، اليدان والرجلان الأقل.
const ZONE_DAMAGE := {"head": 55.0, "chest": 22.0, "abdomen": 19.0, "arm": 8.0, "leg": 9.0}
const FP_FADE_ARMED := Vector2(0.04, 0.10)
## Not aiming: the rifle is carried at "low ready" (stock on the shoulder, muzzle a little down); aiming raises it smoothly.
const LOW_READY_PITCH := -0.20
## Stock-butt anchor (aim space, metres, relative to the mid-point between the shoulders). Both hands can reach the rifle from here.
## مكان مؤخرة البندقية بالنسبة لمنتصف كتفي اللاعب (فضاء التصويب: x يمين، y فوق، -z أمام). محسوب من طول ذراع Y Bot وبعد اليدين على السلاح.
const LOW_READY_POS := Vector3(0.07, -0.10, -0.05)
## وضع عدم التصويب: السلاح مائل للجنب بدل ما يكون موجهاً للأمام. يختفي الميلان تدريجياً عند التصويب.
## REST_ROLL_DEG: ميلان السلاح حول محوره (سالب = أعلى السلاح يميل لليسار، موجب = لليمين).
## REST_YAW_DEG: التفاف الفوهة للجنب (موجب = لليسار، سالب = لليمين). غيّر الإشارة إذا بغيته للجهة الثانية.
const REST_ROLL_DEG := 0.0
const REST_YAW_DEG := 0.0
## رعشة السلاح عند الإطلاق (إزاحة بالمتر، ودرجات)
const GUN_SHAKE_POS := 0.007
const GUN_KICK_BACK := 0.022
const GUN_SHAKE_ROT := 1.6
const GUN_KICK_UP := 2.6
## نقطة التصويب ثابتة عند الإطلاق (0 = لا تتحرك). الرعشة تكون في الشاشة نفسها (الكاميرا) وبشكل خفيف.
const AIM_SHAKE_MIN := 0.0
const AIM_SHAKE_MAX := 0.0
## قوة رعشة الشاشة عند كل طلقة (خفيفة؛ هبوط الأرض = 0.012 إلى 0.06)
const SCREEN_SHAKE := 0.010
## ارتداد الايم للأعلى عند كل طلقة (راديان). ما يرجع لوحده: لازم تسحب الايم لتحت وتقاومه. 0.010 ≈ ‎0.6 درجة.
const RECOIL_PITCH := 0.010
# --- recoil / spread / sway / aim assist (items 9-16) ---
const RECOIL_RECOVER_DELAY := 0.12    # s after the last shot before the view starts coming back down
const RECOIL_RECOVER_RATE := 7.0      # how fast it comes back (1/s, exponential)
const RECOIL_RECOVER_FRAC := 0.55     # share of the climb that returns by itself (the rest is yours to pull down)
const BURST_RESET := 0.35             # s without firing = the next shot starts the recoil pattern again
const RECOIL_PITCH_PAT := [1.15, 1.15, 1.0, 1.0, 1.0, 0.95, 0.9, 0.9, 0.85]   # fixed climb per shot of a burst (last value repeats)
const RECOIL_YAW_PAT := [0.4, 0.8, 0.3, -0.4, -0.9, -0.5, 0.2, 0.7, 0.9, 0.3, -0.6, -1.0]   # fixed sideways drift (repeats)
const BLOOM_DECAY := 5.0              # deg/s the extra spread shrinks while you are not firing
const AIM_SWAY_PX := 0.6              # idle crosshair drift (px at 720p)
const AIM_SWAY_TIRED_PX := 1.6        # extra drift after holding the aim for a long time
const AIM_SWAY_MOVE_PX := 1.8         # extra drift while moving
const FIRE_ANIM_MAX_SPEED := 6.5      # m/s: the upper-body fire clip also plays while walking / running (was only standing: < 0.6)
const FIRE_ANIM_WEIGHT := 0.6
const AIM_ASSIST_SLOW := 0.65         # look speed multiplier while the crosshair is on a target (1.0 = off)
## التصويب من الكتف اليمين: مؤخرة البندقية في جيب الكتف اليمين (x = يمين منتصف الكتفين، y = تحت خط الكتف، -z = أمام).
const AIM_POS := Vector3(0.21, 0.01, -0.08)   # أيمن (+0.06) وأعلى (+0.03) من قبل
## تكبير السلاح تدريجياً عند التصويب (1.0 = بدون تكبير). لا يؤثر على RPG.
const AIM_SCALE_MUL := 1.0
## How far the rifle may point down / up while aiming (rad): -1.0 reaches the ground at your feet, 0.95 reaches the sky.
const AIM_PITCH_DOWN := -1.0
const AIM_PITCH_UP := 0.95
## Seconds for the rifle to move between low-ready and aiming (eased in and out).
const AIM_TRANSITION := 0.38
const STOP_MIN_SPEED := 3.0 # أقل سرعة (م/ث) عند ترك الأزرار ليُشغَّل أنميشن التوقف
const ANIM_DIR := "res://assets/animations/%s.fbx"

enum S { HIDDEN, DRAWING, IDLE, FIRING, RELOADING, HOLSTERING }

var state: int = S.HIDDEN
var weapon_id := "m4"   # السلاح الحالي (m4 / rpg / sniper / pistol=Beretta)
var can_fire := true    # false = يُحمل فقط (RPG حالياً)
var _low_pos := LOW_READY_POS
var _aim_pos := AIM_POS
var _rest_roll := REST_ROLL_DEG
var _rest_yaw := REST_YAW_DEG
var _m4_inst: Node3D
var _m4_ap: AnimationPlayer
var _rpg_inst: Node3D
var _sniper_inst: Node3D
var _shotgun_inst: Node3D
var _uzi_inst: Node3D
var _akm_inst: Node3D
var _pistol_inst: Node3D
var _pistol_ap: AnimationPlayer
var _pistol_skel: Skeleton3D
var _pistol_main := -1
var _pistol_slide: Node3D          # the Beretta slide node (animated): the flash follows it
var _pistol_slide_rest := Vector3.ZERO
var _m4_skel: Skeleton3D
var _m4_main := -1
var _scope: Node
## first-person ADS (long-press on the aim button): the sight sits in the middle of the screen
var _ads := false
var _ads_e := 0.0
var _aim_press_ms := 0
var _aim_was := false
var _aim_long_done := false
const ADS_HOLD_MS := 420
const ADS_SIGHT_H := {"m4": 0.080, "akm": 0.070, "uzi": 0.055, "shotgun": 0.060, "pistol": 0.050, "sniper": 0.09, "rpg": 0.0}
const ADS_DEPTH := {"m4": 0.48, "akm": 0.52, "uzi": 0.46, "shotgun": 0.62, "pistol": 0.50}
const ADS_BACK := {"m4": 0.46, "akm": 0.58, "uzi": 0.30, "shotgun": 0.22, "pistol": 0.17}
const ADS_FRAC := {"m4": 0.42, "akm": 0.30, "uzi": 0.30, "shotgun": 0.30, "pistol": 0.12}
var _scope_e := 0.0       # 0..1 how far the scope view has opened
var _zoom := 4.0
var _laser_t := 0.0
var _laser_on := false
var _nv := false
var _snipe_cd := 0.0
var _rpg_rocket_node: Node3D   # the rocket that sits in the launcher model (hidden while it is empty / reloading)
var _rpg_lock := false          # one shot per trigger press
var _rpg_reload_id := 0
var _rpg_reload_t0 := 0
var _p_weapon := "m4"
var equipped := false
var player: CharacterBody3D
var tune := {
	"fp": {"pos": Vector3(0.0, -0.03, -0.12), "rot": Vector3.ZERO, "scale": 1.0},   # first person: gun pushed forward/down so the stock never reaches the camera
	"tp": {"pos": Vector3.ZERO, "rot": Vector3.ZERO, "scale": 1.0},
}

var _rig: Node3D
var _ap: AnimationPlayer
var _ik: WeaponArmIK
var _last_idx := -999
var _was_running := false
var _mode := "fp"
var _aim_yaw := 0.0
var _aim_pitch := 0.0
var _rifle: Dictionary = {}   # اسم الملف -> Animation
var _orig: Dictionary = {}    # اسم المقطع الأصلي -> نسخة احتياطية
var _rifle_on := false
var _ov: PoseOverlay
var _ov_kind := ""
var _prev_input := false
var _prev_crouch := false
var _fire_t := 100.0
var _idle_file := "Rifle_Idle"
var _norm_state := {}   # قيم AnimationCatalog الأصلية (مزامنة الخطوات والسرعات)
var _rifle_state := {}  # نفس القيم لمقاطع البندقية
var _hud: Control
var _dot := Vector2(-1.0, -1.0)
var _dot_off := Vector2.ZERO
var _touches := {}
var _hud_on := false
var _fire_held := false
var _pistol_latch := false   # Beretta: the current press already fired (one shot per press)
var _fire_cd := 0.0
var _reloading := false
var _aiming := false

## Quintic ease: gentler start and end than smoothstep.
func _smoother(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return x * x * x * (x * (x * 6.0 - 15.0) + 10.0)

var _hit_flash := 0.0
var _skull_t := 0.0     # > 0: my bullet just hit a player in the head (broken skull above the crosshair)
var _shake := Vector2.ZERO
var _shake_t := Vector2.ZERO
var _gun_kick := 0.0
var _recoil_pending := 0.0
## --- per-shot recoil animation (spring): the gun kicks back and the muzzle climbs, the shoulder/hands follow; a fixed pattern per weapon, not random ---
var _rc_p := Vector3.ZERO      # gun position kick (aim space: +z = back)
var _rc_pv := Vector3.ZERO
var _rc_r := Vector3.ZERO      # gun rotation kick in degrees: x = muzzle climb, y = yaw, z = roll
var _rc_rv := Vector3.ZERO
## back (m), climb (deg), yaw (deg), roll (deg), spring stiffness, damping, cap (max stacking in full auto)
## Peak of ONE shot: back (m), climb (deg), yaw (deg), roll (deg), sh = shoulder push (deg); spring stiffness k, damping c, cap (stacking in full auto)
const RECOIL_ANIM := {
	"m4": {"back": 0.030, "up": 2.2, "yaw": 0.6, "roll": 1.0, "sh": 3.5, "k": 230.0, "c": 15.0, "cap": 1.8},
	"akm": {"back": 0.045, "up": 3.2, "yaw": 0.9, "roll": 1.5, "sh": 5.0, "k": 190.0, "c": 14.0, "cap": 1.8},
	"uzi": {"back": 0.018, "up": 1.4, "yaw": 0.8, "roll": 0.8, "sh": 2.0, "k": 300.0, "c": 17.0, "cap": 2.0},
	"pistol": {"back": 0.028, "up": 4.0, "yaw": 0.5, "roll": 0.8, "sh": 3.0, "k": 240.0, "c": 16.0, "cap": 1.5},
	"shotgun": {"back": 0.110, "up": 9.5, "yaw": 1.0, "roll": 2.4, "sh": 12.0, "k": 120.0, "c": 11.0, "cap": 1.2},
	"sniper": {"back": 0.090, "up": 7.0, "yaw": 0.5, "roll": 1.4, "sh": 9.0, "k": 105.0, "c": 10.0, "cap": 1.2},
	"rpg": {"back": 0.085, "up": 6.0, "yaw": 0.0, "roll": 1.0, "sh": 8.0, "k": 90.0, "c": 10.0, "cap": 1.2},
}
## Seconds from carry to aimed: heavier weapon = slower.
const AIM_TIME := {"pistol": 0.24, "uzi": 0.28, "m4": 0.36, "akm": 0.42, "shotgun": 0.46, "sniper": 0.58, "rpg": 0.62}
var _sh_push := 0.0             # shoulder follows the gun quickly ...
var _chest_rc := Vector3.ZERO   # ... the chest a little later


## One shot = one velocity impulse into the recoil spring, sized so the peak equals the table values.
func _kick_recoil() -> void:
	var p: Dictionary = RECOIL_ANIM.get(weapon_id, RECOIL_ANIM["m4"])
	var wn := sqrt(float(p["k"]))
	var z := float(p["c"]) / (2.0 * wn)
	var f := exp(-z * acos(z) / sqrt(1.0 - z * z)) / wn
	_rc_pv.z += float(p["back"]) / f
	_rc_rv += Vector3(float(p["up"]), float(p["yaw"]) * randf_range(-1.0, 1.0), float(p["roll"]) * randf_range(-1.0, 1.0)) / f
# procedural weapon animation layer (items 17-26): added on top of the IK offsets every frame
var _proc_pos := Vector3.ZERO
var _proc_rot := Basis.IDENTITY
var _cycle_kind := ""      # "bolt" (sniper) / "pump" (shotgun) after a shot
var _cycle_t := 0.0
var _rl_t := 0.0           # seconds since the current timed reload started
var _rl_dur := 1.0
var _rl_events: Array = [] # times (s) of the magazine / shell moments inside the reload
var _rl_w := 0.0
var _rl_prev := false
var _bob_t := 0.0
var _bob_amp := 0.0
var _lag := Vector2.ZERO
var _lag_v := Vector2.ZERO
var _lag_yaw := 0.0
var _lag_pitch := 0.0
var _lag_inited := false
var _flash_dur := 0.085
var _flash_light: OmniLight3D
var _eject_i := 0
var _env_t := 0.0
var _env_enc := 0.0        # 0 = open field, 1 = enclosed (drives the shot reverb)
var _rl_tactical := false   # reloading with a round still in the magazine: faster, and one more round stays in the chamber
var _dmg_ind: Node
var _yaw_pending := 0.0    # sideways recoil still to apply (rad)
var _recoil_debt := 0.0    # climb added by recoil that has not come back yet (rad)
var _since_shot := 99.0
var _burst_i := 0
var _bloom := 0.0          # extra spread built up by continuous fire (deg)
var _pitch_seen := 0.0     # camera pitch after the last recoil update (to see how much the player pulled down himself)
## Wall raise: a spring with weight. 0 = normal, 1 = muzzle fully up because a wall is closer than the weapon is long.
var _wall_x := 0.0
var _wall_v := 0.0
const WALL_FIRE_BLOCK := 0.5   # no shooting while raised more than this
## [distance from the shoulders the weapon needs (m), spring stiffness (heavier weapon = softer)]
const WALL_SPEC := {"pistol": [0.65, 220.0], "uzi": [0.70, 180.0], "m4": [0.95, 130.0], "akm": [0.95, 110.0],
		"shotgun": [1.0, 100.0], "sniper": [1.2, 75.0], "rpg": [1.1, 60.0]}
var _aim_hold_t := 0.0     # s the aim has been held (fatigue)
var _sway_t := 0.0
var _assist_t := 0.0
var _assist_cur := 1.0
var _assist_goal := 1.0
var _fade_armed := false
var _aim_t := 0.0
var _aim_goal_y := 0.0
var _aim_goal_p := 0.0
var _flash: Node3D
var _flash_t := 0.0
var _flash_scale := 1.0
var _flash_roll := 0.0
## Puppet mode (the weapon of a remote player): no HUD, no touch input; driven by puppet_sync / puppet_fire.
var _is_puppet := false
var _p_equipped := false
var _p_aim := false
var _p_pitch := 0.0
## Rifle clips are loaded from disk once and shared by every player (otherwise each new player causes a long hitch).
static var _SHARED_RIFLE: Dictionary = {}
static var _SHARED_NORM: Dictionary = {}
static var _SHARED_RSTATE: Dictionary = {}


## سرعة أنميشن التلقيم (1.0 = الأصلي). أعلى = تلقيم أسرع.
const RELOAD_SPEED := 1.6
## يكتمل التلقيم عند هذه النسبة من الكليب (بدون انتظار ذيل الأنميشن).
const RELOAD_DONE_AT := 0.88
## Beretta: empty reload = Reload_Empty (new magazine) and then Rack (slide released to chamber a round). Plain Reload keeps the slide closed.
const RACK_SPEED := 2.0
var _reload_id := 0


var _copy_queue: Array = []   # [[src Animation, dst Animation], ...] still to be copied (one per frame)


var _click_wav: AudioStreamWAV
var _click_pl: AudioStreamPlayer
var _tick_flip := false


## عند دخول العالم: تحميل كل شيء مرة واحدة (مقاطع البندقية، موديل RPG، الصاروخ وجزيئاته) حتى لا يحصل لاق عند التبديل أو الإطلاق.
var _warmed := false
## true once the first-entry warm-up below has finished (or was not needed): MainMenu keeps the loading screen up until then.
var warm_done := false


## The RPG keeps ONE on-screen size whether it is held low, aimed, aimed up or down. Its real scale never changes; what changes is the
## camera (aiming pulls the camera closer and zooms the fov, the tube swings towards the camera). The apparent size is
## 1 / (distance * tan(fov / 2)); it is measured while the launcher is at rest (low ready) and every aimed frame is scaled back to it.
var _rpg_ref_d: float = 0.0
