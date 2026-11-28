class_name TaskGen
extends RefCounted
# Генерация буквенных заданий (hex) и правила активных модов уровня.
# Чистая статическая логика: не знает про узлы, получает level_index/score
# параметрами, состояния не держит. Пороги и шансы — только из Levels
# (единственный источник правды, level_balance.md).
# Этап 2 рефакторинга: старые режимы (shapes/stroop/master) удалены вместе
# с этапной моделью. Моды L3/L4 (double/reroll/fade/shift/split/common)
# пока объявляются только баннерами и содержимое задания не меняют —
# их генерация и отрисовка, а вместе с ними и поля ответов двойников,
# добавятся на этапах 5–6.

# ---------- Данные заданий ----------
const VOWELS := ["A", "E", "I", "O"]
const CONSONANTS := ["G", "K", "M", "R"]
const EVEN := ["2", "4", "6", "8"]
const ODD := ["3", "5", "7", "9"]
const GARBAGE_SYMBOLS := ["!", "@", "#", "$", "%", "^", "&", "*", "?", "+", "_", "№"]

# Длина мусорной строки, шт: база + разброс (наследует старый генератор
# 3 + randi() % 3, §10.4 — число с источником).
const GARBAGE_LEN_MIN := 3
const GARBAGE_LEN_SPREAD := 3

# Случайный поворот/переворот символа (используется и отрисовкой: эффект
# ПЕРЕВОРОТ+ применяется витриной с шансом Levels.LETTERS_FX_CHANCE).
const TRANSFORMS := ["flip-h", "flip-v", "rotate-180"]


# ---------- Правила модов (статические) ----------
# Активный на текущем очке набор модов уровня: {ключ мода: true}.
# Пороги — Levels.mods(level_index); ключи — контракт каталога.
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
#   у presentation (Levels.LETTERS_FX_CHANCE), на ответ не влияет.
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

	var is_vowel := randf() < 0.5
	var is_even := randf() < 0.5
	var letter: String = String(random_item(VOWELS if is_vowel else CONSONANTS))
	var digit: String = String(random_item(EVEN if is_even else ODD))
	var is_red: bool = bool(mods.get("inverse", false)) and randf() < Levels.RED_CHANCE
	# Место 1 — буква (верхние квадранты), место 2 — цифра (нижние);
	# красный символ инвертирует ответ на обеих позициях (§1a ИНВЕРСИЯ+).
	var answer_top: int = 2 if is_vowel else 1
	var answer_bottom: int = 2 if is_even else 1
	if is_red:
		answer_top = 1 if answer_top == 2 else 2
		answer_bottom = 1 if answer_bottom == 2 else 2
	return {
		"type": "letter", "letter": letter, "digit": digit,
		"isVowel": is_vowel, "isEven": is_even, "isRed": is_red,
		"display": letter + digit, "active_mods": mods, "level": level_index,
		"answer_top": answer_top, "answer_bottom": answer_bottom,
	}


# Цепочный символ (§1a п.4): обычный буква+цифра без каких либо модов —
# в автоответе не должно быть ни мусора (нечего «пережидать»), ни красного
# (ответ всегда прямой). Флаг is_chain читает витрина: зелёная подсветка.
static func generate_chain_item(level_index: int) -> Dictionary:
	# Аргументы: score = 0 (моды не смотрим), force_clean = true (чистый).
	var item: Dictionary = generate_level_item(level_index, 0, true)
	item["is_chain"] = true
	return item
