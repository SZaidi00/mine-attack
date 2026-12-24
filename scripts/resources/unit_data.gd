class_name UnitData
extends Resource

@export var unit_name: String = "Unit":
	set(value):
		unit_name = value
		id = value.to_lower()
@export var is_miner: bool = false
@export var is_fighter: bool = false
@export var is_scout: bool = false
@export var is_engineer: bool = false
## Crawler: underground-only melee attacker (raids the enemy mine).
@export var is_crawler: bool = false
## Undead (Necromancy): raised from a corpse by a wizard. Half HP/damage, no
## faction abilities or fighter upgrades, no kiting, population 0, and bound
## to the raising wizard — it dies when its necromancer does.
@export var is_undead: bool = false
@export var cost: int = 100
@export var train_time: float = 5.0
@export var population: int = 1

## unit_name in lower case ("swordsman", "wizard", ...), the key used in every
## balance table. Kept ready because it is read many times per unit per frame.
var id: String = "unit"

@export var player_textures: Array[Texture2D]
@export var enemy_textures: Array[Texture2D]

@export var max_hp: int = 50
@export var speed: float = 100.0
@export var attack_range: float = 32.0
@export var sight_range: float = 250.0

# Combat: cooldown-based discrete hits (Phase 2).
# DPS = damage_per_hit / attack_cooldown.
@export var damage_per_hit: float = 10.0
@export var attack_cooldown: float = 1.0

# Ranged units only.
@export var projectile_speed: float = 300.0
@export var aoe_radius: float = 0.0
## Cannot fire at anything closer than this (steambot).
@export var min_range: float = 0.0
## Damage multiplier against towers, walls, camps and keeps.
@export var structure_damage_mult: float = 1.0

# Flight (dragons): feet stay on the ground for pathing; combat/draw use altitude.
@export var flight_altitude: float = 0.0
@export var draw_scale: float = 1.0

# Mining only
@export var miner_level: int = 1
@export var carry_capacity: int = 0
@export var mining_rate: float = 5.0         # kept for compatibility; swing period uses mining_swings_per_sec
@export var mining_damage: int = 5           # tile damage per pickaxe swing
@export var mining_swings_per_sec: float = 2.0
@export var max_dig_layer: int = 2
