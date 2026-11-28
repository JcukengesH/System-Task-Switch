extends TerminalScreen

signal back_requested

const PAGES := 2

var _page: int = 0
var _locked: bool = false
var _binding_text_1: String = "1"
var _binding_text_2: String = "2"
# Кликабельные строки навигации: {"label": Label, "kind": "prev"|"next"|"back"}.
var _nav_rows: Array[Dictionary] = []
var _hovered: int = -1


func set_bindings(e1: InputEvent, e2: InputEvent) -> void:
	_binding_text_1 = _format_event(e1)
	_binding_text_2 = _format_event(e2)


func _format_event(e: InputEvent) -> String:
	if e == null:
		return "?"
	if e is InputEventKey:
		var s := OS.get_keycode_string(e.keycode)
		return s if s != "" else "?"
	if e is InputEventMouseButton:
		match e.button_index:
			MOUSE_BUTTON_LEFT:     return "LMB"
			MOUSE_BUTTON_RIGHT:    return "RMB"
			MOUSE_BUTTON_MIDDLE:   return "MMB"
			MOUSE_BUTTON_XBUTTON1: return "MB4"
			MOUSE_BUTTON_XBUTTON2: return "MB5"
		return "M" + str(e.button_index)
	return "?"


func _ready() -> void:
	super._ready()
	_show_page()


func _show_page() -> void:
	clear_all()
	if _page == 0:
		_show_page_1()
	else:
		_show_page_2()
	_build_nav()


# Кликабельная навигация (фидбек 2026-11-14: мышью должно быть можно
# пользоваться везде). Две строки: переключение страниц (левая половина —
# назад, правая — вперёд) и выход. Хит-зоны считаются по моноширинной
# ячейке, как в config_menu._volume_click.
func _build_nav() -> void:
	_nav_rows.clear()
	_hovered = -1
	var prev_next := add_line("  < PREV PAGE        NEXT PAGE >  ", Color(0.7, 0.7, 0.7), 18)
	var back := add_line("        [ ESC ]  BACK TO MENU         ", Color(0.7, 0.7, 0.7), 18)
	_nav_rows = [
		{"label": prev_next, "kind": "paging"},
		{"label": back, "kind": "back"},
	]


func _nav_hit(pos: Vector2) -> int:
	for i: int in _nav_rows.size():
		var lbl: Label = _nav_rows[i]["label"]
		if lbl != null and is_instance_valid(lbl) and lbl.get_global_rect().has_point(pos):
			return i
	return -1


func _nav_action(index: int, pos: Vector2) -> void:
	var kind := String(_nav_rows[index]["kind"])
	SFX.key()
	if kind == "back":
		_go_back()
		return
	# Строка paging: левая половина — предыдущая страница, правая — следующая.
	var lbl: Label = _nav_rows[index]["label"]
	var cell: float = _cell_width(lbl)
	var rel_columns: float = (pos.x - lbl.get_global_rect().position.x) / cell if cell > 0.0 else 0.0
	if rel_columns < float(lbl.text.find("NEXT")) * 0.5:
		_flip_page(-1)
	else:
		_flip_page(1)


func _flip_page(step: int) -> void:
	_page = (_page + step + PAGES) % PAGES
	_show_page()


func _render(lines: Array) -> void:
	for line in lines:
		if typeof(line) == TYPE_DICTIONARY:
			add_line(
				str(line.get("text", "")),
				line.get("color", Color.WHITE),
				int(line.get("size", 20))
			)
		else:
			add_line(str(line))


const GREEN := Color(0.4, 1.0, 0.4)
const YELLOW := Color(1.0, 0.9, 0.4)
const RED := Color(1.0, 0.4, 0.4)
const GRAY := Color(0.6, 0.6, 0.6)
const DIM := Color(0.85, 0.85, 0.85)


func _show_page_1() -> void:
	# Кратко: как отвечать + таблица уровней из каталога Levels (числа цели
	# и таймеров не дублируются — единый источник правды, §10.4).
	# Модификаторы — стр. 2.
	var lines: Array = [
		{"text": "  +==================================================+", "size": 20},
		{"text": "  |              HELP  --  PAGE 1/2                  |", "size": 20},
		{"text": "  +==================================================+", "size": 20},
		{"text": "", "size": 8},
		{"text": "  КАК ОТВЕЧАТЬ", "size": 22, "color": YELLOW},
		{"text": "    Квадрант даёт задание. Ответь [1] или [2]:", "size": 19},
		{"text": "    твои клавиши:  [1]=" + _binding_text_1 + "   [2]=" + _binding_text_2
			+ "   (смена — в CONFIG)", "size": 19, "color": GREEN},
		{"text": "    мышь:  ЛКМ=[2]  ПКМ=[1]      сенсор:  лево=[1]  право=[2]", "size": 19},
		{"text": "    Одно и то же задание читается по-разному сверху и снизу:", "size": 19},
		{"text": "    +----------+----------+      ВВЕРХУ  — судим БУКВУ", "size": 18, "color": DIM},
		{"text": "    |    K4    |          |      K4: К — согласная -> [1]", "size": 18, "color": DIM},
		{"text": "    +----------+----------+", "size": 18, "color": DIM},
		{"text": "    |    K4    |          |      ВНИЗУ   — судим ЦИФРУ", "size": 18, "color": DIM},
		{"text": "    |          |          |      K4: 4 — чётная    -> [2]", "size": 18, "color": DIM},
		{"text": "    +----------+----------+", "size": 18, "color": DIM},
		{"text": "", "size": 8},
		{"text": "  УРОВНИ", "size": 22, "color": YELLOW},
	]
	for i in range(Levels.LEVELS.size()):
		var lv: Dictionary = Levels.LEVELS[i]
		var note: String = ""
		if bool(lv.get("no_lose", false)):
			note = "обучение, проигрыш невозможен"
		else:
			note = "%d c на забег" % int(float(lv.get("time_limit", 0.0)))
		lines.append({
			"text": "    %d %-12s %3d очк.  %s" % [
				i, String(lv.get("title", "")), int(lv.get("target", 0)), note],
			"size": 19,
			"color": RED if i == Levels.LEVELS.size() - 1 else GREEN,
		})
	lines.append_array([
		{"text": "    Провал — рестарт текущего уровня; байты и прогресс — за", "size": 19},
		{"text": "    забег. Победа на четвёртом уровне закрывает протокол.", "size": 19},
		{"text": "", "size": 8},
		{"text": "    Модификаторы по ходу уровней — на стр. 2.", "size": 19},
		{"text": "  [2] / [->] / КОЛЕСО — далее    [ESC] / [ENTER] — назад", "size": 16, "color": GRAY},
	])
	_render(lines)


func _show_page_2() -> void:
	# Страница модификаторов: имена — тот же контракт, что вспыхивают на
	# весь экран при включении (Levels.MOD_NAMES_RU); формулировки здесь
	# короче каталожных (умещаются в терминальную ширину), смысл — §1a.
	var lines: Array = [
		{"text": "  +==================================================+", "size": 20},
		{"text": "  |              HELP  --  PAGE 2/2                  |", "size": 20},
		{"text": "  +==================================================+", "size": 20},
		{"text": "", "size": 8},
		{"text": "  МОДИФИКАТОРЫ", "size": 22, "color": YELLOW},
		{"text": "    Включаются очками внутри уровня — имя вспыхнет на весь экран.", "size": 19},
		{"text": "    ПОРЯДОК-    случайный угол задания          (L1)", "size": 19},
		{"text": "    ПЕРЕВОРОТ+  знак перевёрнут — на ответ не влияет (L1)", "size": 19},
		{"text": "    ИНВЕРСИЯ+   ЖИРНЫЙ КРАСНЫЙ весь знак = ответ наоборот (L2)", "size": 19},
		{"text": "    ПОМЕХИ+     мусор «@ # $ %» — НИЧЕГО не жми, пережди (L2)", "size": 19, "color": RED},
		{"text": "    ДУБЛЬ+      судимый знак дважды: сверху буква+буква,", "size": 19},
		{"text": "                снизу цифра+цифра; судим обычный знак (L3)", "size": 19},
		{"text": "    РЕРОЛ+      не на каждом символе, раз в секунду (L3)", "size": 19},
		{"text": "                меняет знак — жми по видимому, сразу можно по прошлому", "size": 19},
		{"text": "    ЗАТУХАНИЕ+  не каждый знак гаснет за 1,5 c — (L3)", "size": 19},
		{"text": "                жми по памяти", "size": 19},
		{"text": "    СМЕЩЕНИЕ+   не на каждом символе; красен ровно (L4)", "size": 19},
		{"text": "                ОДИН знак — судим выделенный, без инверсии", "size": 19},
		{"text": "    РАЗДЕЛЕНИЕ+ буква и цифра в разных квадрантах; (L4)", "size": 19},
		{"text": "                набор согласован — жми по любой, кнопка одна", "size": 19},
		{"text": "    ОБЩЕЕ+      три символа: ровно один признак общий", "size": 19},
		{"text": "                у всех — ответ по нему        (L4)", "size": 19},
		{"text": "", "size": 8},
		{"text": "    Допуск ошибок (backup+), вычет времени и курсы байтов", "size": 19},
		{"text": "    покупаются в SYSTEM UPDATE; без допуска первая ошибка", "size": 19},
		{"text": "    фатальна. Таймер уровня только убывает.", "size": 19},
		{"text": "", "size": 8},
		{"text": "  [1] / [<-] — назад    [ESC] / [ENTER] — выход    МЫШЬ: клик по строкам", "size": 16, "color": GRAY},
	]
	_render(lines)


func _input(event: InputEvent) -> void:
	if _locked:
		return
	# Мышь: наведение подсвечивает строку, ЛКМ срабатывает, колесо листает.
	if event is InputEventMouseMotion:
		_update_hover(event.position)
		return
	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				var index := _nav_hit(event.position)
				if index >= 0:
					get_viewport().set_input_as_handled()
					_nav_action(index, event.position)
				return
			MOUSE_BUTTON_WHEEL_UP:
				get_viewport().set_input_as_handled()
				_flip_page(-1)
				return
			MOUSE_BUTTON_WHEEL_DOWN:
				get_viewport().set_input_as_handled()
				_flip_page(1)
				return
			_:
				return

	if event is InputEventKey and event.pressed and not event.echo:
		# Экран — единственный потребитель: не даём ивенту долететь до игры.
		get_viewport().set_input_as_handled()
		match event.keycode:
			KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER:
				SFX.key()
				_go_back()
			KEY_1:
				SFX.key()
				_page = 0
				_show_page()
			KEY_2:
				SFX.key()
				_page = 1
				_show_page()
			KEY_LEFT:
				SFX.key()
				_flip_page(-1)
			KEY_RIGHT:
				SFX.key()
				_flip_page(1)


func _go_back() -> void:
	_locked = true
	clear_instant()
	back_requested.emit()


func _update_hover(pos: Vector2) -> void:
	var index := _nav_hit(pos)
	if index == _hovered:
		return
	_hovered = index
	for i: int in _nav_rows.size():
		var lbl: Label = _nav_rows[i]["label"]
		if lbl != null and is_instance_valid(lbl):
			set_inverted(lbl, i == index)
