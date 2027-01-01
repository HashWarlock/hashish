// Single-reader, offline test transport. Pi's browser callbacks send one
// frame for every streamed delta, then a committed feed plus usage ledger.
module main

import hashish.internal.durable
import hashish.internal.roomlocale
import hashish.internal.roomtranscript as transcript
import json2
import os

struct Event {
	op       string
	revision i64
	items    []json2.Any
	ledger   json2.Any = json2.null
	capacity ?i64
}

struct Frame {
	patch  transcript.FigurePatch
	styles string
}

fn main() {
	bundle := roomlocale.plugin_bundle()!
	lang := bundle.catalog('pi.transcript')!.language('en-US')!
	mut watch := transcript.FigureWatch{}
	for {
		line := os.get_raw_line()
		if line == '' { break }
		if line.len > 1048576 { exit(2) }
		event := json2.decode[Event](line, strict: true)!
		if event.op == 'open' { watch = transcript.FigureWatch{} }
		if event.op !in ['open', 'commit', 'piece', 'revoke', 'loading'] { exit(2) }
		styles := if event.op == 'open' { transcript.figure_styles() } else { '' }
		patch := watch.update(event.op != 'revoke', event.op != 'loading', event.revision, fn [event, lang] () !string {
			if event.op == 'piece' { return error('Unexpected preview draw') }
			data := durable.transcript_figures(event.items, event.ledger)!
			return transcript.figure_bar(data, transcript.FigureOptions{ capacity: event.capacity }, lang)!
		})
		println(json2.encode(Frame{patch, styles}))
		flush_stdout()
	}
}
