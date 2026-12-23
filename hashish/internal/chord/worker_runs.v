module chord

// Port of Pi packages/chord/src/node/workers/runs.ts (MIT, see docs/vroom/PI-LICENSE).
// A rollout compares already prepared metadata. No plugin source or executable
// handle is needed to decide whether a worker needs a different set.

// WorkerScript describes one build in the rollout. A successful build has
// failed_id zero. For a failure, the trusted build owner assigns a nonzero,
// process-local identity, retained only while reusing that exact build.
pub struct WorkerScript {
pub:
	name      string
	digest    string
	dir       string
	failed_id u64
}

// LoadedScript is the metadata reported by a running worker. A missing
// directory cannot establish that a directory-bound plugin is running.
pub struct LoadedScript {
pub:
	digest string
	dir    ?string
}

// StartSet records the start message while a worker has yet to report ready.
// Failed builds have no script digest and are compared only by identity.
pub struct StartSet {
pub:
	scripts map[string]LoadedScript
	failed  map[u64]bool
}

pub fn start_set_of(scripts []WorkerScript) StartSet {
	mut started := map[string]LoadedScript{}
	mut failed := map[u64]bool{}
	for script in scripts {
		if script.failed_id == 0 {
			started[script.name] = LoadedScript{ digest: script.digest, dir: script.dir }
		} else {
			failed[script.failed_id] = true
		}
	}
	return StartSet{started, failed}
}

// same_start lets the supervisor decide before ready, including when the
// same failed build is still in the desired set.
pub fn same_start(start StartSet, scripts []WorkerScript) bool {
	if start.scripts.len + start.failed.len != scripts.len {
		return false
	}
	for script in scripts {
		if script.failed_id != 0 {
			if script.failed_id !in start.failed { return false }
		} else if !runs_script(start.scripts, script) {
			return false
		}
	}
	return true
}

// runs_all compares a worker's actual report after ready. A failed build
// never counts as running, so a rollout containing one is shipped again.
pub fn runs_all(runs map[string]LoadedScript, scripts []WorkerScript) bool {
	if runs.len != scripts.len { return false }
	for script in scripts {
		if !runs_script(runs, script) { return false }
	}
	return true
}

fn runs_script(runs map[string]LoadedScript, script WorkerScript) bool {
	if script.failed_id != 0 { return false }
	loaded := runs[script.name] or { return false }
	dir := loaded.dir or { return false }
	// The directory is part of the pluginFile binding even for equal digests.
	return loaded.digest == script.digest && dir == script.dir
}
