module roomplugins

import json2
import os
import time

struct PromptFixtures {
	revision string
	tests    []string
	files    []PromptFileExpected
	fills    []PromptFillExpected
	offers   []PromptOffersExpected
	names    []PromptNameExpected
}

struct PromptFileExpected {
	text        string
	body        string
	fields      map[string]string
	name        string
	description string
	disabled    bool
	summary     string
	hint        string
}

struct PromptFillExpected {
	body  string
	args  string
	chips []PromptSpan
	text  string
	spans []int
}

struct PromptOffersExpected {
	entries []PromptEntry
	project bool
	user    bool
	offered []PromptEntry
	taken   []PromptTaken
}

struct PromptNameExpected {
	name   string
	reason string
}

fn prompt_expectations() !PromptFixtures {
	raw := $embed_file('testdata/pi-prompt-files.json').to_string()
	return json2.decode[PromptFixtures](raw, strict: true)!
}

fn test_prompt_files_and_every_pinned_template_argument_case() ! {
	data := prompt_expectations()!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.tests.len == 54
	assert data.files.len == 23
	assert data.fills.len == 56
	assert data.offers.len == 4
	assert data.names.len == 10
	for f in data.files {
		doc := prompt_document(f.text)!
		assert doc.body == f.body
		assert doc.fields == f.fields
		assert doc.name == f.name
		assert doc.description == f.description
		assert doc.disable_model_invocation == f.disabled
		assert doc.summary == f.summary
		assert doc.argument_hint == f.hint
	}
	for example in data.fills {
		reply := fill_prompt(example.body, example.args, example.chips)!
		assert reply.text == example.text, example.body
		assert reply.spans == example.spans, example.body
	}
	for example in data.offers {
		list := offer_prompts(example.entries, example.project, example.user)!
		assert list.offered == example.offered
		assert list.taken == example.taken
	}
	for item in data.names {
		assert prompt_command_conflict(item.name) == item.reason
	}
}

fn test_prompt_bounds_quote_recovery_and_literal_references() ! {
	for span in [PromptSpan{-1, 1}, PromptSpan{0, 0}, PromptSpan{1, 2}, PromptSpan{0, 1},
		PromptSpan{0, 4}] {
		if _ := fill_prompt('$1', '🧩a', [span]) {
			assert false
		}
	}
	for chips in [[PromptSpan{0, 3}, PromptSpan{2, 4}], [PromptSpan{2, 4}, PromptSpan{0, 2}]] {
		if _ := fill_prompt('$@', 'abcd', chips) {
			assert false
		}
	}
	if _ := fill_prompt('$1'.repeat(5), 'x'.repeat(65536), []) {
		assert false
	}
	if _ := fill_prompt('ok', 'x '.repeat(1025), []) {
		assert false
	}
	if _ := fill_prompt('x'.repeat(65537), '', []) {
		assert false
	}
	if _ := prompt_document([u8(255)].bytestr()) {
		assert false
	}
	if _ := offer_prompts([PromptEntry{'release', 'root', 'other'}], true, true) {
		assert false
	}
	assert fill_prompt('$1'.repeat(4), 'x'.repeat(65536), [])!.text.len == 262144
	assert fill_prompt('$@', '"a @🧩 b', [PromptSpan{3, 6}])!.spans == [3]
	assert fill_prompt('Fix $1 / $1', r'$2', [])!.text == r'Fix $2 / $2'
	assert prompt_document('x'.repeat(59) + '🧩+more')!.summary == 'x'.repeat(59) + '...'
	assert prompt_document('---\ndisable-model-invocation: True\n---\nNext')!.disable_model_invocation
	assert prompt_document('---\nname: "Hi\\nThere"\n---\nNext')!.name == 'Hi\nThere'
}

fn test_benchmark_prompt_render() ! {
	if os.getenv('HASHISH_PROMPT_BENCH') != '1' { return }
	data := prompt_expectations()!
	mut times := []i64{}
	for n in 0 .. 110 {
		timer := time.new_stopwatch()
		for ex in data.fills {
			answer := fill_prompt(ex.body, ex.args, ex.chips)!
			if answer.text != ex.text || answer.spans != ex.spans {
				return error('Unexpected template output')
			}
		}
		elapsed := timer.elapsed().nanoseconds()
		if n >= 10 { times << elapsed }
	}
	mut sorted := times.clone()
	sorted.sort()
	println(json2.encode({
		'renders': json2.Any(data.fills.len)
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      times.map(json2.Any(it))
	}))
}
