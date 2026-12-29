class_name GuardCaps
extends RefCounted
## State shared between CrashGuard (boot/CrashGuard.gd) and GameSettings (ui/GameSettings.gd).
## It is a separate tiny script with NO dependencies so the two never preload each other (no cyclic reference).
##
## GameSettings never writes the caps into the saved settings: it asks GS.eff(key) = GuardCaps.limit(key, saved value) for the value it APPLIES.
## So the player's choice stays exactly as saved, and when the phone calms down the picture goes back to it.

## Emergency caps by pressure level (memory low / phone slow / crash-loop). key -> limit.
## A number is a ceiling (applied = min(setting, cap)); a bool cap of false switches the option off.
static var caps: Dictionary = {}
## Limits used while a big settings raise is applied step by step (same meaning as caps).
static var ramp: Dictionary = {}
## Current pressure level: 0 = none, 1 = careful, 2 = heavy, 3 = last resort.
static var level: int = 0
## false = the player turned "crash protection" off in the settings: nothing is limited.
static var enabled: bool = true
## CrashGuard fills these in. GameSettings.apply_graphics calls them (before = plan the ramp, after = remember what was applied).
static var before_apply: Callable = Callable()
static var after_apply: Callable = Callable()


## The value to apply for a setting: the saved value, lowered by the emergency caps and the ramp limit.
static func limit(key: String, v: Variant) -> Variant:
	if not enabled:
		return v
	var out: Variant = v
	if caps.has(key):
		out = _clamp(out, caps[key])
	if ramp.has(key):
		out = _clamp(out, ramp[key])
	return out


## Same as limit() but only with the emergency caps (what the player wants, not counting the step-by-step ramp).
static func limit_caps_only(key: String, v: Variant) -> Variant:
	if not enabled:
		return v
	if caps.has(key):
		return _clamp(v, caps[key])
	return v


static func _clamp(v: Variant, c: Variant) -> Variant:
	match typeof(v):
		TYPE_BOOL:
			return bool(v) and bool(c)
		TYPE_INT:
			return mini(int(v), int(c))
		TYPE_FLOAT:
			return minf(float(v), float(c))
	return v
