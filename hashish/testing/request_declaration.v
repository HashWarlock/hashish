module testing

import hashish.internal.durable
import hashish.internal.model { encode, sha, str_field }
import hashish.internal.roomplugins
import json2

const request_empty_schema = '{"type":"object","properties":{},"additionalProperties":false}'
const request_prompt_schema = '{"type":"object","properties":{"question":{"type":"string"}},"required":["question"],"additionalProperties":false}'
const request_vote_schema = '{"type":"object","properties":{"vote":{"type":"boolean"}},"required":["vote"],"additionalProperties":false}'

// Adapters consume canonical JSON and the source version. The majority
// field adapter receives the field name itself. None are serialized.
pub struct RequestMigration {
pub:
	input          ?fn (string, int) !string
	answer         ?fn (string, int) !string
	majority_field ?fn (string, int) !string
}

fn (f RequestForm) adapter(kind string) ?fn (string, int) !string {
	m := f.migrate or { return none }
	if kind == 'input' { return m.input }
	if kind == 'answer' { return m.answer }
	return none
}

@[noinit]
pub struct RequestDeclaration {
	digest string
	input  durable.RequestSchema
	answer durable.RequestSchema
	result ?durable.RequestSchema
pub:
	name        string
	fingerprint string
	form        RequestForm
}

pub fn define_request(plugin string, short string, form RequestForm) !RequestDeclaration {
	name := roomplugins.plugin_member(plugin, short)!
	if name.starts_with('pi.things.') || form.version < 1 || (form.version > 1 && form.migrate == none)
		|| form.lasts < 1 || form.lasts > i64(7776000000)
		|| form.raised_by !in ['', 'people', 'agents'] || form.tally !in ['always', 'after-answer',
		'when-closed'] {
		return error('invalid/requestDeclaration')
	}
	rule := thing_args(form.rule)!
	if form.decide != none {
		if rule.len != 1 || str_field(rule, 'kind') != 'custom' {
			return error('invalid/requestRule')
		}
	} else {
		request_resolution(rule, [], 0, [])!
	}
	if form.shape != .declared && (form.input_schema != '' || form.answer_schema != '') {
		return error('invalid/requestSchema')
	}
	input_raw := match form.shape {
		.declared { form.input_schema }
		.ballot { request_empty_schema }
		.acknowledgement { request_prompt_schema }
	}
	answer_raw := if form.shape == .ballot {
		request_vote_schema
	} else if form.answer_schema == '' {
		request_empty_schema
	} else {
		form.answer_schema
	}
	input := durable.request_schema(thing_json(input_raw)!)!
	answer := durable.request_schema(thing_json(answer_raw)!)!
	mut result := ?durable.RequestSchema(none)
	if form.result_schema != '' {
		result = durable.request_schema(thing_json(form.result_schema)!)!
	}
	if form.shape == .declared && form.decide != none && result == none {
		return error('invalid/requestSchema')
	}
	return RequestDeclaration{
		name:        name
		form:        form
		input:       input
		answer:      answer
		result:      result
		fingerprint: input.fingerprint + ':' + answer.fingerprint
		digest:      sha(input.normal + '\n' + answer.normal)
	}
}

fn (d RequestDeclaration) validate_value(kind string, value json2.Any) ! {
	spec := match kind {
		'input' { d.input }
		'answer' { d.answer }
		'result' { d.result or { return } }
		else { return error('invalid/requestSchema') }
	}
	spec.validate(kind, value)!
}

pub fn (d RequestDeclaration) input_at(raw string, version int) !string {
	return encode(d.read_value('input', thing_json(raw)!, version)!)
}

pub fn (d RequestDeclaration) answer_at(raw string, version int) !string {
	return encode(d.read_value('answer', thing_json(raw)!, version)!)
}

pub fn (d RequestDeclaration) rule_at(raw string, version int) !string {
	if version < 1 || version > d.form.version { return error('invalid/requestNotReadable') }
	return encode(d.read_rule(thing_args(raw)!, version, false)!)
}

pub fn (d RequestDeclaration) describe_input(raw string) !string {
	value := thing_json(raw)!
	d.validate_value('input', value)!
	return d.describe_validated(value)!
}

fn (d RequestDeclaration) describe_validated(value json2.Any) !string {
	if describe := d.form.describe { return describe(encode(value))! }
	return if d.form.title == '' { d.name } else { d.form.title }
}

// Empty output is pending. JSON null is a legitimate custom result.
pub fn (d RequestDeclaration) decide_custom(tally string) !string {
	resolver := d.form.decide or { return error('invalid/requestNotReadable') }
	raw := resolver(encode(thing_args(tally)!))!
	if raw == '' { return '' }
	value := thing_json(raw)!
	d.validate_value('result', value)!
	return encode(value)
}
