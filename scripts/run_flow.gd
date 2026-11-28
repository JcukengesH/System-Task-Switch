class_name RunFlow
extends RefCounted
# Маршрутизация итогов забега и входов в забег (долг №1 ARCHITECTURE, этап 6+):
# что показывать после end_game (run_finished), куда ведут «продолжить/
# рестарт/магазин» с катсцен, отложенные пост-победные экраны разблокировки
# (level_balance.md §6 п.5) и штатные входы в забег (меню, Boot, рестарт).
# Машина состояний и видимость поля — узлы main.gd: сюда приходят только
# сервисные Callable с объектом-получателем main (Node, не RefCounted) —
# обратные ссылки есть (лямбды держат main), но Node не учитывается счётчиком
# ссылок, поэтому цикл main→_flow→лямбда→main утечки RefCounted не создаёт.

# ---------- Зависимости (заполняет main.gd при связывании) ----------
var router: ScreenRouter
var music: MusicDeck
var session: SessionRules    # только читается run_bytes для катсцен
var meta: MetaStore          # баланс байтов для катсцены поражения

# Сервисы сцены (лямбды main.gd): enter_game() — состояние GAME + снятие
# экрана + поле видно; enter_cutscene() — состояние CUTSCENE + поле скрыто;
# start_run(level_index: int); goto_menu(); open_shop().
var enter_game: Callable
var enter_cutscene: Callable
var start_run: Callable
var goto_menu: Callable
var open_shop: Callable

# Уровень, с которого продолжит забег рестарт с катсцены: после поражения —
# текущий уровень, после LEVEL COMPLETE — следующий (level_balance.md §1).
# Ставит on_run_finished, читает start_resumed.
var resume_level: int = SessionRules.FIRST_PLAYABLE_LEVEL

# Пост-победный экран-заглушка, ожидающий показа (этап 4б): ставится на
# level_complete у уровней с полем "unlocks" (L2/L3/L4), потребляется после
# катсцены победы (on_restart / _after_final_cutscene) и гасится при
# входе в меню — там экран доступен пунктом навсегда (§6 п.5).
var pending_unlock: String = ""


# ---------- Итог забега (сигнал SessionRules.run_finished) ----------
# Аргумент 2 — номер уровня (старая семантика «индекс этапа» выведена):
# LEVEL COMPLETE на последнем играбельном уровне = финал забега,
# на остальных — экран continue со стартом следующего уровня.
func on_run_finished(reason: String, level_index: int, progress_pct: int) -> void:
	var last: int = Levels.LEVELS.size() - 1
	if reason == "level_complete":
		# Пост-победный экран «сразу после победы» (§6 п.5) — покажем после
		# катсцены; на проигрышных ветках экран не полагается.
		pending_unlock = Levels.unlocks_for(level_index)
		if pending_unlock == Levels.SHOP_UNLOCK:
			# Магазин — не заглушка: немедленного показа нет, после победы на
			# L1 он просто встаёт пунктом меню и кнопкой на экране поражения
			# (решение владельца 28.11).
			pending_unlock = ""
		if level_index < Levels.FIRST_PLAYABLE:
			# Обучение: катсцен и заглушек нет, boot_done уже установлен —
			# гейт пропускает, прямо в меню.
			pending_unlock = ""
			goto_menu.call()
			return
		if level_index >= last:
			_show_end_cutscene()
		else:
			resume_level = level_index + 1
			_show_shift_complete(level_index, progress_pct)
	else:
		# fail_error / timeout / aborted: рестарт перезапускает ТЕКУЩИЙ уровень.
		resume_level = level_index
		_show_lose_cutscene(reason, level_index, progress_pct)


# ---------- Катсцены (показывает ScreenRouter, данные — из забега) ----------
func _show_end_cutscene() -> void:
	music.play("outro")
	enter_cutscene.call()
	# После финала — экран стресс-теста, и только потом меню (§1).
	router.show_end_cutscene(session.run_bytes, _after_final_cutscene)


func _after_final_cutscene() -> void:
	if pending_unlock != "":
		open_unlock(pending_unlock, goto_menu)
		return
	goto_menu.call()


func _show_lose_cutscene(reason: String, failed_level: int, progress_pct: int) -> void:
	music.play("outro")
	enter_cutscene.call()
	# Гейт магазина на экране поражения (решение владельца 28.11): до победы
	# на L1 пункт «OPEN SYSTEM UPDATE» не показывается.
	router.show_lose_cutscene(reason, failed_level, progress_pct,
			session.run_bytes, meta.balance(), meta.shop_unlocked())


func _show_shift_complete(completed_level: int, progress_pct: int) -> void:
	music.play("outro")
	enter_cutscene.call()
	router.show_shift_complete(completed_level, progress_pct, session.run_bytes)


# ---------- Маршруты с экранов итогов (сигналы ScreenRouter) ----------
func on_restart() -> void:
	# «Продолжить» после LEVEL COMPLETE с разблокированным экраном: сначала
	# заглушка, затем следующий уровень (§6 п.5). После поражения
	# pending_unlock пуст — рестарт идёт напрямую.
	if pending_unlock != "":
		open_unlock(pending_unlock, start_resumed)
		return
	start_resumed()


func on_shop() -> void:
	# Магазин прямо с экрана поражения: байты забега уже зачислены в
	# end_game(), так что баланс на витрине актуален. «Назад» -> main menu.
	open_shop.call()


func open_unlock(action: String, on_back: Callable) -> void:
	# Потребили отложенный показ; состояние не трогаем: вызов всегда идёт
	# из CUTSCENE/MENU, где игровой ввод и так глушен экраном.
	pending_unlock = ""
	router.show_unlock_stub(action, meta.snapshot(), on_back)


# ---------- Входы в забег ----------
func start_from_menu() -> void:
	enter_game.call()
	# Новый забег из меню стартует с первого непройденного уровня (v2, этап 3):
	# на чистом прогрессе = L1, после зачистки уровней — следующий непройденный;
	# все пройдены — снова L1. Рестарт после поражения идёт не отсюда,
	# а через on_restart / resume_level (текущий уровень).
	start_run.call(meta.first_uncleared_level())


func start_boot() -> void:
	# Играбельное обучение перед меню (level_balance.md §1): 25 очков, без
	# таймера, проигрыш невозможен (каталожный флаг no_lose). После победы
	# SessionRules ставит boot_done, и on_run_finished ведёт прямо в меню.
	enter_game.call()
	start_run.call(0)


func start_resumed() -> void:
	enter_game.call()
	# «Restart» после поражения = текущий уровень, «continue» после LEVEL
	# COMPLETE = следующий: оба идут через restart_requested катсцены,
	# различие задаёт resume_level (см. on_run_finished).
	start_run.call(resume_level)


# Гашение отложенного показа при входе в меню (main._show_main_menu).
func clear_pending() -> void:
	pending_unlock = ""
