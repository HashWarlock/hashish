module chord

// Pinned output of Pi packages/chord/src/node/workers/{runs,control}.ts
// (MIT, see docs/vroom/PI-LICENSE). Regenerate with
// node scripts/vroom-worker-conformance.mjs <pi-repository> --write.
import hashish.internal.model { encode }
import json2

struct WorkerComparison {
	revision  string
	scripts   []WorkerScript
	starts    []WorkerStartCase
	errors    []WorkerErrorCase
	reports   []WorkerReportCase
	envelopes []WorkerEnvelopeCase
	probes    []WorkerProbeCase
}

struct WorkerStartCase {
	name    string
	indices []int
	loaded  []WorkerScript
	failed  []u64
	same    []bool
	runs    []bool
	unbound []bool
}

struct WorkerErrorCase {
	wire json2.Any
	back WorkerError
}

struct WorkerReportCase {
	wire json2.Any
	back WorkerReport
}

struct WorkerEnvelopeCase {
	message json2.Any
	wire    json2.Any
}

struct WorkerProbeCase {
	raw     json2.Any
	present bool
	message json2.Any
}

fn worker_comparison() !WorkerComparison {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/worker-conformance.json').to_string()
	reference := json2.decode[WorkerComparison](raw, strict: true)!
	assert reference.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return reference
}

struct WorkerApiInventory {
	revision string
	entry    string
	child    string
	api      []WorkerApiEntry
}

struct WorkerApiEntry {
	symbol         string
	file           string
	entries        []string
	implementation string
	source         string
	test           string
	check          string
	status         string
	behavior       string
	scope          string
}

// Native-only runs keep the evidence tied to this fixture and flag any
// change in coverage. The generator separately audits exports against Git.
fn test_pinned_worker_export_inventory() ! {
	raw := $embed_file('@VMODROOT/docs/vroom/worker-api.json').to_string()
	inventory := json2.decode[WorkerApiInventory](raw, strict: true)!
	reference := worker_comparison()!
	assert inventory.revision == reference.revision
	assert inventory.entry == 'packages/chord/src/node/workers/index.ts'
	assert inventory.child == 'packages/chord/src/node/workers/child.ts'
	assert inventory.api.len == 26
	mut seen := map[string]bool{}
	mut counts := map[string]int{}
	for i, item in inventory.api {
		assert item.symbol != '' && item.symbol !in seen, item.symbol
		seen[item.symbol] = true
		if i < 20 {
			assert item.entries == ['./workers', './workers/child'], item.symbol
		} else {
			assert item.entries == ['./workers'], item.symbol
		}
		assert item.file.ends_with('.ts') && item.behavior != '' && item.scope != '', item.symbol
		for value in [item.implementation, item.source, item.test, item.check] {
			assert (value == '') == (item.status == 'Open'), item.symbol
		}
		if item.symbol == 'WorkersBuilt' {
			assert item.status == 'Partial'
			assert item.implementation == 'WorkerBase'
			assert item.source == '../extensions/base.v'
			assert item.test == '../extensions/base_test.v'
		}
		counts[item.status]++
	}
	assert seen['WorkersBuilt']
	assert counts == {
		'Matched': 1
		'Adapted': 11
		'Partial': 6
		'Open':    8
	}
}

// Each start set is checked directly, then compared against every proposed
// rollout. The generator assigns the same nonzero ID exactly when it passes
// the same JS failure object. Unbound runs omit the directory entirely.
fn test_pinned_worker_runs() ! {
	reference := worker_comparison()!
	n := reference.starts.len
	assert n == 26 && reference.scripts.len == 14
	mut rollouts := [][]WorkerScript{}
	for sample in reference.starts {
		rollouts << sample.indices.map(reference.scripts[it])
	}
	for i, sample in reference.starts {
		start := start_set_of(rollouts[i])
		assert start.scripts.len == sample.loaded.len, sample.name
		assert start.failed.len == sample.failed.len, sample.name
		for id in sample.failed {
			assert start.failed[id], sample.name
		}
		mut bound := map[string]LoadedScript{}
		mut unbound := map[string]LoadedScript{}
		for item in sample.loaded {
			bound[item.name] = LoadedScript{ digest: item.digest, dir: item.dir }
			unbound[item.name] = LoadedScript{ digest: item.digest }
		}
		assert start.scripts == bound, sample.name
		assert sample.same.len == n && sample.runs.len == n && sample.unbound.len == n
		for j, desired in rollouts {
			label := sample.name + ' to ' + reference.starts[j].name
			assert same_start(start, desired) == sample.same[j], label
			assert runs_all(bound, desired) == sample.runs[j], label
			assert runs_all(unbound, desired) == sample.unbound[j], label
		}
	}
}

// The generator verifies that every error and report projects onto exactly
// its public input fields. Decode this input independently of the receiving
// function, so lossy code fallback cannot mask a wrong outbound wire shape.
fn test_pinned_worker_errors_and_reports() ! {
	reference := worker_comparison()!
	assert reference.errors.len == 279 && reference.reports.len == 19
	mut recognized := 0
	for i, sample in reference.errors {
		input := json2.decode[WorkerError](encode(sample.wire), strict: true)!
		assert crossed(input) == sample.wire, 'Crossed error ${i}'
		back := uncrossed(sample.wire)!
		assert back == sample.back, 'Restored error ${i}'
		if back.code != '' { recognized++ }
	}
	assert recognized == 30
	for i, sample in reference.reports {
		input := json2.decode[WorkerReport](encode(sample.wire), strict: true)!
		assert crossed_report(input)! == sample.wire, 'Crossed report ${i}'
		assert uncrossed_report(sample.wire)! == sample.back, 'Restored report ${i}'
	}
}

fn test_pinned_worker_control_envelopes() ! {
	reference := worker_comparison()!
	assert reference.envelopes.len == 10 && reference.probes.len == 16
	for i, sample in reference.envelopes {
		assert envelope(sample.message) == sample.wire, 'Envelope ${i}'
		message := control_of(sample.wire) or { return error('Missing envelope ${i}') }
		assert message == sample.message, 'Message ${i}'
	}
	for i, sample in reference.probes {
		if message := control_of(sample.raw) {
			assert sample.present && message == sample.message, 'Unexpected message ${i}'
		} else {
			assert !sample.present, 'Missing message ${i}'
		}
	}
}
