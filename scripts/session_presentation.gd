class_name SessionPresentation
extends RefCounted
# Презентация одного забега: содержимое квадрантов (ItemDisplay), числовые
# индикаторы HUD (таймер/очки/прогресс/байты), полноэкранные баннеры и
# фидбек верного ответа. Правил забега не знает и состояния не держит —
# все значения передаёт SessionRules при каждом вызове. Единственная память —
# _mods_flashed: какие пороги модов ТЕКУЩЕГО уровня уже объявлены в забеге
# (сбрасывается на старте уровня, вызывает SessionRules).
# Имена и пороги модов — каталог Levels (старые MOD_FLASH_NAMES и чтение
# TaskGen.MOD_THRESHOLDS выведены: дубль источника правды). Ноды не создаёт:
# витрина HUD нод — HudBuilder, квадранты приходят из сцены. Геометрия поля
# неизменна (сетка 2×2), её раскладкой рулит StageLayout напрямую из main.gd.

# Зелёный символ цепочки — тот же терминальный зелёный экранов
# (help_screen.GREEN, STYLE.md «90-е/00-е терминал»).
const CHAIN_GREEN := Color(0.4, 1.0, 0.4)
# Красный СМЕЩЕНИЕ+ — тот же терминальный красный ошибок/HUD (hud_builder,
# end_cutscene), константа витрины, не баланс-число.
const SHIFT_RED := Color(0.9, 0.1, 0.1)

var hud: HudBuilder            # полосы/метки/оверлеи — вывод значений
var quadrants: Array = []      # ItemDisplay-узлы из Main.tscn

# Пороги модов уровня, уже объявленные баннером в текущем забеге.
var _mods_flashed: Dictionary = {}
# Активные твины ЗАТУХАНИЯ+ (индекс квадранта -> Tween, этап 5): один
# квадрант — один твин; снятие при показе нового символа и очистке поля.
var _fade_tweens: Dictionary = {}
# Оверлеи СМЕЩЕНИЯ+ (индекс квадранта -> Label, этап 6): красный знак поверх
# штатного label квадранта; живёт в content_root, переживает показ/снятие
# скрытием (чужой item_display не правим).
var _shift_overlays: Dictionary = {}


# ---------- Квадранты ----------
# Показывает задание в квадранте quad_index; prev_quadrant — квадрант прошлой
# задачи (-1, если первой). Эффект ПЕРЕВОРОТ+ — витринный: включён ли мод,
# читается из item.active_mods (данные генератора), частота применения —
# Levels.LETTERS_FX_CHANCE. ЗАТУХАНИЕ+ — тоже витрина (твин непрозрачности);
# поле display приходит уже финализированным под квадрант (ДУБЛЬ+ — решение
# правил, TaskGen.finalize_display вызывается в SessionRules). Возвращает
# true, если выпал «мусор»: таймер реакции и waiting_for_garbage — состояние
# забега, их заводит SessionRules.
func show_item(item: Dictionary, quad_index: int, prev_quadrant: int) -> bool:
	# Оптимизация: раньше трогались все 4 квадранта на каждое задание.
	# Достаточно очистить предыдущий активный и подготовить новый.
	if prev_quadrant >= 0 and prev_quadrant < quadrants.size() and prev_quadrant != quad_index:
		_clear_quadrant(prev_quadrant)

	var quad: Variant = quadrants[quad_index]
	# Снятие старого затухания до показа: символ без ЗАТУХАНИЕ+ обязан
	# родиться непрозрачным, даже если прошлый знак в этом квадранте «догорел».
	_stop_fade(quad_index)
	# Красный знак прошлого СМЕЩЕНИЕ+ не имеет права остаться под новым
	# символом — снятие до отрисовки (применение — в ветке "letter").
	_hide_shift(quad_index)
	quad.clear_item()
	quad.set_transform_effect("none")
	quad.set_active(true)

	var is_garbage := false
	match item["type"]:
		"garbage":
			quad.show_text(item["text"], Color(0.55, 0.55, 0.55))
			SFX.corrupted()
			is_garbage = true
		"letter":
			_render_letter(quad, item)
			var mods: Dictionary = item.get("active_mods", {}) as Dictionary
			# Спец-символы (СМЕЩЕНИЕ+/ОБЩЕЕ+, §1a этап 6) не тускнеют и не
			# переворачиваются: трансформа уводит глиф из-под красного
			# оверлея shift (метрики сняты до неё), а гашение triad/common
			# читается хуже, чем обычный символ. До кумулятивности (решение
			# владельца 28.11) связка была невозможна (fade/flip — чужие
			# уровни), на L4 наследованные моды активны с порога 0 — гард
			# стал живым. Split сюда не доходит (ветка show_split_item).
			var special := int(item.get("shift_mark", -1)) >= 0 \
					or bool(item.get("is_common", false))
			# ДУБЛЬ+ × ПЕРЕВОРОТ+ не сосуществуют на символе (решение владельца
			# 28.11, 2-я партия): трансформа унесла бы и судимый знак, и
			# приманку — «место» дубля читалась бы неверно.
			if not special and not bool(item.get("is_double", false)) \
					and bool(mods.get("flip", false)) and randf() < Levels.LETTERS_FX_CHANCE:
				quad.set_transform_effect(String(TaskGen.random_item(TaskGen.TRANSFORMS)))
			# ЗАТУХАНИЕ+ (§1a, этап 5): гаснет только символ с флагом
			# is_fade (бросок FADE_CHANCE в генераторе — решение владельца
			# 28.11, 3-я партия: раньше тускнел каждый символ после порога).
			# Слот остаётся активным — ответ по памяти. Гаснет content_root
			# (публичное поле item_display; чужой файл не правим). Под
			# РЕРОЛ+ (is_reroll) не гаснет: флаг в генераторе не заводится,
			# гард здесь — защитный повтор (затухание × реролл исключены
			# решением владельца 28.11, 2-я партия).
			if not special and not bool(item.get("is_reroll", false)) \
					and bool(item.get("is_fade", false)):
				_start_fade(quad, quad_index)
			# СМЕЩЕНИЕ+ (§1a, этап 6): ровно один знак символа красный —
			# ответ по выделенному, без инверсии (решение уже в данных,
			# здесь только подсветка индекса item["shift_mark"]).
			var mark := int(item.get("shift_mark", -1))
			if mark >= 0:
				_apply_shift(quad, quad_index, String(item["display"]), mark)

	# Короткий «терминальный бип»: символ не просто появился — он отпечатался.
	SFX.beep()
	return is_garbage


# Чем рисуется буквенный символ (цепочка/красный/обычный) — общая витрина
# показа и РЕРОЛ+-обновления (цветные решения отсюда в push_item_text).
func _render_letter(quad: Variant, item: Dictionary) -> void:
	if bool(item.get("is_chain", false)):
		# Символ цепочки автоответов: зелёный (§1a п.4). Красного и
		# переворота нет — генератор выдал его «чистым».
		quad.show_text(item["display"], CHAIN_GREEN, false)
	elif item["isRed"]:
		quad.show_text(item["display"], Color.BLACK, true)
	else:
		quad.show_text(item["display"], Color.WHITE, false)


# РЕРОЛ+: заменить содержимое уже показанного символа (тот же квадрант,
# то же затухание) — без бипа, очистки и перевыбора трансформы: это не
# новый показ, а жизнь текущего знака (§1a). Вызывает SessionRules.
func push_item_text(item: Dictionary, quad_index: int) -> void:
	if quad_index < 0 or quad_index >= quadrants.size():
		return
	var quad: Variant = quadrants[quad_index]
	if not quad:
		return
	_render_letter(quad, item)


# РАЗДЕЛЕНИЕ+ (§1a, этап 6): буква символа в квадранте q_letter (верхний),
# цифра — в q_digit (нижний). Обе половины — один символ и одна кнопка
# ответа (данные согласованы генератором); мусора и цепочки здесь не бывает,
# возврат garbage-флага не нужен. Бип — один на показ (пара, не два знака).
func show_split_item(item: Dictionary, q_letter: int, q_digit: int,
		prev_quadrant: int) -> void:
	if prev_quadrant >= 0 and prev_quadrant < quadrants.size() \
			and prev_quadrant != q_letter and prev_quadrant != q_digit:
		_clear_quadrant(prev_quadrant)
	var pair := PackedInt32Array([q_letter, q_digit])
	for qi in pair:
		var quad: Variant = quadrants[qi]
		_stop_fade(qi)
		_hide_shift(qi)
		quad.clear_item()
		quad.set_transform_effect("none")
		quad.set_active(true)
	var top: Variant = quadrants[q_letter]
	top.show_text(String(item["letter"]), Color.WHITE, false)
	var bottom: Variant = quadrants[q_digit]
	bottom.show_text(String(item["digit"]), Color.WHITE, false)
	SFX.beep()


# ---------- СМЕЩЕНИЕ+ (этап 6) ----------
# Красный знак — одиночный оверлей поверх штатного label квадранта:
# моноширинный терминальный шрифт (то же допущение, что черточка 6/9 в
# item_display), строка «пробелы + один знак» равной длины при том же
# центрировании ставит знак ровно в свою ячейку; font/size берутся у
# label сразу после show_text (он же их подобран). Оверлей — ребёнок
# content_root, поэтому трансформы и затухание наследует; чужой файл не
# тронут. Витринная вспышка верного ответа (70 мс) снята 28.11 во 2-й партии
# правок — конфликт «красный поверх инверсии» (§6a п.9) закрыт снятием.
func _apply_shift(quad: Variant, quad_index: int, text: String, mark: int) -> void:
	var root: Variant = quad.content_root
	if root == null or mark < 0 or mark >= text.length():
		return
	var ov: Label = _shift_overlays.get(quad_index) as Label
	# content_root создаётся один раз в _ready item_display — смена родителя
	# невозможна, ветка пересоздания чисто защитная (живучесть оверлея не
	# зависит от showing/clearing).
	if ov == null or not is_instance_valid(ov) or ov.get_parent() != root:
		if ov != null and is_instance_valid(ov):
			ov.queue_free()
		ov = Label.new()
		# Имя-маркер: TextCorruptor не портит оверлей СМЕЩЕНИЯ+ (его строка
		# «пробелы + знак» — координатная модель, смена глифа сдвинула бы
		# выделенный ответ).
		ov.name = "ShiftOverlay"
		ov.set_anchors_preset(Control.PRESET_FULL_RECT)
		ov.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ov.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(ov)
		_shift_overlays[quad_index] = ov
	var glyph := PackedStringArray()
	for i in range(text.length()):
		glyph.append(text[i] if i == mark else " ")
	ov.text = "".join(glyph)
	ov.add_theme_font_override("font", quad.label.get_theme_font("font"))
	ov.add_theme_font_size_override("font_size", int(quad.label.get_theme_font_size("font_size")))
	ov.add_theme_color_override("font_color", SHIFT_RED)
	ov.visible = true


func _hide_shift(quad_index: int) -> void:
	if not _shift_overlays.has(quad_index):
		return
	var ov: Label = _shift_overlays[quad_index] as Label
	if ov != null and is_instance_valid(ov):
		ov.visible = false


# ЗАТУХАНИЕ+: плавное гашение знака на всё время жизни символа.
func _start_fade(quad: Variant, quad_index: int) -> void:
	var root: Variant = quad.content_root
	if root == null:
		return
	_stop_fade(quad_index)
	var tw: Tween = quad.create_tween()
	tw.tween_property(root, "modulate:a", 0.0, Levels.FADE_DURATION)
	_fade_tweens[quad_index] = tw


# Снять затухание и вернуть непрозрачность (новый показ/очистка квадранта):
# без этого следующий символ в квадранте родился бы невидимым.
func _stop_fade(quad_index: int) -> void:
	# У Dictionary нет pop (он у Array) — снятие через has/erase.
	if _fade_tweens.has(quad_index):
		var tw: Tween = _fade_tweens[quad_index] as Tween
		_fade_tweens.erase(quad_index)
		if tw != null and tw.is_valid():
			tw.kill()
	if quad_index < 0 or quad_index >= quadrants.size():
		return
	var quad: Variant = quadrants[quad_index]
	if quad and quad.content_root != null:
		quad.content_root.modulate = Color.WHITE


# Итог забега / прерывание: снять содержимое со всех квадрантов.
# Тип элемента — Variant: у item_display.gd нет class_name (файл чужой,
# не правим), точный тип анализатору недоступен.
func clear_quadrants() -> void:
	for i in quadrants.size():
		_clear_quadrant(i)


# Витринный фидбек верного ответа снят решением владельца 28.11 (2-я партия):
# белая плашка-«инверсия» на 70 мс делала невидимой черточку различения 6/9
# (она красится в _label_color и под плашкой остаётся белой). Ответ теперь
# подтверждают звук, продвижение символа и счёт; метод-посредник удалён —
# единственный вызов был из SessionRules.handle_answer.
func _clear_quadrant(index: int) -> void:
	# Снятие затухания — до очистки: следующий символ в квадранте обязан
	# родиться непрозрачным (_stop_fade возвращает modulate = WHITE).
	_stop_fade(index)
	_hide_shift(index)
	var prev: Variant = quadrants[index]
	prev.clear_item()
	prev.set_active(false)
	prev.set_transform_effect("none")


# Публичный съём одного квадранта: вторая половина прошлого РАЗДЕЛЕНИЕ+
# выпадает из штатной prev_quadrant-логики (показ снимает только основной
# квадрант) — её убирает SessionRules.
func clear_quadrant(index: int) -> void:
	if index >= 0 and index < quadrants.size():
		_clear_quadrant(index)


# ---------- Индикаторы HUD (тексты готовит здесь, значения даёт SessionRules) ----------
# Пересборка полос под уровень на старте: длина таймера — time_limit уровня
# (0 — таймера нет, полоса прячется; длины клампим к единице, чтобы StatBar
# не делил на ноль), длина прогресса — цель уровня в очках. HudBuilder.
# create_bars идемпотентен: старые StatBar снимаются сам.
func rebind_bars(time_limit: float, target: int) -> void:
	var combo_max: float = float(maxi(target, 1))
	hud.create_bars(maxf(time_limit, 1.0), combo_max)
	if hud.timer_bar:
		hud.timer_bar.visible = time_limit > 0.0


func set_pause_visible(v: bool) -> void:
	if hud.pause_indicator:
		hud.pause_indicator.visible = v


func push_timer(value: float) -> void:
	hud.set_timer_value(value)


func push_combo(combo: int, progress_pct: int) -> void:
	hud.set_combo_value(float(combo))
	hud.set_progress_text("ПРОГРЕСС: %d%%" % progress_pct)


func push_bytes(balance: int, run: int, debug_run: bool) -> void:
	hud.set_bytes_text(bytes_line(balance, run, debug_run))


# Всплывающий «+N B» + пульс счётчика (amount <= 0 — только переклейка строки,
# поведение унаследовано от прежнего _flash_byte_gain).
func flash_byte_gain(amount: int, balance: int, run: int, debug_run: bool) -> void:
	hud.flash_byte_gain(amount, bytes_line(balance, run, debug_run))


# Большая цифра остатка ошибок: вызывается SessionRules._apply_error на
# каждой пережитой ошибке (backup+); при потолке 0 (не куплено) не вызывается —
# первая ошибка фатальна.
func flash_error_left(remaining: int) -> void:
	hud.flash_error_number(remaining)


func bytes_line(balance: int, run: int, debug_run: bool) -> String:
	var text: String = "BYTES: %d" % (balance + run)
	if debug_run:
		text += "   [F3-DEBUG: БЕЗ ПРОГРЕССА]"
	return text


# ---------- Баннеры ----------
# Первый переход порога мода за забег — белый баннер на весь экран. Пороги
# каталога уровня теперь кумулятивны (Levels.mods): унаследованные с прошлых
# уровней стоят на 0 и отмечаются объявленными на старте reset_mod_flashes —
# баннерят только свои пороги при реальном переходе. Имена — Levels.MOD_NAMES_RU.
func flash_new_modifiers(level_index: int, combo: int) -> void:
	var thresholds: Dictionary = Levels.mods(level_index)
	var items: Array = []
	for key in thresholds:
		if _mods_flashed.has(key) or combo < int(thresholds[key]):
			continue
		_mods_flashed[str(key)] = true
		items.append({
			"text": str(Levels.MOD_NAMES_RU.get(key, str(key))),
			"color": Color.WHITE,
			"size": 150,
		})
	if not items.is_empty():
		hud.flash_announcements(items)


# Отметить объявленными все пороги уровня на уровне upto_combo и ниже: так
# старт (combo = 0 или F3-наследие) не получает шквал баннеров за пройденные
# пороги — новые объявятся только при реальном переходе на этом забеге.
func reset_mod_flashes(level_index: int, upto_combo: int) -> void:
	_mods_flashed = {}
	var thresholds: Dictionary = Levels.mods(level_index)
	for key in thresholds:
		if upto_combo >= int(thresholds[key]):
			_mods_flashed[str(key)] = true
