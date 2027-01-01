module durable

import hashish.internal.model { FigureUsage }
import json2
import time

struct FigureTrace {
	label   string
	items   []json2.Any
	context i64
	last    ?FigureUsage
}

struct FigureLedger {
	label  string
	ledger json2.Any
	spent  FigureUsage
}

struct FigureRate {
	sample FigureUsage
	rate   f64
}

struct FigurePrompt {
	sample FigureUsage
	tokens i64
}

struct FigureFixture {
	revision    string
	cases       []string
	transcripts []FigureTrace
	ledgers     []FigureLedger
	rates       []FigureRate
	prompts     []FigurePrompt
}

fn test_transcript_figures_match_pinned_source() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-transcript-figures.json').to_string()
	f := json2.decode[FigureFixture](raw, strict: true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.cases.len == 18 && f.transcripts.len == 18
	assert f.ledgers.len == 1 && f.rates.len == 3 && f.prompts.len == 1
	for row in f.transcripts {
		actual := transcript_figures(row.items, json2.null) or { return error(row.label + ' ' + err.msg()) }
		assert (actual.context or { i64(-1) }) == row.context, row.label
		if expected := row.last {
			last := actual.last or { return error(row.label) }
			assert last == expected, row.label
		} else {
			assert actual.last == none, row.label
		}
		assert actual.spent == none
	}
	for row in f.ledgers {
		actual := transcript_figures([], row.ledger)!
		spent := actual.spent or { return error(row.label) }
		assert spent == row.spent
		assert !json2.encode(actual).contains('faux/')
	}
	for row in f.rates {
		assert (row.sample.cache_rate() or { -1.0 }) == row.rate
	}
	for row in f.prompts {
		assert row.sample.prompt()! == row.tokens
	}
}

fn figure_input(raw string) !json2.Any {
	return json2.decode[json2.Any](raw)!
}

fn test_transcript_figures_boundaries_and_no_expansion() ! {
	empty := figure_input('{"models":{},"tools":{}}')!
	assert transcript_figures([], empty)!.spent or { return error('Missing ledger') } == FigureUsage{}
	msg := '{"role":"user","content":[{"type":"text","text":"😀😀","emptied":{"type":"text","chars":35}}]}'
	assert compaction_estimate_message_tokens(figure_input(msg)!)! == 2
	entry := '{"kind":"entry","entry":{"id":1,"model":[' + msg + ']}}'
	one := figure_input(entry)!
	assert transcript_figures([one], empty)!.context or { i64(-1) } == 10
	assert transcript_figures([figure_input('{"kind":"gap"}')!, one], empty)!.context == none
	for bad in [[one, one], [figure_input(entry.replace('"id":1', '"id":1,"head":2'))!],
		[figure_input(entry.replace('"id":1', '"id":0'))!], [figure_input(entry.replace('35}}',
			'9007199254740991}},{"type":"image"}'))!], [figure_input('{"kind":"private"}')!]] {
		if _ := transcript_figures(bad, empty) {
			assert false
		}
	}
	usage := '{"input":4,"output":3,"cacheRead":2,"cacheWrite":1,"totalTokens":0,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":1}}'
	answer := '{"kind":"entry","entry":{"id":2,"model":[{"role":"assistant","content":[],"usage":' + usage + '}]}}'
	assert transcript_figures([one, figure_input(answer)!], empty)!.context or { i64(-1) } == 10
	ledger := '{"models":{"secret":' + usage + '},"tools":{}}'
	for bad in ['[]', '{}', ledger.replace('"total":1', '"total":-1'),
		ledger.replace('"input":4', '"input":9007199254740991'),
		ledger.replace('"cacheRead":2', '"cacheRead":"2"')] {
		data := figure_input(bad)!
		if _ := transcript_figures([], data) {
			assert false
		}
	}
}

fn test_figure_walk_benchmark() ! {
	mut entries := []json2.Any{}
	for i in 1 .. 65 {
		entries << figure_input('{"kind":"entry","entry":{"id":' + i.str() +
			',"model":[{"role":"user","content":"1234567"}]}}')!
	}
	mut samples := []i64{}
	for i in 0 .. 102 {
		sw := time.new_stopwatch()
		data := transcript_figures(entries, json2.null)!
		elapsed := sw.elapsed().nanoseconds()
		assert data.context or { i64(-1) } == 128
		if i > 0 { samples << elapsed }
	}
	println('Transcript figures 64 entries in ns ${samples}')
}
