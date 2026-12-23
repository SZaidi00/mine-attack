extends GutTest

# Mountain-valley perf pass: the load-time probes and the caches/fast paths
# added to keep the bigger valley board cheap must stay correct.


func after_each() -> void:
	Probe3D.enabled = false
	Probe3D.reset()


func test_probe_lap_records_only_when_enabled() -> void:
	Probe3D.reset()
	Probe3D.enabled = false
	var t := Time.get_ticks_usec()
	var after := Probe3D.lap("load_test", t)
	assert_gte(after, t, "lap returns the current tick")
	assert_false(Probe3D.averages().has("load_test"), "disabled probes record nothing")
	Probe3D.enabled = true
	Probe3D.lap("load_test", after - 2000)
	assert_true(Probe3D.averages().has("load_test"), "enabled probes record the lap")
	assert_gte(float(Probe3D.averages()["load_test"]), 2.0, "lap measures from since_usec")
