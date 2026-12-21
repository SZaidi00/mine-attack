## Slow, uneasy flame flicker for a lantern OmniLight: the parent light's
## energy wanders a few percent around base_energy on two detuned sines plus
## a rare gutter dip. Presentation only; skipped under reduced flash (the
## light then holds base_energy). Each lamp gets its own phase so a row of
## lanterns never pulses in sync.
class_name LanternFlicker3D
extends Node

const DEPTH: float = 0.12
const GUTTER_DEPTH: float = 0.22

var base_energy := 1.0
var _phase := 0.0
var _t := 0.0


func _ready() -> void:
	_phase = randf() * TAU
	set_process(not SettingsManager.get_reduced_flash())


func energy_at(t: float) -> float:
	var wobble := 0.6 * sin(t * 2.3 + _phase) + 0.4 * sin(t * 5.7 + _phase * 1.7)
	# A brief gutter every ~9s: the flame ducks, then recovers.
	var gutter := maxf(sin(t * 0.7 + _phase * 3.1) - 0.96, 0.0) / 0.04
	return base_energy * (1.0 + DEPTH * wobble * 0.5 - GUTTER_DEPTH * gutter)


func _process(delta: float) -> void:
	_t += delta
	var light := get_parent() as Light3D
	if light != null and light.visible:
		light.light_energy = energy_at(_t)
