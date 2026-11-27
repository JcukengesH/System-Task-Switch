class_name StageLayout
extends RefCounted
# Геометрия игрового поля: фиксированная сетка 2×2. Старый режим FULL
# (одно поле на весь экран) и ступенчатый морфинг GRID<->FULL выведены вместе
# с этапной моделью: в уровневом забеге судится пара «буква/цифра», привязка
# к углу («верх/низ») обязательна всегда.
# Узлы квадрантов приходят из Main.tscn, здесь только их rect'ы. Grid —
# обычный Control, а не GridContainer: контейнер переставил бы детей поверх
# нашей раскладки.

# px: зазор между квадрантами в сетке — унаследован от h/v_separation
# прежнего GridContainer (§10.4: число с источником, а не «на глаз»).
const CELL_SEP := 12.0

var _grid: Control
var _quadrants: Array = []


# Ставим квадранты «как есть» (anchors TOP_LEFT: position/size = честный
# rect, якоря не должны пересчитывать его за нас) и подписываемся на ресайз
# поля: изменение окна перекладывает сетку мгновенно.
func attach(grid: Control, quadrants: Array) -> void:
	_grid = grid
	_quadrants = quadrants
	if _grid == null:
		push_warning("StageLayout: узел Grid не найден — раскладка поля отключена")
		return
	for q in _quadrants:
		q.set_anchors_preset(Control.PRESET_TOP_LEFT)
		# StageLayout сам задаёт position/size напрямую, поэтому убираем
		# дизайн-таймовый custom_minimum_size из Main.tscn: иначе присвоение
		# smaller-размера движок клампит к 200x200 (проверено SIZEPROBE) —
		# при маленьком окне ячейки перекрывались бы.
		q.custom_minimum_size = Vector2.ZERO
	if not _grid.is_connected("resized", _apply_now):
		_grid.resized.connect(_apply_now)


# Расстановка квадрантов по сетке 2×2. Вызывается один раз на старте сцены
# (main.gd) и при любом ресайзе поля через коннект в attach.
func set_grid() -> void:
	_apply_now()


func _apply_now() -> void:
	if _grid == null or not is_instance_valid(_grid):
		return
	var rects := _grid_rects()
	for i in _quadrants.size():
		_set_rect(_quadrants[i], rects[i])
		_quadrants[i].visible = true


# Прямоугольники квадрантов — всегда от актуального размера поля, поэтому
# ресайз окна в любой момент ничего не ломает.
func _grid_rects() -> Array:
	var s: Vector2 = _grid.size
	var out: Array = []
	var cw: float = maxf((s.x - CELL_SEP) / 2.0, 0.0)
	var ch: float = maxf((s.y - CELL_SEP) / 2.0, 0.0)
	out.append(Rect2(Vector2(0.0, 0.0), Vector2(cw, ch)))
	out.append(Rect2(Vector2(cw + CELL_SEP, 0.0), Vector2(cw, ch)))
	out.append(Rect2(Vector2(0.0, ch + CELL_SEP), Vector2(cw, ch)))
	out.append(Rect2(Vector2(cw + CELL_SEP, ch + CELL_SEP), Vector2(cw, ch)))
	return out


func _set_rect(q: Variant, r: Rect2) -> void:
	q.position = r.position
	q.size = r.size
