module roomplugins

import hashish.internal.model
import json2

struct ControlObservation {
	name     string
	input    json2.Any
	restart  string
	labels   map[string]string
	expected ControlAnswer
}

struct ControlGroup {
	group string
	title string
	calls []ControlObservation
}

struct ControlFixture {
	revision string
	cases    []ControlGroup
}

fn test_pinned_control_answers() ! {
	data := json2.decode[ControlFixture]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-control-answers.json').to_string(),
		strict: true
	)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.cases.len == 12
	mut observed := 0
	for group in data.cases {
		assert group.calls.len > 0
		for item in group.calls {
			msg := model.encode(item.input)
			answer := match item.name {
				'applyAnswer' { control_answer('apply', msg, item.restart, item.labels)! }
				'restartedText' { control_answer('restart', msg, item.restart, item.labels)! }
				'sourceAnswer' { control_answer('change', msg, item.restart, item.labels)! }
				'sourceRowLines' { control_answer('list', msg, item.restart, item.labels)! }
				'recordFailed' {
					ControlAnswer{ failed: apply_lines(item.input, '', map[string]string{})!.failed }
				}
				'outcomeUnsettled' { ControlAnswer{ failed: source_pending(item.input) } }
				else { return error('Unexpected call ' + item.name) }
			}
			assert answer == item.expected, group.title
			observed++
		}
	}
	assert observed == 30
}

fn test_control_text_checks() ! {
	for k in ['list', 'apply', 'restart', 'change', 'unknown'] {
		if _ := control_answer(k, '{}', '', map[string]string{}) {
			assert false, k
		}
	}
	for input in ['{"failed":[],"failed":[]}', '{"failed":[{"at":-1}]}',
		'{"failed":[{"at":253402300800000}]}'] {
		if _ := control_answer('restart', input, '', map[string]string{}) {
			assert false
		}
	}
	assert source_version(source_body('{"kind":"git","ref":{"kind":"tag","name":"v3"},"commit":"123456abcdef"}')!) == 'v3'
	assert source_version(source_body('{"kind":"git","commit":"123456abcdef"}')!) == '123456a'
	assert source_width('A🚀') == 3
}
