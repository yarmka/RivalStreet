extends Container
## Settings row (reference .row): label column first, controls after it.
## One line while everything fits; otherwise (or when force_wrap is set on small screens) the controls drop under the label.

var gap: float = 16.0
var force_wrap: bool = false
var wrapped: bool = false


func _init() -> void:
	sort_children.connect(_on_sort)


func _items() -> Array[Control]:
	var out: Array[Control] = []
	for c in get_children():
		if c is Control and (c as Control).visible:
			out.append(c as Control)
	return out


func _pref_w(c: Control) -> float:
	var m: float = c.get_combined_minimum_size().x
	if c is FlowContainer:
		var sum: float = 0.0
		var n: int = 0
		for k in c.get_children():
			if k is Control and (k as Control).visible:
				sum += (k as Control).get_combined_minimum_size().x
				n += 1
		var sep: float = float((c as FlowContainer).get_theme_constant("h_separation"))
		return maxf(m, sum + sep * float(maxi(n - 1, 0)))
	return m


func _get_minimum_size() -> Vector2:
	var items: Array[Control] = _items()
	if items.is_empty():
		return Vector2.ZERO
	var cm: Vector2 = items[0].get_combined_minimum_size()
	var rest_h: float = 0.0
	var rest_w: float = 0.0
	for i in range(1, items.size()):
		var m: Vector2 = items[i].get_combined_minimum_size()
		rest_h = maxf(rest_h, m.y)
		rest_w = maxf(rest_w, m.x)
	var h: float = cm.y + gap * 0.5 + rest_h if wrapped and items.size() > 1 else maxf(cm.y, rest_h)
	return Vector2(maxf(cm.x, rest_w), h)


func _on_sort() -> void:
	var items: Array[Control] = _items()
	if items.is_empty():
		return
	var w: float = size.x
	var need: float = 0.0
	for i in range(items.size()):
		need += _pref_w(items[i])
	need += gap * float(items.size() - 1)
	var want: bool = items.size() > 1 and (force_wrap or need > w + 0.5)
	if want != wrapped:
		wrapped = want
		update_minimum_size()
	var rtl: bool = is_layout_rtl()
	if not wrapped or items.size() == 1:
		_line(items, 0.0, size.y, w, rtl)
	else:
		var col: Control = items[0]
		var ch: float = col.get_combined_minimum_size().y
		var first: Array[Control] = [col]
		_line(first, 0.0, ch, w, rtl)
		var rest: Array[Control] = []
		for i in range(1, items.size()):
			rest.append(items[i])
		var y: float = ch + gap * 0.5
		_line(rest, y, maxf(size.y - y, 0.0), w, rtl)


## HBox-like line: min widths, the extra width shared by the EXPAND children (stretch ratio), vertical flags respected.
func _line(items: Array[Control], y0: float, h: float, w: float, rtl: bool) -> void:
	var total: float = gap * float(maxi(items.size() - 1, 0))
	var stretch: float = 0.0
	for c in items:
		total += c.get_combined_minimum_size().x
		if c.size_flags_horizontal & Control.SIZE_EXPAND:
			stretch += c.size_flags_stretch_ratio
	var extra: float = maxf(w - total, 0.0)
	var x: float = 0.0
	for c in items:
		var m: Vector2 = c.get_combined_minimum_size()
		var cw: float = m.x
		if stretch > 0.0 and (c.size_flags_horizontal & Control.SIZE_EXPAND):
			cw += extra * c.size_flags_stretch_ratio / stretch
		cw = minf(cw, maxf(w - x, 0.0)) if x + cw > w else cw
		var vf: int = c.size_flags_vertical
		var ch: float = m.y
		var cy: float = y0
		if vf & Control.SIZE_FILL:
			ch = maxf(m.y, h)
		elif vf == Control.SIZE_SHRINK_CENTER:
			cy = y0 + (h - ch) * 0.5
		elif vf == Control.SIZE_SHRINK_END:
			cy = y0 + h - ch
		var px: float = (w - x - cw) if rtl else x
		fit_child_in_rect(c, Rect2(px, cy, cw, ch))
		x += cw + gap
