class_name SessionRules
extends RefCounted
# Правила забега по новой уровневой прогрессии: таймер уровня, очки к цели,
# активные моды, экономика байтов. Забег — последовательность уровней 1–4 из
# каталога Levels (level_balance.md §1): провал перезапускает ТЕКУЩИЙ уровень,
# победа на L4 открывает финал. Таймер уровня только убывает, бонусов за
# ответы нет; ошибка без backup фатальна (backup вернётся на этапе 4а).
# Нод не строит и экранами не рулит: зависимости получает ссылками, сохранение
# конфига и показ катсцены запрашивает сигналами. Вся витрина (квадранты,
# индикаторы HUD, баннеры, фидбек ответа) — у SessionPresentation: здесь только
# решение, ЧТО показать. Публичный контракт (handle_answer / start_level /
# end_game и обработчики сценных таймеров) остаётся фасадом в main.gd — сюда
# заходят только через него.

# Первый играбельный уровень: Boot (индекс 0) — обучение, в забег ещё не
# входит (выбор уровней из сохранений — этап 3). Источник — Levels.FIRST_PLAYABLE.
const FIRST_PLAYABLE_LEVEL := Levels.FIRST_PLAYABLE

# Окно реакции на мусор, с: засчитанное молчание (таймер сцены GarbageTimer).
const GARBAGE_TIMEOUT := 0.75

const QUADRANT_ORDER := [0, 1, 3, 2]

const ANSWER_FEEDBACK_DELAY := 0.10
# Окно молчания после старта уровня: клик-рестарт (или его второй такт
# двойного клика) не должен превращаться в ответ на первом символе.
const START_INPUT_GRACE := 0.35

# Забег завершён: main.gd показывает катсцену (level_complete/fail_error/
# timeout/aborted). Второй аргумент — номер уровня (старый индекс этапа из
# комбо выведен; трёхаргументная форма сохранена ради контракта проб).
signal run_finished(reason: String, level_index: int, progress_pct: int)
# Конфиг с обновлённым балансом байтов нужно сохранить на диск.
signal save_requested()

# ---------- Зависимости (заполняет main.gd) ----------
var host: Node                 # владелец дерева: get_tree() для пауз/грейса
var meta: MetaStore            # владелица прогресса v2: байты, покупки, статистика
var presenter: SessionPresentation  # витрина забега: квадранты/HUD/баннеры
var countdown_timer: Timer
var garbage_timer: Timer

# ---------- Состояние забега ----------
var active := false
var paused: bool = false
var level_index: int = FIRST_PLAYABLE_LEVEL
# combo — очки ТЕКУЩЕГО уровня. Имя сохранено контрактом live-проб
# (tools/probe_state.md); старая семантика «комбо-этапы» удалена.
var combo := 0
var time_limit: float = 0.0
var timer_value: float = 0.0
var current_item: Dictionary = {}
var current_quadrant := -1
var order_index := 0
var waiting_for_garbage := false
var run_bytes: int = 0             # заработано в текущем забеге
var debug_run: bool = false        # F3-старт: байты не начисляются
var debug_start_level: int = FIRST_PLAYABLE_LEVEL
# Поколение забега: корутина, дождавшаяся в чужом забеге, обязана отвалиться,
# а не двигать состояние нового (вход через F3-меню или ESC+рестарт).
var _run_seq := 0
var _answer_locked: bool = false


# ---------- Старт уровня ----------
func start_level(level: int = -1, debug := false) -> void:
	_run_seq += 1
	debug_run = debug
	run_bytes = 0
	var pick: int = debug_start_level if level < 0 else level
	level_index = clampi(pick, FIRST_PLAYABLE_LEVEL, Levels.LEVELS.size() - 1)
	debug_start_level = level_index

	countdown_timer.stop()
	garbage_timer.stop()
	countdown_timer.paused = false
	garbage_timer.paused = false
	paused = false
	presenter.set_pause_visible(false)
	# Окно молчания на старт: клик, которым рестартнули уровень (он же кнопка
	# ответа), и второй такт двойного клика не должны стать ответом.
	_answer_locked = true
	var grace_seq := _run_seq
	var grace := host.get_tree().create_timer(START_INPUT_GRACE)
	# Гард поколения: при быстром рестарте (в окне 0.35 с) лямбда прошлой
	# корутины не имеет права разблокировать ответы НОВОГО забега.
	grace.timeout.connect(func() -> void:
		if grace_seq == _run_seq:
			_answer_locked = false)

	active = true
	combo = 0
	time_limit = Levels.time_limit(level_index)
	timer_value = time_limit
	order_index = 0
	current_quadrant = -1
	current_item = {}
	waiting_for_garbage = false

	# TODO(фаза звука): привязка треков к уровням (level_balance.md §6a п.4);
	# до неё забег играет в тишине (SFX.MASTER_MUTE).
	# Полосы HUD пересобираются под уровень: лимит времени и цель очков.
	presenter.rebind_bars(time_limit, Levels.target(level_index))
	# Баннеры порогов, уже перескоченных на старте, помечаются объявленными.
	presenter.reset_mod_flashes(level_index, combo)

	update_timer_display()
	update_combo_display()
	_update_bytes_display()

	var first_item: Dictionary = TaskGen.generate_level_item(level_index, combo)
	current_item = first_item
	_apply_item(first_item, QUADRANT_ORDER[0])
	order_index = 1
	# Boot (time_limit = 0) стартуется без обратного отсчёта; играбельные
	# уровни 1–4 всегда с таймером (Levels.LEVELS).
	if time_limit > 0.0:
		countdown_timer.start(1.0)


# ---------- Обработка ответа ----------
# F4 — дебаг-пауза: гейта `if paused: return` здесь НЕТ намеренно
# (решение владельца 2026-11-14) — засчитывание ответов на паузе нужно для
# ручного тестирования. Фича removal при релизе, вместе с debug-меню F3.
func handle_answer(button: int) -> void:
	if not active:
		return
	if _answer_locked:
		return

	if waiting_for_garbage:
		# Нажатие на мусор — ошибка. Backup-линейка ещё не подключена
		# (этап 4а), поэтому, как и у простого неверного ответа, фатально.
		garbage_timer.stop()
		waiting_for_garbage = false
		SFX.error()
		end_game("fail_error")
		return

	if current_quadrant == -1 or current_item.is_empty():
		return
	if current_item["type"] == "garbage":
		return

	# correct_answer возвращает null (нет ответа/мусор) либо номер кнопки.
	var correct: Variant = TaskGen.correct_answer(current_item, current_quadrant)
	if correct == null:
		return

	if button == int(correct):
		SFX.key()
		combo += 1
		# TODO(этап 4а): курс байтов — MetaStore.byte_gain()/byte_drop_chance()
		# (bytes+/bytes%). Пока база каталога; старая этапная статистика
		# ответов выведена (новый учёт — record_level_run в end_game).
		# F3-забег — вне прогрессии: байты не начисляются, чтобы обход
		# нельзя было перепутать с честным забегом.
		var gained: int = 0 if debug_run else Levels.BYTE_GAIN_BASE
		run_bytes += gained
		update_combo_display()
		_flash_byte_gain(gained)
		if combo >= Levels.target(level_index):
			end_game("level_complete")
			return
		# Время за верный ответ НЕ добавляется: таймер уровня только убывает
		# (решение владельца, level_balance.md §7).

		# Фидбек: вдавливаем символ и слегка крутим экран.
		_answer_locked = true
		presenter.play_correct_feedback(current_quadrant)
		var seq := _run_seq
		await host.get_tree().create_timer(ANSWER_FEEDBACK_DELAY).timeout
		# host жив (normal path: main не удаляется во время забега), но после
		# await забег мог оборваться (ESC/таймаут) или начаться новый (F3).
		if not is_instance_valid(host) or seq != _run_seq or not active:
			return
		_answer_locked = false
		show_next_item()
	else:
		SFX.error()
		# Первая ошибка фатальна: backup+/таймерные вычеты — этап 4а,
		# защита Boot — этап 4б.
		end_game("fail_error")


# ---------- Таймеры ----------
func tick_countdown() -> void:
	timer_value -= 1.0
	if timer_value <= 0.0:
		timer_value = 0.0
		update_timer_display()
		end_game("timeout")
		return
	update_timer_display()


func tick_garbage() -> void:
	waiting_for_garbage = false
	show_next_item()


# ---------- Пауза ----------
func toggle_pause() -> void:
	# F4 — дебаг-пауза: засчитывание ответов на паузе намеренно не блокируется
	# (см. комментарий над handle_answer); removal вместе с F3 при релизе.
	if not active:
		return
	paused = not paused
	countdown_timer.paused = paused
	garbage_timer.paused = paused
	presenter.set_pause_visible(paused)


# ---------- Отображение ----------
# Решение, ЧТО показать, остаётся здесь; как именно оно ложится на квадранты —
# SessionPresentation.show_item. Возвращает флаг «мусора»: таймер ожидания
# реакции — состояние забега, поэтому заводим его тут, а не в витрине.
func _apply_item(item: Dictionary, quad_index: int) -> void:
	current_item = item
	if presenter.show_item(item, quad_index, current_quadrant):
		waiting_for_garbage = true
		garbage_timer.start(GARBAGE_TIMEOUT)
	current_quadrant = quad_index


func show_next_item() -> void:
	if waiting_for_garbage:
		return
	var item: Dictionary = TaskGen.generate_level_item(level_index, combo)
	_apply_item(item, _take_quadrant())
	presenter.flash_new_modifiers(level_index, combo)


# Угол показа следующего задания (побочно двигает круговой индекс).
# Поле всегда сетка 2×2 (морфинг FULL выведен с этапами): «ПОРЯДОК-» при
# активном моде уровня подкидывает случайный угол с шансом
# Levels.RANDOM_QUAD_CHANCE, ниже порога — строгий круговой порядок.
func _take_quadrant() -> int:
	if _random_quadrant_next():
		return QUADRANT_ORDER[randi() % QUADRANT_ORDER.size()]
	var quad: int = QUADRANT_ORDER[order_index]
	order_index = (order_index + 1) % QUADRANT_ORDER.size()
	return quad


func _random_quadrant_next() -> bool:
	var mods: Dictionary = TaskGen.mods_active(level_index, combo)
	return bool(mods.get("randomQuadrant", false)) and randf() < Levels.RANDOM_QUAD_CHANCE


# ---------- Завершение ----------
func end_game(reason: String) -> void:
	if not active:
		return
	active = false
	countdown_timer.stop()
	garbage_timer.stop()
	# Снимаем паузу целиком: ESC из состояния F4-паузы обязан оставить
	# честное состояние — иначе фасадный `paused` (probe) врёт во время
	# катсцены, а garbage_timer остаётся paused = true в обход start_level.
	paused = false
	garbage_timer.paused = false
	presenter.set_pause_visible(false)
	# Снимаем заморозку: таймер всё равно остановлен, но оставленный
	# countdown paused = true запутал бы следующий старт, если бы он
	# пришёлся в обход start_level (внешние провы).
	countdown_timer.paused = false
	waiting_for_garbage = false
	presenter.clear_quadrants()

	var progress_pct: int = _progress_pct()

	# Зарплата забега уходит в общий кошелёк и сохраняется (MetaStore v2).
	# run_bytes не обнуляем: катсцены печатают её как «SALARY»,
	# старт нового уровня сбросит.
	if run_bytes > 0:
		meta.add_bytes(run_bytes)
	# Прогрессия v2 (этап 3): только фактические забеги — F3 (debug_run) вне
	# статистики и не отмечает уровни пройденными.
	if not debug_run:
		# TODO(этап 4а): с backup+/backup% заменить бинарный счётчик на
		# фактическое число ошибок забега (поле ошибок в SessionRules).
		var run_errors: int = 1 if reason == "fail_error" else 0
		meta.record_level_run(level_index, combo, run_errors, run_bytes)
		if reason == "level_complete":
			meta.mark_cleared(level_index)
	save_requested.emit()

	run_finished.emit(reason, level_index, progress_pct)


# ---------- Обновление верхних полосок (формат и вывод — у SessionPresentation) ----------
func update_timer_display() -> void:
	# Кламп в границах лимита уровня: бар (max_value = time_limit) не должен
	# «врать» ни при каком значении; без таймера (Boot) поле остаётся нулевым.
	timer_value = clampf(timer_value, 0.0, maxf(time_limit, 0.0))
	presenter.push_timer(timer_value)


func update_combo_display() -> void:
	presenter.push_combo(combo, _progress_pct())


func _progress_pct() -> int:
	var target: int = maxi(Levels.target(level_index), 1)
	return clampi(int(round(float(combo) * 100.0 / float(target))), 0, 100)


# ---------- Экономика байтов на HUD (формат строки — у витрины) ----------
func _update_bytes_display() -> void:
	presenter.push_bytes(meta.balance(), run_bytes, debug_run)


func _flash_byte_gain(amount: int) -> void:
	presenter.flash_byte_gain(amount, meta.balance(), run_bytes, debug_run)
