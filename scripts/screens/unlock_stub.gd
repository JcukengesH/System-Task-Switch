extends TerminalScreen
# Пост-победный экран-заглушка (этап 4б, level_balance.md §1/§6 п.5):
# log.txt после L2, System Check после L3, stress test после L4. Содержимое
# двух последних — TBD (владелец дополнит документ); log.txt уже печатает
# реальные записи record_level_run (статистика забегов). Показ сразу после
# победы + пункт главного меню навсегда — маршрутизация в RunFlow (run_flow.gd).
# Один файл на три экрана: различается только контент (STUBS), поведение
# (набор текста, выход) общее — тройная копия навигации была бы дефектом.

signal back_requested

const GREEN := Color(0.4, 1.0, 0.4)
const YELLOW := Color(1, 0.85, 0.2)
const GRAY := Color(0.6, 0.6, 0.6)
const DIM := Color(0.85, 0.85, 0.85)
# Ширина текстового поля рамки заголовка (строка boot_screen: 38 знаков).
const BOX_W := 38

# Ключ — машинное имя разблокировки (Levels.LEVELS[i]["unlocks"], нижний
# регистр = действие меню). prompt — строка «команды», title — рамка,
# lines — тело заглушки (§6a п.2: наполнит владелец).
const STUBS := {
	"log.txt": {
		"prompt": "C:\\SYS> TYPE LOG.TXT",
		"title": "RUN HISTORY",
		"lines": ["", "Сводка забегов из сохранений. Полные записи,", "достижения и выгрузка — TBD (level_balance.md §6a)."],
	},
	"system check": {
		"prompt": "C:\\SYS> SC /VERIFY",
		"title": "SYSTEM CHECK",
		"lines": ["", "Диагностика терминала. Модуль не реализован:", "содержимое назначит владелец (level_balance.md §6a п.2)."],
	},
	"stress test": {
		"prompt": "C:\\SYS> STRESS --RUN",
		"title": "STRESS TEST",
		"lines": ["", "Финальное испытание. Режим не реализован:", "содержимое назначит владелец (level_balance.md §6a п.2)."],
	},
}

# kind -> {"prompt": строка «команды», "title": баннер, "lines": тело}.
# Таблица — контент, не правила: маршрутизация живёт в RunFlow/Levels.

var _kind: String = ""
var _snapshot: Dictionary = {}
var _locked: bool = false
var _input_enabled: bool = false


func setup(kind: String, snapshot: Dictionary) -> void:
	# Вызывает ScreenRouter ДО add_child: _ready строит витрину уже с данными.
	# to_lower — единая нормализация ключа: каталог хранит ярлык верхним
	# регистром ("LOG.TXT"), меню отдаёт действие нижним; интерстишиальный
	# путь (RunFlow.pending_unlock) идёт сырое значение каталога (ревью 4б, С1).
	_kind = kind.to_lower()
	_snapshot = snapshot


func _ready() -> void:
	super._ready()
	_enable_input_after_delay()
	_show()


func _enable_input_after_delay() -> void:
	# Как в катсценах: секунда, чтобы press, закрывший предыдущий экран,
	# не закрыл сразу и этот.
	await get_tree().create_timer(1.0).timeout
	if not _locked and is_inside_tree():
		_input_enabled = true


func _show() -> void:
	clear_all()
	var stub: Dictionary = STUBS.get(_kind, {})
	if stub.is_empty():
		# Неизвестный ключ — не падаем: экран хотя бы вернёт назад.
		add_line("UNKNOWN MODULE: %s" % _kind, YELLOW, 22)
		_footer()
		return

	add_line(String(stub["prompt"]), DIM, 20)
	add_line("", Color.WHITE, 10)
	# Рамка как в boot_screen: заголовок центрируется в поле фикс. ширины.
	var title := " %s " % String(stub["title"])
	var pad_left := int((BOX_W - title.length()) / 2.0)
	var pad_right := BOX_W - title.length() - pad_left
	add_line("  +" + "=".repeat(BOX_W) + "+", DIM, 22)
	add_line("  |" + " ".repeat(pad_left) + title + " ".repeat(pad_right) + "|",
		GREEN, 22)
	add_line("  +" + "=".repeat(BOX_W) + "+", DIM, 22)
	for line: String in (stub["lines"] as Array):
		add_line("  " + line, Color.WHITE, 19)
	if _kind == "log.txt":
		_stats_rows()
	_footer()


func _stats_rows() -> void:
	# Реальные данные: MetaStore.record_level_run пишет runs/errors/bytes/
	# score_best на уровень; пустой уровень помечается прочерком.
	var raw: Variant = _snapshot.get("stats", null)
	var stats: Dictionary = raw as Dictionary if raw is Dictionary else {}
	var names: PackedStringArray = Levels.playable_titles()
	for i in range(Levels.FIRST_PLAYABLE, Levels.LEVELS.size()):
		var title: String = names[i - Levels.FIRST_PLAYABLE]
		var entry_raw: Variant = stats.get(str(i), null)
		if not (entry_raw is Dictionary) or (entry_raw as Dictionary).is_empty():
			add_line("  L%d  %-12s  -- нет забегов" % [i, title], GRAY, 19)
			continue
		var entry: Dictionary = entry_raw as Dictionary
		add_line("  L%d  %-12s  runs=%d  errors=%d  best=%d  bytes=%d" % [
			i, title,
			int(entry.get("runs", 0)), int(entry.get("errors", 0)),
			int(entry.get("score_best", 0)), int(entry.get("bytes", 0)),
		], GREEN, 19)


func _footer() -> void:
	add_line("", Color.WHITE, 14)
	add_line("  [ESC] / [ENTER] / [CLICK] - BACK", GRAY, 18)


func _input(event: InputEvent) -> void:
	if _locked or not _input_enabled:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		get_viewport().set_input_as_handled()
		if event.keycode == KEY_ESCAPE or event.keycode == KEY_ENTER \
				or event.keycode == KEY_KP_ENTER:
			SFX.key()
			_go_back()
		return

	if event is InputEventMouseButton and event.pressed:
		# Колесо (WHEEL_UP/DOWN) — тоже кнопки мыши: выход только по клик-кнопкам.
		match event.button_index:
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE, \
			MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2:
				get_viewport().set_input_as_handled()
				SFX.key()
				_go_back()


func _go_back() -> void:
	_locked = true
	clear_instant()
	back_requested.emit()
