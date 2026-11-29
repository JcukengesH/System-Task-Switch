class_name MetaStore
extends RefCounted
# Единственный владелец прогресса (формат сохранений v2, этап 3 R-025):
# кошелёк байтов, флаг Boot, пройденные уровни L0–L4, уровни покупок магазина
# (Levels.SHOP), посайтовая статистика забегов (для будущего log.txt).
# Все числа — из каталога Levels; здесь только хранение, правила покупок и
# сериализация секции [meta] конфига user://. Старая этапная модель
# (stages/tolerance/rollback/skip/life) удалена вместе с meta.gd; миграции нет
# (решение владельца, level_balance.md §7): файл без маркера save_version=2
# (этапный или битый) молча даёт default_data(). Геттеры эффектов забега
# подключаются на этапе 4а.
# save()/SFX/обновление витрины остаются у контроллера (main.gd).

# Поля записи статистики уровня (кроме score_best — клампятся от мусора).
const _STATS_FIELDS := ["runs", "errors", "bytes", "score_best"]

# Версия формата секции [meta]. Пишется в каждой записи; файл без неё или с
# другим значением — СТАРЫЙ (этапная модель), читается как чистый прогресс:
# миграции нет (level_balance.md §7). Ключ bytes в старом формате существует
# с тем же именем, поэтому без маркера версия не определима, а старый кошелёк
# молча перетекает в новый (поймано независимым зондом 28.11).
const SAVE_VERSION := 2

# Ключи словаря data см. default_data(): bytes, boot_done, levels_cleared,
# purchases, stats.
var data: Dictionary = default_data()


# Свежее состояние «чистого листа»: вложенные структуры создаются заново,
# поэтому reset()/load_from_cfg() не делят объекты с прежними snapshot().
static func default_data() -> Dictionary:
	var cleared: Array[bool] = []
	for i in Levels.LEVELS.size():
		cleared.append(false)
	var purchases: Dictionary = {}
	for item: Dictionary in Levels.SHOP:
		purchases[String(item.get("key", ""))] = 0
	return {
		"bytes": 0,
		"boot_done": false,
		"levels_cleared": cleared,
		"purchases": purchases,
		"stats": {},
	}


# Глубокая копия для экранов (apply_meta нигде не пишущий).
func snapshot() -> Dictionary:
	return data.duplicate(true)


# Полный сброс прогресса: только секция [meta] (байты, Boot, уровни, покупки,
# статистика). Настройки/биндинги — вне ответственности MetaStore.
func reset() -> void:
	data = default_data()


func balance() -> int:
	return int(data["bytes"])


func add_bytes(amount: int) -> void:
	data["bytes"] = balance() + amount


# ---------- Покупки (7 товаров Levels.SHOP, уровни 0..max_level) ----------

# Текущий уровень товара (0 = не куплено). Неизвестный ключ — 0 + warning.
# Публичный — для витрины эффектов этапа 4а и живых проб; сама витрина магазина
# читает snapshot(), а не этот метод.
func purchase_level(key: String) -> int:
	if not (data["purchases"] as Dictionary).has(key):
		push_warning("MetaStore.purchase_level: товар \"%s\" не найден" % key)
		return 0
	return int((data["purchases"] as Dictionary)[key])


func _purchase(key: String) -> int:
	# Внутренний доступ без warning: эффект читается и для незакрытых ключей.
	return int((data["purchases"] as Dictionary).get(key, 0))


# Установка уровня покупки с клампом 0..max_level товара. Неизвестный ключ —
# warning и ничего (Levels.shop_item сам печатает предупреждение).
func set_purchase_level(key: String, level: int) -> void:
	var item: Dictionary = Levels.shop_item(key)
	if item.is_empty():
		return
	var max_lvl: int = int(item.get("max_level", 0))
	(data["purchases"] as Dictionary)[key] = clampi(level, 0, max_lvl)


# Купить можно, если потолок не достигнут и байтов хватает на цену СЛЕДУЮЩЕГО
# уровня (prices[текущий]). Гейда «предыдущий уровень товара куплен» нет —
# уровни внутри товара линейны по построению.
func can_buy(key: String) -> bool:
	var item: Dictionary = Levels.shop_item(key)
	if item.is_empty():
		return false
	var lvl: int = _purchase(key)
	if lvl >= int(item.get("max_level", 0)):
		return false
	var prices: Variant = item.get("prices", null)
	if not (prices is Array) or lvl >= (prices as Array).size():
		push_warning("MetaStore.can_buy: товар \"%s\" без цены уровня %d" % [key, lvl])
		return false
	return balance() >= int(prices[lvl])


# Атомарная покупка: либо списывает байты и поднимает уровень, либо нет.
func try_buy(key: String) -> bool:
	if not can_buy(key):
		return false
	var prices: Array = Levels.shop_item(key).get("prices", []) as Array
	var price: int = int(prices[_purchase(key)])
	data["bytes"] = balance() - price
	set_purchase_level(key, _purchase(key) + 1)
	return true


# Дебаг-цикл уровня покупки (F2, только debug-сборки): без байтов и мимо
# can_buy. Не «вкл/выкл», а +1 к уровню с перекатом на потолке в 0 (несколько
# нажатий прогоняют все уровни товара). Именно это показывает статус витрины
# («ЦИКЛ УРОВНЯ +1 -> 0 (бесплатно)»). Возвращает false для неизвестного ключа.
func debug_cycle(key: String) -> bool:
	var item: Dictionary = Levels.shop_item(key)
	if item.is_empty():
		return false
	var cycle: int = int(item.get("max_level", 0)) + 1
	set_purchase_level(key, (_purchase(key) + 1) % cycle)
	return true


# ---------- Геттеры эффектов забега (потребитель — SessionRules, уровень 4а) ----------

# Потолок допускаемых ошибок на уровень = уровень backup+ (0: первая фатальна).
func error_limit() -> int:
	return clampi(_purchase("backup_plus"), 0, Levels.ERROR_LIMIT_MAX)


# Вычет оставшегося времени за ошибку, сек = ERROR_DEDUCT[уровень backup%].
func error_deduct() -> float:
	var idx: int = clampi(_purchase("backup_pct"), 0, Levels.ERROR_DEDUCT.size() - 1)
	return float(Levels.ERROR_DEDUCT[idx])


# Байт за верный ответ с учётом bytes+.
func byte_gain() -> int:
	return Levels.BYTE_GAIN_BASE + Levels.BYTE_GAIN_STEP * _purchase("bytes_plus")


# Шанс дропа байта с учётом bytes%.
func byte_drop_chance() -> float:
	var lvl: int = _purchase("bytes_pct")
	return clampf(Levels.BYTE_DROP_BASE + Levels.BYTE_DROP_STEP * lvl, 0.0, 1.0)


# Шанс «чистого» символа без модификатора (err%).
func clean_chance() -> float:
	return clampf(Levels.CLEAN_CHANCE_STEP * _purchase("err_pct"), 0.0, 1.0)


# Шанс запуска цепочки после верного ответа (chain%).
func chain_chance() -> float:
	return clampf(Levels.CHAIN_CHANCE_STEP * _purchase("chain_pct"), 0.0, 1.0)


# Длина цепочки автоответов в символах (chain+; 0 = цепочек нет).
func chain_len() -> int:
	return _purchase("chain_plus")


# ---------- Прогрессия уровней ----------

# Флаг пройденного обучения Boot (гейт главного меню, этап 4б): POST-экран
# после него ведёт сразу в меню, без тьюториала L0 (level_balance.md §1).
func is_boot_done() -> bool:
	return bool(data["boot_done"])


# Отметить обучение пройденным (SessionRules.end_game, победа на уровне 0).
func complete_boot() -> void:
	data["boot_done"] = true


# Разблокированные пост-победные экраны (порядок каталога) — пункты меню.
# С 28.11 сюда попадает и магазин (unlocks L1 = «SYSTEM UPDATE»): не заглушка,
# а живой экран — путь показа после победы у него свой (main._on_menu_action).
# Логика «навсегда» (§6 п.5): состояние выводится из levels_cleared, своих
# флагов в сохранении нет — сброс прогресса убирает пункты автоматически.
func unlocked_screens() -> PackedStringArray:
	var out := PackedStringArray()
	var cleared: Array = data["levels_cleared"]
	for i in range(Levels.FIRST_PLAYABLE, cleared.size()):
		if bool(cleared[i]):
			var unlock: String = Levels.unlocks_for(i)
			if unlock != "":
				out.append(unlock)
	return out


# Гейт магазина (решение владельца 28.11): «SYSTEM UPDATE» доступен навсегда
# после победы на L1 — выводится из levels_cleared[SHOP_GATE_LEVEL], своих
# флагов нет (§6 п.5, тот же источник, что у пункта меню). Потребитель —
# экран поражения: с него магазин раньше открывался с первого же провала.
func shop_unlocked() -> bool:
	var cleared: Array = data["levels_cleared"]
	var gate: int = Levels.SHOP_GATE_LEVEL
	return gate >= 0 and gate < cleared.size() and bool(cleared[gate])


# Первый непройденный играбельный уровень — старт нового забега из меню.
# Все пройдены (или каталог корёжен) — возвращаем первый играбельный.
# Boot (индекс 0) здесь сознательно пропущен: его флаг boot_done становится
# гейтом меню только на этапе 4б, до этого обучение не входит в забег.
func first_uncleared_level() -> int:
	var cleared: Array = data["levels_cleared"]
	for i in range(Levels.FIRST_PLAYABLE, maxi(Levels.FIRST_PLAYABLE, cleared.size())):
		if not bool(cleared[i]):
			return i
	return Levels.FIRST_PLAYABLE


# Отметить уровень пройденным (вызывает SessionRules.end_game при
# reason=="level_complete"). Индекс 0 = Boot — на этапе 4б вместо него будет
# set-флаг boot_done; метод годится для любых индексов каталога.
func mark_cleared(level: int) -> void:
	var cleared: Array = data["levels_cleared"]
	if level < 0 or level >= cleared.size():
		push_warning("MetaStore.mark_cleared: уровень %d вне 0..%d" % [level, cleared.size() - 1])
		return
	cleared[level] = true


# Итог фактического забега в статистику уровня (будущий log.txt):
# runs+1, суммы ошибок/байтов, рекорд очков. Значения клампятся — запись идёт
# и из данных, которые могли прийти мусором из старого конфига.
func record_level_run(level: int, score: int, errors: int, bytes_gained: int) -> void:
	if level < 0 or level >= Levels.LEVELS.size():
		push_warning("MetaStore.record_level_run: уровень %d вне 0..%d" % [level, Levels.LEVELS.size() - 1])
		return
	var stats: Dictionary = data["stats"] as Dictionary
	if stats == null:
		stats = {}
		data["stats"] = stats
	var key: String = str(level)
	var raw: Variant = stats.get(key, null)
	var entry: Dictionary = raw as Dictionary if raw is Dictionary else _default_stats_entry()
	entry["runs"] = _coerce_int(entry.get("runs", 0)) + 1
	entry["errors"] = _coerce_int(entry.get("errors", 0)) + maxi(0, errors)
	entry["bytes"] = _coerce_int(entry.get("bytes", 0)) + maxi(0, bytes_gained)
	entry["score_best"] = maxi(_coerce_int(entry.get("score_best", 0)), maxi(0, score))
	stats[key] = entry


static func _default_stats_entry() -> Dictionary:
	return {"runs": 0, "errors": 0, "bytes": 0, "score_best": 0}


# ---------- Сериализация секции [meta] (формат v2) ----------

# Чтение из уже загруженного ConfigFile (вызывающий — settings_io.load_settings).
# Файл СТАРОГО формата (без маркера save_version=2) и битый дают чистый
# прогресс: миграции нет (level_balance.md §7), поэтому каждый ключ читается
# с дефолтом из свежего default_data().
func load_from_cfg(cfg: ConfigFile) -> void:
	data = default_data()
	if _coerce_int(cfg.get_value("meta", "save_version", 0)) != SAVE_VERSION:
		return
	data["bytes"] = maxi(0, _coerce_int(cfg.get_value("meta", "bytes", 0)))
	data["boot_done"] = _coerce_bool(cfg.get_value("meta", "boot_done", false))
	var cleared: Array = data["levels_cleared"]
	for i in cleared.size():
		cleared[i] = _coerce_bool(cfg.get_value("meta", "cleared_%d" % i, false))
	for item: Dictionary in Levels.SHOP:
		var key: String = String(item.get("key", ""))
		if key == "":
			continue
		set_purchase_level(key, _coerce_int(cfg.get_value("meta", "buy_" + key, 0)))
	data["stats"] = _read_stats(cfg.get_value("meta", "stats", {}))


# Запись секции [meta] в ConfigFile (вызывающий делает cfg.save).
# ВАЖНО: settings_io обязан вызвать cfg.erase_section("meta") до этого —
# иначе ключи старого формата переживут смену формата (cfg.load подгружает файл).
func save_to_cfg(cfg: ConfigFile) -> void:
	# Маркер формата: по нему load_from_cfg отличает v2-сейв от этапного
	# (старый файл даёт чистый прогресс, а не унаследованные bytes).
	cfg.set_value("meta", "save_version", SAVE_VERSION)
	cfg.set_value("meta", "bytes", int(data["bytes"]))
	cfg.set_value("meta", "boot_done", bool(data["boot_done"]))
	var cleared: Array = data["levels_cleared"]
	for i in cleared.size():
		cfg.set_value("meta", "cleared_%d" % i, bool(cleared[i]))
	for item: Dictionary in Levels.SHOP:
		var key: String = String(item.get("key", ""))
		if key == "":
			continue
		cfg.set_value("meta", "buy_" + key, _purchase(key))
	cfg.set_value("meta", "stats", (data["stats"] as Dictionary).duplicate(true))


# Статистика из конфига: только известные индексы уровней, только целые
# неотрицательные значения; мусор и чужие ключи отбрасываются.
func _read_stats(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if not (raw is Dictionary):
		return out
	var src: Dictionary = raw as Dictionary
	for level in range(Levels.LEVELS.size()):
		var entry_raw: Variant = src.get(str(level), null)
		if not (entry_raw is Dictionary):
			continue
		var src_entry: Dictionary = entry_raw as Dictionary
		var entry: Dictionary = _default_stats_entry()
		for field: String in _STATS_FIELDS:
			entry[field] = maxi(0, _coerce_int(src_entry.get(field, 0)))
		out[str(level)] = entry
	return out


# Variant -> bool без рантайм-ошибки на строковом мусоре: bool("текст") в
# GDScript 4 — это «Nonexistent 'bool' constructor» (поймано v2-зондом). Строки
# трактуются белым списком: правка конфига руками не должна отмечать уровень
# пройденным из-за любого непустого значения («х», «да?», опечатки).
static func _coerce_bool(v: Variant) -> bool:
	match typeof(v):
		TYPE_BOOL:
			return v
		TYPE_INT:
			return v != 0
		TYPE_FLOAT:
			return v != 0.0
		TYPE_STRING:
			return String(v).to_lower() in ["true", "1", "yes"]
		_:
			return false


# Variant -> int без рантайм-ошибок на мусоре из правного вручную конфига
# (int({})/int([]) — это SCRIPT ERROR, поэтому по типам).
static func _coerce_int(v: Variant) -> int:
	match typeof(v):
		TYPE_INT:
			return v
		TYPE_FLOAT:
			return int(v)
		TYPE_BOOL:
			return 1 if v else 0
		TYPE_STRING:
			return int(v)  # "12" -> 12; "мусор" -> 0 (Godot не бросает)
		_:
			return 0
