extends RefCounted
class_name GripFitData
## Grip fits computed offline by tools/anim_test (palm on the mesh, fingertips touching, thumb resting, palm facing the surface).
## key = weapon id + "|m" (main skeleton) / "|s" (SWAT pass). Regenerate: run AnimTest steps grip_* and paste the GRIPFITJSON lines (tools/anim_test/bake_grips.py).
const DATA := {
 "pistol|m": {
  "curl": {
   "L": [
    [
     -0.944,
     -1.277,
     -0.944
    ],
    [
     -0.17,
     -0.23,
     -0.17
    ],
    [
     -0.884,
     -1.196,
     -0.884
    ],
    [
     -0.944,
     -1.277,
     -0.944
    ]
   ],
   "R": [
    [
     0.298,
     0.403,
     0.298
    ],
    [
     0.238,
     0.322,
     0.238
    ],
    [
     0.893,
     1.208,
     0.893
    ],
    [
     0.893,
     1.208,
     0.893
    ]
   ]
  },
  "off": {
   "L": [
    0.0012,
    0.0022,
    0.0328
   ],
   "R": [
    0.006,
    -0.0092,
    -0.0039
   ]
  },
  "rot": {
   "L": [
    -0.2236,
    0.1794,
    0.437,
    0.8525
   ],
   "R": [
    0.0,
    0.0,
    0.0,
    1.0
   ]
  },
  "thumb": {
   "L": [
    0.0082,
    0.0527,
    0.2074
   ],
   "R": [
    0.0175,
    0.06,
    0.1888
   ]
  }
 },
 "m4|m": {
  "curl": {
   "L": [
    [
     -0.476,
     -0.644,
     -0.476
    ],
    [
     -0.714,
     -0.966,
     -0.714
    ],
    [
     -0.833,
     -1.127,
     -0.833
    ],
    [
     -0.893,
     -1.208,
     -0.893
    ]
   ],
   "R": [
    [
     0.944,
     1.277,
     0.944
    ],
    [
     0.944,
     1.277,
     0.944
    ],
    [
     0.944,
     1.277,
     0.944
    ],
    [
     0.944,
     1.277,
     0.944
    ]
   ]
  },
  "off": {
   "L": [
    0.0,
    0.0118,
    -0.0003
   ],
   "R": [
    0.0099,
    -0.0091,
    -0.0007
   ]
  },
  "rot": {
   "L": [
    0.0,
    0.0,
    0.0,
    1.0
   ],
   "R": [
    0.0362,
    0.061,
    -0.2912,
    0.954
   ]
  },
  "thumb": {
   "L": [
    -0.0265,
    1.4539,
    0.3638
   ],
   "R": [
    -0.0459,
    1.3545,
    0.0556
   ]
  }
 },
 "akm|m": {
  "curl": {
   "L": [
    [
     -0.774,
     -1.047,
     -0.774
    ],
    [
     -0.774,
     -1.047,
     -0.774
    ],
    [
     -0.893,
     -1.208,
     -0.893
    ],
    [
     -0.893,
     -1.208,
     -0.893
    ]
   ],
   "R": [
    [
     0.825,
     1.116,
     0.825
    ],
    [
     0.646,
     0.874,
     0.646
    ],
    [
     0.587,
     0.794,
     0.587
    ],
    [
     0.944,
     1.277,
     0.944
    ]
   ]
  },
  "off": {
   "L": [
    0.0282,
    -0.0037,
    -0.0237
   ],
   "R": [
    0.0489,
    0.0281,
    0.0809
   ]
  },
  "rot": {
   "L": [
    0.0,
    0.0,
    0.0,
    1.0
   ],
   "R": [
    0.0242,
    -0.3992,
    0.3365,
    0.8525
   ]
  },
  "thumb": {
   "L": [
    0.0073,
    0.0406,
    0.5379
   ],
   "R": [
    -0.0089,
    -0.0686,
    0.4356
   ]
  }
 },
 "uzi|m": {
  "curl": {
   "L": [
    [
     -0.714,
     -0.966,
     -0.714
    ],
    [
     -0.774,
     -1.047,
     -0.774
    ],
    [
     -0.833,
     -1.127,
     -0.833
    ],
    [
     -0.893,
     -1.208,
     -0.893
    ]
   ],
   "R": [
    [
     0.893,
     1.208,
     0.893
    ],
    [
     0.893,
     1.208,
     0.893
    ],
    [
     0.893,
     1.208,
     0.893
    ],
    [
     0.893,
     1.208,
     0.893
    ]
   ]
  },
  "off": {
   "L": [
    0.0563,
    0.0026,
    -0.0637
   ],
   "R": [
    0.0083,
    0.0118,
    -0.0891
   ]
  },
  "rot": {
   "L": [
    0.0,
    0.0,
    0.0,
    1.0
   ],
   "R": [
    0.0,
    0.0,
    0.0,
    1.0
   ]
  },
  "thumb": {
   "L": [
    0.014,
    0.0304,
    0.3769
   ],
   "R": [
    0.0077,
    -0.0625,
    0.2216
   ]
  }
 },
 "shotgun|m": {
  "curl": {
   "L": [
    [
     -0.646,
     -0.874,
     -0.646
    ],
    [
     -0.706,
     -0.955,
     -0.706
    ],
    [
     -0.944,
     -1.277,
     -0.944
    ],
    [
     -0.944,
     -1.277,
     -0.944
    ]
   ],
   "R": [
    [
     0.587,
     0.794,
     0.587
    ],
    [
     0.408,
     0.552,
     0.408
    ],
    [
     0.944,
     1.277,
     0.944
    ],
    [
     0.944,
     1.277,
     0.944
    ]
   ]
  },
  "off": {
   "L": [
    -0.0316,
    -0.0231,
    -0.0065
   ],
   "R": [
    0.0132,
    0.0245,
    0.0072
   ]
  },
  "rot": {
   "L": [
    0.1024,
    -0.0364,
    -0.5113,
    0.8525
   ],
   "R": [
    -0.0639,
    -0.1132,
    0.4997,
    0.8564
   ]
  },
  "thumb": {
   "L": [
    0.019,
    -0.0059,
    0.6128
   ],
   "R": [
    -0.0154,
    -0.0326,
    0.4504
   ]
  }
 },
 "rpg|m": {
  "curl": {
   "L": [
    [
     -0.825,
     -1.116,
     -0.825
    ],
    [
     -0.825,
     -1.116,
     -0.825
    ],
    [
     -0.944,
     -1.277,
     -0.944
    ],
    [
     -0.944,
     -1.277,
     -0.944
    ]
   ],
   "R": [
    [
     0.884,
     1.196,
     0.884
    ],
    [
     0.468,
     0.632,
     0.468
    ],
    [
     0.468,
     0.632,
     0.468
    ],
    [
     0.408,
     0.552,
     0.408
    ]
   ]
  },
  "off": {
   "L": [
    -0.0061,
    0.0098,
    0.0073
   ],
   "R": [
    0.0091,
    0.0125,
    0.0071
   ]
  },
  "rot": {
   "L": [
    -0.008,
    0.1419,
    0.4736,
    0.8692
   ],
   "R": [
    -0.0796,
    -0.1916,
    0.4407,
    0.8733
   ]
  },
  "thumb": {
   "L": [
    -0.0048,
    0.0693,
    0.1792
   ],
   "R": [
    -0.0163,
    0.084,
    0.099
   ]
  }
 }
}


## بصمات مخبوزة تلقائياً من المحرر (أسلحة ما لها بيانات في DATA). تُقرأ من res:// ثم user://.
const EXTRA_RES := "res://weapons/grip_fits_extra.json"
const EXTRA_USER := "user://grip_fits_extra.json"
static var _extra: Dictionary = {}
static var _extra_loaded := false


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var j: Variant = JSON.parse_string(f.get_as_text())
	return j if j is Dictionary else {}


static func _load_extra() -> void:
	if _extra_loaded:
		return
	_extra_loaded = true
	_extra = _read_json(EXTRA_RES)
	_extra.merge(_read_json(EXTRA_USER), true)


static func has_fit(key: String) -> bool:
	_load_extra()
	return DATA.has(key) or _extra.has(key)


static func get_fit(key: String) -> Dictionary:
	_load_extra()
	return DATA[key] if DATA.has(key) else _extra[key]


## يحفظ بصمة جديدة: في res:// لو من المحرر (تنشحن مع اللعبة)، وفي user:// دائماً.
static func save_fit(key: String, encoded: Dictionary) -> void:
	_load_extra()
	_extra[key] = encoded
	var txt := JSON.stringify(_extra)
	var paths: Array = [EXTRA_USER]
	if Engine.is_editor_hint() or (OS.has_feature("editor") and not OS.has_feature("template")):
		paths.append(EXTRA_RES)
	for pth in paths:
		var f := FileAccess.open(String(pth), FileAccess.WRITE)
		if f != null:
			f.store_string(txt)
			f.close()


static func _v(a) -> Vector3:
	return Vector3(a[0], a[1], a[2]) if a != null else Vector3.INF


static func decode(d: Dictionary) -> Dictionary:
	var out := {"off": {}, "curl": {}, "thumb": {}, "rot": {}}
	for s in ["R", "L"]:
		out["off"][s] = _v(d["off"][s])
		out["curl"][s] = d["curl"][s]
		out["thumb"][s] = _v(d["thumb"][s])
		var q = d["rot"][s]
		out["rot"][s] = Quaternion(q[0], q[1], q[2], q[3])
	return out


static func encode(c: Dictionary) -> Dictionary:
	var out := {"off": {}, "curl": {}, "thumb": {}, "rot": {}}
	for s in ["R", "L"]:
		var o: Vector3 = c["off"][s]
		out["off"][s] = [snappedf(o.x, 0.0001), snappedf(o.y, 0.0001), snappedf(o.z, 0.0001)]
		var cl := []
		for f in (c["curl"][s] as Array):
			cl.append([snappedf(f[0], 0.001), snappedf(f[1], 0.001), snappedf(f[2], 0.001)])
		out["curl"][s] = cl
		var t: Vector3 = c["thumb"][s]
		out["thumb"][s] = [snappedf(t.x, 0.0001), snappedf(t.y, 0.0001), snappedf(t.z, 0.0001)] if t.is_finite() else null
		var q: Quaternion = c["rot"][s]
		out["rot"][s] = [snappedf(q.x, 0.0001), snappedf(q.y, 0.0001), snappedf(q.z, 0.0001), snappedf(q.w, 0.0001)]
	return out
