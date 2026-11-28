extends TerminalScreen
# Уровень забега пройден: позитивная развязка — зарплата байтами и переход
# к следующему уровню каталога Levels. Финальный уровень сюда не попадает:
# он ведёт end_cutscene (маршрутизация — RunFlow.on_run_finished, run_flow.gd).

signal restart_requested
signal menu_requested

var completed_level: int = 1   # пройденный уровень (1..3)
var progress_pct: int = 0
var bytes_earned: int = 0

var _handled: bool = false
var _input_enabled: bool = false
var _rows: Array[Dictionary] = []
var _hovered: int = -1


func _ready() -> void:
	super._ready()
	_start_input_delay()
	_run()


func _start_input_delay() -> void:
	# Как в lose_cutscene: секунда, чтобы не «зарестартить» в запале.
	await get_tree().create_timer(1.0).timeout
	if not _handled and is_inside_tree():
		_input_enabled = true


func _run() -> void:
	await get_tree().create_timer(0.4).timeout

	var lines: Array = [
		"> PROCESSING QUEUE...",
		"> ACTIVE MODULES VERIFIED",
		"",
	]
	await type_lines(lines, 0.12)
	if _handled:
		return

	# Таблица прогрессии: пройденные уровни OK, впереди — PENDING.
	var names: PackedStringArray = level_names()
	var total: int = names.size()
	for i in range(total):
		if i < completed_level:
			add_line("  [LEVEL %d/%d]  %s >> OK" % [i + 1, total, names[i]],
				Color(0.4, 1.0, 0.4), 20)
		else:
			add_line("  [LEVEL %d/%d]  %s >> PENDING" % [i + 1, total, names[i]],
				Color(0.5, 0.5, 0.5), 18)
		await get_tree().create_timer(0.3).timeout
		if _handled:
			return

	add_line("", Color.WHITE, 20)
	add_line("  +----------------------------------+", Color(1, 0.85, 0.2), 20)
	add_line("  |   SECTOR CLEARED                 |", Color(1, 0.85, 0.2), 20)
	add_line("  +----------------------------------+", Color(1, 0.85, 0.2), 20)
	await get_tree().create_timer(0.4).timeout
	if _handled:
		return

	add_line("", Color.WHITE, 20)
	add_line("> SALARY     : +%d BYTES" % bytes_earned, Color(0.45, 1, 0.45), 22)
	add_line("> PROGRESS   : %d%%" % progress_pct, Color(1, 0.85, 0.2), 20)
	add_line("> NEXT SECTOR UNLOCKED", Color(0.45, 1, 0.45), 20)

	await get_tree().create_timer(0.4).timeout
	if _handled:
		return

	add_line("", Color.WHITE, 20)
	var menu_row := add_line("  [ESC] / [MOUSE] - RETURN TO MENU", Color(0.7, 0.7, 0.7), 22)
	var again_row := add_line("  [ANY] / [CLICK] - NEXT LEVEL", Color.WHITE, 24)
	# Кликабельные строки (фидбек: мышь должна работать на каждом экране).
	# Клик мимо строк остаётся «быстрым продолжением», как было.
	_rows = [
		{"label": menu_row, "kind": "menu", "color": Color(0.7, 0.7, 0.7)},
		{"label": again_row, "kind": "again", "color": Color.WHITE},
	]


func _input(event: InputEvent) -> void:
	if _handled or not _input_enabled:
		return

	if event is InputEventKey:
		if not event.pressed or event.echo:
			return
		SFX.key()
		_handled = true
		# Не даём тому же press долететь до игры после мгновенного рестарта.
		get_viewport().set_input_as_handled()
		if event.keycode == KEY_ESCAPE:
			_exit_to_menu()
		else:
			restart_requested.emit()
		return

	if event is InputEventMouseMotion:
		_update_hover(event.position)
		return

	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE, \
			MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2:
				var kind := _row_kind_at(event.position)
				_handled = true
				SFX.key()
				get_viewport().set_input_as_handled()
				if kind == "menu":
					_exit_to_menu()
				else:
					restart_requested.emit()


func _row_kind_at(pos: Vector2) -> String:
	var index := _row_index_at(pos)
	if index < 0:
		return ""
	return String(_rows[index]["kind"])


func _update_hover(pos: Vector2) -> void:
	var index := _row_index_at(pos)
	if index == _hovered:
		return
	_hovered = index
	for i: int in _rows.size():
		var row: Dictionary = _rows[i]
		var lbl: Label = row["label"]
		if lbl == null or not is_instance_valid(lbl):
			continue
		var base: Color = row["color"]
		set_inverted(lbl, i == index, base, false)


func _row_index_at(pos: Vector2) -> int:
	for i: int in _rows.size():
		var lbl: Label = _rows[i]["label"]
		if lbl != null and is_instance_valid(lbl) and lbl.get_global_rect().has_point(pos):
			return i
	return -1


func _exit_to_menu() -> void:
	add_line("", Color.WHITE, 20)
	add_line("> RETURNING TO MAIN MENU...", Color(0.7, 0.7, 0.7), 20)
	await get_tree().create_timer(0.7).timeout
	await clear_animated(0.03)
	menu_requested.emit()
