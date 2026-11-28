extends Control
# Оркестратор сцены Main: состояние приложения (State), ввод, коммутация
# модулей и тонкие фасады публичного контракта (Main.tscn и проб
# tools/probe_state.md обращаются именно сюда).
# Правила забега — SessionRules (витрина забега — SessionPresentation),
# маршрутизация финалов/входов в забег — RunFlow,
# экраны — ScreenRouter, HUD-ноды — HudBuilder, конфиг user:// — SettingsIO.
# Мета-прогрессия — MetaStore, музыка — MusicDeck. Попапы-подсказки из игры
# убраны (фидбек 2026-11-14): объявление — только белыми баннерами (HudBuilder).

# Встроенный мышиный путь ответа в забеге (номер кнопки -> номер ответа).
const MOUSE_ANSWERS := {MOUSE_BUTTON_LEFT: 2, MOUSE_BUTTON_RIGHT: 1}
# Тач-путь ответа (сборка под Android): доля ширины экрана, левее границы —
# ответ 1, правее — ответ 2 (зеркально мыши: ЛКМ=2, ПКМ=1).
const TOUCH_SIDE_RATIO := 0.5
# Палец удерживается на экране: ни эмулируемый тачем клик мыши, ни
# клавиши-биндинги не должны давать второй ответ (одно касание = один ответ).
var _touch_down: bool = false

enum State { BOOT, MENU, CONFIG, HELP, GAME, CUTSCENE, SHOP }
var current_state: int = State.BOOT

@onready var quadrants: Array = [
	$Margin/VBox/Grid/Quadrant0,
	$Margin/VBox/Grid/Quadrant1,
	$Margin/VBox/Grid/Quadrant2,
	$Margin/VBox/Grid/Quadrant3
]
@onready var garbage_timer: Timer = $GarbageTimer
@onready var countdown_timer: Timer = $CountdownTimer
# Поле квадрантов: обычный Control, раскладкой рулит StageLayout (фикс.
# сетка 2×2), поэтому здесь только ссылка на узел.
@onready var field_grid: Control = get_node_or_null("Margin/VBox/Grid") as Control

# Прогресс v2 (этап 3): байты, пройденные уровни, покупки магазина, статистика.
var _meta := MetaStore.new()      # владелица прогресса + правила покупок

# Музыка (intro->loop плееры, трек-лист, громкость).
var _music := MusicDeck.new()

# Дебаг-режим магазина (F2, только OS.is_debug_build()): покупки и снятие
# улучшений без байтов, мимо правил MetaStore. Снимается вместе с F3/F4.
var _debug_free: bool = false

# Модули-хелперы (RefCounted): состояние живёт у них, общение — прямые
# типизированные вызовы и сигналы.
var _settings := SettingsIO.new()
var _hud := HudBuilder.new()
var _router := ScreenRouter.new()
var _session := SessionRules.new()
var _presenter := SessionPresentation.new()
var _layout := StageLayout.new()
# Финалы забега, катсцены, разблокировки и входы в забег (долг №1 ARCHITECTURE,
# этап 6+): маршрутизация вынесена из оркестратора, состояния остаются тут.
var _flow := RunFlow.new()
# CRT-оверлей (переработка FX-слоя, R-035): узел-дирижёр постпроцесса,
# строит свой CanvasLayer; связан с сессией только сигналами ниже.
var _crt: CrtDirector

var _terminal_font: Font = null
var _terminal_font_bold: Font = null

var _margin: Control

# Менеджер экранов.
var _screen_layer: CanvasLayer


# ---------- Состояние забега для live-проб (tools/probe_state.md) ----------
# Живёт в SessionRules; read-only прокси сохраняют контракт отладки /root/Main.
var active: bool:
	get:
		return _session.active


var paused: bool:
	get:
		return _session.paused


var combo: int:
	get:
		return _session.combo


var timer_value: float:
	get:
		return _session.timer_value


var current_item: Dictionary:
	get:
		return _session.current_item


var current_quadrant: int:
	get:
		return _session.current_quadrant


var waiting_for_garbage: bool:
	get:
		return _session.waiting_for_garbage


var _debug_run: bool:
	get:
		return _session.debug_run


func _ready() -> void:
	_settings.load_settings(_meta)
	# Оформление дерева — SceneDresser (долг №1): пару шрифтов сохраняет тут,
	# она нужна роутеру экранов и фолбэку квадрантов.
	var fonts: Array[Font] = SceneDresser.apply_terminal_theme(quadrants)
	_terminal_font = fonts[0]
	_terminal_font_bold = fonts[1]

	_hud.attach(self)
	_hud.terminal_font = _terminal_font
	_hud.create_bars(Levels.time_limit(SessionRules.FIRST_PLAYABLE_LEVEL),
			float(Levels.target(SessionRules.FIRST_PLAYABLE_LEVEL)))

	_music.attach(self)
	_hud.build_debug_menu(_on_debug_start_level)
	_hud.build_pause_indicator()
	_hud.build_error_overlay()
	_hud.build_announce_overlay()
	_hud.build_meta_hud()
	SceneDresser.set_game_input_transparent(self)
	_margin = get_node_or_null("Margin")
	_music.set_volume(_settings.music_volume)
	_apply_sfx_volume()

	# Применяем шрифт ко ВСЕМУ дереву (включая динамически созданные ноды).
	if _terminal_font:
		SceneDresser.apply_font_recursive(self, _terminal_font)

	var margin: Node = _margin
	if margin is MarginContainer:
		margin.add_theme_constant_override("margin_top", 80)
		margin.add_theme_constant_override("margin_bottom", 40)

	_set_game_visible(false)

	_screen_layer = CanvasLayer.new()
	_screen_layer.name = "ScreenLayer"
	_screen_layer.layer = 50
	add_child(_screen_layer)
	_router.build(_screen_layer, _terminal_font)
	# Финалы и входы в забег — RunFlow (долг №1): зависимости и сервисы
	# сцены. Лямбды-сервисы захватывают main (Node, не RefCounted) —
	# обратного удержания модулей не создают.
	_flow.router = _router
	_flow.music = _music
	_flow.session = _session
	_flow.meta = _meta
	_flow.enter_game = func() -> void:
		current_state = State.GAME
		_router.clear_screen()
		_set_game_visible(true)
	_flow.enter_cutscene = func() -> void:
		current_state = State.CUTSCENE
		_set_game_visible(false)
	_flow.start_run = start_game
	_flow.goto_menu = _show_main_menu
	_flow.open_shop = _show_system_update
	_router.main_menu_requested.connect(_show_main_menu)
	_router.menu_action.connect(_on_menu_action)
	_router.restart_requested.connect(_flow.on_restart)
	_router.shop_requested.connect(_flow.on_shop)
	_router.bindings_changed.connect(_on_bindings_changed)
	_router.settings_changed.connect(_on_settings_changed)
	_router.debug_free_requested.connect(_on_debug_free_toggled)
	_router.progress_reset_requested.connect(_on_progress_reset)

	# Забег: зависимости + обработка завершения (катсцены) и сохранения.
	# Витрина забега (квадранты/HUD/баннеры) — у SessionPresentation, сессия
	# решает, что показать, презентатор знает как.
	_presenter.hud = _hud
	_presenter.quadrants = quadrants
	_layout.attach(field_grid, quadrants)
	_session.presenter = _presenter
	_session.host = self
	_session.meta = _meta
	_session.countdown_timer = countdown_timer
	_session.garbage_timer = garbage_timer
	_session.save_requested.connect(_save_settings)
	_session.run_finished.connect(_flow.on_run_finished)

	# CRT-постпроцесс (переработка снятого 28.11 FX-слоя): полноэкранный ЭЛТ
	# + нарастающие с таймером аппаратные сбои. Дирижёр не знает правил
	# забега — получает только витринные сигналы SessionRules; ошибки игрока
	# дают импульс сбоя; мастер-сила — из настроек (CONFIGURATION).
	_crt = CrtDirector.new()
	_crt.name = "CrtDirector"
	add_child(_crt)
	for q in quadrants:
		_crt.add_corruption_target(q.label)
	_crt.add_corruption_target(_hud.bytes_label)
	_crt.add_corruption_target(_hud.progress_label)
	_crt.set_master_intensity(_settings.crt_intensity)
	_session.run_progress_changed.connect(_crt.set_progress)
	_session.run_error_committed.connect(_crt.on_error)
	_session.run_finished.connect(_crt.on_run_finished)

	update_timer_display()
	update_combo_display()

	_show_boot_screen()


func _apply_sfx_volume() -> void:
	# ВАЖНО: только применение громкости. Ранее сюда ошибочно попал хвост
	# _ready(), из-за чего любое изменение настроек перезапускало boot-экран.
	SFX.set_volume(_settings.sfx_volume)


# ---------- Обработчики сцены (коннекты в Main.tscn) ----------
func _on_countdown_tick() -> void:
	_session.tick_countdown()


func _on_garbage_timeout() -> void:
	_session.tick_garbage()


# ---------- Публичный контракт забега (фасады в SessionRules) ----------
# F4 — дебаг-пауза: гейта `if paused: return` здесь НЕТ намеренно
# (решение владельца 2026-11-14) — засчитывание ответов на паузе нужно для
# ручного тестирования. Фича removal при релизе, вместе с debug-меню F3.
func handle_answer(button: int) -> void:
	_session.handle_answer(button)


# Публичное имя start_game сохранено контрактом проб и main-меню; аргумент 1 —
# теперь номер уровня из Levels.LEVELS (-1 = последний выбранный старт).
func start_game(level_index: int = -1, debug: bool = false) -> void:
	_session.start_level(level_index, debug)


func end_game(reason: String) -> void:
	_session.end_game(reason)


func update_timer_display() -> void:
	_session.update_timer_display()


func update_combo_display() -> void:
	_session.update_combo_display()


# ---------- Ввод ----------
func _unhandled_input(event: InputEvent) -> void:
	if current_state != State.GAME:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F3:
			# Debug-меню — только в отладочных сборках.
			if OS.is_debug_build():
				SFX.key()
				_toggle_debug_menu()
			return
		if event.keycode == KEY_F4:
			SFX.key()
			_session.toggle_pause()
			return
		if event.keycode == KEY_ESCAPE:
			SFX.key()
			_abort_game()
			return
		if _hud.debug_menu and _hud.debug_menu.visible:
			return

	# Здесь всегда active == true: end_game() мгновенно переводит current_state
	# в CUTSCENE, а рестарт обрабатывает сам cutscene — мёртвая ветка убрана.

	# Тач как встроенный путь ответа (сборка под Android, фидбек 2026-11-14):
	# касание левой доли экрана -> ответ 1, правой -> ответ 2. Ветка стоит до
	# биндингов: из касания Godot эмулирует клик мыши, и пока палец на экране
	# (_touch_down), все эмулированные мышиные события глушатся — один тап
	# даёт ровно один ответ, по стороне экрана.
	if event is InputEventScreenTouch:
		var st: InputEventScreenTouch = event as InputEventScreenTouch
		_touch_down = st.pressed
		if not st.pressed:
			return
		if _hud.debug_menu and _hud.debug_menu.visible:
			return
		var half: float = get_viewport().get_visible_rect().size.x * TOUCH_SIDE_RATIO
		handle_answer(1 if st.position.x < half else 2)
		get_viewport().set_input_as_handled()
		return

	if _touch_down:
		return

	# Гейт мобильных сборок (Android/iOS). Движок из каждого касания эмулирует
	# клик мыши, и эмулированный PRESS долетает до _unhandled_input РАНЬШЕ
	# оригинального InputEventScreenTouch (трассировка событий 2026-11-14) —
	# без гейта встроенный ответ «ЛКМ=2» срабатывал раньше тач-ветки и ломал
	# тапы по левой доле. На мобильных мышиные ответы (включая биндинги-мышь)
	# отключены целиком: авторитетны доли экрана, клавиши работают как раньше.
	# Тег — строчными: в 4.7 все фичи OS.has_feature регистрозависимые и
	# канонически нижние (core/os/os.cpp, platform/android/os_android.cpp).
	if OS.has_feature("mobile") and event is InputEventMouseButton:
		return

	if _event_matches(event, _settings.binding_answer1):
		handle_answer(1)
		get_viewport().set_input_as_handled()
		return
	if _event_matches(event, _settings.binding_answer2):
		handle_answer(2)
		get_viewport().set_input_as_handled()
		return

	# Мышь как встроенный путь ответа (фидбек 2026-11-14: «мышью должно быть
	# можно играть везде»): ЛКМ -> ответ 2, ПКМ -> ответ 1. Кнопку, которую
	# игрок сам повесил на биндинг, здесь не дублируем — иначе один клик
	# давал бы два разных ответа (свой и встроенный).
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed:
			var mouse_answer: int = _builtin_mouse_answer(mb.button_index)
			if mouse_answer > 0:
				handle_answer(mouse_answer)
				get_viewport().set_input_as_handled()
				return


func _event_matches(event: InputEvent, binding: InputEvent) -> bool:
	if binding == null:
		return false
	if binding is InputEventKey and event is InputEventKey:
		return event.pressed and not event.echo and event.keycode == binding.keycode
	if binding is InputEventMouseButton and event is InputEventMouseButton:
		return event.pressed and event.button_index == binding.button_index
	return false


func _builtin_mouse_answer(button_index: int) -> int:
	if not MOUSE_ANSWERS.has(button_index):
		return 0
	if _binding_uses_mouse_button(button_index):
		return 0
	return int(MOUSE_ANSWERS[button_index])


func _binding_uses_mouse_button(button_index: int) -> bool:
	var bindings: Array = [_settings.binding_answer1, _settings.binding_answer2]
	for b in bindings:
		var mb := b as InputEventMouseButton
		if mb != null and mb.button_index == button_index:
			return true
	return false


func _toggle_debug_menu() -> void:
	if _hud.debug_menu == null:
		return
	_hud.debug_menu.visible = not _hud.debug_menu.visible


func _on_debug_start_level(level_index: int) -> void:
	# Debug-функция доступна только в отладочных сборках (см. KEY_F3 в _unhandled_input).
	if not OS.is_debug_build():
		return
	SFX.key()
	if _hud.debug_menu:
		_hud.debug_menu.visible = false
	start_game(level_index, true)


func _abort_game() -> void:
	if not _session.active:
		return
	# Дальше всё делает end_game — он остановит таймеры, очистит поле
	# и покажет lose_cutscene с причиной "aborted".
	end_game("aborted")


# ---------- Экраны: оркестрация состояний поверх ScreenRouter ----------
func _set_game_visible(v: bool) -> void:
	# Палец мог быть отпущен уже вне GAME (релиз обрабатывает только тач-ветка
	# в секции GAME) — иначе _touch_down залипает и глушит мышь/клавиши до
	# следующего касания. Сбрасываем при любом входе/выходе из геймплея.
	_touch_down = false
	if _margin:
		_margin.visible = v
	_hud.set_game_nodes_visible(v)
	if not v:
		# F3-меню живёт только в геймплее: при любом выходе из него
		# (проигрыш, катсцена, меню) убираем — фидбек 2026-11-14: меню
		# переживало поражение и висело даже над главным меню.
		if _hud.debug_menu:
			_hud.debug_menu.visible = false
	elif _hud.debug_menu and _hud.debug_menu.visible:
		# F3-меню модально блокирует клавиши-ответы (гейт в _unhandled_input);
		# при новом забеге оно обязано быть закрыто — иначе ESC-прерывание с
		# открытым меню оставляло следующий забег «глухим» к клавишам 1/2.
		_hud.debug_menu.visible = false


func _show_boot_screen() -> void:
	current_state = State.BOOT
	_router.show_boot()


func _show_main_menu() -> void:
	# Гейт этапа 4б: пока обучение (Boot L0) не пройдено, меню закрыто —
	# POST-экран и «возврат в меню» с экрана поражения ведут в забег Boot.
	# Сброс прогресса в CONFIG флаг снимает: обучение проходится заново.
	if not _meta.is_boot_done():
		# Отложенный показ здесь не переживёт туториал: pending гасится до
		# return (ревью 4б, М1 — debug-ветка F3-победы до взятия Boot).
		_flow.clear_pending()
		_flow.start_boot()
		return
	_flow.clear_pending()
	current_state = State.MENU
	_music.play("menu")
	_set_game_visible(false)
	_router.show_main_menu(_meta.unlocked_screens())


func _on_menu_action(action: String) -> void:
	match action:
		"start":          _flow.start_from_menu()
		"configuration":  _show_config_menu()
		"system update":  _show_system_update()
		"help":           _show_help_screen()
		# Пост-победные заглушки (этап 4б): пункты появляются только после
		# соответствующей победы — фильтрация в MetaStore.unlocked_screens.
		"log.txt":        _flow.open_unlock("log.txt", _show_main_menu)
		"system check":   _flow.open_unlock("system check", _show_main_menu)
		"stress test":    _flow.open_unlock("stress test", _show_main_menu)
		"exit":           _quit_with_sound()


func _quit_with_sound() -> void:
	_router.clear_screen()
	SFX.shutdown()
	# Слышен только «щелчок» выключения: полный хвост ShutDown.ogg ждать
	# незачем (фидбек: игра закрывалась несколько секунд). Ставим крест на
	# аудио и выходим через 0.6 c.
	var wait: float = minf(SFX.shutdown_length(), 0.6)
	if wait <= 0.0:
		wait = 0.4
	await get_tree().create_timer(wait).timeout
	_stop_all_audio()
	get_tree().quit()


func _stop_all_audio() -> void:
	SFX.stop_all()
	_music.stop_all()


func _notification(what: int) -> void:
	# Крестик окна / Alt+F4: гасим звук до выхода, иначе закрытие висит,
	# пока аудио-драйвер досылает буферы (гул БП играл в цикле).
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_stop_all_audio()
		get_tree().quit()


func _exit_tree() -> void:
	# Страховка от утечек аудио при выходе мимо NOTIFICATION_WM_CLOSE_REQUEST
	# (get_tree().quit() из пробника/катсцены-экрана). SFX — autoload-ребёнок
	# root, при остановке движка он мог быть удалён раньше этой сцены, поэтому
	# за ним смотрим через get_node_or_null: у себя в _exit_tree он гасит всё
	# сам, здесь важен музыкальный дек MusicDeck (он живёт вместе с main).
	if get_node_or_null("/root/SFX") != null:
		SFX.stop_all()
	_music.stop_all()


func _show_config_menu() -> void:
	current_state = State.CONFIG
	_router.show_config(_settings)


func _on_settings_changed(volume: float, sfx_vol: float, crt: float) -> void:
	_settings.music_volume = clampf(volume, 0.0, 1.0)
	_settings.sfx_volume = clampf(sfx_vol, 0.0, 1.0)
	_settings.crt_intensity = clampf(crt, 0.0, 1.0)
	_music.set_volume(_settings.music_volume)
	_apply_sfx_volume()
	if _crt != null and is_instance_valid(_crt):
		_crt.set_master_intensity(_settings.crt_intensity)
	_save_settings()


func _on_bindings_changed(e1: InputEvent, e2: InputEvent) -> void:
	_settings.binding_answer1 = e1
	_settings.binding_answer2 = e2
	_save_settings()


func _on_progress_reset() -> void:
	# Сброс касается только секции [meta] (байты, пройденные уровни, покупки,
	# статистика): звук и биндинги игрока остаются. Экран CONFIG доступен
	# из меню, активного забега в этот момент нет — пересчёт эффектов не нужен.
	_meta.reset()
	_save_settings()
	# Просивший экран сам покажет статус: контракт has_method("on_progress_reset").
	var screen: TerminalScreen = _router.current_screen()
	if screen != null and is_instance_valid(screen) and screen.has_method("on_progress_reset"):
		screen.on_progress_reset()


func _show_help_screen() -> void:
	current_state = State.HELP
	_router.show_help(_settings)


# ---------- Магазин SYSTEM UPDATE ----------
func _show_system_update() -> void:
	current_state = State.SHOP
	_router.show_system_update(_meta.snapshot(), _meta_buy, _debug_free)


func _on_debug_free_toggled() -> void:
	# Дебаг-функция магазина (F2): только отладочные сборки, вместе с F3/F4
	#-remove при релизе. Пересоздаём экран — витрина перестроится с флагом.
	if not OS.is_debug_build():
		return
	_debug_free = not _debug_free
	SFX.key()
	_show_system_update()


func _meta_buy(item: String) -> bool:
	# Правила покупки — в MetaStore (ключи v2 = Levels.SHOP); здесь звук,
	# сохранение и обновление витрины. В дебаг-«бесплатном» режиме — цикл
	# уровня покупки с перекатом в 0, без байтов и мимо can_buy.
	var free_dbg: bool = _debug_free and OS.is_debug_build()
	var ok := _meta.debug_cycle(item) if free_dbg else _meta.try_buy(item)
	if ok:
		_save_settings()
		SFX.key()
	else:
		SFX.error()
	# Обновляем витрину свежим снапшотом (покупка/отказ).
	var screen: TerminalScreen = _router.current_screen()
	if screen and is_instance_valid(screen) and screen.has_method("apply_meta"):
		screen.apply_meta(_meta.snapshot())
	return ok


# ---------- Сохранение конфигурации ----------
func _save_settings() -> void:
	_settings.save_settings(_meta)
