extends TerminalScreen

signal menu_action(action: String)

# База без «SYSTEM UPDATE»: магазин — пункт разблокировки после победы на L1
# (решение владельца 28.11, гейт в Levels.SHOP_*; каталожное поле unlocks L1).
const ITEMS := ["START", "CONFIGURATION", "HELP", "EXIT"]

# Список на показ: база ITEMS + пост-победные экраны перед EXIT (этап 4б,
# level_balance.md §6 п.5: раз и навсегда после победы). Заполняется через
# set_unlocks до add_child (тот же порядок, что apply_meta у магазина).
var _items: Array = []

var _selected: int = 0
var _item_labels: Array = []
var _locked: bool = false


func set_unlocks(unlocks: PackedStringArray) -> void:
	_items = ITEMS.duplicate()
	for u: String in unlocks:
		_items.insert(_items.size() - 1, u)


func _ready() -> void:
	super._ready()
	if _items.is_empty():
		_items = ITEMS.duplicate()
	_show_menu()


func _show_menu() -> void:
	clear_all()
	add_line("AWARD SYSTEMS   /   TERMINAL PROTOCOL  v1.0", Color(0.55, 0.62, 0.59), 15)
	add_line("STATUS: ONLINE                                      SESSION: READY",
		Color(0.4, 1.0, 0.4), 15)
	add_line("", Color.WHITE, 12)
	add_line("  +============================================================+", Color(0.7, 0.78, 0.72), 22)
	add_line("  |                  IMPERATOR OPERATIONS                     |", Color(1.0, 0.85, 0.2), 20)
	add_line("  |                    MAIN MENU                               |", Color.WHITE, 22)
	add_line("  +============================================================+", Color(0.7, 0.78, 0.72), 22)
	add_line("", Color.WHITE, 14)

	_item_labels.clear()
	for i in _items.size():
		var lbl := add_line("", Color.WHITE, 22)
		_item_labels.append(lbl)

	add_line("", Color.WHITE, 12)
	add_line("AUTHORIZED PERSONNEL ONLY", Color(0.35, 0.42, 0.39), 14)
	add_line("[W/S] NAVIGATE   [ENTER] SELECT   [MOUSE] CLICK   [ESC] QUIT",
		Color(0.6, 0.6, 0.6), 14)
	_update_selection()


func _update_selection() -> void:
	for i in _item_labels.size():
		var lbl: Label = _item_labels[i]
		if not is_instance_valid(lbl):
			continue
		var sel: bool = i == _selected
		lbl.text = "  %02d  %s" % [i + 1, String(_items[i])]
		set_inverted(lbl, sel, Color(0.7, 0.7, 0.7), true)
		set_cursor_at(lbl, sel and _cursor_on)


# Мигание курсора перерисовывает только текущую выделенную строку.
func _on_cursor_blink() -> void:
	super._on_cursor_blink()
	if _locked:
		return
	_update_selection()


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
		# Поглощаем клавишу целиком: экран меню — единственный потребитель,
		# ивент не должен долететь до _unhandled_input игры при мгновенном старте.
		get_viewport().set_input_as_handled()
		match event.keycode:
			KEY_W, KEY_UP:
				_selected = (_selected - 1 + _items.size()) % _items.size()
				_update_selection()
				SFX.key()
			KEY_S, KEY_DOWN:
				_selected = (_selected + 1) % _items.size()
				_update_selection()
				SFX.key()
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
				# Цифры выбираются и на цифровых клавишах, и над буквами
				# (KEY_1..KEY_9 подряд); список теперь динамический — база 4
				# пункта + пост-победные экраны (магазин после гейта L1),
				# диапазон 9 покрывает с запасом.
				var idx: int = event.keycode - KEY_1
				if idx >= 0 and idx < _items.size():
					_selected = idx
					_update_selection()
					SFX.key()
					_confirm()
			KEY_ENTER, KEY_SPACE, KEY_KP_ENTER:
				SFX.key()
				_confirm()
			KEY_ESCAPE:
				SFX.key()
				_locked = true
				clear_instant()
				menu_action.emit("exit")


func _hover_at(pos: Vector2) -> void:
	for i in _item_labels.size():
		var lbl: Label = _item_labels[i]
		if lbl.get_global_rect().has_point(pos):
			if _selected != i:
				_selected = i
				_update_selection()
				SFX.key()
			return


func _click_at(pos: Vector2) -> void:
	for i in _item_labels.size():
		var lbl: Label = _item_labels[i]
		if lbl.get_global_rect().has_point(pos):
			_selected = i
			_update_selection()
			SFX.key()
			_confirm()
			return


func _confirm() -> void:
	_locked = true
	var action: String = String(_items[_selected]).to_lower()
	clear_instant()
	menu_action.emit(action)
