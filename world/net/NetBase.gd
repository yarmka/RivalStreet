extends Node
const FpsTeams = preload("res://world/net/FpsTeams.gd")
## الثوابت والمتغيرات والإشارات المشتركة

const PP = preload("res://ui/PlayerProfile.gd")
const WeaponSfx = preload("res://ui/WeaponSfx.gd")
const Wallet = preload("res://ui/Wallet.gd")
const ScopeFx = preload("res://weapons/ScopeFx.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")
const PLAYER_SCENE = preload("res://player/Player.tscn")
## LAN: اكتشاف تلقائي للرومات (UDP broadcast) + اتصال ENet + مزامنة مواقع اللاعبين.
## يُضاف كابن لـ MainMenu (نفس المسار عند كل الأجهزة، لازم عشان الـ RPC).

signal rooms_changed(rooms: Array)
signal joined(map_path: String)
signal join_failed(reason: String)
## ماب الـFPS: تغيّرت قائمة الفرق (أحد اختار / غيّر / طلع)
signal teams_changed
## ماب الـFPS: تغيّرت النتيجة / حالة الجولة
signal fps_changed
## ماب الـFPS (على الهوست): انتهت جولة، winner = "red" / "blue" / "" (تعادل)
signal fps_round_ended(winner: String)
signal fps_back_to_select   # المباراة انتهت: ارجع لشاشة اختيار الفريق (MainMenu يسمعها)
signal fps_cd_changed       # عدّاد الاستعداد (من الهوست) تغيّر: TeamSelect يعرضه
## ماب الـFPS: ردّ الهوست على طلب فريقي (ok=false يعني الفريق ممتلئ)
signal team_result(team: String, ok: bool)

## رقم نسخة البروتوكول: يرتفع كلما تغيّر شكل الحزم. الهوست يرفض من يدخل بنسخة مختلفة (بدل ما تنكسر الـRPC بصمت).
const NET_PROTOCOL := 9   # 9: ragdoll pose stream (NetEvents._rag_pose); 8: the phone-map lock is gone from AdminState (its rpc functions were removed); 7: private phone messages (_dm_up / _dm_down); 6: ADPCM voice, animation ids in the light state packet, timestamps on shot effects; 5: password challenge-response; 4: salted hash
const NET_DTLS := false    # true = encrypt room traffic (DTLS, self-signed cert); test on real devices before enabling
## قنوات منفصلة للأحداث الموثوقة: حزمة ضايعة في القتال ما تأخر الشات والبناء (والعكس). 0 = القناة الافتراضية (الدخول والفرق).
## (the numbers are written literally in the @rpc lines: an annotation needs a constant)
const CH_COMBAT := 8
const CH_WORLD := 9
const CH_VOICE := 10
const GAME_PORT := 24565
const DISC_PORT := 24566
## لو المنفذ الأساسي مشغول (لعبة ثانية / جلسة قديمة ما انغلقت) نجرّب هذي المنافذ بالترتيب؛ رقم المنفذ يُبث مع معلومات الروم فيدخل اللاعبون عليه تلقائياً.
const FALLBACK_PORTS: Array[int] = [24570, 24571, 24572, 24573, 24574, 24575, 24576, 24577, 24578, 24579]
const ROOM_TTL := 5.0
const CAR_BATCH := 4             # cars in one packet
const SEND_INTERVAL := 0.05   # حتى 20 تحديث/ث عند الحركة (للاعبين القليلين؛ انظر _state_interval)
const PEER_TIMEOUT_MIN := 4000   # ms: مهلة ENet أقصر من الافتراضي (30 ث) عشان اللاعب المنقطع يختفي أسرع
const PEER_TIMEOUT_MAX := 16000   # (was 12000: a phone that is away for a few seconds - another app, the screen off - is not thrown out so fast)
const LOST_WARN_S := 2.0     # لاعب ما وصلت منه حزمة هذي المدة = "ضعف اتصال"
const LOST_HIDE_S := 8.0     # وهذي المدة = نخفي جسمه (ما نخلي شبح واقف)
const IDLE_INTERVAL := 0.25   # وهو واقف: تحديث 4 مرات/ث (يمنع الاختفاء لو ضاعت حزمة، ولسا خفيف على الشبكة)
const MAX_HIT_DAMAGE := 150.0   # FIX section 2: a hit above this is CAPPED (it used to be thrown away: a sniper headshot = 220 and a fast car hit = 160 did nothing)
const MAX_CAR_HIT_DAMAGE := 160.0   # (VehicleImpact.damage() goes up to 160)
# ── Net hardening (sections 1+2) ──
const MAX_COORD := 8000.0          # a packet with a position farther than this from the origin is garbage / cheating
const MAX_SPEED := 250.0           # |velocity| above this (m/s) is ignored
const HIT_MAX_DIST := 1200.0       # a player hit from farther than this (attacker's drawn body -> me) is ignored
const FULL_STATE_EVERY := 1.5      # name / skin are sent only on change + at least this often (late joiners, lost packets)
var _rl_stores: Dictionary = {}    # kind -> {peer -> [tokens, last ms]}  (rate limits of build / world / chat / veins)
var _hit_bucket: Dictionary = {}   # attacker peer -> [tokens, last ms]  (rate limit of hits)
var _shot_bucket: Dictionary = {}  # peer -> [tokens, last ms]           (rate limit of shot effects)
var _react_bucket: Dictionary = {} # peer -> [tokens, last ms]           (rate limit of body reactions)
var _contact_bucket: Dictionary = {} # peer -> [tokens, last ms]         (rate limit of wall contacts)
var _my_hit_out: Dictionary = {}   # victim peer -> ms of my last hit on him (a kill reward is paid only for a victim I really hit)
var _sent_meta := ""
var _full_ms := 0
const HEARTBEAT := 1.0       # سيارة / هليكوبتر واقفة تنعاد كل ثانية (للي دخل متأخر أو ضاعت عنده الحزمة)

const Rocket = preload("res://weapons/Rocket.gd")
const HeliBullet = preload("res://weapons/HeliBullet.gd")
const HeliGun = preload("res://vehicles/helicopter/HeliGun.gd")
const VoiceChat = preload("res://world/VoiceChat.gd")
const ExplosionFx = preload("res://weapons/ExplosionFx.gd")
const BloodStainsScript = preload("res://world/BloodStains.gd")
const BuildPieces = preload("res://ui/BuildPieces.gd")
const DronePuppet = preload("res://vehicles/drone/DronePuppet.gd")
const SeaWaves = preload("res://world/SeaWaves.gd")
const WeaponDB = preload("res://ui/WeaponDB.gd")
const NetStatus = preload("res://world/net/NetStatus.gd")

var _world_resend: Dictionary = {}  # host: peer id -> how many more times the whole world state (weather ...) is re-sent (his map was not ready when the first one arrived)
var _status: Node = null           # NetStatus: ping + connection warnings (HUD)
var _status_t := 0.0
var _rp_sent: Dictionary = {}      # ip -> [nonce, ms]: UDP ping to rooms found on the network
var in_room := false
var is_host := false
var _game_port := GAME_PORT
var _room: Dictionary = {}
var _password := ""
var _listener: PacketPeerUDP
var _caster: PacketPeerUDP
var _cast_t := 0.0
var _send_t := 0.0
var _found: Dictionary = {}   # ip -> {info.., "seen": float}
var _avatars: Dictionary = {} # peer id -> Node3D
var _authed: Dictionary = {}  # server: peer id -> true
var _pending_pw := ""

# ── Section 1: login protection ──
const AUTH_TIMEOUT := 8.0          # s: a connection that is not authenticated by then is dropped
const PW_MAX_FAILS := 3            # wrong passwords from one IP before it is locked out
const PW_LOCK_MS := 60000          # lock-out time (ms)
const MAX_CONN_PER_IP := 3         # connections one IP may hold at the same time
const MAX_FOUND_ROOMS := 16        # rooms kept in the discovery list (a flood of fake rooms can not grow it)
const DISC_MAX_BYTES := 1024       # a discovery packet bigger than this is ignored
const AVATAR_MAX_BYTES := 80000    # (same limit as PlayerProfile.texture_from_bytes)
const AVATAR_MIN_GAP_MS := 2000    # one peer may send a picture at most this often
var _auth_nonce: Dictionary = {}   # host: peer id -> one-time challenge sent to that connection
var _pw_fails: Dictionary = {}     # host: ip -> [wrong password count, last ms]
var _avatar_last: Dictionary = {}  # peer id -> ms of the last picture accepted from him
var _disc_last: Dictionary = {}    # "ip+kind" -> ms of the last discovery packet accepted

# ── Section 2: sabotage / cheating ──
# NOTE: the server RELAYS every guest->everybody RPC to the other guests (SceneMultiplayer.server_relay), BEFORE the host's own handler
# runs. So a check that only the host does protects the host only: every check below is written to work on EVERY device
# (the sender id is kept by the relay, and the bid of a piece carries its owner's peer id).
const BUILD_MAX_PER_PEER := 500    # pieces one guest may own (the shared limit is BUILD_MAX_PIECES)
const BUILD_HIT_CAP := 300.0       # BuildPiece.MAX_HIT: the most one hit counts before the material multiplier
const CAR_CLAIM_STALE_MS := 2500   # a driver who sent nothing for this long no longer "holds" his car
const CAR_TAKEOVER_RANGE := 60.0   # m: to start driving a car somebody parked you must be next to it
const CAR_STATE_IDLE := 0          # CarBase.S.IDLE
const NPC_HEAVY_DMG := 250.0       # a citizen hit above this is a "heavy" hit (explosion / car / sniper): limited separately
# weapon id -> [max damage of one hit, hits per second (sustained), burst]. (Max = head zone x the weapon's multiplier, + 5 %.)
const WEAPON_NET_LIMITS := {
	"pistol": [58.0, 12.0, 8.0],
	"uzi": [44.0, 24.0, 16.0],
	"m4": [58.0, 16.0, 10.0],
	"akm": [73.0, 14.0, 10.0],
	"shotgun": [32.0, 12.0, 16.0],
	"sniper": [150.0, 3.0, 3.0],
	"heli_gun": [150.0, 40.0, 60.0],
}
const WEAPON_NET_OTHER := [60.0, 12.0, 12.0]   # any other weapon id (fists ...)
var _car_claim: Dictionary = {}    # car path -> [peer, ms of his last packet, parked?]: who drives / parked it last

# ── Section 3: performance / bandwidth ──
var _anim_tx: Dictionary = {}      # me: animation state name -> [id, times taught, last teach ms]  (the light state packet sends the 1-byte id)
var _anim_rx: Dictionary = {}      # peer -> {id: name}  (what each peer taught me)
var _anim_last: Dictionary = {}    # peer -> his last animation state name (an unknown id keeps it)
var _later_q: Array = []           # [due ms, Callable]: effects that wait for the sender's drawn body (one queue instead of a SceneTreeTimer per shot)
var _cars_cache: Array = []
var _cars_cache_ms := -100000

# ── Section 4: stability ──
const BUILD_SNAP_BATCH := 100      # pieces per message when a late joiner gets the built world
const BUILD_SNAP_GAP := 0.15       # s between two of those messages (the other events on the channel are not stuck behind one huge message)
const REJOIN_RESTORE_MS := 60000   # a player who comes back with the same name within this time gets his team back
var _recent_left: Dictionary = {}  # host: player name -> [team, ms he left]
var _last_join: Dictionary = {}    # guest: ip / port / name / password hash of the room I joined last (rejoin_last)
var _my_name := "Player"
var _tok := str(randi())
var _pics: Dictionary = {}      # peer id -> Texture2D
var _sent_hash: int = 0
var _names: Dictionary = {}        # peer id -> اسم اللاعب (للشات وإعلانات الدخول)
var _teams: Dictionary = {}        # ماب الـFPS: peer id -> "red" / "blue" (الهوست هو المرجع، والباقين ياخذون نسخة)
var _rdy: Dictionary = {}          # ماب الـFPS: peer id -> true لو ضغط "مستعد" (لازم يكون له فريق)
var _dmg_acc: Dictionary = {}      # مسار عنصر في العالم -> مجموع الضرر عليه (يُرسل لمن يدخل متأخراً)
var _pending_dmg: Dictionary = {}  # ضرر مستلم قبل أن يكتمل تحميل الماب عند اللاعب الداخل
var _pending_age := 0.0
var _applying := false             # true أثناء تطبيق حالة قادمة من الشبكة (لا نعيد إرسالها)
var _last_sig: Array = []
var _idle_t := 0.0
var _car_idle_t := 0.0
var _heli_puppets: Dictionary = {}   # peer id -> HelicopterVehicle (puppet copy of the helicopter that player flies)
var _world_t := 0.0
var _targets: PackedStringArray = PackedStringArray()
var _force_state := false          # send my full state on the very next tick (someone just joined / I just joined)
var _late_ticks := 0               # for this many ticks every parked car / helicopter I own is re-sent (late joiners see them at once)
const GROUND_RAY_UP := 1.0
const GROUND_RAY_DOWN := 1.6
const GROUND_MAX_FIX := 0.6        # a puppet standing on the floor is moved to the floor only when it is this close to it


# ───────────── جولات ماب الـFPS (الهوست هو المرجع) ─────────────
## أول فريق يوصل FPS_WIN_SCORE جولات يفوز. الجولة تنتهي لما كل لاعبي فريق (اللي كانوا أحياء عند بدايتها) يموتون.
## fps = {"on", "red", "blue", "round", "phase": "off" / "waiting" / "playing" / "ended" / "over", "winner"}
const FPS_WIN_SCORE: int = 5
const FPS_ROUND_GAP: float = 6.0   # مدة المشهد السينمائي بين الجولات
const FPS_OVER_GAP: float = 10.0   # مدة شاشة نهاية المباراة قبل الرجوع لاختيار الفريق
const FPS_PRIZE: int = 900          # ريال لكل لاعب في الفريق الفائز
const FPS_START_DELAY: float = 1.2   # بعد ما الكل يرجع لمربعه، ننتظر لين توصل حالاتهم للهوست ثم تبدأ الجولة

var fps: Dictionary = {"on": false, "red": 0, "blue": 0, "round": 0, "phase": "off", "winner": ""}
var _fps_alive: Dictionary = {}   # peer id -> true (أحياء الجولة الحالية)
var _peer_dead: Dictionary = {}   # peer id -> آخر حالة موت وصلت (على الهوست)
var _fps_gap: float = 0.0
var _fps_wait: float = 0.0
var _fps_prev_phase: String = ""
var _fps_cine: Node = null
var _fps_end: Node = null
var _fps_paid: bool = false
var room_bots: Node = null      # مباراة الروم: روبوتات تكمّل الفرق (الهوست فقط، FpsBotMatch بوضع الروم) وإلا null
var room_bot_fill: int = 0      # الهوست يختار: 0 بدون روبوتات، 2/3/4 = نكمّل كل فريق لين هالعدد
var room_bot_level: int = 1     # مستوى روبوتات الروم (0 سهل، 1 متوسط، 2 صعب)
var _bot_teams: Dictionary = {}  # عند اللاعبين الباقين: id الروبوت (سالب) -> فريقه
var _bot_send_t: float = 0.0
var bot_match: Node = null     # مباراة ضد الروبوتات (world/maps/FpsBotMatch.gd) وإلا null
var _fps_locked: bool = false   # قفلت تحكم اللاعب أثناء المشهد
## القسم 4: عدّاد الاستعداد يديره الهوست فقط ويبثه (كل الأجهزة تعرض نفس الرقم)، والجولة الأولى ما تبدأ إلا لما كل اللاعبين يخلصون السينمائية.
const FPS_READY_SECONDS: float = 30.0   # مدة العدّاد لما الكل يضغط مستعد
const FPS_INTRO_TIMEOUT: float = 45.0   # أقصى انتظار لسينمائية الدخول (لاعب علّق ما يوقف الباقين)
const FPS_GO_DELAY: float = 1.5         # وقفة بعد ما يجهز الكل قبل ما تتحرك الروبوتات
var fps_cd_sec: int = -1                # الثواني المتبقية (-1 = العدّاد واقف)
var _fps_cd_left: float = FPS_READY_SECONDS
var _fps_intro_ok: Dictionary = {}      # peer id -> true: خلّص سينمائية الدخول (على الهوست)
var _fps_gate_open: bool = true
var _fps_gate_t: float = 0.0


var _last_attacker := 0
var _last_zone := ""
var _last_weapon := ""
var _last_hit_ms := 0
var _credit_ms: Dictionary = {}   # victim peer -> time of the last reward (no double pay)


# ───────────── أساس المزامنة (القسم 1) ─────────────
# AUTHORITY (who computes what; everybody else only displays the result):
#   - local player body / health / ragdoll / get-up ... the player's own device   -> send_fall(), _state heartbeat
#   - player-driven car (motion, crash detection) .... the driver's device        -> _car_state, send_vehicle_hit()
#   - citizens + traffic cars + their damage ......... the HOST                   -> host_npc_hurt(), _npc_snap, _traffic_snap
#   - damage to a player ............................. that player's device (victim), the attacker only REPORTS (_hit, _car_hit)
# Every event carries an id (sender, counter): _ev_fresh() drops a repeat, so one hit/fall/blood event is applied ONCE per device.
const FALL_NONE := 0        # standing / normal animation tree
const FALL_RAGDOLL := 1     # limp body (knocked down, not dead)
const FALL_GETUP_UP := 2    # getting up, lying on the back (face up)
const FALL_GETUP_DOWN := 3  # getting up, lying on the belly (face down)
var _ev_counter := 0
var _ev_seen: Dictionary = {}   # "peer:id" -> time (ms)
var _my_fall := FALL_NONE
var _cvh_rate: Dictionary = {}  # victim-side rate limit for car hits: peer -> last ms


const REACT_ZONES: Array[String] = ["head", "chest", "abdomen", "arm", "leg", "stumble"]


# ───────────── البناء: كل قطعة تُبنى / تتضرر / تُهدم / تُرقّى تصل لكل اللاعبين ─────────────
## كل قطعة لها رقم ثابت bid = "<peer>_<عداد>" (meta "bid"). الحالة الكاملة تُحفظ عند الجميع في _build_db فيرسلها الخادم لمن يدخل متأخراً.
## الضرر يُرسل كقيمة صحة مطلقة (hp) ولا ينزل إلا للأسفل: نفس الانفجار لو وصل من جهازين يُحسب مرة واحدة.
## الفلوس لا تُرسل: من بنى هو من دفع، ومن هدم هو من استرجع.
const BUILD_MAX_PIECES := 1500
var _build_nodes: Dictionary = {}    # bid -> piece node
var _build_db: Dictionary = {}       # bid -> {c, m, p, r, h, $}
var _pending_build: Dictionary = {}  # bid -> record: arrived before my map / player exists
var _build_seq := 0
var _pending_net_t := 0.0


# ───────────── التعدين: القبعة والمعول وعروق الخام ─────────────
var _gear_resend := false
var _vein_db: Dictionary = {}        # "cave:index" -> [hp, msec when it changed]
var _pending_veins: Dictionary = {}  # "cave:index" -> [hp, age msec]: arrived before the cave existed here


# ───────────── الدرون FPV: الباقون يشوفون درونك وهو يطير ─────────────
var _drone_puppets: Dictionary = {}   # peer id -> DronePuppet
var _drone_sent := false              # I told the others that my drone exists
var _drone_tick := 0
var _drone_last_pos := Vector3.INF
var _drone_last_q := Quaternion.IDENTITY


# ───────────── ساعة موحدة من الهوست ─────────────
var _clk_t := 0.0
var _clk_best := INF     # shortest round trip seen (the most exact measurement)


# ───────────── أصوات اللاعبين الآخرين + ليزر القناص ─────────────

const SFX_ALLOWED: Array[String] = ["dry", "bolt", "mag_out", "mag_in", "rocket_in", "equip", "zoom"]
var _laser_dots: Dictionary = {}   # peer id -> [dot node, last update ms]


# ───────────── RivalStreet S6: ONE shared world (host = authority) ─────────────
# The host runs the citizens' AI / HP / death and the traffic; guests only show them (puppets) and send their hits to the host.
# Every damage / death / spawn is therefore decided exactly once, and everybody sees the same result.

const NPC_HIT_MAX_DMG := 1000.0
const NPC_HIT_RANGE := 600.0       # a hit from farther than this from the shooter's avatar is refused
const NPC_HIT_RATE := 40           # hits per second one guest may send
var _hit_rate: Dictionary = {}     # peer -> [window start ms, count]


# ───────────── دهس المشاة (القسم 2) ─────────────
const CAR_HIT_RANGE := 9.0
var _carhit_rate: Dictionary = {}   # peer -> last ms
