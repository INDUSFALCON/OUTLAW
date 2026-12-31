class_name CombatEncounter
extends Node3D
## Dormant combat yard controller: activates when the player enters the yard,
## relays guard assistance requests and reports when every guard is down.
##
## The encounter does not drive the guards; each [EnemyController] runs its own
## perception and [EnemyStateMachine]. This node only owns the yard-level
## lifecycle (dormant -> active -> cleared), which keeps the rest of the test
## range quiet until the player walks into the combat area: while dormant its
## guards have engagement disabled (they only patrol their loops and ignore
## sight and gunfire elsewhere). Damage to a guard while dormant emits an
## assistance request, which activates the encounter.

signal combat_started()
signal enemy_killed(enemy: EnemyController)
signal combat_cleared()

## Centre of the west-side combat yard in world space.
@export var yard_center: Vector3 = Vector3(-34.0, 0.0, 14.0)
## The encounter wakes when the on-foot player is within this flat distance.
@export var activation_radius: float = 13.0

var _enemies: Array[EnemyController] = []
var _player: PlayerController = null
var _active: bool = false
var _cleared: bool = false
var _alive_count: int = 0


func _ready() -> void:
	add_to_group("combat_encounter")
	for child: Node in get_children():
		var enemy := child as EnemyController
		if enemy == null:
			continue
		_enemies.append(enemy)
		enemy.set_engagement_enabled(false)
		enemy.died.connect(_on_enemy_died)
		enemy.assistance_requested.connect(_on_assistance_requested.bind(enemy))
	_alive_count = _enemies.size()
	if _alive_count == 0:
		_cleared = true


func _physics_process(_delta: float) -> void:
	if _cleared:
		return
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as PlayerController
	if _player == null:
		return
	if not _active:
		if _player.is_dead() or _player.is_driving():
			return
		var dx := _player.global_position.x - yard_center.x
		var dz := _player.global_position.z - yard_center.z
		if Vector2(dx, dz).length() <= activation_radius:
			_activate(_player.global_position)


func _activate(intrusion_position: Vector3) -> void:
	_active = true
	combat_started.emit()
	# Enable every survivor before alerting anyone: the first ALERT transition
	# relays an assistance request that the others must be able to hear.
	for enemy: EnemyController in _enemies:
		if not enemy.is_dead():
			enemy.set_engagement_enabled(true)
	for enemy: EnemyController in _enemies:
		if not enemy.is_dead():
			enemy.receive_assistance(intrusion_position)


## A guard entering ALERT calls its nearby allies (request assistance). If the
## encounter is still dormant (the guard was shot from outside the yard), the
## request wakes the whole encounter instead.
func _on_assistance_requested(position: Vector3, source: EnemyController) -> void:
	if _cleared:
		return
	if not _active:
		_activate(position)
		return
	for enemy: EnemyController in _enemies:
		if enemy != source and not enemy.is_dead():
			enemy.receive_assistance(position)


func _on_enemy_died(enemy: EnemyController) -> void:
	_recache_alive()
	enemy_killed.emit(enemy)
	if _alive_count == 0 and not _cleared:
		_cleared = true
		_active = false
		combat_cleared.emit()


func _recache_alive() -> void:
	var alive := 0
	for enemy: EnemyController in _enemies:
		if not enemy.is_dead():
			alive += 1
	_alive_count = alive


# --- Read-only accessors -------------------------------------------------------

func is_active() -> bool:
	return _active and not _cleared


func is_cleared() -> bool:
	return _cleared


func get_alive_count() -> int:
	return _alive_count


func get_total_count() -> int:
	return _enemies.size()


func get_enemies() -> Array[EnemyController]:
	return _enemies


## One-word lifecycle status for the HUD and debug overlay.
func get_status_text() -> String:
	if _cleared:
		return "CLEARED"
	if _active:
		return "ACTIVE"
	return "DORMANT"
