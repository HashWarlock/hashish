module roomtranscript

import crypto.sha256
import json2
import time

struct PartCase {
	text   string
	result []MessagePart
}

struct PlainCase {
	text   string
	result string
}

struct StepCase {
	input  []string
	valid  bool
	spot   StepsSpot
	output []string
}

struct LongCase {
	start  string
	unit   string
	end    string
	digest string
}

struct TextReplay {
	revision string
	checks   []string
	parts    []PartCase
	plain    []PlainCase
	lines    []PlainCase
	routes   []StepCase
	long     []LongCase
}

fn test_pinned_quotes_steps_and_streamed_lines() ! {
	source := $embed_file('@VMODROOT/hashish/internal/roomtranscript/testdata/pi-text.json').to_string()
	f := json2.decode[TextReplay](source)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert [f.checks.len, f.parts.len, f.plain.len, f.lines.len, f.routes.len, f.long.len] ==
		[26, 18, 150, 11, 17, 4]
	for item in f.parts {
		assert message_parts(item.text) == item.result, item.text
	}
	for item in f.plain {
		assert plain_text(item.text) == item.result, item.text
	}
	for item in f.lines {
		assert display_lines(item.text) == item.result, item.text
	}
	for item in f.routes {
		found := steps_route(item.input) or {
			assert !item.valid
			continue
		}
		assert item.valid
		assert found == item.spot
		assert found.segments() == item.output
	}
	println('PASS 26 pinned transcript callbacks, 18 messages, 150 previews, 11 partial texts, 17 routes')
	for item in f.long {
		text := item.start + item.unit.repeat(100000) + item.end
		watch := time.new_stopwatch()
		out := plain_text(text)
		elapsed := watch.elapsed().microseconds()
		assert sha256.hexhash(out) == item.digest
		println('PASS ${text.len} bytes preview in ${elapsed} us')
	}
}
