class_name Levels
extends RefCounted
# Каталог данных новой уровневой прогрессии: цели, таймеры, пороги
# модификаторов, магазин забегa. Единственный источник правды по этим
# числам (аналог Meta для старой меты). Числа и правила — из
# docs/level_balance.md (утверждён 28.11.2026).
# Файл этапа 1 рефакторинга; интегрирован в забег на этапе 2 (SessionRules/
# TaskGen/SessionPresentation читают только этот каталог).
# Заменил SessionPresentation.MOD_FLASH_NAMES и TaskGen.MOD_THRESHOLDS
# (имена модов ниже — тот же контракт ключей, что mods в генераторе).

# Цель Boot: 25 очков, без таймера, проигрыш невозможен (level_balance.md §1, doc).
const BOOT_TARGET := 25

# Первый играбельный уровень: индекс 0 — Boot (обучение, в забег не входит;
# level_balance.md §1). Единая точка отсчёта для MetaStore.first_uncleared_level
# и SessionRules.FIRST_PLAYABLE_LEVEL.
const FIRST_PLAYABLE := 1

# Магазин «SYSTEM UPDATE»: метка разблокировки и гейт (решение владельца 28.11:
# доступен навсегда только после победы на L1, а не с первого меню).
# Метка — пункт меню и действие _on_menu_action (нижний регистр); индекс
# гейта обязан совпадать с уровнем, чьё поле "unlocks" несёт метку (L1).
const SHOP_UNLOCK := "SYSTEM UPDATE"
const SHOP_GATE_LEVEL := 1

# Уровни прогрессии; индекс элемента = номер уровня (0 = Boot).
# Поля: id — машинный идентификатор; title — баннерное имя;
# target — очков до победы; time_limit — секунд, 0.0 = без таймера (только Boot);
# no_lose — ошибки не фатальны и не вычитают время (только Boot, §1 doc);
# unlocks — пост-победный экран-заглушка (§6 п.5, этап 4б);
# mods — {ключ мода: порог включения в очках}.
# Ключи модов — контракт для TaskGen, ровно эти имена.
# Пороги L2–L4 — черновик (level_balance.md §6a п.1): L2 — 33%/66% от цели,
# L3 и L4 — равные трети (25%/50%/75%), округление вверх. Утвердить после прогонов.
const LEVELS: Array[Dictionary] = [
	{
		"id": "boot", "title": "BOOT", "target": BOOT_TARGET, "time_limit": 0.0,
		# Обучение: модификаторов нет, проигрыш невозможен (§1, doc).
		"no_lose": true,
		"mods": {},
	},
	{
		"id": "l1", "title": "MAIN SYSTEM", "target": 100, "time_limit": 300.0,
		# Пороги doc: 33 и 66 очков = 33%/66% цели (level_balance.md §1).
		# unlocks — гейт магазина (решение владельца 28.11): после победы
		# «SYSTEM UPDATE» встаёт в меню навсегда; экран не заглушка, а живой,
		# поэтому немедленный показ после победы RunFlow подавляет.
		"unlocks": SHOP_UNLOCK,
		"mods": {"randomQuadrant": 33, "flip": 66},
	},
	{
		"id": "l2", "title": "FILE SYSTEM", "target": 160, "time_limit": 390.0,
		# Черновик 33%/66% от цели (в документе порогов нет).
		# unlocks — пост-победный экран (§6 п.5: показ сразу после победы,
		# затем пункт главного меню навсегда).
		"unlocks": "LOG.TXT",
		"mods": {"inverse": 53, "garbage": 106},
	},
	{
		"id": "l3", "title": "EXECUTABLES", "target": 210, "time_limit": 620.0,
		# Черновик равные трети 25%/50%/75% от цели.
		"unlocks": "SYSTEM CHECK",
		"mods": {"double": 53, "reroll": 105, "fade": 158},
	},
	{
		"id": "l4", "title": "SYSTEM TASK", "target": 300, "time_limit": 900.0,
		# Черновик равные трети 25%/50%/75% от цели.
		"unlocks": "STRESS TEST",
		"mods": {"shift": 75, "split": 150, "common": 225},
	},
]

# Баннерные имена модификаторов — вспыхивают на весь экран при включении
# (тот же приём, что старые MOD_FLASH_NAMES в session_presentation.gd).
const MOD_NAMES_RU := {
	"randomQuadrant": "ПОРЯДОК-",
	"flip": "ПЕРЕВОРОТ+",
	"inverse": "ИНВЕРСИЯ+",
	"garbage": "ПОМЕХИ+",
	"double": "ДУБЛЬ+",
	"reroll": "РЕРОЛ+",
	"fade": "ЗАТУХАНИЕ+",
	"shift": "СМЕЩЕНИЕ+",
	"split": "РАЗДЕЛЕНИЕ+",
	"common": "ОБЩЕЕ+",
}

# Краткие правила модов для будущего log.txt. Формулировки —
# level_balance.md §1a и старая страница 2 HELP (help_screen.gd).
const MOD_DESCRIPTIONS := {
	"randomQuadrant": "Задание появляется в случайном углу поля.",
	"flip": "Знак перевёрнут — на правильный ответ не влияет.",
	"inverse": "Красный символ инвертирует ответ: 1<->2. На одном символе исключён с СМЕЩЕНИЕ+.",
	"garbage": "В задании мусор «@ # $ %» — НИЧЕГО не нажимай, пережди.",
	"double": "Дублирует судимый знак: сверху буква+буква, снизу цифра+цифра. Судится знак на его обычном месте.",
	"reroll": "На части символов (шанс) раз в секунду буква или цифра заменяется другой; ответ — по содержимому на момент нажатия; сразу после смены засчитывается и предыдущий знак.",
	"fade": "Символ плавно гаснет за 1.5 с; отвечать можно по памяти, пока слот активен.",
	"shift": "Красной делается ровно одна буква/цифра — ответ по выделенному, без инверсии. Исключён с ИНВЕРСИЯ+.",
	"split": "Буква и цифра разнесены по разным квадрантам: набор согласован (гласная+чётная или согласная+нечётная), отвечать можно по любой части — кнопка одна.",
	"common": "Три символа в квадранте; набор валиден, когда ровно один признак однороден, а второй различается хотя бы в одном символе. Ответ — по однородному признаку.",
}

# ---------- Ошибки: backup-линейка (level_balance.md §2, модель утверждена) ----------

# Потолок уровня backup+ = максимум допускаемых ошибок на уровень.
const ERROR_LIMIT_MAX := 4
# Вычет оставшегося времени за ошибку, сек. Индекс = уровень backup%
# (0 = база с купленным backup+): 60 -> 45 -> 30 -> 15 -> 0.
const ERROR_DEDUCT := [60.0, 45.0, 30.0, 15.0, 0.0]

# ---------- Магазин забегa ----------

# TODO(баланс): цены отложены владельцем до конца рефакторинга
# (level_balance.md §1, §6 п.6). Заглушка по мотивам старой экономики Meta
# (исторический ориентир старого магазина: 100–1500). Цены уровней 1→4.
const PRICE_PLACEHOLDER := [100, 200, 400, 800]

# Товары System Upgrade; индекс = порядок в списке. Поля: key — машинный
# идентификатор; name — имя в интерфейсе; max_level — потолок покупки;
# prices — цены уровней 1..4 (ссылка на PRICE_PLACEHOLDER, константы read-only);
# desc — описание эффекта. Значения эффектов — черновик процентов
# из level_balance.md §5 (не канон, стартовая точка для тюнинга).
const SHOP: Array[Dictionary] = [
	{
		"key": "backup_plus", "name": "backup+", "max_level": 4,
		"prices": PRICE_PLACEHOLDER,
		# ур.0 (не куплено) — первая ошибка фатальна.
		"desc": "Число ошибок, переживаемых на уровне: ур.n = n (1–4).",
	},
	{
		"key": "backup_pct", "name": "backup%", "max_level": 4,
		"prices": PRICE_PLACEHOLDER,
		# ур.0 (база с backup+) — вычет 60 с; эффект = ERROR_DEDUCT[уровень].
		"desc": "Вычет времени за ошибку: 60 -> 45 -> 30 -> 15 -> 0 с. Финал убирает негатив.",
	},
	{
		"key": "bytes_plus", "name": "bytes+", "max_level": 4,
		"prices": PRICE_PLACEHOLDER,
		# Байт за верный ответ = 1 + уровень (база 1 — черновик; повторяет
		# курс удалённой этапной меты letters=1, level_balance.md §5).
		"desc": "Байтов за верный ответ: 1 + уровень (2–5).",
	},
	{
		"key": "bytes_pct", "name": "bytes%", "max_level": 4,
		"prices": PRICE_PLACEHOLDER,
		# Шанс дропа байта = 50 + 10*уровень % (база 50% — черновик §5).
		"desc": "Шанс дропа байта за верный ответ: 50 + 10% за уровень (до 90%).",
	},
	{
		"key": "err_pct", "name": "err%", "max_level": 4,
		"prices": PRICE_PLACEHOLDER,
		# Шанс «чистого» символа без мода = 10*уровень % (черновик §5).
		"desc": "Шанс «чистого» символа без модификатора: 10% за уровень (до 40%).",
	},
	{
		"key": "chain_pct", "name": "chain%", "max_level": 4,
		"prices": PRICE_PLACEHOLDER,
		# Шанс запуска цепочки = 5*уровень % (черновик §5).
		"desc": "Шанс запуска цепочки после верного ответа: 5% за уровень (до 20%).",
	},
	{
		"key": "chain_plus", "name": "chain+", "max_level": 4,
		"prices": PRICE_PLACEHOLDER,
		# Длина цепочки = уровень символов; помечаются зелёным, автоответ (см. CHAIN_ANSWER_DELAY).
		"desc": "Длина цепочки автоответов: ур.n = n символов.",
	},
]

# Разрез колонок витрины магазина: сколько товаров в левой колонке
# (backup+/backup%/bytes+/bytes% | err%/chain%/chain+). Число — свойство
# порядка SHOP, а не экрана: сдвиг в каталоге меняет раскладку автоматически.
const SHOP_LEFT_COUNT := 4

# ---------- Значения эффектов товаров (level_balance.md §5, черновик) ----------
# Формулы эффектов (уровень покупки 0..4). Числа живут здесь, MetaStore их
# только применяет (единый источник правды, GODOT_RULES §10.4).

# Байтов за верный ответ = BYTE_GAIN_BASE + BYTE_GAIN_STEP * уровень bytes+.
const BYTE_GAIN_BASE := 1      # база (ур.0); курс наследует старый BYTE_RATES["letters"]=1
const BYTE_GAIN_STEP := 1      # +1 байт за уровень (1→5, §5)
# Шанс дропа байта = BYTE_DROP_BASE + BYTE_DROP_STEP * уровень bytes%.
# Решение владельца 28.11 (вечер, вторая партия): байты капают НЕ за каждый
# верный ответ, а с шансом; шанс растёт покупкой bytes% (50% + 10%/уровень,
# README/§5). Прежнее дневное решение «доход детерминирован, база 100%»
# (debd28b) этим отменено.
const BYTE_DROP_BASE := 0.5    # база 50% без покупок
const BYTE_DROP_STEP := 0.1    # +10% за уровень bytes% (0.5→0.9, §5)
# Шанс «чистого» символа без мода = CLEAN_CHANCE_STEP * уровень err% (база 0, §5).
const CLEAN_CHANCE_STEP := 0.1
# Шанс запуска цепочки после верного ответа = CHAIN_CHANCE_STEP * уровень chain%
# (база 0, §5; длина цепочки = уровень chain+, см. CHAIN_ANSWER_DELAY).
const CHAIN_CHANCE_STEP := 0.05


# ---------- Шансы применения модов (переезжают в этот каталог) ----------

# Шанс подкинуть случайный угол при включённом ПОРЯДОК-
# (потребитель: SessionRules._random_quadrant_next).
const RANDOM_QUAD_CHANCE := 0.3
# Частота эффекта переворота к буквам при включённом ПЕРЕВОРОТ+
# (потребитель: SessionPresentation.show_item, ветка flip).
const LETTERS_FX_CHANCE := 0.25
# Шанс вставить мусорный символ при включённом ПОМЕХИ+
# (потребитель: TaskGen.generate_level_item).
const GARBAGE_CHANCE := 0.15
# Шанс «красного» знака (ИНВЕРСИЯ+) на символе
# (потребитель: TaskGen.generate_level_item; СМЕЩЕНИЕ+ шанса не имеет —
# ровно один спец-мод на символ, §6a п.9).
const RED_CHANCE := 0.2
# Шанс удвоить судимый знак при активном ДУБЛЬ+ — черновик (в §1a doc частота
# не задана: «символ может быть»; утвердить прогонами, level_balance.md §6a п.8).
const DOUBLE_CHANCE := 0.5
# Задержка автоответа в цепочке, сек: игра сама засчитывает верный
# ответ через 0.2 с после появления зелёного символа (решение владельца
# 28.11, ускорено с 0.5; level_balance.md §1a п.4).
const CHAIN_ANSWER_DELAY := 0.2
# Полное затухание символа, сек (level_balance.md §1a, doc).
const FADE_DURATION := 1.5
# Период замены буквы/цифры в РЕРОЛ+, сек (level_balance.md §1a).
const REROLL_PERIOD := 1.0
# Шанс ЗАГАДАТЬ реролл на символ при активном РЕРОЛ+ (решение владельца
# 28.11, вторая партия: мод как прочие — не на каждом символе). Бросок в
# TaskGen.generate_level_item (поле is_reroll), читает SessionRules.
# Черновик 0.25 (порядок RED_CHANCE/GARBAGE_CHANCE) — утвердить прогонами,
# level_balance.md §6a.
const REROLL_CHANCE := 0.25
# «Местное время койота» РЕРОЛ+, сек (решение владельца 28.11): ещё столько
# времени после смены знака принимается ответ по ПРЕДЫДУЩему знаку.
const REROLL_COYOTE := 0.3


# ---------- Доступ ----------

# Уровень по индексу (0 = Boot). При выходе за границы — {} + предупреждение.
static func level(i: int) -> Dictionary:
	if i < 0 or i >= LEVELS.size():
		push_warning("Levels.level: индекс %d вне диапазона 0..%d" % [i, LEVELS.size() - 1])
		return {}
	return LEVELS[i]


# Цель уровня в очках (0 при некорректном индексе).
static func target(i: int) -> int:
	return int(level(i).get("target", 0))


# Названия играбельных уровней (без Boot, порядок каталога) — витрина
# катсцен и подсказок. PackedStringArray: сборка без конкатенаций (§10.5).
static func playable_titles() -> PackedStringArray:
	var out := PackedStringArray()
	for i in range(1, LEVELS.size()):
		out.append(String(LEVELS[i].get("title", "L%d" % i)))
	return out


# Лимит уровня в секундах; 0.0 = без таймера (только Boot).
static func time_limit(i: int) -> float:
	return float(level(i).get("time_limit", 0.0))


# Ошибки уровня не фатальны и не вычитают время (обучение Boot, §1).
static func no_lose(i: int) -> bool:
	return bool(level(i).get("no_lose", false))


# Пост-победный экран уровня («LOG.TXT»/«SYSTEM CHECK»/«STRESS TEST»),
# "" — экран не полагается. Значение = пункт меню; действие — то же в нижнем
# регистре (main_menu._confirm to_lower, контракт _on_menu_action).
static func unlocks_for(i: int) -> String:
	return String(level(i).get("unlocks", ""))


# Пороги модов уровня: {ключ мода: очки}. НАКОПИТЕЛЬНО (решение владельца
# 28.11, level_balance.md §1a): на уровне i действуют моды всех пройденных
# уровней со старта (порог 0) плюс свои — с каталожными порогами. Пустой
# словарь при некорректном индексе.
static func mods(i: int) -> Dictionary:
	if i < 0 or i >= LEVELS.size():
		push_warning("Levels.mods: индекс %d вне диапазона 0..%d" % [i, LEVELS.size() - 1])
		return {}
	var out := {}
	# Boot (0) модов не имеет; перебираем уровни FIRST_PLAYABLE..i.
	for j in range(FIRST_PLAYABLE, i + 1):
		var thresholds: Dictionary = level(j).get("mods", {}) as Dictionary
		for key in thresholds:
			# Наследованный порог — 0 (с старта); свои пороги последнего
			# уровня не затираются (ключ в каталоге уникален, перезапись —
			# только страховка от будущего дубля).
			out[key] = 0 if j < i else int(thresholds[key])
	return out


# Товар магазина по ключу (см. SHOP). При неизвестном ключе — {} + предупреждение.
static func shop_item(key: String) -> Dictionary:
	for item: Dictionary in SHOP:
		var item_key: String = String(item.get("key", ""))
		if item_key == key:
			return item
	push_warning("Levels.shop_item: товар \"%s\" не найден" % key)
	return {}
