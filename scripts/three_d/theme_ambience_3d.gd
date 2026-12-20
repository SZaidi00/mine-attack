## Per-theme ambient air for the surface view: light flurries in Frostpine,
## ice glints over the Glacier Shelf, drifting ash in the Ashfall Barrens,
## seed fluff over the Thawed Tundra and slow aurora motes at night. Also
## the themed storm look (tint, and rain instead of snow on the tundra).
## Pure presentation: Effects3D owns the emitters and their camera tracking;
## this module only describes and builds them.
class_name ThemeAmbience3D
extends RefCounted

const NAME: StringName = &"ThemeAmbience"
const VOLUME_CENTER := Vector3(0.0, 0.0, -8.0)
const VOLUME_EXTENTS := Vector3(10.0, 5.0, 10.0)

## color, amount, size, drift (initial velocity direction), speed, gravity,
## glow (emission energy, 0 = none).
const SPECS: Dictionary = {
	"frostpine": {"color": Color(0.94, 0.97, 1.0, 0.75), "amount": 140, "size": 0.035,
		"drift": Vector3(0.4, -1.0, 0.1), "speed": 0.35, "gravity": Vector3(0.12, -0.3, 0.0), "glow": 0.0},
	"glacier": {"color": Color(0.78, 0.93, 1.0, 0.85), "amount": 90, "size": 0.028,
		"drift": Vector3(0.6, -0.2, 0.2), "speed": 0.2, "gravity": Vector3(0.05, -0.05, 0.0), "glow": 0.9},
	"ashfall": {"color": Color(0.42, 0.40, 0.40, 0.8), "amount": 220, "size": 0.045,
		"drift": Vector3(-0.3, -1.0, 0.15), "speed": 0.3, "gravity": Vector3(0.1, -0.22, 0.05), "glow": 0.0},
	"tundra": {"color": Color(0.96, 0.92, 0.78, 0.7), "amount": 90, "size": 0.03,
		"drift": Vector3(1.0, 0.1, 0.25), "speed": 0.45, "gravity": Vector3(0.05, -0.02, 0.0), "glow": 0.0},
	"aurora": {"color": Color(0.55, 1.0, 0.8, 0.8), "amount": 80, "size": 0.03,
		"drift": Vector3(0.1, 1.0, 0.0), "speed": 0.12, "gravity": Vector3(0.0, 0.04, 0.0), "glow": 1.4},
}

## Storm particle tint per theme (default: white snow).
const STORM_TINTS: Dictionary = {
	"ashfall": Color(0.55, 0.53, 0.52, 0.9),
	"tundra": Color(0.72, 0.8, 0.9, 0.7),
	"aurora": Color(0.82, 0.88, 1.0, 0.94),
}


static func spec(theme_id: String) -> Dictionary:
	return SPECS.get(theme_id, SPECS[MapTheme3D.DEFAULT_ID])


static func storm_tint(theme_id: String) -> Color:
	return STORM_TINTS.get(theme_id, Color(0.97, 0.98, 1.0, 0.96))


## The tundra storm falls as cold rain: thin fast streaks instead of flakes.
static func storm_is_rain(theme_id: String) -> bool:
	return theme_id == "tundra"


## Camera-local ambient emitter for the current theme (not emitting yet).
static func build(material: StandardMaterial3D, ramp: GradientTexture1D) -> GPUParticles3D:
	var s := spec(MapTheme3D.current)
	var p := GPUParticles3D.new()
	p.name = NAME
	p.amount = int(s.amount)
	p.lifetime = 6.0
	p.emitting = false
	p.local_coords = true
	p.visibility_aabb = AABB(-VOLUME_EXTENTS - Vector3.ONE * 5.0, VOLUME_EXTENTS * 2.0 + Vector3.ONE * 10.0)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * float(s.size)
	if float(s.glow) > 0.0:
		material = material.duplicate()
		ArtStyle3D.apply_emission(material, s.color, float(s.glow))
	quad.material = material
	p.draw_pass_1 = quad
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = VOLUME_EXTENTS
	pm.direction = s.drift
	pm.spread = 40.0
	pm.gravity = s.gravity
	pm.initial_velocity_min = float(s.speed) * 0.5
	pm.initial_velocity_max = float(s.speed) * 1.5
	pm.scale_min = 0.5
	pm.scale_max = 1.2
	pm.color_ramp = ramp
	p.process_material = pm
	return p
