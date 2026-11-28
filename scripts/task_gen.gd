class_name TaskGen
extends RefCounted
# Генерация буквенных заданий (hex) и правила активных модов уровня.
# Чистая статическая логика: не знает про узлы, получает level_index/score
# параметрами, состояния не держит. Пороги и шансы — только из Levels
# (единственный источник правды, level_balance.md).
# Этап 2 рефакторинга: старые режимы (shapes/stroop/master) удалены вместе
# с этапной моделью. Этап 5: моды L3 (double/reroll/fade) реализованы —
# дубли судимого знака (§1a) и реролл содержимого живут здесь, затухание
# витринное (SessionPresentation). Моды L4 (shift/split/common) — этап 6.

# ---------- Данные заданий ----------
const VOWELS := ["A", "E", "I", "O"]
const CONSONANTS := ["G", "K", "M", "R"]
const EVEN := ["2", "4", "6", "8"]
const ODD := ["3", "5", "7", "9"]
const GARBAGE_SYMBOLS := ["!", "@", "#", "$", "%", "^", "&", "*", "?", "+", "_", "№"]

# Полные пулы для РЕРОЛ+ и приманок ДУБЛЬ+: склейка классов выше
# (Godot 4.7 сворачивает const-выражение на этапе компиляции — проверено
# прогоном 28.11). Вторым каталогом знаков не является: источники — те же пулы.
const LETTERS_ALL := VOWELS + CONSONANTS
const DIGITS_ALL := EVEN + ODD

# Длина мусорной строки, шт: база + разброс (наследует старый генератор
# 3 + randi() % 3, §10.4 — число с источником).
const GARBAGE_LEN_MIN := 3
const GARBAGE_LEN_SPREAD := 3

# Случайный поворот/переворот символа (используется и отрисовкой: эффект
# ПЕРЕВОРОТ+ применяется витриной с шансом Levels.LETTERS_FX_CHANCE).
const TRANSFORMS := ["flip-h", "flip-v", "rotate-180"]


# ---------- Правила модов (статические) ----------
# Активный на текущем очке набор модов: {ключ мода: true}. Пороги —
# Levels.mods(level_index) (кумулятивны: наследованные моды с 0, свои —
# со своих порогов); ключи — контракт каталога.
static func mods_active(level_index: int, score: int) -> Dictionary:
	var mods := {}
	var thresholds: Dictionary = Levels.mods(level_index)
	for key in thresholds:
		if score >= int(thresholds[key]):
			mods[key] = true
	return mods


# Ответ читается из precomputed-полей: генератор вычисляет их сразу, вместе
# с инверсией красного. quadrant < 2 — верхние квадранты (судят букву),
# иначе — нижние (судят цифру). Мусор/неизвестный тип — null, как раньше.
static func correct_answer(item: Dictionary, quadrant: int) -> Variant:
	if String(item.get("type", "")) != "letter":
		return null
	var key := "answer_top" if quadrant < 2 else "answer_bottom"
	if not item.has(key):
		return null
	return int(item[key])


static func random_item(arr: Array) -> Variant:
	return arr[randi() % arr.size()]


# ---------- Генерация задания уровня ----------
# letters-item по активным модам уровня (level_balance.md §1a):
# - garbage: при активном ПОМЕХИ+ с шансом Levels.GARBAGE_CHANCE вместо
#   символа — мусорная строка без ответа (correct_answer → null);
# - inverse: при активном ИНВЕРСИЯ+ краснеет символ с шансом
#   Levels.RED_CHANCE, ответ инвертируется в precomputed-полях;
# - flip: в active_mods для витрины — сама подмена трансформы случайна
#   у presentation (Levels.LETTERS_FX_CHANCE), на ответ не влияет; на
#   символе с ДУБЛЬ+ не применяется (гард витрины, решение владельца 28.11);
# - special (этап 6, только L4): при активных СМЕЩЕНИЕ+/РАЗДЕЛЕНИЕ+/ОБЩЕЕ+
#   каждый бросает свой шанс, из выпавших выбирается равномерно ровно один
#   (решение владельца 28.11, 3-я партия; §6a п.9) — символы этих модов
#   несовместимы по смыслу.
static func generate_level_item(level_index: int, score: int,
		force_clean: bool = false) -> Dictionary:
	# force_clean (покупка err%, бросок — у SessionRules): моды считаются
	# выключенными — ни мусора, ни красного, ни переворота (active_mods пуст).
	var mods: Dictionary = {} if force_clean else mods_active(level_index, score)
	if bool(mods.get("garbage", false)) and randf() < Levels.GARBAGE_CHANCE:
		var parts := PackedStringArray()
		var length := GARBAGE_LEN_MIN + randi() % GARBAGE_LEN_SPREAD
		for i in range(length):
			parts.append(String(random_item(GARBAGE_SYMBOLS)))
		return {"type": "garbage", "text": "".join(parts), "level": level_index, "active_mods": mods}

	# Моды L4 (этап 6) — выбор одного специального на символ. С кумулятивностью
	# (решение владельца 28.11) спец-моды пересеклись с унаследованными модами
	# прежних уровней: shift исключает ИНВЕРСИЯ+/ДУБЛЬ+ на своём символе
	# (гарды в ветках ниже), split/common — ранние возвраты без них.
	var special := _l4_special(mods)
	match special:
		"split":
			return _make_split_item(level_index, mods)
		"common":
			return _make_common_item(level_index, mods)

	var is_vowel := randf() < 0.5
	var is_even := randf() < 0.5
	var letter: String = String(random_item(VOWELS if is_vowel else CONSONANTS))
	var digit: String = String(random_item(EVEN if is_even else ODD))
	var is_shift: bool = special == "shift"
	# ИНВЕРСИЯ+ и СМЕЩЕНИЕ+ на одном символе исключены (§1a, MOD_DESCRIPTIONS):
	# красный знак принадлежит метке, не инверсии. До кумулятивности пересечения
	# не было (индексный L2 vs пороговый L4) — гард стал живым на L4.
	var is_red: bool = (bool(mods.get("inverse", false)) and not is_shift
			and randf() < Levels.RED_CHANCE)
	# ДУБЛЬ+ (§1a, этап 5): символ дублирует судимый знак — в верхнем
	# квадранте буква+буква (судим место 1), в нижнем цифра+цифра (судим
	# место 2). Итоговое поле display финализируется при показе (тогда
	# известен квадрант), приманки заводятся сразу и на символе живут.
	# Под меткой СМЕЩЕНИЯ+ дубль подавлен: метка указывает знак (0 — буква,
	# 1 — цифра), а в показанном дубле судимый знак занимает не своё место —
	# сверху это приманка на позиции 1, снизу буква вообще вне поля (display
	# finalize_display) — выделенным оказался бы не судимый знак.
	var is_double: bool = (bool(mods.get("double", false)) and not is_shift
			and randf() < Levels.DOUBLE_CHANCE)
	# РЕРОЛ+ (§1a, этап 5; решение владельца 28.11, 2-я партия): надзиратель
	# крутит тик НЕ на каждом символе — бросок REROLL_CHANCE здесь, флаг
	# is_reroll читает SessionRules._start_reroll_watch. Символ под рероллом
	# не затухает (ЗАТУХАНИЕ+ × РЕРОЛ+ не сосуществуют — гашение витриной
	# подавлено в SessionPresentation.show_item; приоритет у реролла, иначе
	# на L3+ затухание выключало бы реролл совсем).
	var is_reroll: bool = (bool(mods.get("reroll", false)) and not is_shift
			and randf() < Levels.REROLL_CHANCE)
	# ЗАТУХАНИЕ+ (§1a, этап 5; решение владельца 28.11, 3-я партия): гаснет
	# НЕ каждый символ после порога — бросок FADE_CHANCE здесь, флаг is_fade
	# читает SessionPresentation.show_item (раньше витрина тушила всё подряд,
	# «слишком часто»). Под РЕРОЛ+ и под меткой СМЕЩЕНИЯ+ не затухает
	# (флаг не заводится — гашение × реролл исключены 2-й партией, shift ×
	# fade гасит и витринный гард special, здесь — согласованность данных).
	var is_fade: bool = (bool(mods.get("fade", false)) and not is_reroll
			and not is_shift and randf() < Levels.FADE_CHANCE)
	# Место 1 — буква (верхние квадранты), место 2 — цифра (нижние);
	# красный символ инвертирует ответ на обеих позициях (§1a ИНВЕРСИЯ+).
	var answer_top: int = 2 if is_vowel else 1
	var answer_bottom: int = 2 if is_even else 1
	if is_red:
		answer_top = 1 if answer_top == 2 else 2
		answer_bottom = 1 if answer_bottom == 2 else 2
	# СМЕЩЕНИЕ+ (§1a, этап 6): красным делается ровно один знак символа,
	# ответ — по выделенному БЕЗ инверсии: судится признак выделенного
	# знака по карте его класса (буква → гласная=2, цифра → чётная=2),
	# квадрант ответа не меняет — оба precomputed-поля получают одно число.
	var shift_mark := -1
	if is_shift:
		# Монетка «буква ИЛИ цифра» — равномерный выбор двух равноправных
		# классов (природа как у is_vowel/is_even выше), не баланс-параметр.
		shift_mark = randi() % 2
		var judged: int = (2 if is_vowel else 1) if shift_mark == 0 else (2 if is_even else 1)
		answer_top = judged
		answer_bottom = judged
	var item := {
		"type": "letter", "letter": letter, "digit": digit,
		"isVowel": is_vowel, "isEven": is_even, "isRed": is_red,
		"display": letter + digit, "active_mods": mods, "level": level_index,
		"answer_top": answer_top, "answer_bottom": answer_bottom,
		"is_double": is_double,
		"is_reroll": is_reroll,
		"is_fade": is_fade,
		"shift_mark": shift_mark,
		"decoy_letter": String(random_item(LETTERS_ALL)) if is_double else letter,
		"decoy_digit": String(random_item(DIGITS_ALL)) if is_double else digit,
	}
	return item


# Активные спец-моды L4: каждый бросает свой шанс (SHIFT/SPLIT/COMMON_CHANCE
# — решение владельца 28.11, 3-я партия: раньше спец-мод шёл на каждом
# символе от порога), из выпавших выбирается равномерно ровно один («один спец на
# символ» сохранён). Вне L4 (модов нет в каталоге) — всегда "". Черновики
# частот — level_balance.md §6a п.9.
static func _l4_special(mods: Dictionary) -> String:
	var pool: PackedStringArray = PackedStringArray()
	if bool(mods.get("shift", false)) and randf() < Levels.SHIFT_CHANCE:
		pool.append("shift")
	if bool(mods.get("split", false)) and randf() < Levels.SPLIT_CHANCE:
		pool.append("split")
	if bool(mods.get("common", false)) and randf() < Levels.COMMON_CHANCE:
		pool.append("common")
	if pool.is_empty():
		return ""
	return String(random_item(pool))


# РАЗДЕЛЕНИЕ+ (§1a, этап 6): буква и цифра уезжают в разные квадранты,
# набор согласован: гласная+чётная ИЛИ согласная+нечётная — обе части
# судятся в одну кнопку, поэтому ответы равны. Разнесение квадрантов и
# показ половин — SessionRules/SessionPresentation (item["letter"] —
# верхняя половина, item["digit"] — нижняя).
static func _make_split_item(level_index: int, mods: Dictionary) -> Dictionary:
	var as_vowel := randf() < 0.5
	var letter: String = String(random_item(VOWELS if as_vowel else CONSONANTS))
	var digit: String = String(random_item(EVEN if as_vowel else ODD))
	var answer: int = 2 if as_vowel else 1
	return {
		"type": "letter", "letter": letter, "digit": digit,
		"isVowel": as_vowel, "isEven": as_vowel, "isRed": false,
		"display": letter + digit, "active_mods": mods, "level": level_index,
		"answer_top": answer, "answer_bottom": answer,
		"is_split": true, "shift_mark": -1,
	}


# ОБЩЕЕ+ (§1a, этап 6): три символа «буква+цифра» в одном квадранте;
# генерируется только валидный набор — РОВНО один признак однороден
# (все буквы одной категории ИЛИ все цифры одной чётности), второй
# различается хотя бы в одном символе. Ответ — по однородному признаку
# (та же карта классов: гласная/чётная = 2), квадрант не влияет.
static func _make_common_item(level_index: int, mods: Dictionary) -> Dictionary:
	# Ровно один однородный признак: монетка «буквы ИЛИ цифры» + монетка
	# категории (гласные/чётные — согласные/нечётные); оба равномерны
	# (природа как у is_vowel/is_even), не баланс-параметры.
	var letters_uniform := randf() < 0.5
	var good_class := randf() < 0.5
	var letters := PackedStringArray()
	var digits := PackedStringArray()
	var answer: int = 2 if good_class else 1
	# Второстепенный признак обязан «различаться»: перебираем, пока весь
	# ряд не стал однородным (шанс 1/4, цикл ожидаемо ≤2 итерации).
	while true:
		letters.clear()
		digits.clear()
		for i in range(3):
			var v: bool = good_class if letters_uniform else randf() < 0.5
			var e: bool = good_class if not letters_uniform else randf() < 0.5
			letters.append(String(random_item(VOWELS if v else CONSONANTS)))
			digits.append(String(random_item(EVEN if e else ODD)))
		var v0 := VOWELS.has(letters[0])
		var e0 := EVEN.has(digits[0])
		var letters_mixed := false
		var digits_mixed := false
		for i in range(1, 3):
			if VOWELS.has(letters[i]) != v0:
				letters_mixed = true
			if EVEN.has(digits[i]) != e0:
				digits_mixed = true
		if letters_uniform and digits_mixed:
			break
		if not letters_uniform and letters_mixed:
			break
	var parts := PackedStringArray()
	for i in range(3):
		parts.append(String(letters[i]) + String(digits[i]))
	return {
		"type": "letter", "letter": String(letters[0]), "digit": String(digits[0]),
		"isVowel": VOWELS.has(letters[0]), "isEven": EVEN.has(digits[0]),
		"isRed": false,
		"display": " ".join(parts), "active_mods": mods, "level": level_index,
		"answer_top": answer, "answer_bottom": answer,
		"is_common": true, "shift_mark": -1,
	}


# Доводит item["display"] до вида, который игрок увидит в квадранте
# quadrant (§1a): без ДУБЛЬ+ — обычные буква+цифра, с дублем — судимый знак
# на своём месте + приманка того же класса на чужом (сверху буква+буква,
# снизу цифра+цифра; чужий знак не судится). Мутит item; вызывается
# SessionRules при показе и после реролла — витрина остаётся тупой.
static func finalize_display(item: Dictionary, quadrant: int) -> void:
	if String(item.get("type", "")) != "letter" or not bool(item.get("is_double", false)):
		return
	if quadrant < 2:
		item["display"] = String(item["letter"]) + String(item["decoy_letter"])
	else:
		item["display"] = String(item["decoy_digit"]) + String(item["digit"])


# РЕРОЛ+ (§1a, этап 5): раз в Levels.REROLL_PERIOD буква ИЛИ цифра символа
# заменяется другой из полного пула (замена не совпадает с текущей). Ответ
# считается по содержимому на момент нажатия, поэтому пересчитываются
# признаки и оба precomputed-ответа (инверсия красного сохраняется); поле
# display становится сырым буква+цифра — вызывающий обязан позвать
# finalize_display под текущий квадрант и обновить витрину.
static func reroll_item(item: Dictionary) -> void:
	if String(item.get("type", "")) != "letter":
		return
	# Монетка «буква ИЛИ цифра» — равномерный выбор двух равноправных
	# классов, природа как у is_vowel/is_even в generate_level_item; в
	# Levels не выносится (не баланс-параметр, §6a п.8 его не перечисляет).
	if randf() < 0.5:
		var letter := String(item["letter"])
		var pick := letter
		while pick == letter:
			pick = String(random_item(LETTERS_ALL))
		item["letter"] = pick
		item["isVowel"] = VOWELS.has(pick)
	else:
		var digit := String(item["digit"])
		var pick := digit
		while pick == digit:
			pick = String(random_item(DIGITS_ALL))
		item["digit"] = pick
		item["isEven"] = EVEN.has(pick)
	item["display"] = String(item["letter"]) + String(item["digit"])
	var answer_top: int = 2 if bool(item["isVowel"]) else 1
	var answer_bottom: int = 2 if bool(item["isEven"]) else 1
	if bool(item["isRed"]):
		answer_top = 1 if answer_top == 2 else 2
		answer_bottom = 1 if answer_bottom == 2 else 2
	item["answer_top"] = answer_top
	item["answer_bottom"] = answer_bottom


# Цепочный символ (§1a п.4): обычный буква+цифра без каких либо модов —
# в автоответе не должно быть ни мусора (нечего «пережидать»), ни красного
# (ответ всегда прямой). Флаг is_chain читает витрина: зелёная подсветка.
static func generate_chain_item(level_index: int) -> Dictionary:
	# Аргументы: score = 0 (моды не смотрим), force_clean = true (чистый).
	var item: Dictionary = generate_level_item(level_index, 0, true)
	item["is_chain"] = true
	return item
