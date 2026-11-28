class_name TextCorruptor
extends Node
# «Порча памяти терминала»: кратковременная (TextCorruptor.RESTORE_SECONDS)
# подмена 1–2 случайных печатных символов в наблюдаемых Label на глифы из
# пула. В связке с CRT-оверлеем создаёт ощущение, что сбоит не только
# монитор, но и сам буфер экрана.
#
# Узел-слушатель: сам ничего не решает, получает «износ» от CrtDirector
# (set_intensity) и импульсы (burst). Целевые метки регистрирует main.gd
# (add_target). Чужие ноды не перестраиваются: меняется только текст.
#
# Безопасность витрины:
# - восстановление пишется, только если метка жива и её текст совпал с
#   испорченным (игра могла перезаписать строку — РЕРОЛ+ / новый символ:
#   тогда повреждённый снимок просто оставляем, своё значение вернёт логика);
# - на одной метке одновременно живёт не более одной порчи (иначе вторая
#   восстановление «закрепило» бы первую);
# - метки СМЕЩЕНИЯ+ (красный оверлей в content_root квадранта) и с активной
#   трансформа-анимацией не трогаются: их координатная модель не рассчитана
#   на смену содержимого (см. комментарий _cell_offset);
# - сдвиг строки на ширину подменённого глифа компенсируется офсетом метки
#   только у меток без rotation/scale (квадранты); у центрированных строк
#   экрана сдвиг симметричен и незаметен — офсет не нужен.

# Пул подмены: ASCII-мусор «битой памяти». «░» отсутствует в HomeVideo и
# рисуется системным фолбэком — как курсор «█» в TerminalScreen (проверено
# зондом: у шрифта нет блочной графики, фолбэк штатный).
const POOL := ["#", "░", "?"]
const RESTORE_SECONDS := 0.2
# Вероятность испортить сразу два глифа (иначе один); при одном редактируемом
# символе в строке всегда один.
const DOUBLE_GLYPH_PROB := 0.25
# Порог значимости компенсации сдвига: меньше — офсет не применяем вовсе.
const OFFSET_EPS := 0.25
# Порог износа, ниже которого память «не сбоит» (меню, старт забега).
const MIN_INTENSITY := 0.22
# Пауза между всплесками порчи: интервал от 1.2 с (сильный износ) до ~8 с
# (слабый); всегда длиннее окна восстановления — строка успевает «починиться».
const GAP_MIN_SECONDS := 1.2
const GAP_MAX_SECONDS := 8.0
# Максимум одновременно испорченных меток (не считая burst-импульсов).
const MAX_ACTIVE := 3

var enabled: bool = true
var targets: Array[Label] = []

var _intensity: float = 0.0
var _gap_left: float = 0.0
# instance_id метки -> [label, original, corrupted]: живые порчи, по одной на метку.
var _active: Dictionary = {}


func _ready() -> void:
	_roll_gap()


func _process(delta: float) -> void:
	if not enabled or _intensity < MIN_INTENSITY:
		return
	_gap_left -= delta
	if _gap_left > 0.0:
		return
	_roll_gap()
	if _active.size() < MAX_ACTIVE:
		_corrupt_once()


# Порчи, не дожидаясь штатного расписания: 1–2 всплеска в такт импульсу сбоя
# монитора (вызывает CrtDirector на спайке и на ошибке игрока).
func burst(strength: float) -> void:
	if not enabled:
		return
	var times: int = 2 if strength > 0.6 else 1
	for i in times:
		if randf() < clampf(strength, 0.0, 1.0):
			_corrupt_once()


func set_intensity(v: float) -> void:
	_intensity = clampf(v, 0.0, 1.0)


# Снять все незавершённые порчи (итог забега): вернуть оригиналы и компенсации
# сдвига живых меток. Снимается ровно применённый офсет (rec[3]), не перемёр:
# метка за окно могла получить трансформу (флип нового символа) и пересчёт
# тогда вернул бы 0 — сдвиг остался бы навсегда (замечание ревью С1, R-035).
func clear_all() -> void:
	for key: int in _active:
		var rec: Array = _active[key]
		var label: Label = rec[0] as Label
		if label == null or not is_instance_valid(label):
			continue
		label.position += Vector2(float(rec[3]), 0.0)
		if label.text == String(rec[2]):
			label.text = String(rec[1])
	_active.clear()


func _roll_gap() -> void:
	# Чем сильнее износ, тем короче окна: от GAP_MAX до GAP_MIN линейно.
	var span: float = lerpf(GAP_MAX_SECONDS, GAP_MIN_SECONDS, _intensity)
	_gap_left = randf_range(GAP_MIN_SECONDS, maxf(GAP_MIN_SECONDS, span))


func _corrupt_once() -> void:
	var candidates: Array[Label] = []
	for label in targets:
		if label == null or not is_instance_valid(label) or not label.visible:
			continue
		if label.text.is_empty() or _active.has(label.get_instance_id()):
			continue
		# Метка СМЕЩЕНИЕ+ (красный оверлей) — ребёнок content_root квадранта;
		# её имя уникально, портим только «родные» подписи.
		if label.name == "ShiftOverlay":
			continue
		if label.text.strip_edges().is_empty():
			continue
		candidates.append(label)
	if candidates.is_empty():
		return
	var label: Label = candidates[randi() % candidates.size()]
	var original: String = label.text
	var corrupted: String = _mangle(original)
	if corrupted == original:
		return
	var off: float = _apply_text(label, corrupted)
	_active[label.get_instance_id()] = [label, original, corrupted, off]
	var t := get_tree().create_timer(RESTORE_SECONDS)
	t.timeout.connect(_restore.bind(label.get_instance_id()))


# Подмена 1–2 печатных символов (пробелы не трогаем — «дырка» выглядит как
# баг вёрстки, а не порча памяти).
func _mangle(text: String) -> String:
	var chars: PackedStringArray = PackedStringArray()
	var editable: PackedInt32Array = PackedInt32Array()
	for i in text.length():
		var ch: String = text[i]
		chars.append(ch)
		if ch != " ":
			editable.append(i)
	if editable.is_empty():
		return text
	var count: int = 2 if randf() < DOUBLE_GLYPH_PROB and editable.size() > 1 else 1
	var used: PackedInt32Array = PackedInt32Array()
	for c in count:
		var pick: int = editable[randi() % editable.size()]
		# Второй глиф — в другой индекс: повторный выбор того же места
		# деградировал бы «1–2 символа» в один.
		while c > 0 and pick in used:
			pick = editable[randi() % editable.size()]
		used.append(pick)
		chars[pick] = POOL[randi() % POOL.size()]
	return "".join(chars)


# Запись испорченного текста + временная компенсация сдвига строки (для
# квадрантов, см. шапку файла). Возвращает ФАКТИЧЕСКИ применённый офсет —
# его же снимаем в _restore/clear_all (пересчёт дал бы 0 при чужой трансформе).
func _apply_text(label: Label, text: String) -> float:
	label.text = text
	var offset: float = _cell_offset(label, text)
	if absf(offset) > OFFSET_EPS:
		label.position -= Vector2(offset, 0.0)
		return offset
	return 0.0


func _restore(id: int) -> void:
	if not _active.has(id):
		return
	var rec: Array = _active[id]
	_active.erase(id)
	var label: Label = rec[0] as Label
	if label == null or not is_instance_valid(label):
		return
	# Компенсация снимается ровно в том объёме, что ставился (rec[3]), текст —
	# только если его не перезаписала игровая логика за окно порчи.
	label.position += Vector2(float(rec[3]), 0.0)
	if label.text == String(rec[2]):
		label.text = String(rec[1])


# Смещение центра строки из-за подмены глифов разной ширины; 0 — компенсация
# не нужна (метрики недоступны или метка трансформирована анимацией).
func _cell_offset(label: Label, corrupted: String) -> float:
	# Трансформа (флип/поворот квадранта) живёт на content_root — судим по
	# цепочке Control-предков: rotation/scale где угодно выше метки ломают
	# знак компенсации (свойства rotation/scale у Control доступны с 4.3,
	# в 4.7 проверено прогоном — прямой доступ, без global_transform).
	var node: Control = label
	while node != null:
		if node.rotation != 0.0 or node.scale != Vector2.ONE:
			return 0.0
		node = node.get_parent() as Control
	var font: Font = label.get_theme_font("font")
	if font == null:
		return 0.0
	var fs: int = label.get_theme_font_size("font_size")
	# Замеры только для строк короче 16 глифов — метки квадрантов.
	if corrupted.length() > 16:
		return 0.0
	var w: float = font.get_string_size(corrupted, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var rebuilt: String = ""
	for i in corrupted.length():
		var ch: String = corrupted[i]
		rebuilt += "A" if ch != " " else " "
	var wa: float = font.get_string_size(rebuilt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	return (wa - w) * 0.5
