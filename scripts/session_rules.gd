class_name SessionRules
extends RefCounted
# Правила забега по новой уровневой прогрессии: таймер уровня, очки к цели,
# активные моды, экономика байтов. Забег — последовательность уровней 1–4 из
# каталога Levels (level_balance.md §1): провал перезапускает ТЕКУЩИЙ уровень,
# победа на L4 открывает финал. Таймер уровня только убывает, бонусов за
# ответы нет; ошибка считается по backup-линейке (уровень 4а): без backup+
# первая фатальна, пережитая вычитает время уровня (level_balance.md §2).
# Нод не строит и экранами не рулит: зависимости получает ссылками, сохранение
# конфига и показ катсцены запрашивает сигналами. Вся витрина (квадранты,
# индикаторы HUD, баннеры, фидбек ответа) — у SessionPresentation: здесь только
# решение, ЧТО показать. Публичный контракт (handle_answer / start_level /
# end_game и обработчики сценных таймеров) остаётся фасадом в main.gd — сюда
# заходят только через него.

# Первый уровень основного забега: индекс 0 — Boot (играбельное обучение ДО
# главного меню, этап 4б): в прогрессию меню не входит, байтов не даёт,
# ошибки не фатальны. Источник — Levels.FIRST_PLAYABLE.
const FIRST_PLAYABLE_LEVEL := Levels.FIRST_PLAYABLE

# Окно реакции на мусор, с: засчитанное молчание (таймер сцены GarbageTimer).
const GARBAGE_TIMEOUT := 0.75

const QUADRANT_ORDER := [0, 1, 3, 2]

const ANSWER_FEEDBACK_DELAY := 0.10
# Окно молчания после СТАРТА уровня: клик-рестарт (или его второй такт
# двойного клика) не должен превращаться в ответ на первом символе.
const START_INPUT_GRACE := 0.35
# То же окно после ПЕРЕЖИТОЙ ошибки: второй такт двойного клика мышью не
# должен съесть вторую ошибку и второй вычет (клавиши защищены event.echo,
# тач — гейтом _touch_down; мышь — нет, main.gd). Короче стартового: повтор
# намерения ответить по тому же символу легитимен (ревью 4а, серьёзная №1).
const ERROR_RETRY_GRACE := 0.15

# Забег завершён: RunFlow показывает катсцену (level_complete/fail_error/
# timeout/aborted). Второй аргумент — номер уровня (старый индекс этапа из
# комбо выведен; трёхаргументная форма сохранена ради контракта проб).
signal run_finished(reason: String, level_index: int, progress_pct: int)
# Конфиг с обновлённым балансом байтов нужно сохранить на диск.
signal save_requested()
# Износ CRT-монитора (слушает CrtDirector): прогресс таймера забега 0..1
# (1 = таймер истёк; на уровнях без таймера — всегда 0, Boot не «сбоит»).
signal run_progress_changed(progress: float)
# Засчитанная ошибка вне обучения (слушает CrtDirector): резкий импульс
# аппаратного сбоя и всплеск порчи символов.
signal run_error_committed()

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
# Ошибки ТЕКУЩЕЙ попытки уровня (сброс в start_level): backup+ задаёт,
# сколько из них переживаются; в end_game уходят в статистику забега.
var run_errors := 0
# Оставшиеся символы цепочки автоответов (chain+; roll — после верного
# ответа, level_balance.md §5 chain%/chain+).
var _chain_left := 0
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
# Счётчик показанных символов: гард реролл-надзирателя (этап 5) — тик
# действует, только если загаданный символ всё ещё лежит в квадранте.
var _item_id: int = 0


# ---------- Старт уровня ----------
func start_level(level: int = -1, debug := false) -> void:
	_run_seq += 1
	debug_run = debug
	run_bytes = 0
	var pick: int = debug_start_level if level < 0 else level
	# Нижняя граница — 0: Boot играбелен как обучение (main запускает сам,
	# F3 — по кнопке). Основное меню в забег берёт уровень из
	# MetaStore.first_uncleared_level(), там Boot исключён.
	level_index = clampi(pick, 0, Levels.LEVELS.size() - 1)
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
	run_errors = 0
	_chain_left = 0
	time_limit = Levels.time_limit(level_index)
	timer_value = time_limit
	order_index = 0
	current_quadrant = -1
	current_item = {}
	waiting_for_garbage = false
	# Этап 5: рестарт (F3) не звал clear и раньше, но теперь в квадранте мог
	# оставаться дозагорающий символ ЗАТУХАНИЕ+ — снимаем поле сразу, пока
	# первый показ нового забега не выбрал квадрант.
	presenter.clear_quadrants()

	# TODO(фаза звука): привязка треков к уровням (level_balance.md §6a п.4);
	# до неё забег играет в тишине (SFX.MASTER_MUTE).
	# Полосы HUD пересобираются под уровень: лимит времени и цель очков.
	presenter.rebind_bars(time_limit, Levels.target(level_index))
	# Баннеры порогов, уже перескоченных на старте, помечаются объявленными.
	presenter.reset_mod_flashes(level_index, combo)

	update_timer_display()
	update_combo_display()
	_update_bytes_display()

	var first_item: Dictionary = _spawn_item()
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
		# Нажатие на мусор — ошибка на общих основаниях (backup-линейка).
		# Пережита — ожидание того же мусора продолжается: символ не «сыгран».
		garbage_timer.stop()
		waiting_for_garbage = false
		SFX.error()
		var fatal: String = _apply_error()
		if fatal != "":
			end_game(fatal)
			return
		waiting_for_garbage = true
		garbage_timer.start(GARBAGE_TIMEOUT)
		_lock_after_error()
		return

	if current_quadrant == -1 or current_item.is_empty():
		return
	if current_item["type"] == "garbage":
		return

	# correct_answer возвращает null (нет ответа/мусор) либо номер кнопки.
	var correct: Variant = TaskGen.correct_answer(current_item, current_quadrant)
	if correct == null:
		return
	# РЕРОЛ+ «местное время койота» (решение владельца 28.11, 2-я партия):
	# в окне REROLL_COYOTE после смены знака ответ по ПРЕДЫДУЩему знаку
	# тоже верный — сносим планку, игрок не виноват в промахе на десятки мс.
	var stale: Variant = _coyote_answer(current_quadrant)
	if stale != null and button == int(stale):
		correct = stale

	if button == int(correct):
		SFX.key()
		if not _credit_correct_answer():
			end_game("level_complete")
			return
		# Время за верный ответ НЕ добавляется: таймер уровня только убывает
		# (решение владельца, level_balance.md §7).

		# Витринный фидбек (белая плашка-«вспышка» 70 мс) снят решением
		# владельца 28.11 (2-я партия): под плашкой пропадала черточка 6/9.
		# Пауза ANSWER_FEEDBACK_DELAY сохранена — темп смены символа не меняется.
		_answer_locked = true
		var seq := _run_seq
		await host.get_tree().create_timer(ANSWER_FEEDBACK_DELAY).timeout
		# host жив (normal path: main не удаляется во время забега), но после
		# await забег мог оборваться (ESC/таймаут) или начаться новый (F3).
		if not is_instance_valid(host) or seq != _run_seq or not active:
			return
		_answer_locked = false
		_roll_chain()
		show_next_item()
	else:
		SFX.error()
		# Последствия ошибки (фатальность/вычет) — в _apply_error. Пережита —
		# символ остаётся на месте: очки не начислены, ответить можно заново
		# (с дебаунсом ERROR_RETRY_GRACE). Черновик поведения, level_balance.md
		# §2 — подтвердить прогонами.
		var fatal: String = _apply_error()
		if fatal != "":
			end_game(fatal)
		else:
			_lock_after_error()


# ---------- Эффекты покупок в забеге (уровень 4а) ----------
# Верный ответ: очко уровня + байты (bytes+ — курс; bytes% — шанс дропа:
# база 50% + 10%/уровень, решение владельца 28.11 2-й партии — прежняя
# «детерминированная база 100%» отменена, §4/§5).
# F3-забег — вне прогрессии: байты не начисляются,
# чтобы обход нельзя было перепутать с честным забегом. Возвращает true,
# если цель уровня ещё НЕ достигнута (бег продолжаться должен).
func _credit_correct_answer() -> bool:
	combo += 1
	var gained: int = 0
	# Boot байтов не даёт (level_balance.md §4, черновик «нет» — §6a п.3 на
	# подтверждение владельца); с 1-го уровня — шанс дропа byte_drop_chance(),
	# курс bytes+ при выпавшем дропе.
	if not debug_run and level_index >= FIRST_PLAYABLE_LEVEL \
			and randf() < meta.byte_drop_chance():
		gained = meta.byte_gain()
	run_bytes += gained
	update_combo_display()
	_flash_byte_gain(gained)
	return combo < Levels.target(level_index)


# Ошибка забега: подсчёт и последствия (level_balance.md §2). Без backup+
# (потолок 0) фатальна с первой; переживаемые — вычет остатка таймера по
# backup%, обнуление таймера вычетом = провал по времени. Возвращает причину
# конца забега ("" — забег продолжается).
func _apply_error() -> String:
	run_errors += 1
	# Обучение (no_lose, §1 doc): ошибка считается в статистику, но не
	# фатальна и ничего не вычитает (таймера на Boot всё равно нет).
	if Levels.no_lose(level_index):
		return ""
	# Монитор реагирует на живую ошибку: импульс сбоя + всплеск порчи глифов
	# (витринный сигнал, слушает CrtDirector; до фатальности/вычета — оба
	# исхода должны дать вспышку).
	run_error_committed.emit()
	if run_errors > meta.error_limit():
		return "fail_error"
	if time_limit > 0.0:
		timer_value -= meta.error_deduct()
		if timer_value <= 0.0:
			timer_value = 0.0
			update_timer_display()
			return "timeout"
		update_timer_display()
	presenter.flash_error_left(maxi(meta.error_limit() - run_errors, 0))
	return ""


# chain%: шанс после верного ответа зажечь цепочку автоответов длиной
# chain+ символов (§5). Бросок — только на верном ответе; без покупок — нет.
func _roll_chain() -> void:
	var length: int = meta.chain_len()
	if length > 0 and randf() < meta.chain_chance():
		_chain_left = length


# Защита от двойного клика после пережитой ошибки (ERROR_RETRY_GRACE):
# лок снимает лямбда с гардом поколения — как стартовый grace, прошлая
# корутина не имеет права разблокировать ответы нового забега.
func _lock_after_error() -> void:
	_answer_locked = true
	var seq := _run_seq
	host.get_tree().create_timer(ERROR_RETRY_GRACE).timeout.connect(
		func() -> void:
			if seq == _run_seq:
				_answer_locked = false)


# ---------- Таймеры ----------
# Гейт active: вне забега обработчик не обязан доверять порядку строк в
# main.end_game (countdown/garbage там остановлены, но внешние провы идут
# напрямую в эти функции).
func tick_countdown() -> void:
	if not active:
		return
	timer_value -= 1.0
	if timer_value <= 0.0:
		timer_value = 0.0
		update_timer_display()
		end_game("timeout")
		return
	update_timer_display()


func tick_garbage() -> void:
	if not active:
		return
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
	var prev_item := current_item
	current_item = item
	# Дублированный символ (§1a ДУБЛЬ+): витрина судит поле display, а его
	# вид зависит от квадранта — финализация до показа (здесь известна и
	# приманка: чужой класс на своём месте не рисуется).
	_item_id += 1
	item["id"] = _item_id
	TaskGen.finalize_display(item, quad_index)
	if presenter.show_item(item, quad_index, current_quadrant):
		waiting_for_garbage = true
		garbage_timer.start(GARBAGE_TIMEOUT)
	_erase_split_residue(prev_item, quad_index)
	current_quadrant = quad_index
	_start_reroll_watch(item, _item_id)


# РАЗДЕЛЕНИЕ+ (§1a, этап 6): один символ занимает две половины поля —
# буква в верхнем квадранте, цифра в нижнем того же столбца. Столбец берётся
# из _take_quadrant: с кумулятивностью (решение владельца 28.11) наследованный
# с L1 ПОРЯДОК- активен на L4 с старта — случайный угол и круговой порядок
# расходуются, как у обычных символов. Ответ судится по precomputed-полям
# (они равны), поэтому current_quadrant = квадрант буквы, а кнопка верна
# одна для обеих половин.
func _apply_split_item(item: Dictionary, q_letter: int, q_digit: int) -> void:
	var prev_item := current_item
	current_item = item
	_item_id += 1
	item["id"] = _item_id
	item["split_digit_quad"] = q_digit
	presenter.show_split_item(item, q_letter, q_digit, current_quadrant)
	_erase_split_residue(prev_item, q_letter, q_digit)
	current_quadrant = q_letter
	_start_reroll_watch(item, _item_id)


# Хвост прошлого РАЗДЕЛЕНИЕ+: show_item снимает только основной prev-квадрант,
# вторую половину (split_digit_quad) убираем явно — если новый символ не
# лёг на её ячейку (тогда её очистил сам показ).
func _erase_split_residue(prev_item: Dictionary, keep_a: int, keep_b: int = -1) -> void:
	var old: int = int(prev_item.get("split_digit_quad", -1))
	if old < 0 or old == keep_a or old == keep_b:
		return
	presenter.clear_quadrant(old)


# РЕРОЛ+ (§1a, этап 5): раз в Levels.REROLL_PERIOD судимый знак активного
# символа заменяется; ответ — по содержимому на момент нажатия, поэтому
# пересчёт идёт в данных (TaskGen.reroll_item), а витрина только обновляет
# глиф. Тайминг — на create_timer: как и автоответ цепочки, тик переживает
# дебаг-паузу F4 (решение владельца 28.11, level_balance.md §6a п.7).
# Надзиратор ставится только на символы с флагом is_reroll (бросок
# REROLL_CHANCE в генераторе — решение владельца 28.11, 2-я партия: мод как
# прочие, не на каждом символе; спец-символы L4 не реролятся). Такой символ
# не затухает (fade × reroll исключены на витрине), поэтому прежняя
# заморозка «не менять невидимый знак» (сверка elapsed с FADE_DURATION)
# выведена как недостижимая. Гарды: поколение забега, идентичность символа
# (id) и активность.
func _start_reroll_watch(item: Dictionary, item_id: int) -> void:
	if not bool(item.get("is_reroll", false)):
		return
	if String(item.get("type", "")) != "letter" or bool(item.get("is_chain", false)):
		return
	# Спец-символы L4 (этап 6) не реролятся: твин переписывает одноячеечное
	# поле display, а split/common живут в двух половинах/длинной строке —
	# витрина не синхронизируется. Генератор флаг им не выставляет — это
	# защитный повтор (данные могут прийти и из future-путей).
	if (bool(item.get("is_split", false))
			or bool(item.get("is_common", false))
			or int(item.get("shift_mark", -1)) >= 0):
		return
	var run_seq := _run_seq
	while true:
		await host.get_tree().create_timer(Levels.REROLL_PERIOD).timeout
		if not is_instance_valid(host) or run_seq != _run_seq or not active:
			return
		if int(current_item.get("id", -1)) != item_id:
			return
		# «Местное время койота» (решение владельца 28.11, 2-я партия): до
		# смены знака снимаем снимок судимых ответов — handle_answer ещё
		# Levels.REROLL_COYOTE секунд принимает ответ по ПРЕДЫДУЩему знаку.
		current_item["prev_answer_top"] = int(current_item["answer_top"])
		current_item["prev_answer_bottom"] = int(current_item["answer_bottom"])
		current_item["coyote_until"] = Time.get_ticks_msec() + int(Levels.REROLL_COYOTE * 1000.0)
		TaskGen.reroll_item(current_item)
		TaskGen.finalize_display(current_item, current_quadrant)
		presenter.push_item_text(current_item, current_quadrant)


# Ответ «койота» — судимый до последнего реролла, если окно активно; иначе
# null. Ключ по позиции квадранта (верх судит букву, низ — цифру), как в
# TaskGen.correct_answer.
func _coyote_answer(quad: int) -> Variant:
	if current_item.is_empty():
		return null
	var until: int = int(current_item.get("coyote_until", -1))
	if until < 0 or Time.get_ticks_msec() >= until:
		return null
	var key := "prev_answer_top" if quad < 2 else "prev_answer_bottom"
	if not current_item.has(key):
		return null
	return int(current_item[key])


func show_next_item() -> void:
	if waiting_for_garbage:
		return
	if _chain_left > 0:
		_chain_left -= 1
		_show_chain_item()
	else:
		var item: Dictionary = _spawn_item()
		if bool(item.get("is_split", false)):
			# §1a РАЗДЕЛЕНИЕ+ (этап 6): буква — в верхнюю половину столбца,
			# цифра — в нижнюю; столбец (а с ним ПОРЯДОК-/круговой порядок)
			# выбирает штатный _take_quadrant.
			var col := _take_quadrant()
			_apply_split_item(item, col if col < 2 else col - 2,
					col + 2 if col < 2 else col)
		else:
			_apply_item(item, _take_quadrant())
	# Баннер порога — после показа символа (порядок наследуется): цепочный
	# вызов ниже по корутине не блокирует этот код (await внутри — позже).
	presenter.flash_new_modifiers(level_index, combo)


# Символ забега: err% (магазин) — шанс «чистого» символа без активных модов
# уровня (§5). Бросок здесь: TaskGen статический и покупок не знает.
func _spawn_item() -> Dictionary:
	return TaskGen.generate_level_item(level_index, combo, randf() < meta.clean_chance())


# Цепочный символ (§1a п.4, решение владельца): зелёный, ввода не требует —
# ответы залочены, через Levels.CHAIN_ANSWER_DELAY после появления игра сама
# засчитывает верный ответ и переходит к следующему символу. Гард поколения
# обычный: ESC/новый забег в паузе цепочки обязан остановить корутину.
func _show_chain_item() -> void:
	var item: Dictionary = TaskGen.generate_chain_item(level_index)
	_answer_locked = true
	_apply_item(item, _take_quadrant())
	var seq := _run_seq
	await host.get_tree().create_timer(Levels.CHAIN_ANSWER_DELAY).timeout
	if not is_instance_valid(host) or seq != _run_seq or not active:
		return
	_answer_locked = false
	if _credit_correct_answer():
		show_next_item()
	else:
		end_game("level_complete")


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
		# Ошибки — фактическое число попыток этого уровня (поле run_errors):
		# с backup+ забег переживает ошибки и всё равно может победить,
		# бинарный счётчик эпохи «первая ошибка фатальна» выведен.
		meta.record_level_run(level_index, combo, run_errors, run_bytes)
		if reason == "level_complete":
			# Boot (индекс 0) — не в levels_cleared, а в флаг boot_done:
			# гейт главного меню (этап 4б, комментарий MetaStore).
			if level_index < FIRST_PLAYABLE_LEVEL:
				meta.complete_boot()
			else:
				meta.mark_cleared(level_index)
	save_requested.emit()

	run_finished.emit(reason, level_index, progress_pct)


# ---------- Обновление верхних полосок (формат и вывод — у SessionPresentation) ----------
func update_timer_display() -> void:
	# Кламп в границах лимита уровня: бар (max_value = time_limit) не должен
	# «врать» ни при каком значении; без таймера (Boot) поле остаётся нулевым.
	timer_value = clampf(timer_value, 0.0, maxf(time_limit, 0.0))
	presenter.push_timer(timer_value)
	# Прогресс износа монитора (слушает CrtDirector): без таймера (Boot) — всегда 0.
	if time_limit > 0.0:
		run_progress_changed.emit(clampf(1.0 - timer_value / time_limit, 0.0, 1.0))
	else:
		run_progress_changed.emit(0.0)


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
