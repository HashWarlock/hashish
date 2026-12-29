module roomplugins

import json2

struct ControlReplay {
	revision string
	tests []string
	samples []ControlSample
}

struct ControlSample {
	input ControlInput
	result ControlReport
}

fn test_control_state_and_all_ordered_apply_reasons() ! {
	fixture := json2.decode[ControlReplay]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-control.json').to_string(), strict:true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.tests.len == 22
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
	if _ := control_report(ControlInput{folders: [ControlFolder{plugin:'a',verdict:'invalid'}]}) { assert false }
	if _ := control_report(ControlInput{policy:'unknown'}) { assert false }
	if _ := control_report(ControlInput{switches:[ControlSwitch{'a','on'},ControlSwitch{'a','off'}]}) { assert false }
}
