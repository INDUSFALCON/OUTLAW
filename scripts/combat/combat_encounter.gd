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
## Client-side replica: no local activation logic, state comes from the host.
var _network_replica: bool = false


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
	if _network_replica or _cleared or _active:
		return
	# Co-op: any living, on-foot player inside the radius wakes the encounter.
	for node: Node in get_tree().get_nodes_in_group("player"):
		var candidate := node as PlayerController
		if candidate == null or candidate.is_dead() or candidate.is_driving():
			continue
		var dx := candidate.global_position.x - yard_center.x
		var dz := candidate.global_position.z - yard_center.z
		if Vector2(dx, dz).length() <= activation_radius:
			_player = candidate
			_activate(candidate.global_position)
			return


# --- Network replica (co-op client) --------------------------------------------

## Client: stops local activation logic and mirrors the host's lifecycle.
func set_network_replica(enabled: bool) -> void:
	_network_replica = enabled
	if enabled:
		_player = null
		set_physics_process(false)
	else:
		set_physics_process(true)


func is_network_replica() -> bool:
	return _network_replica


## Client: applies the host's encounter status (dormant / active / cleared)
## and alive count, emitting the same lifecycle signals on transitions.
func apply_network_state(active: bool, cleared: bool, alive_count: int) -> void:
	if not _network_replica:
		return
	var was_active := is_active()
	var was_cleared := _cleared
	_cleared = cleared
	_active = active and not cleared
	_alive_count = maxi(alive_count, 0)
	if _cleared and not was_cleared:
		combat_cleared.emit()
	elif _active and not was_active:
		combat_started.emit()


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
