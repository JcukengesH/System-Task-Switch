extends TerminalScreen
# Магазин улучшений «SYSTEM UPDATE» (прогресс v2, этап 3). Каталог товаров —
# Levels.SHOP: имя, описание, потолок уровня, цены. Покупки валидирует и
# применяет main.gd через buy_handler (ключ = item key из каталога); после
# покупки main присылает свежий снапшот в apply_meta().
# Две колонки (backup/bytes | err/chain), карточки из трёх строк
# (что + почём + эффект), навигация/hover как в прежней версии экрана.

signal back_requested
signal debug_free_requested

var buy_handler: Callable
var _meta: Dictionary = {}
# Дебаг-режим (F2, debug-сборки): карточки доступны всегда, покупка = цикл
# уровня +1 с перекатом в 0, без байтов. Значение передаёт main.gd через ScreenRouter.
var debug_free: bool = false

var _selected: int = 0
var _options: Array = []          # навигационный порядок: товары (порядок Levels.SHOP), НАЗАД
var _item_labels: Array = []      # заголовки карточек (по ним идёт rect-навигация)
var _status_labels: Array = []    # вторые строки карточек (цена/статус)
var _desc_labels: Array = []      # третьи строки карточек (эффект товара)
var _locked: bool = false

# Разрез колонок: первые LEFT_COUNT товаров — левая, остальные — правая.
# Значение — из каталога (Levels.SHOP_LEFT_COUNT), чтобы порядок товаров и
# раскладка не разъехались при правке SHOP.
const LEFT_COUNT := Levels.SHOP_LEFT_COUNT

const COL_BG := Color(0.55, 0.55, 0.55)
const SEL_ON := Color(1.0, 0.85, 0.2)
const SEL_OFF := Color(1.0, 0.4, 0.4)
const DIM := Color(0.5, 0.5, 0.5)
const GOOD := Color(0.45, 1.0, 0.45)
const LOW := Color(1.0, 0.6, 0.3)


# NOTE: не set_meta — имя занято Object.set_meta(StringName, Variant) в Godot.
func apply_meta(m: Dictionary) -> void:
	_meta = m.duplicate(true)
	if is_inside_tree():
		_rebuild()


func _ready() -> void:
	super._ready()
	_rebuild()


func _bytes() -> int:
	return int(_meta.get("bytes", 0))


# Уровень покупки товара из снапшота (0 = не куплено).
func _lvl(key: String) -> int:
	var raw: Variant = _meta.get("purchases", {})
	if not (raw is Dictionary):
		return 0
	return int((raw as Dictionary).get(key, 0))


# Истина только для отладочных сборок: в релизе флаг main.gd не ставится,
# но и экран не должен реагировать на чужое значение переменной.
func _debug_on() -> bool:
	return debug_free and OS.is_debug_build()


# Карточка: name — заголовок, status — вторая строка (цена/статус),
# desc — третья (эффект); enabled участвует в подсветке и в праве покупки;
# price красит статус (хватает/мало байтов).
func _card(name: String, status: String, enabled: bool, value: String,
		owned: bool = false, price: int = -1, desc: String = "") -> Dictionary:
	return {"name": name, "status": status, "enabled": enabled,
		"value": value, "owned": owned, "price": price, "desc": desc}


func _shop_cards() -> Array:
	var cards: Array = []
	# Порядок = Levels.SHOP; value = машинный ключ для buy_handler/debug_cycle.
	for item: Dictionary in Levels.SHOP:
		var key: String = String(item.get("key", ""))
		var name: String = String(item.get("name", key)).to_upper()
		var desc: String = String(item.get("desc", ""))
		var max_lvl: int = int(item.get("max_level", 0))
		var lvl: int = _lvl(key)
		if lvl >= max_lvl:
			cards.append(_card("%s  УР.%d/%d" % [name, lvl, max_lvl],
				"МАКСИМУМ", false, key, true, -1, desc))
			continue
		var prices: Variant = item.get("prices", null)
		if not (prices is Array) or lvl >= (prices as Array).size():
			# Конфиг каталога сломан (цена вне диапазона уровня) — товар не
			# продаётся, но витрина не падает.
			cards.append(_card("%s  УР.%d/%d" % [name, lvl, max_lvl],
				"НЕТ ЦЕНЫ", false, "", false, -1, desc))
			continue
		var price: int = int(prices[lvl])
		cards.append(_card("%s  УР.%d/%d" % [name, lvl, max_lvl],
			"ЦЕНА: %d B" % price, true, key, false, price, desc))
	return cards


func _rebuild() -> void:
	var prev_selected := _selected
	clear_all()
	add_line("AWARD SYSTEMS   /   MAINTENANCE", Color(0.55, 0.62, 0.59), 15)
	add_line("SHOP MODULE: ACTIVE                         BYTES: %d" % _bytes(), GOOD, 18)
	add_line("", Color.WHITE, 6)
	add_line("  +============================================================+", Color(0.7, 0.78, 0.72), 20)
	add_line("  |                      SYSTEM UPDATE                        |", Color(1.0, 0.85, 0.2), 20)
	add_line("  +============================================================+", Color(0.7, 0.78, 0.72), 20)
	add_line(_cleared_line(), Color(0.6, 0.7, 0.63), 15)
	add_line("", Color.WHITE, 6)

	# Две колонки: [backup/bytes] | [err/chain]. Навигация линейная:
	# левая колонка сверху вниз, затем правая, затем НАЗАД.
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 56)
	columns.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vbox.add_child(columns)

	var cards := _shop_cards()
	if _debug_on():
		# Порядок карточек = Levels.SHOP (см. _shop_cards): все кликабельны,
		# value проставляется принудительно, статус описывает цикл F2.
		for i in cards.size():
			var c: Dictionary = cards[i]
			c["enabled"] = true
			c["value"] = String(Levels.SHOP[i].get("key", ""))
			c["status"] = "ЦИКЛ УРОВНЯ +1 -> 0 (бесплатно)"
	var back := _card("НАЗАД", "В ГЛАВНОЕ МЕНЮ", false, "back")
	_options = cards + [back]

	_item_labels.clear()
	_status_labels.clear()
	_desc_labels.clear()
	var left := _build_column(columns, "BACKUP / BYTES", 32)
	var right := _build_column(columns, "ERRORS / CHAIN", 32)
	for i in cards.size():
		_add_card(left if i < LEFT_COUNT else right, cards[i])
	_add_card(right, back)

	add_line("", Color.WHITE, 8)
	if OS.is_debug_build():
		add_line("  [F2] DEBUG FREE: %s — без байтов, в обход правил покупок" %
			("ВКЛ" if debug_free else "ВЫКЛ"),
			SEL_ON if debug_free else Color(0.6, 0.6, 0.6), 16)
	add_line("  [W/S] NAV   [ENTER] BUY   [MOUSE] CLICK   [ESC] BACK",
		Color(0.6, 0.6, 0.6), 16)

	_selected = clampi(prev_selected, 0, _options.size() - 1)
	_update_selection()


# Строка пройденных уровней (L1–L4, без Boot): галочка/прочерк по
# levels_cleared из снапшота.
func _cleared_line() -> String:
	var raw: Variant = _meta.get("levels_cleared", [])
	var cleared: Array = raw if raw is Array else []
	var parts := PackedStringArray()
	for i in range(Levels.FIRST_PLAYABLE, Levels.LEVELS.size()):
		var done: bool = i < cleared.size() and bool(cleared[i])
		parts.append("L%d %s" % [i, "✓" if done else "—"])
	return "  УРОВНИ: " + "".join(parts)


func _build_column(parent: Control, title: String, width: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(box)
	var rule := "+" + "-".repeat(width - 2) + "+"
	box.add_child(_col_label("  " + rule, COL_BG, 18))
	box.add_child(_col_label("  |" + (" " + title).rpad(width - 2, " ") + "|",
		Color(1.0, 0.9, 0.4), 18))
	box.add_child(_col_label("  " + rule, COL_BG, 18))
	box.add_child(_col_label("", Color.WHITE, 8))
	return box


func _add_card(box: VBoxContainer, card: Dictionary) -> void:
	_item_labels.append(_col_label("", Color.WHITE, 20))
	_status_labels.append(_col_label("", Color.WHITE, 17))
	_desc_labels.append(_col_label(String(card.get("desc", "")), DIM, 14))
	box.add_child(_item_labels[_item_labels.size() - 1])
	box.add_child(_status_labels[_status_labels.size() - 1])
	box.add_child(_desc_labels[_desc_labels.size() - 1])
	box.add_child(_col_label("", Color.WHITE, 6))


func _col_label(text: String, color: Color, font_size: int) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_font_size_override("font_size", font_size)
	if _font:
		lbl.add_theme_font_override("font", _font)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return lbl


func _update_selection() -> void:
	for i in _options.size():
		var card: Dictionary = _options[i]
		var lbl: Label = _item_labels[i]
		var stat: Label = _status_labels[i]
		if not is_instance_valid(lbl) or not is_instance_valid(stat):
			continue
		var sel: bool = i == _selected
		var enabled: bool = card.get("enabled", false)
		lbl.text = ">> " + str(card["name"]) if sel else "   " + str(card["name"])
		if sel:
			var is_back: bool = str(card.get("value", "")) == "back"
			lbl.add_theme_color_override("font_color",
				SEL_ON if (enabled or is_back) else SEL_OFF)
		elif enabled:
			lbl.add_theme_color_override("font_color", Color.WHITE)
		else:
			lbl.add_theme_color_override("font_color", DIM)
		stat.text = "   " + str(card["status"])
		var price: int = int(card.get("price", -1))
		if card.get("owned", false):
			stat.add_theme_color_override("font_color", GOOD)
		elif price >= 0:
			stat.add_theme_color_override("font_color", GOOD if _bytes() >= price else LOW)
		else:
			stat.add_theme_color_override("font_color", DIM)
		if is_instance_valid(_desc_labels[i]):
			_desc_labels[i].add_theme_color_override("font_color",
				Color(0.65, 0.65, 0.65) if sel else DIM)


func _try_buy() -> void:
	var card: Dictionary = _options[_selected]
	var v: String = str(card.get("value", ""))
	if v == "back":
		_locked = true
		SFX.key()
		clear_instant()
		back_requested.emit()
		return
	if v == "" or not card.get("enabled", false):
		SFX.error()
		return
	if buy_handler.is_valid():
		buy_handler.call(v)


func _input(event: InputEvent) -> void:
	if _locked:
		return

	if event is InputEventMouseMotion:
		_hover_at(event.position)
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_click_at(event.position)
		get_viewport().set_input_as_handled()
		return

	if event is InputEventKey and event.pressed and not event.echo:
		# Экран — единственный потребитель: не даём ивенту долететь до игры.
		get_viewport().set_input_as_handled()
		match event.keycode:
			KEY_W, KEY_UP:
				_selected = (_selected - 1 + _options.size()) % _options.size()
				_update_selection()
				SFX.key()
			KEY_S, KEY_DOWN:
				_selected = (_selected + 1) % _options.size()
				_update_selection()
				SFX.key()
			KEY_ENTER, KEY_SPACE, KEY_KP_ENTER:
				_try_buy()
			KEY_F2:
				# Бесплатный дебаг-режим витрины (только debug-сборки,
				# гейт и на main-стороне в _on_debug_free_toggled).
				if OS.is_debug_build():
					debug_free_requested.emit()
			KEY_ESCAPE:
				_locked = true
				SFX.key()
				clear_instant()
				back_requested.emit()


# Все три лейбла карточки ведут на один индекс навигации.
func _nav_at(pos: Vector2) -> int:
	for i in _options.size():
		var lbl: Label = _item_labels[i]
		var stat: Label = _status_labels[i]
		var desc: Label = _desc_labels[i]
		if is_instance_valid(lbl) and lbl.get_global_rect().has_point(pos):
			return i
		if is_instance_valid(stat) and stat.get_global_rect().has_point(pos):
			return i
		if is_instance_valid(desc) and desc.get_global_rect().has_point(pos):
			return i
	return -1


func _hover_at(pos: Vector2) -> void:
	var nav := _nav_at(pos)
	if nav >= 0 and nav != _selected:
		_selected = nav
		_update_selection()
		SFX.key()


func _click_at(pos: Vector2) -> void:
	var nav := _nav_at(pos)
	if nav < 0:
		return
	_selected = nav
	_update_selection()
	SFX.key()
	_try_buy()
