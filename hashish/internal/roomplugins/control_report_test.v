module roomplugins

import json2

struct ControlReplay {
	revision string
	tests    []string
	samples  []ControlSample
	sets     []FailureSetSample
}

struct FailureSetSample {
	input    []string
	expected []string
}

struct ControlSample {
	input  ControlInput
	result ControlReport
}

fn test_control_state_and_all_ordered_apply_reasons() ! {
	fixture := json2.decode[ControlReplay]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-control.json').to_string(),
		strict: true
	)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.tests.len == 22
	assert fixture.sets.len == 2
	for trial in fixture.sets {
		mut folders := []ControlFolder{}
		mut keys := map[string]bool{}
		for key in trial.input {
			if key !in keys { folders << ControlFolder{ plugin: key, verdict: 'chosen' } }
			keys[key] = true
		}
		status := control_report(ControlInput{ folders: folders, failed: trial.input })!
		mut names := status.rows.filter(it.kind == 'failed').map(it.plugin)
		names.sort()
		assert names == trial.expected && status.count == names.len
	}
	mut changes := 0
	for i, sample in fixture.samples {
		result := control_report(sample.input)!
		assert result == sample.result, 'snapshot ${i}'
		changes += result.changes.len
	}
	assert fixture.samples.len == 56 && changes == 85
	println('Matched 56 plugin status snapshots and 85 apply changes.')
}

fn test_control_report_refuses_invalid_state() ! {
	if _ := control_report(ControlInput{ folders: [ControlFolder{ plugin: 'a', verdict: 'invalid' }] }) {
		assert false
	}
	if _ := control_report(ControlInput{ policy: 'unknown' }) {
		assert false
	}
	if _ := control_report(ControlInput{
		switches: [ControlSwitch{'a', 'on'}, ControlSwitch{'a', 'off'}]
	}) {
		assert false
	}
}
