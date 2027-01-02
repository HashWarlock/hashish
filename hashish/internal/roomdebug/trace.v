module roomdebug

// Pi plugins/debug/trace.ts. See docs/vroom/PI-LICENSE. A trace is built
// from authorized summaries. It never requests a raw entry.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.schema { schema_integer }
import json2

fn integer(value json2.Any) !i64 {
	n, problem := schema_integer(value)
	if problem != 0 || n < -9007199254740991 || n > 9007199254740991 { return error(unavailable) }
	return n
}

fn span_time(at i64, row map[string]json2.Any, backward bool) !i64 {
	raw := field(row, 'durationMs')
	d := if raw is json2.Null { i64(0) } else { integer(raw)! }
	if !contracts.info_time(at, d, backward) { return error(unavailable) }
	return if backward { at - d } else { at + d }
}

// The harness escapes every value in the leading sender block. Decode
// once, after locating the delimiter, and leave ordinary text alone.
fn input_title(preview string) string {
	if !preview.starts_with('<sender ') { return preview }
	end := preview.index('>') or { return preview }
	if end == 0 || preview[end - 1] != `/` { return preview }
	start := preview[..end].index('name="') or { return preview }
	tag := preview[start + 6..end]
	quote := tag.index('"') or { return preview }
	name := tag[..quote].replace('&quot;', '"').replace('&lt;', '<').replace('&gt;', '>').replace('&amp;', '&')
	return name + ': ' + preview[end + 1..].trim_left(' ')
}

struct Totals {
mut:
	models int
	tools  int
	errors int
	usage  durable.Usage
}

fn (mut a Totals) merge(other Totals) ! {
	a.models += other.models
	a.tools += other.tools
	a.errors += other.errors
	a.usage = durable.add_usage(a.usage, other.usage)!
}

fn (a Totals) json() json2.Any {
	return {
		'modelCalls': json2.Any(a.models)
		'toolCalls':  a.tools
		'errors':     a.errors
		'input':      a.usage.input
		'output':     a.usage.output
		'cacheRead':  a.usage.cache_read
		'cacheWrite': a.usage.cache_write
		'cost':       a.usage.cost.total
	}
}

struct TraceRun {
	entry json2.Any
	input json2.Any
mut:
	start  i64
	end    i64
	spans  []json2.Any
	totals Totals
}

fn (mut r TraceRun) add(span json2.Any, start i64, end i64) {
	if r.entry is json2.Null && (r.spans.len == 0 || start < r.start) { r.start = start }
	if r.end < end { r.end = end }
	r.spans << span
}

fn (r TraceRun) json() json2.Any {
	return {
		'entry':  r.entry
		'input':  r.input
		'start':  r.start
		'end':    r.end
		'spans':  r.spans
		'totals': r.totals.json()
	}
}

struct Pending {
	index int
	at    i64
	span  json2.Any
}

struct Trace {
mut:
	runs     []TraceRun
	requests []json2.Any
	head     int
	calls    map[string]int
	waiting  map[string]Pending
}

fn (mut t Trace) current(at i64) int {
	if t.runs.len == 0 {
		t.runs << TraceRun{ entry: json2.null, input: json2.null, start: at, end: at }
	}
	return t.runs.len - 1
}

fn (mut t Trace) marker(entry i64, key string, at json2.Any, value json2.Any) ! {
	row := json2.Any({
		'entry':  json2.Any(entry)
		'key':    key
		'kind':   'marker'
		'at':     at
		'marker': value
	})
	if at is json2.Null {
		index := t.current(0)
		t.runs[index].spans << row
		return
	}
	n := integer(at)!
	index := t.current(n)
	t.runs[index].add(row, n, n)
}

fn (mut t Trace) model(entry i64, key string, at i64, message json2.Any) ! {
	row := message.as_map()
	end := span_time(at, row, false)!
	failed := str_field(row, 'stopReason') == 'error' || field(row, 'errorMessage') !is json2.Null
	index := t.current(at)
	for call in field(row, 'calls').as_array() {
		id := str_field(call.as_map(), 'id')
		t.calls[id] = field(call.as_map(), 'bytes').int()
		t.waiting[id] = Pending{index, end, json2.Any({
			'entry': json2.Any(entry)
			'key':   key + ':' + id
			'kind':  'waiting'
			'start': end
			'end':   end
			'call':  call
			'error': false
		})}
	}
	t.runs[index].add({
		'entry':   json2.Any(entry)
		'key':     key
		'kind':    'model'
		'start':   at
		'end':     end
		'error':   failed
		'message': message
	}, at, end)
	u := field(row, 'usage').as_map()
	billed := durable.Usage{
		input:       integer(field(u, 'input'))!
		output:      integer(field(u, 'output'))!
		cache_read:  integer(field(u, 'cacheRead'))!
		cache_write: integer(field(u, 'cacheWrite'))!
		cost:        durable.UsageCost{ total: field(u, 'cost').f64() }
	}
	t.runs[index].totals.merge(Totals{ models: 1, errors: int(failed), usage: billed })!
	mark := match t.head {
		1 { json2.Any('compaction') }
		2 { json2.Any('reset') }
		else { json2.Any(json2.null) }
	}
	t.requests << json2.Any({
		'entry':      json2.Any(entry)
		'input':      billed.input
		'cacheRead':  billed.cache_read
		'cacheWrite': billed.cache_write
		'after':      mark
		'error':      failed
	})
	t.head = contracts.info_boundary(t.head, false, false, true)
}

fn (mut t Trace) result(entry i64, key string, at i64, message json2.Any) ! {
	row := message.as_map()
	start := span_time(at, row, true)!
	index := t.current(start)
	id := str_field(row, 'call')
	size := if id in t.calls { json2.Any(t.calls[id]) } else { json2.Any(json2.null) }
	failed := field(row, 'isError').bool()
	t.runs[index].add({
		'entry':         json2.Any(entry)
		'key':           key
		'kind':          'tool'
		'start':         start
		'end':           at
		'message':       message
		'error':         failed
		'argumentBytes': size
	}, start, at)
	t.runs[index].totals.tools++
	if failed { t.runs[index].totals.errors++ }
	t.waiting.delete(id)
	mut from := start
	for i, call in field(row, 'nested').as_array() {
		end := span_time(from, call.as_map(), false)!
		t.runs[index].add({
			'entry': json2.Any(entry)
			'key':   key + ':' + i.str()
			'kind':  'nested'
			'start': from
			'end':   end
			'call':  call
			'error': str_field(call.as_map(), 'status') == 'error'
		}, from, end)
		from = end
	}
}

fn (mut t Trace) push(step json2.Any) ! {
	row := step.as_map()
	kind := str_field(row, 'kind')
	entry := integer(field(row, 'entry'))!
	messages := field(row, 'messages').as_array()
	if kind in ['pi.compaction', 'pi.reset'] {
		t.head = contracts.info_boundary(t.head, kind == 'pi.compaction', kind == 'pi.reset', false)
		at := if messages.len == 0 {
			json2.Any(json2.null)
		} else {
			field(messages[0].as_map(), 'at')
		}
		t.marker(entry, entry.str(), at, {
			'kind': json2.Any(kind.all_after('.'))
		})!
		return
	}
	if messages.len == 0 && t.runs.len > 0 {
		t.marker(entry, entry.str(), json2.null, {
			'kind':      json2.Any('other')
			'entryKind': kind
		})!
		return
	}
	for i, m in messages {
		message := m.as_map()
		at := integer(field(message, 'at'))!
		key := entry.str() + ':' + i.str()
		match str_field(message, 'role') {
			'user' {
				t.runs << TraceRun{ entry: entry, input: input_title(str_field(message, 'preview')), start: at, end: at }
			}
			'system' {
				t.marker(entry, key, at, {
					'kind':    json2.Any('prompt')
					'message': m
				})!
			}
			'assistant' { t.model(entry, key, at, m)! }
			'toolResult' { t.result(entry, key, at, m)! }
			else { return error(unavailable) }
		}
	}
}

fn trace_of(steps []json2.Any) !json2.Any {
	mut t := Trace{}
	mut last := i64(0)
	for step in steps {
		id := integer(field(step.as_map(), 'entry'))!
		if id <= last { return error(unavailable) }
		last = id
		t.push(step)!
	}
	for _, pending in t.waiting { t.runs[pending.index].add(pending.span, pending.at, pending.at) }
	mut totals := Totals{}
	for run in t.runs { totals.merge(run.totals)! }
	return {
		'runs':     json2.Any(t.runs.map(it.json()))
		'totals':   totals.json()
		'requests': t.requests
	}
}
