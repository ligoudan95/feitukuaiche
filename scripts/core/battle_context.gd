extends RefCounted

const Crew = preload("res://scripts/core/battle_crew.gd")
const Space = preload("res://scripts/core/yard_space.gd")
var crew: Crew
var battle
var run: Dictionary
var cfg: Dictionary
var team: Array = []
var ppm: float
var reserve: Array = []
var medicine: Array = []
var carried: Dictionary
var used := {"ammo": 0, "medical_supply": 0}
var visit: Dictionary
var defend := false
var silent := false
var focus := ""
var lost := 0.0
var mark := ""
var memory := Vector2.ZERO
var missing := 0.0
var marked_for := 0.0
var turret: Dictionary = {}
var preview := false
var notice := ""
var formation := Vector2.RIGHT
var manual_busy := false

var ports: Dictionary = {}
var completions: Dictionary = {}


func supply(key: String, count: int, source: String) -> void:
    ports["supply"].call(key, count, source)


func weight() -> int:
    return ports["weight"].call()


func consume(key: String, source: String) -> void:
    ports["consume"].call(key, source)


func cancel(a: Dictionary) -> void:
    ports["cancel"].call(a)


func begin(a: Dictionary, action: String, seconds: float) -> void:
    ports["begin"].call(a, action, seconds)


func reload_gun(a: Dictionary) -> bool:
    return ports["reload_gun"].call(a)


func fire(a: Dictionary, aim: Vector2) -> Dictionary:
    return ports["fire"].call(a, aim)


func eligible(e: Dictionary) -> bool:
    return ports["eligible"].call(e)


func pointed(point: Vector2) -> Dictionary:
    return ports["pointed"].call(point)


func legal_target(a: Dictionary, e: Dictionary, reach: float) -> bool:
    return ports["legal_target"].call(a, e, reach)


func choose(a: Dictionary, reach: float) -> Dictionary:
    return ports["choose"].call(a, reach)


func skill_data(a: Dictionary) -> Dictionary:
    return ports["skill_data"].call(a)


func ability(point: Vector2, confirm := false) -> String:
    return ports["ability"].call(point, confirm)


func placement(a: Dictionary, p: Vector2) -> bool:
    return ports["placement"].call(a, p)


func deploy(a: Dictionary) -> void:
    ports["deploy"].call(a)


func turret_step(dt: float) -> void:
    ports["turret_step"].call(dt)


func medicate() -> bool:
    return ports["medicate"].call()


func fallen_near(a: Dictionary, r: float) -> Dictionary:
    return ports["fallen_near"].call(a, r)


func rescue(a: Dictionary, u: Dictionary) -> bool:
    return ports["rescue"].call(a, u)


func tick_job(a: Dictionary, dt: float) -> void:
    ports["tick_job"].call(a, dt)


func move(a: Dictionary, dest: Vector2, dt: float, speed: float) -> void:
    ports["move"].call(a, dest, dt, speed)


func danger(a: Dictionary) -> Dictionary:
    return ports["danger"].call(a)


func assist(a: Dictionary, dt: float) -> bool:
    return ports["assist"].call(a, dt)


func follow(a: Dictionary, side: int, dt: float) -> void:
    ports["follow"].call(a, side, dt)
