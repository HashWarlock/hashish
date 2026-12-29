module testing

import hashish.internal.roomplugins

pub type PluginStatus = roomplugins.ControlReport

pub struct WorkerReport {
pub:
	revision int
	running  map[string]int
	offered  map[string]int
	failed   map[string]int
	status   PluginStatus
}

// Project only this harness's selected workers. Take the running versions
// and failure ledger under the same serial gate as reload. The host gives
// one immutable source snapshot. A newer revision does not clear a failure.
pub fn (h Harness) worker_report() !WorkerReport {
	w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	w.current()!
	snapshot := Host{instance: w.server}.server_scripts(w.enabled)!
	mut running := map[string]int{}
	mut offered := map[string]int{}
	mut folders := []roomplugins.ControlFolder{}
	mut dirty := []string{}
	for source in w.scripts.sources { running[source.name] = source.revision }
	for source in snapshot.sources {
		offered[source.name] = source.revision
		folders << roomplugins.ControlFolder{plugin: source.name, name: source.name}
		if running[source.name] != source.revision {
			dirty << source.name
		}
	}
	status := roomplugins.control_report(roomplugins.ControlInput{
		folders: folders
		dirty:   dirty
		failed:  w.failures.keys()
	})!
	w.current()!
	return WorkerReport{snapshot.revision, running, offered, w.failures.clone(), PluginStatus(status)}
}
