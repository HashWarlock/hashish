module prompt

// Ordered sections from Pi Durable prompt.ts. See docs/vroom/PI-LICENSE.
// Only pass trusted results. Tags format text, they do not sanitize it.
import json2

pub enum Outcome {
	text
	omitted
	failed
	cancelled
}

// Host callbacks run outside the reducer. Only their outcomes enter replay.
pub struct SectionResult {
pub:
	key     string
	text    string
	tag     bool = true
	outcome Outcome
}

pub struct Sections {
pub:
	desired map[string]string
	failed  []string
}

fn prompt_tag(key string) bool {
	if key.len == 0 || key[0] < `a` || key[0] > `z` { return false }
	for ch in key.bytes() {
		if !(ch >= `a` && ch <= `z`) && !ch.is_digit() && ch !in [`_`, `-`] { return false }
	}
	return true
}

// render resolves results in registration order. Failure retains a previously
// shown value and reports the key. Cancellation stops the entire render.
pub fn render(shown map[string]string, results []SectionResult) !Sections {
	mut desired := map[string]string{}
	mut failed := []string{}
	mut seen := map[string]bool{}
	for item in results {
		key := item.key
		if key == '' || (item.tag && !prompt_tag(key)) || key in seen {
			return error('Invalid or duplicate prompt section key')
		}
		seen[key] = true
		match item.outcome {
			.cancelled { return error('Prompt rendering cancelled') }
			.failed {
				failed << key
				if key in shown { desired[key] = shown[key] }
			}
			.omitted {}
			.text {
				desired[key] = if item.tag {
					'<' + key + '>\n' + item.text + '\n</' + key + '>'
				} else {
					item.text
				}
			}
		}
	}
	return Sections{ desired: desired, failed: failed }
}

// patch prepares a complete baseline or an ordered delta with null removals.
pub fn patch(shown map[string]string, desired map[string]string, baseline bool) map[string]json2.Any {
	mut changes := map[string]json2.Any{}
	if !baseline {
		for key, value in shown {
			if key !in desired {
				changes[key] = json2.null
			} else if desired[key] != value {
				changes[key] = desired[key]
			}
		}
	}
	for key, value in desired { if baseline || key !in shown { changes[key] = value } }
	return changes
}
