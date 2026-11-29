class_name DebugMenuUi
extends RefCounted
# Витрина F3 debug-меню «START LEVEL»: кнопки играбельных уровней каталога
# Levels. Отделена от HudBuilder по двум причинам: сам HUD остаёт
# единой точкой сборки игровых нод, а debug-контур перед релизом вычищается
# удалением ЭТОГО файла и одного вызова (docs/ARCHITECTURE.md, «Долги» п.6).
# Уровни и названия — только из Levels (единый источник, §10.4): меню даёт
# прыгнуть в любой уровень забега в обход прогрессии.


# Строит панель, вешает её на host и возвращает (HudBuilder keeps ссылку
# в debug_menu и крутит только видимость). on_pick получает индекс уровня
# из Levels.LEVELS (0..4; 0 — обучение Boot, вне прогрессии забега).
static func build(host: Node, on_pick: Callable) -> PanelContainer:
	var debug_menu := PanelContainer.new()
	debug_menu.name = "DebugMenu"
	debug_menu.visible = false
	debug_menu.set_anchors_preset(Control.PRESET_CENTER)
	# Ширина под все колонки каталога (5 кнопок по 110 + зазоры + поля).
	debug_menu.offset_left = -330
	debug_menu.offset_right = 330
	debug_menu.offset_top = -150
	debug_menu.offset_bottom = 150

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.95)
	style.border_color = Color.WHITE
	style.set_border_width_all(2)
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	debug_menu.add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	debug_menu.add_child(vbox)

	var title := Label.new()
	title.text = "F3: START LEVEL"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	var sub := Label.new()
	sub.text = "обходит прогрессию · байты/очки не начисляются"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 11)
	sub.modulate = Color(1, 1, 1, 0.6)
	vbox.add_child(sub)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 10)
	vbox.add_child(columns)

	# Кнопки всех индексов каталога: 0 — обучение Boot (вне забега, для
	# ручной проверки тьюториала), 1..4 — уровни прогрессии.
	for i in Levels.LEVELS.size():
		var level: Dictionary = Levels.LEVELS[i]
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 4)
		columns.add_child(col)

		var header := Label.new()
		header.text = str(level.get("title", "L%d" % i))
		header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		header.add_theme_font_size_override("font_size", 14)
		header.modulate = Color(0.7, 0.7, 0.7)
		col.add_child(header)

		var btn := Button.new()
		btn.text = "ОБУЧЕНИЕ" if i == 0 else "УРОВЕНЬ %d" % i
		btn.custom_minimum_size = Vector2(110, 28)
		_style_button(btn)
		btn.pressed.connect(on_pick.bind(i))
		col.add_child(btn)

	host.add_child(debug_menu)
	return debug_menu


static func _style_button(btn: Button) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0, 0, 0, 1)
	box.border_color = Color(1, 1, 1, 1)
	box.set_border_width_all(2)
	box.content_margin_left = 10
	box.content_margin_right = 10
	box.content_margin_top = 6
	box.content_margin_bottom = 6

	var box_hover: StyleBoxFlat = box.duplicate()
	box_hover.bg_color = Color(1, 1, 1, 1)

	btn.add_theme_stylebox_override("normal", box)
	btn.add_theme_stylebox_override("hover", box_hover)
	btn.add_theme_stylebox_override("pressed", box_hover)
	btn.add_theme_stylebox_override("focus", box)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.BLACK)
	btn.add_theme_color_override("font_pressed_color", Color.BLACK)
