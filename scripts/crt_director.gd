class_name CrtDirector
extends Node
# Дирижёр полноэкранного CRT-постпроцесса (shaders/crt_terminal.gdshader):
# строит CanvasLayer с ColorRect поверх всего UI (layer выше ScreenLayer=50),
# ведёт uniform-параметры шейдера и «аппаратное состояние» монитора.
#
# Источники деградации (сигналы подключает main.gd, класс ничего о сессии
# не знает):
# - set_progress(p): прогресс таймера забега 0..1 -> фоновый износ
#   instability = p^INSTABILITY_CURVE (круто растёт только к концу смены);
# - on_error(): пережитая/фатальная ошибка — сильный импульс glitch_spike;
# - собственный планировщик: случайные всплески учащаются и усиливаются с
#   износом, между ними — «окна» для ввода (не короче SPIKE_GAP_MIN_SECONDS).
#
# TextCorruptor (подмена глифов в метках) живёт ребёнком: директор кормит его
# износом и импульсами, цели регистрации — main.gd (add_corruption_target).
#
# master_intensity (0..1) — пользовательский тумблер из CONFIGURATION; при 0
# оверлей скрывается целиком (ColorRect не рисуется, шейдер не исполняется),
# порча текста глушится.

const SHADER_PATH := "res://shaders/crt_terminal.gdshader"
# Выше ScreenLayer (50): захватываем и игровой слой, и экраны поверх него.
const CRT_LAYER := 100
# Кривая износа: instability = progress^CURVE. При 1.5 на экваторе таймера
# износ ~0.35 (уже джиттер), наводки (шейдерный гейт 0.2) — с ~45% смены.
const INSTABILITY_CURVE := 1.5
# Скорость подхода износа к цели, долей/с: рывок после ошибки сдергивает
# картинку за полсекунды, без мгновенных скачков uniform-ов.
const INSTABILITY_SMOOTH := 1.2
# Планировщик импульсов: задержка между всплесками берётся от
# SPIKE_GAP_MAX_SECONDS, сжимаемая до SPIKE_GAP_MIN_SECONDS при полном износе;
# окно чтения команд (минимум) — всегда не короче SPIKE_GAP_MIN_SECONDS.
const SPIKE_GAP_MIN_SECONDS := 1.5
const SPIKE_GAP_MAX_SECONDS := 9.0
# Порог износа, ниже которого случайных всплесков нет (устойчивый ЭЛТ).
const SPIKE_FLOOR := 0.10
# Сила импульса: база + вклад износа + разброс, клампится в 0..1.
const SPIKE_STRENGTH_BASE := 0.30
const SPIKE_STRENGTH_INST := 0.55
const SPIKE_STRENGTH_JITTER := 0.25
# Фазы импульса (сек): подъём почти мгновенный, удержание — «слепое окно»,
# спад мягкий. Держим сумму < SPIKE_GAP_MIN_SECONDS, чтобы читатель не тонул.
const SPIKE_RISE_SECONDS := 0.05
const SPIKE_HOLD_MIN_SECONDS := 0.08
const SPIKE_HOLD_INST_SECONDS := 0.20
const SPIKE_FALL_SECONDS := 0.30
# Импульс за ошибку игрока (сильный; схлопывание луча наложится на него сам
# — оно удел финальной трети таймера, где instability переваливает за 0.85).
const ERROR_SPIKE := 0.80

var _layer: CanvasLayer
var _rect: ColorRect
var _material: ShaderMaterial
var _corruptor: TextCorruptor
var _spike_tween: Tween
# Шейдер мог не загрузиться (битый res:// путь) — тогда визуала нет, и
# импульсы/видимость слоя глушатся целиком, а не «белеют» плашкой ColorRect.
var _has_shader: bool = true

var _master: float = 1.0
var _target_instability: float = 0.0
var _instability: float = 0.0
var _spike: float = 0.0
var _gap_left: float = 0.0


func _ready() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "CrtLayer"
	_layer.layer = CRT_LAYER
	add_child(_layer)

	_material = ShaderMaterial.new()
	_material.shader = load(SHADER_PATH)
	_has_shader = _material.shader != null
	if not _has_shader:
		# Не критично: без шейдера ColorRect — просто плашка, глушим слой.
		push_warning("CrtDirector: шейдер %s не найден — CRT-эффект выключен" % SHADER_PATH)

	_rect = ColorRect.new()
	_rect.name = "CrtScreen"
	_rect.material = _material
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_rect)

	_corruptor = TextCorruptor.new()
	_corruptor.name = "TextCorruptor"
	add_child(_corruptor)

	_apply_master()
	_gap_left = randf_range(SPIKE_GAP_MIN_SECONDS, SPIKE_GAP_MAX_SECONDS)


func _process(delta: float) -> void:
	# Износ: плавный подход к цели, затем импульсный планировщик.
	if not is_equal_approx(_instability, _target_instability):
		_instability = move_toward(_instability, _target_instability, delta * INSTABILITY_SMOOTH)
		if _has_shader:
			_material.set_shader_parameter("instability", _instability)
		_corruptor.set_intensity(_instability)

	if _instability > SPIKE_FLOOR:
		_gap_left -= delta
		if _gap_left <= 0.0:
			var strength: float = clampf(SPIKE_STRENGTH_BASE + _instability * SPIKE_STRENGTH_INST
					+ randf() * SPIKE_STRENGTH_JITTER, 0.0, 1.0)
			trigger_spike(strength)
			# Всплески учащают с износом, но «окно» не короче SPIKE_GAP_MIN_SECONDS.
			var span: float = lerpf(SPIKE_GAP_MAX_SECONDS, SPIKE_GAP_MIN_SECONDS, _instability)
			_gap_left = randf_range(SPIKE_GAP_MIN_SECONDS, maxf(SPIKE_GAP_MIN_SECONDS, span))


# ---------- Публичный контракт (использует main.gd) ----------

# Пользовательская сила эффекта (CONFIGURATION / SettingsIO.crt_intensity).
func set_master_intensity(v: float) -> void:
	_master = clampf(v, 0.0, 1.0)
	_apply_master()


# Прогресс таймера забега (0..1) из SessionRules.run_progress_changed.
func set_progress(progress: float) -> void:
	var p: float = clampf(progress, 0.0, 1.0)
	_target_instability = pow(p, INSTABILITY_CURVE)


# Ошибка игрока: резкий сбой монитора + всплеск порчи символов. Без гейта по
# износу — «сбой от удара» не зависит от фонового состояния трубки (иначе
# ошибка в первую секунду уровня осталась бы без вспышки).
func on_error() -> void:
	trigger_spike(ERROR_SPIKE)


# Итог забега / рестарт: монитор «остывает» (катсцены/меню идут на нулевом
# износе), незавершённый импульс обрывается сразу — твин старого забега не
# должен досматривать uniform нового, а «окно» рестарта не начинается с чужого
# пика glitch_spike.
func on_run_finished(_reason: String, _level_index: int, _progress_pct: int) -> void:
	set_progress(0.0)
	if _spike_tween != null and _spike_tween.is_valid():
		_spike_tween.kill()
	_set_spike(0.0)
	_corruptor.clear_all()


func add_corruption_target(label: Label) -> void:
	_corruptor.targets.append(label)


# ---------- Внутреннее ----------

func _apply_master() -> void:
	if _material != null:
		_material.set_shader_parameter("master_intensity", _master)
	if _layer != null:
		# Без шейдера слой не показываем вообще: ColorRect с ShaderMaterial
		# без shader — белая плашка на весь экран.
		_layer.visible = _has_shader and _master > 0.0
	if _corruptor != null:
		_corruptor.enabled = _master > 0.0


# Импульсный сбой: твин glitch_spike 0 -> strength -> 0. Нынешний импульс
# перетирается новым (задолго до конца окна — редкий случай двойного удара).
func trigger_spike(strength: float) -> void:
	if not _has_shader:
		return
	var s: float = clampf(strength, 0.0, 1.0)
	if _spike_tween != null and _spike_tween.is_valid():
		_spike_tween.kill()
	_spike_tween = create_tween()
	_spike_tween.tween_method(_set_spike, _spike, s, SPIKE_RISE_SECONDS)
	_spike_tween.tween_interval(SPIKE_HOLD_MIN_SECONDS + s * SPIKE_HOLD_INST_SECONDS)
	_spike_tween.tween_method(_set_spike, s, 0.0, SPIKE_FALL_SECONDS)
	_corruptor.burst(s)


func _set_spike(v: float) -> void:
	_spike = v
	if _material != null:
		_material.set_shader_parameter("glitch_spike", v)
