extends RefCounted
## RivalStreet S5: per-citizen personality for the panic reaction, so nobody reacts the same way.
## Keys: style, delay (s before reacting), hear (hearing radius multiplier), speed (run speed multiplier), stamina (s of full-speed running),
## calm (s of the gradual slow-down at the end), scream (scream chance), look (turns toward the sound before running).

enum Style { PANIC, HESITANT, FROZEN, SPRINTER }


static func make(rng: RandomNumberGenerator) -> Dictionary:
	var r: float = rng.randf()
	var p: Dictionary = {
		"style": Style.PANIC, "delay": rng.randf_range(0.05, 0.25), "speed": rng.randf_range(1.0, 1.08),
		"stamina": rng.randf_range(40.0, 60.0), "scream": 0.9, "look": false,
	}
	if r >= 0.35 and r < 0.6:
		p["style"] = Style.HESITANT
		p["delay"] = rng.randf_range(0.5, 1.0)
		p["speed"] = rng.randf_range(0.95, 1.03)
		p["stamina"] = rng.randf_range(30.0, 45.0)
		p["scream"] = 0.5
		p["look"] = true
	elif r >= 0.6 and r < 0.8:
		p["style"] = Style.FROZEN
		p["delay"] = rng.randf_range(1.0, 1.6)
		p["speed"] = rng.randf_range(1.0, 1.05)
		p["stamina"] = rng.randf_range(30.0, 50.0)
		p["scream"] = 0.25
		p["look"] = true
	elif r >= 0.8:
		p["style"] = Style.SPRINTER
		p["delay"] = rng.randf_range(0.1, 0.3)
		p["speed"] = rng.randf_range(1.12, 1.2)
		p["stamina"] = rng.randf_range(18.0, 26.0)
		p["scream"] = 0.6
	p["hear"] = rng.randf_range(0.8, 1.2)
	p["calm"] = rng.randf_range(3.0, 6.0)
	return p
