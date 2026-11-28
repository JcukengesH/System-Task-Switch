class_name SceneDresser
extends RefCounted
# Оформление дерева Main (долг №1 ARCHITECTURE, этап 6+): терминальный шрифт
# и мышиная прозрачность игрового(sub)дерева. Чистые статические хелперы без
# состояния: оркестратор вызывает их на своих узлах, ссылки не хранит.

const FONT_REGULAR_PATH := "res://fonts/HomeVideo-Regular.otf"
const FONT_BOLD_PATH := "res://fonts/HomeVideo-Bold.otf"


# Загружает HomeVideo (+ bold-вариант для ИНВЕРСИИ+/жирных заголовков), при
# отсутствии — системный моноширинный; ставит глифы квадрантам.
# Возвращает [regular, bold] — пару сохраняет main для роутера и экранов.
static func apply_terminal_theme(quadrants: Array) -> Array[Font]:
	var font: Font = null
	var font_bold: Font = null

	if ResourceLoader.exists(FONT_REGULAR_PATH):
		font = load(FONT_REGULAR_PATH)
	if ResourceLoader.exists(FONT_BOLD_PATH):
		font_bold = load(FONT_BOLD_PATH)

	if font == null:
		push_warning("HomeVideo-Regular не найден, использую системный моноширинный.")
		var mono := SystemFont.new()
		mono.font_names = PackedStringArray(["Courier New", "Consolas", "DejaVu Sans Mono", "Liberation Mono", "monospace"])
		font = mono
	if font_bold == null:
		font_bold = font

	# Квадранты — массив узлов без class_name (чужой item_display.gd);
	# нетипизированный обход — проектная конвенция (fx_director/stage_layout).
	for q in quadrants:
		q.set_fonts(font, font_bold)
	var pair: Array[Font] = [font, font_bold]
	return pair


# Рекурсивно ставим IGNORE на игровое поддерево, чтобы клики доходили до
# _unhandled_input оркестратора.
static func set_game_input_transparent(root: Control) -> void:
	# Корневой Control тоже должен пропускать мышь, иначе он перехватит
	# все клики раньше, чем они дойдут до _unhandled_input.
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var bg := root.get_node_or_null("Background")
	if bg:
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var margin := root.get_node_or_null("Margin")
	if margin:
		_make_subtree_ignore_mouse(margin)


static func _make_subtree_ignore_mouse(node: Node) -> void:
	if node is Control:
		node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c: Node in node.get_children():
		_make_subtree_ignore_mouse(c)


# Шрифт ко ВСЕМУ дереву (включая динамически созданные ноды).
static func apply_font_recursive(node: Node, font: Font) -> void:
	if node is Control:
		node.add_theme_font_override("font", font)
	for child: Node in node.get_children():
		apply_font_recursive(child, font)
