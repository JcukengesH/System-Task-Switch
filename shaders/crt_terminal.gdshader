shader_type canvas_item;

// Полноэкранный постпроцесс «плоский ЭЛТ начала 2000-х» (Sony FD Trinitron /
// LG Flatron / Samsung SyncMaster). Монтируется CrtDirector (scripts/crt_director.gd)
// на CanvasLayer поверх всего UI; аппаратные дефекты нарастают с таймером забега:
// instability — фоновый износ (0..1), glitch_spike — импульсный срыв сигнала
// (0..1, дёргается твином из GDScript).
//
// Базовое состояние (instability = 0) — «Authentic-but-readable»: ядро символов
// чёткое, только мипмапный ореол люминофора, едва заметная бочка (≤2%), тонкие
// сканлайны, апертурная решётка, аберрация по углам, оттенок антибликового
// стекла. Аварийное состояние — физические дефекты развёртки и VGA-сигнала:
// наводки, джиттер строк, срывы горизонталки, магнитные пятна, прокрутка
// кадра, схлопывание луча. Между импульсами — «окна» тишины для ввода команд.

// Захват всего кадра (весь UI лежит ниже этого слоя). filter_linear_mipmap
// обязателен: ореол люминофора читается с мипмапов экранной текстуры.
uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;

// ---------- Общие (балансировка / меню настроек / управление из кода) ----------
uniform float master_intensity : hint_range(0.0, 1.0) = 1.0;			// общий микс эффекта
uniform float bloom_intensity : hint_range(0.0, 2.0) = 0.65;			// сила ореола люминофора
uniform float bloom_radius : hint_range(1.0, 5.0) = 2.5;				// радиус ореола (мип ~ log2)
uniform float curvature : hint_range(0.0, 0.1) = 0.015;				// бочка плоского кинескопа
uniform float scanline_opacity : hint_range(0.0, 0.5) = 0.12;			// горизонтальные сканлайны
uniform float grille_opacity : hint_range(0.0, 0.5) = 0.08;			// вертикальная RGB-решётка
uniform float corner_chromatic_aberration : hint_range(0.0, 3.0) = 0.8;	// аберрация по углам (в центре 0)
uniform float glass_tint_strength : hint_range(0.0, 0.1) = 0.03;		// оттенок антибликового стекла
// ---------- Дефекты (их ведёт CrtDirector) ----------
uniform float instability : hint_range(0.0, 1.0) = 0.0;				// постоянный фоновый износ
uniform float glitch_spike : hint_range(0.0, 1.0) = 0.0;				// резкий импульс сбоя (Tween)

// Отключённый люминофор под антибликовым стеклом: на выходе #08090B. Числа —
// ЛИНЕЙНЫЕ (sRGB->линейные от 8/9/11): в Forward+/Vulkan 2D-канвас линейный и
// движок сам кодирует в sRGB, sRGB-константа выглядела бы как серая дымка
// ~#303133. В Compatibility/GL (Android) 2D без конверсии — там пол будет
// темнее задуманного (осознанный компромисс, десктоп — основной таргет).
// Дефолт glass_tint_strength (0.03) при TINT_GAIN даёт ровно #08090B на чёрном.
const vec3 GLASS_OFF = vec3(0.00243, 0.00273, 0.00335);
const float TINT_GAIN = 33.0;
// Масштаб кривизны: дефолт 0.015 => край экрана уходит на ~1% (просьба
// владельца: 1–2% максимум, «мультяшной» бочки быть не должно).
const float CURVATURE_SCALE = 5.0;
// Скан-строка: период 2 аппаратных пикселя (тоньше — уже мерцание, не строки).
const float SCANLINE_PERIOD_PX = 2.0;
// Полоса срыва горизонталки: 14 строк растра; край полосы сглажен на 2 строки.
const float TEAR_BAND_ROWS = 14.0;
const float TEAR_AA_ROWS = 2.0;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE;			// размер пикселя экрана в uv
	vec2 res = 1.0 / px;					// разрешение вьюпорта в пикселях
	float inst = instability;
	float spike = glitch_spike;

	// ============ Дефекты видеосигнала (до геометрии стекла) ============
	vec2 uv = SCREEN_UV;

	// 1. Микро-джиттер (VGA Contact Jitter): высокочастотное дрожание строк
	// на 0–3 пикселя, квант строки 2 px, обновление ~30 Гц.
	if (inst > 0.001) {
		float row = floor(uv.y * res.y / 2.0);
		float j = (hash21(vec2(row, floor(TIME * 30.0))) - 0.5) * 2.0;
		// Амплитуда держим в ТЗ-пределе 1–3 px: max (0.3+1.9+0.8) = 3 px.
		uv.x += j * inst * (0.3 + 1.9 * inst + 0.8 * spike) * px.x;
	}

	// 2. Сетевые наводки (Hum Bars): полоса перепада яркости и геометрии,
	// медленно ползущая снизу вверх (~18 с цикл); gate: instability > 0.2.
	float hum = smoothstep(0.2, 1.0, inst);
	float hum_y = fract(TIME * 0.055);
	// smoothstep требует edge0 < edge1 (обратные — UB по GLSL-спеке), рампa
	// инвертируется явно: 1 в центре полосы, 0 на краю.
	float hum_w = (1.0 - smoothstep(0.0, 0.06, abs(SCREEN_UV.y - hum_y))) * hum;
	uv.x += hum_w * 0.005 * sin(SCREEN_UV.y * res.y * 0.35 + TIME * 26.0);

	// 3. Срыв строчной развертки (Horizontal Sync Tearing): случайные
	// горизонтальные полосы резко сдвигаются по X во время glitch_spike,
	// «разрезая» строки. Тик выбора полос ~15 Гц; выход за край заворачивает
	// строку (wrap) — как на мониторе со сдвинутой фазой строчной развёртки.
	if (spike > 0.05) {
		float bt = floor(TIME * 15.0);
		float fb = uv.y * res.y / TEAR_BAND_ROWS;
		float b = floor(fb);
		float sel = hash21(vec2(b, bt));
		if (sel > 0.78) {
			float hlf = fract(sel * 41.37) * 2.0 - 1.0;
			float fr = fract(fb);
			float aa = clamp(min(fr, 1.0 - fr) * TEAR_BAND_ROWS / TEAR_AA_ROWS, 0.0, 1.0);
			uv.x = fract(uv.x + hlf * (14.0 + 96.0 * spike) * px.x * aa * spike);
		}
	}

	// 4. Эффект размагничивания (магнитные пятна): у краёв/углов — локальное
	// сильное расслоение RGB, растёт с износом; пятна дрейфуют, как от
	// поднесённого магнита.
	float mag = smoothstep(0.35, 1.0, inst);
	vec2 sp1 = vec2(0.06, 0.78) + 0.012 * sin(vec2(TIME * 0.09, TIME * 0.07));
	vec2 sp2 = vec2(0.95, 0.16) + 0.012 * sin(vec2(TIME * 0.06 + 2.1, TIME * 0.08 + 1.3));
	vec2 dd1 = (uv - sp1) * vec2(1.0, 1.3);
	vec2 dd2 = (uv - sp2) * vec2(1.0, 1.3);
	float spot = (exp(-dot(dd1, dd1) * 46.0) + exp(-dot(dd2, dd2) * 60.0) * 0.7) * mag;

	// 5. Прыжок кадровой развертки (Vertical Roll): при spike > 0.7 кадр
	// кратковременно прокручивается; освободившаяся полоса (внизу, sy > 1) —
	// чёрный синхроимпульс с редкими светлыми штрихами (числа линейные,
	// иначе «штрихи» на Vulkan горят серым).
	float vroll = smoothstep(0.7, 1.0, spike) * (0.05 + 0.09 * inst);
	float syc = uv.y + vroll;
	// 6. Схлопывание луча (CRT Beam Collapse): при instability > 0.85 +
	// импульс изображение сжимается по вертикали к центру; вне кадра — чёрные
	// поля развёртки.
	float bc = smoothstep(0.85, 1.0, inst) * spike * (0.7 + 0.3 * sin(TIME * 11.0));
	float sy = (syc - 0.5) * (1.0 - 0.28 * bc) + 0.5;
	bool in_scan = sy >= 0.0 && sy <= 1.0;
	// 1.0 в полосе «вне развёртки» (сверху при vertical roll), 0.0 в кадре.
	float band_h = in_scan ? 0.0 : 1.0;
	// X не клампим: сдвиг срыва строки должен заворачиваться на противоположный
	// край (fract при выборке), как на мониторе со сдвинутой фазой развёртки.
	vec2 suv = vec2(uv.x, clamp(sy, 0.0, 1.0));

	// ============ Геометрия плоского кинескопа ============
	// Бочка ~1% на дефолте: обратная выборка, центр неподвижен, края дугой.
	vec2 cc = suv - 0.5;
	vec2 guv = 0.5 + cc * (1.0 + curvature * CURVATURE_SCALE * dot(cc, cc));

	// Чёткое ядро + хроматическая аберрация: нулевая в центре, растёт к углам
	// (вес — квадрат расстояния) плюс локальное расслоение магнитных пятен.
	// Направление — gc/|gc| с защищённым знаменателем (normalize(0) неопределён).
	vec2 gc = guv - 0.5;
	vec2 ca = gc * dot(gc, gc) * corner_chromatic_aberration * 0.004;
	ca += gc / max(length(gc), 1e-4) * spot * 0.0075;
	// Выборка: X по wrap-логике строки (fract), Y — clamp (кадр не заворачивается).
	vec3 core;
	if (in_scan) {
		core = vec3(
			texture(screen_texture, vec2(fract(guv.x - ca.x), clamp(guv.y - ca.y, 0.0, 1.0))).r,
			texture(screen_texture, vec2(fract(guv.x), clamp(guv.y, 0.0, 1.0))).g,
			texture(screen_texture, vec2(fract(guv.x + ca.x), clamp(guv.y + ca.y, 0.0, 1.0))).b
		);
	} else {
		// Полоса вне развёртки: почти чёрная (линейные доли), с редкими тусклыми
		// строками синхры. Число 0.05 в линейном пространстве дало бы яркое
		// серое пятно — занижаем до читаемо-едва-заметного.
		float line = step(0.94, hash21(vec2(floor(SCREEN_UV.y * res.y), floor(TIME * 20.0))));
		core = vec3(0.002 + 0.012 * line);
	}

	// ============ Свечение люминофора (главный акцент) ============
	// Мягкий физический ореол с мипмапов экранной текстуры: чёткое ядро
	// сохраняется, светятся только яркие области (белые символы, ASCII-рамки),
	// тёмный фон ореол не молочит. Крест из 4 отсчётов + широкий внешний мип.
	float lod = clamp(log2(max(bloom_radius, 1.0)), 0.0, 3.0);
	vec2 tx = px * pow(2.0, lod) * 1.25;
	vec3 halo = textureLod(screen_texture, guv, lod).rgb;
	halo += textureLod(screen_texture, guv + vec2(tx.x, 0.0), lod).rgb;
	halo += textureLod(screen_texture, guv - vec2(tx.x, 0.0), lod).rgb;
	halo += textureLod(screen_texture, guv + vec2(0.0, tx.y), lod).rgb;
	halo += textureLod(screen_texture, guv - vec2(0.0, tx.y), lod).rgb;
	halo /= 5.0;
	vec3 wide = textureLod(screen_texture, guv, min(lod + 1.0, 4.0)).rgb;
	halo = halo * 0.75 + wide * 0.25;
	float hlum = dot(halo, vec3(0.299, 0.587, 0.114));
	vec3 col = core + halo * smoothstep(0.12, 0.55, hlum) * bloom_intensity * 1.35;

	// ============ Развёртка растра ============
	// Сканлайны: плавная синусоида на аппаратные строки (2 px период),
	// выровнена по центрам пикселей — без «бега» полос при ресайзе окна;
	// низкая непрозрачность (по умолчанию 12%) не съедает тонкие линии ASCII.
	float s = (SCREEN_UV.y - 0.5 * px.y) * res.y / SCANLINE_PERIOD_PX;
	col *= 1.0 - scanline_opacity * (0.5 + 0.5 * cos(s * TAU));
	// Апертурная решётка: едва различимая вертикальная RGB-маска (период
	// 3 пикселя), выровнена по пиксельной сетке так же, как сканлайны.
	float gp = (SCREEN_UV.x - 0.5 * px.x) * res.x / 3.0;
	vec3 gm = vec3(
		0.5 + 0.5 * cos(gp * TAU),
		0.5 + 0.5 * cos((gp + 0.3333) * TAU),
		0.5 + 0.5 * cos((gp + 0.6667) * TAU)
	);
	col *= mix(vec3(1.0), gm, grille_opacity * 2.0);

	// ============ Стекло: виньетка, закруглённые углы, оттенок ============
	vec2 vc = SCREEN_UV - 0.5;
	float vig = clamp(1.0 - dot(vc, vc) * (0.9 + curvature * 6.0), 0.0, 1.0);
	col *= mix(1.0, vig, 0.4);
	// Закруглённые углы рамки экрана: суперэллипс, за порогом — тёмный пластик
	// монитора вместо среза картинки (0.0015 линейный ≈ #070707 на выходе).
	vec2 se = abs(SCREEN_UV - 0.5) * 2.0;
	float ring = pow(pow(se.x, 4.5) + pow(se.y, 4.5), 1.0 / 4.5);
	float bez = 1.0 - smoothstep(1.02, 1.14, ring);
	col = mix(vec3(0.0015), col, bez);
	// Антибликовое стекло: чёрный фон — не нулевой, а «выключенный люминофор».
	col = max(col, GLASS_OFF * glass_tint_strength * TINT_GAIN * bez);

	// Яркость: перепад полосы наводки + лёгкое сетевое мерцание питания
	// (растёт с износом, остаётся в пределах читаемости).
	col *= 1.0 + 0.05 * hum_w + 0.008 * sin(TIME * 57.3) * inst;

	// Полоса vertical roll (область вне развёртки): затемнение к тёмному
	// оттенку синхропаузы — луч гаснет, строки синхры из «шума» core остаются
	// едва различимыми бликами на почти чёрном.
	col *= 1.0 - 0.55 * band_h;
	// Схлопывание луча: светящаяся центральная горизонталь + общий буст яркости.
	float cline = exp(-abs(SCREEN_UV.y - 0.5) * res.y * 0.7) * bc;
	col += vec3(1.0, 0.98, 0.92) * cline * 0.6;
	col *= 1.0 + bc * 0.3;

	// Общий микс для меню настроек: master_intensity < 1 подмешивает исходный
	// кадр. При master = 1 (игра) сырая выборка не нужна — не платим её.
	if (master_intensity >= 0.999) {
		COLOR = vec4(col, 1.0);
	} else {
		vec3 raw = texture(screen_texture, SCREEN_UV).rgb;
		COLOR = vec4(mix(raw, col, master_intensity), 1.0);
	}
}
