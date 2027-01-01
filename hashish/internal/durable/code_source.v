module durable

// A bounded V interpreter for the sequential, keyed subset of Pi code
// mode. Never evaluate source with a shell, compiler or browser. Parse the
// whole program before recording the first intent. See docs/vroom/PI-LICENSE.
import encoding.utf8
import hashish.internal.model { field, parse_json, str_field }
import json2

const code_invalid = 'Private code operation unavailable'

struct CodeExpr {
	kind  string
	value json2.Any = json2.null
	slot  int
	keys  []string
	items []CodeExpr
}

struct CodeCall {
	name string
	args CodeExpr
}

struct CodePlan {
	calls   []CodeCall
	result  CodeExpr
	timeout i64
	caught  bool
	prefix  string
	display int // one-based slot of a host-approved image output, or zero
}

struct CodeParser {
	text string
mut:
	pos    int
	nodes  int
	locals map[string]int
	calls  []CodeCall
	returning bool
}

fn code_word(b u8) bool {
	return b.is_alnum() || b in [36, 95]
}

fn (mut p CodeParser) space() {
	for p.pos < p.text.len && p.text[p.pos] in [9, 10, 13, 32] { p.pos++ }
}

fn (mut p CodeParser) take(token string) bool {
	p.space()
	if !p.text[p.pos..].starts_with(token) { return false }
	end := p.pos + token.len
	if code_word(token[token.len - 1]) && end < p.text.len && code_word(p.text[end]) {
		return false
	}
	p.pos = end
	return true
}

fn (mut p CodeParser) need(token string) ! {
	if !p.take(token) { return error(code_invalid) }
}

fn (mut p CodeParser) word() !string {
	p.space()
	from := p.pos
	if from == p.text.len || p.text[from].is_digit() { return error(code_invalid) }
	for p.pos < p.text.len && code_word(p.text[p.pos]) { p.pos++ }
	if p.pos == from || p.pos - from > 128 { return error(code_invalid) }
	return p.text[from..p.pos]
}

fn (mut p CodeParser) quoted() !string {
	p.space()
	from := p.pos
	if from == p.text.len || p.text[from] != 34 { return error(code_invalid) }
	p.pos++
	for p.pos < p.text.len {
		ch := p.text[p.pos]
		p.pos++
		if ch == 92 {
			if p.pos == p.text.len { return error(code_invalid) }
			p.pos++
		} else if ch == 34 {
			v := parse_json(p.text[from..p.pos])!
			if v !is string { return error(code_invalid) }
			if !utf8.validate_str(v) { return error(code_invalid) }
			return v
		}
	}
	return error(code_invalid)
}

fn (mut p CodeParser) expr(depth int) !CodeExpr {
	p.nodes++
	p.space()
	if p.nodes > 512 || depth > 12 || p.pos == p.text.len { return error(code_invalid) }
	// Only a result expression can append extra calls. Arguments cannot
	// run nested calls or refer to an uncommitted slot.
	if p.returning {
		grouped := p.take('(')
		if grouped || p.take('await') {
			if grouped { p.need('await')! }
			if p.calls.len >= 16 { return error(code_invalid) }
			p.returning = false
			call := p.call()!
			p.returning = true
			slot := p.calls.len
			p.calls << call
			if grouped {
				p.need(')')!
				return p.project(slot)!
			}
			return CodeExpr{kind: 'slot', slot: slot}
		}
	}
	ch := p.text[p.pos]
	if ch == 34 { return CodeExpr{ kind: 'literal', value: p.quoted()! } }
	if p.take('{') {
		mut keys := []string{}
		mut members := []CodeExpr{}
		for !p.take('}') {
			if p.pos == p.text.len { return error(code_invalid) }
			quoted := p.text[p.pos] == 34
			k := if quoted { p.quoted()! } else { p.word()! }
			if k in keys || k == '__proto__' { return error(code_invalid) }
			keys << k
			if p.take(':') {
				members << p.expr(depth + 1)!
			} else {
				if quoted || !p.returning { return error(code_invalid) }
				slot := p.locals[k] or { return error(code_invalid) }
				members << CodeExpr{kind: 'slot', slot: slot}
			}
			if !p.take(',') {
				p.need('}')!
				break
			}
		}
		return CodeExpr{ kind: 'object', keys: keys, items: members }
	}
	if p.take('[') {
		mut items := []CodeExpr{}
		for !p.take(']') {
			items << p.expr(depth + 1)!
			if !p.take(',') {
				p.need(']')!
				break
			}
		}
		return CodeExpr{ kind: 'array', items: items }
	}
	if ch == 45 || ch.is_digit() {
		from := p.pos
		for p.pos < p.text.len && (p.text[p.pos].is_digit() || p.text[p.pos] in [43, 45, 46, 69,
			101]) {
			p.pos++
		}
		numeric := parse_json(p.text[from..p.pos])!
		if !task_value(numeric) || numeric.f64() > 9007199254740991.0 || numeric.f64() < -9007199254740991.0 {
			return error(code_invalid)
		}
		return CodeExpr{ kind: 'literal', value: numeric }
	}
	name := p.word()!
	if name in ['null', 'true', 'false'] {
		return CodeExpr{ kind: 'literal', value: parse_json(name)! }
	}
	slot := p.locals[name] or { return error(code_invalid) }
	mut path := []string{}
	for p.take('.') {
		key := p.word()!
		if path.len == 12 || key in ['__proto__', 'constructor', 'prototype'] {
			return error(code_invalid)
		}
		path << key
	}
	return CodeExpr{ kind: 'slot', slot: slot, keys: path }
}

fn (e CodeExpr) evaluate(values []json2.Any) !json2.Any {
	match e.kind {
		'literal' { return e.value }
		'columns' { return e.columns(values)! }
		'slot' {
			mut value := values[e.slot] or { return error(code_invalid) }
			for key in e.keys {
				if value !is map[string]json2.Any { return error(code_invalid) }
				row := value.as_map()
				value = row[key] or { return error(code_invalid) }
			}
			return value
		}
		'array' {
			mut elements := []json2.Any{}
			for item in e.items { elements << item.evaluate(values)! }
			return elements
		}
		'object' {
			mut out := map[string]json2.Any{}
			for i, item in e.items { out[e.keys[i]] = item.evaluate(values)! }
			return out
		}
		else { return error(code_invalid) }
	}
}

// A projection reads a fixed set of fields. No arbitrary function,
// computed property or expression inside the mapping can run.
fn (mut p CodeParser) project(slot int) !CodeExpr {
	for token in ['.', 'map', '(', '('] { p.need(token)! }
	item := p.word()!
	if item in ['tools','await','return','api','null','true','false'] || item in p.locals {
		return error(code_invalid)
	}
	for token in [')', '=>', '['] { p.need(token)! }
	mut fields := []string{}
	for {
		if fields.len == 8 { return error(code_invalid) }
		p.need(item)!
		p.need('.')!
		key := p.word()!
		if key in ['__proto__', 'constructor', 'prototype'] { return error(code_invalid) }
		fields << key
		if p.take('??') { p.need('null')! }
		if !p.take(',') { break }
	}
	p.need(']')!
	p.need(')')!
	return CodeExpr{kind: 'columns', slot: slot, keys: fields}
}

fn (e CodeExpr) columns(values []json2.Any) !json2.Any {
	rows := values[e.slot] or { return error(code_invalid) }
	if rows !is []json2.Any { return error(code_invalid) }
	mut out := []json2.Any{}
	for row in rows {
		if row !is map[string]json2.Any { return error(code_invalid) }
		// JSON arrays serialize absent JS properties as null.
		mut cells := []json2.Any{}
		for key in e.keys { cells << field(row, key) }
		out << json2.Any(cells)
	}
	return out
}

fn (mut p CodeParser) call() !CodeCall {
	if p.take('api') {
		if 'api' in p.locals { return error(code_invalid) }
		p.need('(')!
		name := p.quoted()!
		p.need(')')!
		if !task_label(name) { return error(code_invalid) }
		return CodeCall{code_discovery, CodeExpr{
			kind: 'literal'
			value: json2.Any({'namespace':json2.Any(name)})
		}}
	}
	p.need('tools')!
	p.need('.')!
	name := p.word()!
	p.need('(')!
	if p.take(')') { return CodeCall{name, CodeExpr{ kind: 'object' }} }
	args := p.expr(0)!
	if args.kind !in ['object', 'slot'] { return error(code_invalid) }
	p.need(')')!
	return CodeCall{name, args}
}

// Only a leading options line can set the timeout. A malformed directive
// must never silently turn into an unlimited run.
fn (mut p CodeParser) timeout() !i64 {
	p.space()
	if !p.text[p.pos..].starts_with('//') { return 0 }
	if p.text[..p.pos].contains('\n') || !p.take('// @options:') { return error(code_invalid) }
	line := p.text[p.pos..].all_before('\n')
	data := parse_jsonl_request(line)!
	query_keys(data, ['timeout_ms'])!
	n := query_id(data, 'timeout_ms')!
	if n < 1 || n > 2147483647 { return error(code_invalid) }
	p.pos += line.len
	return n
}

// A declarative display of one tool's saved images. No user body, dynamic
// property, file lookup or general loop is evaluated. The registry checks
// that the selected tool is authorized to provide session image references.
fn (mut p CodeParser) display_slot() !int {
	if !p.take('for') { return 0 }
	p.need('(')!
	p.need('const')!
	item := p.word()!
	if item in p.locals || item in ['image', 'tools', 'true', 'false', 'null'] {
		return error(code_invalid)
	}
	p.need('of')!
	key := p.word()!
	slot := p.locals[key] or { return error(code_invalid) }
	for token in ['.', 'output', ')', 'if', '(', item, '.', 'type', '==='] { p.need(token)! }
	if p.quoted()! != 'image' { return error(code_invalid) }
	for token in [')', 'image', '(', item, ')', ';'] { p.need(token)! }
	return slot + 1
}

fn code_parse(source string) !CodePlan {
	if source.len !in 1 .. 16385 || !utf8.validate_str(source) || source.contains_u8(0) {
		return error(code_invalid)
	}
	mut p := CodeParser{ text: source }
	timeout := p.timeout()!
	caught := p.take('try')
	if caught { p.need('{')! }
	for p.take('const') {
		key := p.word()!
		if p.calls.len >= 16 || key in p.locals || key in ['tools', 'await', 'true', 'false', 'null',
			'return', 'const'] {
			return error(code_invalid)
		}
		p.need('=')!
		p.need('await')!
		call := p.call()!
		p.need(';')!
		p.locals[key] = p.calls.len
		p.calls << call
	}
	display := p.display_slot()!
	p.need('return')!
	p.returning = true
	result := p.expr(0)!
	p.take(';')
	mut prefix := ''
	if caught {
		for token in ['}', 'catch', '(', 'error', ')', '{', 'return'] { p.need(token)! }
		p.space()
		if p.pos < p.text.len && p.text[p.pos] == 34 {
			prefix = p.quoted()!
			if prefix.len > 256 { return error(code_invalid) }
			p.need('+')!
		}
		for token in ['error', '.', 'message'] { p.need(token)! }
		p.take(';')
		p.need('}')!
	}
	p.space()
	if p.calls.len == 0 || p.pos != source.len { return error(code_invalid) }
	return CodePlan{p.calls.clone(), result, timeout, caught, prefix, display}
}

fn code_plan(name string, args json2.Any) !CodePlan {
	if args !is map[string]json2.Any { return error(code_invalid) }
	if name == 'codemode' {
		if args.len != 1 || field(args, 'code') !is string { return error(code_invalid) }
		return code_parse(str_field(args, 'code'))!
	}
	if !task_label(name) || !task_value(args) { return error(code_invalid) }
	return CodePlan{
		calls:  [CodeCall{name, CodeExpr{ kind: 'literal', value: args }}]
		result: CodeExpr{ kind: 'slot', slot: 0 }
	}
}
