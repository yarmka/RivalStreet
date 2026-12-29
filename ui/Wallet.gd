extends RefCounted
## Money system. Static, saved on THIS device in user://wallet.cfg. Use through:  const Wallet = preload("res://ui/Wallet.gd")
##   Wallet.balance() / Wallet.add(n, tag) / Wallet.spend(n) -> bool / Wallet.lose(n) -> int (never goes below 0)
## The money belongs to the person (his device), not to a room or a map: it is never reset and never shared when he joins / leaves a
## multiplayer room. Every kill reward is paid into the local wallet only (LanNet / NpcReward call Wallet.add on the killer's own device).
## A brand-new player always starts with 0.
## The currency sign is the Saudi riyal logo (res://ui/icons/riyal.png, a white shape on transparent: it is tinted in code, green by default).
## Draw it with Wallet.draw_icon(canvas_item, pos, height, color) or put it in a Control with Wallet.make_icon(height, color).
## Listeners (HUD, shop app): Wallet.listeners.append(callable(delta: int, tag: String)); remove it when the node dies.
## Tags: "kill" / "headshot" / "npc" = reward, "spend" = purchase, "death" = death penalty, "refund" = money given back (no popup).
## Edit the numbers below to change the economy.

const PP = preload("res://ui/PlayerProfile.gd")

const SAVE := "user://wallet.cfg"
const SAVE_VERSION := 2           # (only written in the file; nothing is ever reset because of it)
const START_MONEY := 0            # money of a new player
const DEATH_PENALTY := 40         # lost automatically every time the local player dies (the balance never goes below 0)
const KILL_REWARD := 50           # for killing a player
const HEADSHOT_REWARD := 80       # for a headshot kill of a player
const NPC_KILL_REWARD := 10       # for killing a citizen / the NPC driver of a traffic car
const NPC_HEADSHOT_REWARD := 20   # for a headshot kill of a citizen
const CURRENCY := "﷼"             # only a fallback when the logo file is missing
const ICON_PATH := "res://ui/icons/riyal.png"
const GREEN := Color(0.30, 0.88, 0.42)   # colour of the money everywhere (HUD, phone, prices)

const UNLIMITED := 999999999      # what the player named "yarm" (PP.DEV_NAME) always has; his real saved money is never touched

static var money := -1
static var listeners: Array[Callable] = []
static var _icon: Texture2D
static var _icon_checked := false


static func balance() -> int:
	if PP.is_dev():
		return UNLIMITED
	if money < 0:
		var cf := ConfigFile.new()
		if cf.load(SAVE) == OK:
			money = maxi(0, int(cf.get_value("wallet", "money", START_MONEY)))   # the saved amount is ALWAYS kept (single player and multiplayer)
		else:
			money = START_MONEY   # only a brand-new player (no save file yet) starts with 0
			_save()
	return money


static func add(n: int, tag: String = "") -> void:
	if n <= 0 or false or PP.is_dev():
		return
	money = balance() + n
	_changed(n, tag)


## جائزة نهاية مباراة الـFPS: تُدفع حتى لو نظام الفلوس معطّل داخل الماب (add() يتجاهل FpsMode).
static func add_prize(n: int, tag: String = "fps_win") -> void:
	if n <= 0 or PP.is_dev():
		return
	money = balance() + n
	_changed(n, tag)


static func spend(n: int) -> bool:
	if n < 0:
		return false
	if PP.is_dev():
		return true   # unlimited: pays nothing
	if balance() < n:
		return false
	money = balance() - n
	_changed(-n, "spend")
	return true


## Takes up to n from the balance (a penalty, not a purchase): never goes below 0. Returns what was really taken.
static func lose(n: int, tag: String = "death") -> int:
	if n <= 0 or false or PP.is_dev():
		return 0
	var took: int = mini(n, balance())
	if took <= 0:
		return 0
	money = balance() - took
	_changed(-took, tag)
	return took


static func fmt(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out


# ───────────── currency logo ─────────────

## The logo texture (null if the file is not in the project yet).
static func icon() -> Texture2D:
	if not _icon_checked:
		_icon_checked = true
		if ResourceLoader.exists(ICON_PATH):
			_icon = ResourceTrace.load_res(ICON_PATH) as Texture2D
	return _icon


## Width of the logo when it is drawn `h` tall.
static func icon_width(h: float) -> float:
	var t := icon()
	if t == null:
		return h * 0.8
	var s := t.get_size()
	return h * s.x / maxf(s.y, 1.0)


## Draws the logo with its top-left corner at `pos`, `h` pixels tall, tinted `col`. Returns its width (the next thing goes after it).
## Without the logo file it draws the old "﷼" letter instead, so nothing is ever blank.
static func draw_icon(ci: CanvasItem, pos: Vector2, h: float, col: Color = GREEN) -> float:
	var t := icon()
	if t != null:
		var w := icon_width(h)
		ci.draw_texture_rect(t, Rect2(pos, Vector2(w, h)), false, col)
		return w
	var font: Font = ThemeDB.fallback_font
	ci.draw_string(font, pos + Vector2(0.0, h * 0.85), CURRENCY, HORIZONTAL_ALIGNMENT_LEFT, -1, int(h), col)
	return h * 0.8


## A Control that shows the logo (`h` pixels tall, tinted `col`) for containers / buttons.
static func make_icon(h: float, col: Color = GREEN) -> Control:
	var t := icon()
	if t != null:
		var r := TextureRect.new()
		r.texture = t
		r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		r.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		r.custom_minimum_size = Vector2(icon_width(h), h)
		r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		r.modulate = col
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return r
	var l := Label.new()
	l.text = CURRENCY
	l.add_theme_font_size_override("font_size", int(h))
	l.add_theme_color_override("font_color", col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## "<text> <logo>" in one row. Put it inside a Button (anchors full rect, centred) to show a price on a button.
static func price_row(text: String, px: int, text_col: Color = GREEN, icon_col: Color = GREEN) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", maxi(3, int(px * 0.28)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", text_col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	row.add_child(make_icon(float(px) * 0.95, icon_col))
	return row


# ───────────── saving ─────────────

static func _save() -> void:
	var cf := ConfigFile.new()
	cf.set_value("wallet", "version", SAVE_VERSION)
	cf.set_value("wallet", "money", money)
	cf.save(SAVE)


static func _changed(delta: int, tag: String) -> void:
	_save()
	var keep: Array[Callable] = []
	for c in listeners:
		if c.is_valid():
			keep.append(c)
			c.call(delta, tag)
	listeners = keep
