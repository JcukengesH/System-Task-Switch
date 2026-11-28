extends TerminalScreen

signal restart_requested
signal menu_requested
signal shop_requested

var reason: String = "fail_error"
var failed_level: int = 1
var progress_pct: int = 0
var bytes_earned: int = 0
var bytes_balance: int = 0
# Гейт магазина (решение владельца 28.11): ставит run_flow из
# MetaStore.shop_unlocked(); до победы на L1 пункт «OPEN SYSTEM UPDATE»
# не строится, индексы и клавиши-шорткаты сдвигаются за списком. Дефолт
# false — отказ «забыли проставить» безопасен: магазин не протекает.
var shop_unlocked: bool = false

# Пункты меню: [метка, машинное действие].
const ITEM_DEFS := [
	["RESTART PROTOCOL", "restart"],
	["OPEN SYSTEM UPDATE", "shop"],
	["RETURN TO MAIN MENU", "menu"],
]

var _handled: bool = false
var _input_enabled: bool = false
var _item_labels: Array = []
var _items: Array = []
var _selected: int = 0
var _menu_ready: bool = false

func _ready() -> void:
	super._ready()
	_start_input_delay()
	_run()


func _start_input_delay() -> void:
	# Задержка 1 сек: игрок не должен случайно зарестартить
	# в запале после смерти.
	await get_tree().create_timer(1.0).timeout
	# Если экран уже закрыли (handled), НЕ включаем ввод: иначе этот
	# «висячий» await через секунду повторно эмитировал бы restart/menu.
	if not _handled and is_inside_tree():
		_input_enabled = true


func _reason_code() -> String:
	match reason:
		"timeout":
			return "CONNECTION TIMEOUT / SIGNAL LOST"
		"fail_error":
			return "INVALID INPUT / AUTHORIZATION MISMATCH"
		"aborted":
			return "SEQUENCE ABORTED"
		_:
			return "OPERATOR UNRELIABLE / CRITICAL FAULT"


func _reason_ru() -> String:
	match reason:
		"timeout":
			return "ВРЕМЯ ИСТЕКЛО"
		"fail_error":
			return "НЕВЕРНЫЙ ОТВЕТ"
		"aborted":
			return "ПРОЦЕСС ОСТАНОВЛЕН ПОЛЬЗОВАТЕЛЕМ"
		_:
			return "КРИТИЧЕСКИЙ СБОЙ"


func _run() -> void:
	await get_tree().create_timer(0.4).timeout

	var lines: Array = [
		"> ACCESSING SECURE NODE 0x7F...",
		"> AUTH: [OK]",
		"> DECRYPTING PAYLOAD...",
		"  [||||||||||||||||||||] 100%",
		"> LOADING PROTOCOL: << IMPERATOR >>",
		"",
		"  +----------------------------------+",
		"  |      PROJECT IMPERATOR           |",
		"  |      CLASSIFIED // TOP SECRET    |",
		"  +----------------------------------+",
		"",
		"> INITIATING SEQUENCE...",
	]
	await type_lines(lines, 0.13)

	if _handled:
		return

	# Прогрессия уровней — таблица каталога Levels. С этапа 4б Boot играбелен:
	# прерывание L0 своей строки в таблице забеге не имеет — отдельная ветка
	# (ревью 4б, М2).
	var names: PackedStringArray = level_names()
	var total: int = names.size()
	if failed_level < Levels.FIRST_PLAYABLE:
		add_line("  [TUTORIAL]  BOOT >> >>> ERROR <<<", Color(1, 0.3, 0.3), 22)
	else:
		for i in range(total):
			var level_num: int = i + 1
			if level_num < failed_level:
				add_line("  [LEVEL %d/%d]  %s >> OK" % [level_num, total, names[i]],
					Color(0.4, 1.0, 0.4), 20)
			elif level_num == failed_level:
				add_line("  [LEVEL %d/%d]  %s >> >>> ERROR <<<" % [level_num, total, names[i]],
					Color(1, 0.3, 0.3), 22)
				break
			else:
				break
			await get_tree().create_timer(0.35).timeout
			if _handled:
				return

	add_line("", Color.WHITE, 20)
	add_line("  *** *** *** *** *** *** *** *** ***", Color(1, 0.1, 0.1), 22)
	add_line("  !!!   PROTOCOL INTERRUPTED    !!!", Color(1, 0.1, 0.1), 26)
	add_line("  *** *** *** *** *** *** *** *** ***", Color(1, 0.1, 0.1), 22)
	await get_tree().create_timer(0.5).timeout
	if _handled:
		return

	add_line("", Color.WHITE, 20)
	add_line("> ERROR CODE : " + _reason_code(), Color(1, 0.6, 0.2), 20)
	add_line("> REASON     : " + _reason_ru(), Color(1, 0.6, 0.2), 20)
	add_line("> STATUS     : TERMINATED  (PROGRESS: %d%%)" % progress_pct, Color(1, 0.6, 0.2), 20)
	if bytes_earned > 0:
		add_line("> SALARY     : +%d BYTES" % bytes_earned, Color(0.45, 1.0, 0.45), 20)
	add_line("> BALANCE    : %d BYTES" % bytes_balance, Color(0.45, 1.0, 0.45), 20)

	await get_tree().create_timer(0.4).timeout
	if _handled:
		return

	add_line("", Color.WHITE, 20)
	add_line("> REINITIALIZE PROCEDURE?", Color.WHITE, 22)
	add_line("", Color.WHITE, 20)
	_build_menu()


func _build_menu() -> void:
	_item_labels.clear()
	_items.clear()
	for def: Array in ITEM_DEFS:
		if String(def[1]) == "shop" and not shop_unlocked:
			continue
		_items.append(def)
		_item_labels.append(add_line("", Color.WHITE, 24))
	add_line("", Color.WHITE, 20)
	add_line("  [W/S] SELECT   [ENTER] CONFIRM   [MOUSE] HOVER+CLICK   [ANY] QUICK RESTART",
		Color(0.6, 0.6, 0.6), 16)
	_update_selection()
	_menu_ready = true


func _update_selection() -> void:
	for i in _item_labels.size():
		var lbl: Label = _item_labels[i]
		if not is_instance_valid(lbl):
			continue
		var sel: bool = i == _selected
		lbl.text = ("     [%d] " % (i + 1)) + String(_items[i][0])
		set_inverted(lbl, sel, Color(0.7, 0.7, 0.7), true)
		set_cursor_at(lbl, sel and _cursor_on)


func _on_cursor_blink() -> void:
	super._on_cursor_blink()
	if _menu_ready:
		_update_selection()


func _move(delta: int) -> void:
	_selected = (_selected + delta + _items.size()) % _items.size()
	_update_selection()


func _item_at(pos: Vector2) -> int:
	for i in _item_labels.size():
		if _item_labels[i].get_global_rect().has_point(pos):
			return i
	return -1


func _hover_at(pos: Vector2) -> void:
	var idx := _item_at(pos)
	if idx >= 0 and _selected != idx:
		_selected = idx
		_update_selection()
		SFX.key()


func _activate(idx: int) -> void:
	if _handled or not _menu_ready or idx < 0 or idx >= _items.size():
		return
	_handled = true
	# Гасим событие: клик-рестарт (он же кнопка ответа) не должен долететь
	# до _unhandled_input игры после синхронного emit.
	get_viewport().set_input_as_handled()
	SFX.key()
	match String(_items[idx][1]):
		"shop":
			shop_requested.emit()
		"menu":
			_exit_to_menu()
		_:
			restart_requested.emit()


# Активация по машинному действию: индексы списка плывут от гейта магазина
# (KEY_ESCAPE / «любая клавиша» не должны зависеть от позиции).
func _activate_action(action: String) -> void:
	for i in _items.size():
		if String(_items[i][1]) == action:
			_activate(i)
			return


func _input(event: InputEvent) -> void:
	if _handled or not _input_enabled or not _menu_ready:
		return

	if event is InputEventKey:
		if not event.pressed or event.echo:
			return
		match event.keycode:
			KEY_W, KEY_UP:
				SFX.key()
				_move(-1)
			KEY_S, KEY_DOWN:
				SFX.key()
				_move(1)
			KEY_ENTER, KEY_SPACE, KEY_KP_ENTER:
				_activate(_selected)
			KEY_1, KEY_2, KEY_3:
				_activate(event.keycode - KEY_1)
			KEY_ESCAPE:
				_activate_action("menu")
			_:
				# Наследие старого экрана: любая прочая клавиша = быстрый рестарт.
				_activate_action("restart")
		return

	if event is InputEventMouseMotion:
		_hover_at(event.position)
		return

	if event is InputEventMouseButton:
		if not event.pressed:
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			SFX.key()
			_move(-1)
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			SFX.key()
			_move(1)
			return
		if event.button_index not in [
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE,
			MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2
		]:
			return
		var idx := _item_at(event.position)
		if idx >= 0:
			_activate(idx)
		else:
			# Клик по пустому месту = быстрый рестарт, как раньше.
			_activate_action("restart")


func _exit_to_menu() -> void:
	# Визуальный переход. Рестарт остаётся мгновенным, а тут игрок
	# сам выбрал «выйти» — не торопимся.
	add_line("", Color.WHITE, 20)
	add_line("> RETURNING TO MAIN MENU...", Color(0.7, 0.7, 0.7), 20)
	await get_tree().create_timer(0.7).timeout
	await clear_animated(0.03)
	menu_requested.emit()
