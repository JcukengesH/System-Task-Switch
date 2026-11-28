class_name ScreenRouter
extends RefCounted
# Менеджер экранов: boot, главное меню, конфигурация, help, магазин, катсцены.
# Владеет ScreenLayer, текущим экраном и его коммутацией: создаёт экран,
# вешает шрифт, подключает сигналы экрана к своим. Переключение current_state,
# музыка и запуск забега — ответственность main.gd/RunFlow (слушают сигналы ниже).
#
# Экраны поднимаются load(), а не preload(): preload тянет компиляцию самих
# экранов, а они ссылаются на autoload SFX — в --check-only (без autoload)
# это давало бы ложный "Failed to compile depended scripts". Поведение в
# рантайме идентично: экраны и раньше создавались .new() по показу.

signal main_menu_requested()
signal menu_action(action: String)
signal restart_requested()
signal shop_requested()
signal bindings_changed(answer1: InputEvent, answer2: InputEvent)
signal settings_changed(volume: float, sfx_volume: float, crt: bool,
		music_fx: bool, reactivity: float)
signal debug_free_requested()
# Сброс мета-прогресса из CONFIG: экран просит, выполняет main (он владеет
# MetaStore и сохранением user://).
signal progress_reset_requested()

var _layer: CanvasLayer
var _font: Font
var _current_screen: TerminalScreen


func build(layer: CanvasLayer, font: Font) -> void:
	_layer = layer
	_font = font


func transition_to(screen: TerminalScreen) -> void:
	if _current_screen and is_instance_valid(_current_screen):
		_current_screen.queue_free()
	_current_screen = screen
	screen.set_terminal_font(_font)
	_layer.add_child(screen)


# Текущий экран или null (магазин обновляет витрину через has_method("apply_meta")).
func current_screen() -> TerminalScreen:
	return _current_screen


# Снять экран (перед прямым входом в игру из signal-обработчика).
func clear_screen() -> void:
	if _current_screen and is_instance_valid(_current_screen):
		_current_screen.queue_free()
		_current_screen = null


func show_boot() -> void:
	# Тип — Variant: load() не даёт анализатору класса экрана (preload ложно
	# валил --check-only, см. заголовок файла).
	var boot: Variant = load("res://scripts/screens/boot_screen.gd").new()
	boot.boot_finished.connect(main_menu_requested.emit)
	transition_to(boot)


func show_main_menu(unlocks: PackedStringArray = PackedStringArray()) -> void:
	var m: Variant = load("res://scripts/screens/main_menu.gd").new()
	m.menu_action.connect(menu_action.emit)
	# set_unlocks до add_child: _ready() построит список уже с пунктами
	# разблокировки (пост-победные экраны, этап 4б).
	m.set_unlocks(unlocks)
	transition_to(m)


# Пост-победный экран-заглушка (log.txt / system check / stress test).
# on_back — продолжение после выхода: в меню или возврат в забег (решает
# main.gd; buy_handler в show_system_update — тот же паттерн коллбэка).
func show_unlock_stub(kind: String, snapshot: Dictionary, on_back: Callable) -> void:
	var m: Variant = load("res://scripts/screens/unlock_stub.gd").new()
	m.setup(kind, snapshot)
	m.back_requested.connect(on_back)
	transition_to(m)


func show_config(settings: SettingsIO) -> void:
	var m: Variant = load("res://scripts/screens/config_menu.gd").new()
	m.set_bindings(settings.binding_answer1, settings.binding_answer2)
	m.set_settings(settings.music_volume, settings.sfx_volume, settings.crt_enabled, settings.music_fx_enabled, settings.fx_reactivity)
	m.back_requested.connect(main_menu_requested.emit)
	m.bindings_changed.connect(bindings_changed.emit)
	m.settings_changed.connect(settings_changed.emit)
	m.progress_reset_requested.connect(progress_reset_requested.emit)
	transition_to(m)


func show_help(settings: SettingsIO) -> void:
	var m: Variant = load("res://scripts/screens/help_screen.gd").new()
	m.set_bindings(settings.binding_answer1, settings.binding_answer2)
	m.back_requested.connect(main_menu_requested.emit)
	transition_to(m)


func show_system_update(snapshot: Dictionary, buy_handler: Callable,
		debug_free: bool = false) -> void:
	var m: Variant = load("res://scripts/screens/system_update.gd").new()
	m.buy_handler = buy_handler
	m.debug_free = debug_free
	m.back_requested.connect(main_menu_requested.emit)
	m.debug_free_requested.connect(debug_free_requested.emit)
	# apply_meta до add_child: _ready() построит витрину уже с данными.
	m.apply_meta(snapshot)
	transition_to(m)


func show_end_cutscene(bytes_earned: int, on_finish: Callable = Callable()) -> void:
	var m: Variant = load("res://scripts/screens/end_cutscene.gd").new()
	m.bytes_earned = bytes_earned
	# Финал L4 обязан успеть показать экран стресс-теста перед меню (§1),
	# поэтому у вызывающего есть свой on_finish; без него — прежнее меню.
	if on_finish.is_valid():
		m.cutscene_finished.connect(on_finish)
	else:
		m.cutscene_finished.connect(main_menu_requested.emit)
	transition_to(m)


func show_lose_cutscene(reason: String, failed_level: int, progress_pct: int,
		bytes_earned: int, bytes_balance: int) -> void:
	var m: Variant = load("res://scripts/screens/lose_cutscene.gd").new()
	m.reason = reason
	m.failed_level = failed_level
	m.progress_pct = progress_pct
	m.bytes_earned = bytes_earned
	m.bytes_balance = bytes_balance
	m.restart_requested.connect(restart_requested.emit)
	m.menu_requested.connect(main_menu_requested.emit)
	m.shop_requested.connect(shop_requested.emit)
	transition_to(m)


func show_shift_complete(completed_level: int, progress_pct: int, bytes_earned: int) -> void:
	var m: Variant = load("res://scripts/screens/shift_complete.gd").new()
	m.completed_level = completed_level
	m.progress_pct = progress_pct
	m.bytes_earned = bytes_earned
	m.restart_requested.connect(restart_requested.emit)
	m.menu_requested.connect(main_menu_requested.emit)
	transition_to(m)
