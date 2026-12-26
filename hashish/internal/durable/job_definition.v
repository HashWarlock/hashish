module durable

// This local JSON host uses Chord's declaration shape. Only trusted V
// callbacks are registered by the caller. Data can never select an executable.
import hashish.internal.model { encode, field, render, sha, str_field }
import hashish.internal.schema
import json2

pub const job_invalid = 'Invalid Vroom job'
const job_corrupt = 'Invalid stored Vroom job'
const job_closed = 'Vroom job closed'
const job_released = 'Vroom job invocation released'
const job_busy = 'Vroom job at capacity'
const job_gone = 'No unsettled Vroom job run'
const job_aborted = 'Blocked Vroom job dropped'
const job_waiting = 'Vroom job outcome pending'

struct JobDefinition {
	name        string
	version     i64
	limit       int
	resume      string
	args        schema.CatalogSchema
	state       ?DocDefinition
	fingerprint string
	digest      string
}

fn job_name(value string) bool {
	return value.len in 1 .. 129 && value.bytes().all(it.is_digit()
		|| (it >= 97 && it <= 122) || it in [45, 46, 47, 64, 95])
}

fn job_integer(value json2.Any, low i64, high i64) !i64 {
	n, status := schema.schema_integer(value)
	if status != 0 || n < low || n > high { return error(job_invalid) }
	return n
}

// An object anywhere in the argument tree must explicitly reject extra keys.
fn job_closed_schema(rule json2.Any) ! {
	row := rule.as_map()
	match str_field(row, 'type') {
		'object' {
			extra := field(row, 'additionalProperties')
			if extra !is bool || extra.bool() { return error(job_invalid) }
			for _, child in field(row, 'properties').as_map() { job_closed_schema(child)! }
		}
		'array' { job_closed_schema(field(row, 'items'))! }
		else {}
	}
}

fn job_definition(text string) !JobDefinition {
	raw := doc_json(text)!
	if raw !is map[string]json2.Any { return error(job_invalid) }
	row := raw.as_map()
	query_keys(row, ['name', 'version', 'concurrency', 'args', 'result', 'state', 'persist'])!
	name := str_field(row, 'name')
	if !job_name(name) { return error(job_invalid) }
	version := job_integer(field(row, 'version'), 1, jsonl_safe_max)!
	limit := if 'concurrency' in row {
		int(job_integer(field(row, 'concurrency'), 1, 64)!)
	} else {
		64
	}
	mut resume := ''
	if persist := row['persist'] {
		if persist !is map[string]json2.Any || persist.as_map().len != 1 {
			return error(job_invalid)
		}
		resume = str_field(persist.as_map(), 'resume')
		if resume !in ['rerun', 'abandon'] { return error(job_invalid) }
	}
	arg_rule := doc_normal(field(row, 'args'))!
	job_closed_schema(arg_rule)!
	result := doc_normal(field(row, 'result'))!
	mut state := ?DocDefinition(none)
	mut state_tag := 'null'
	mut state_digest := 'null'
	if declared := row['state'] {
		def := doc_definitions(encode(json2.Any([declared])))!.values()[0]
		if def.keyed || (resume != '' && !def.persist) { return error(job_invalid) }
		if def.initial.len > 65536 { return error(job_invalid) }
		state = def
		state_tag = encode(json2.Any(def.fingerprint))
		state_digest = def.digest
	}
	// Pi hashes this exact three-member object in insertion order.
	args_shape := render(arg_rule, .canonical)
	result_shape := render(result, .canonical)
	shape := '{"args":' + args_shape + ',"result":' + result_shape + ',"state":' + state_tag + '}'
	return JobDefinition{
		name:        name
		version:     version
		limit:       limit
		resume:      resume
		args:        schema.catalog_schema(args_shape)!
		state:       state
		fingerprint: chord_hash64(shape)
		digest:      sha(shape + '\n' + state_digest)
	}
}

fn (def JobDefinition) arguments(text string) !string {
	if text.len > 8192 { return error(job_invalid) }
	value := doc_json(text)!
	mut issues := []string{}
	def.args.verify(def.args.root, value, 'args', mut issues)!
	if issues.len != 0 { return error(job_invalid) }
	canonical := render(value, .canonical)
	if canonical.len > 8192 { return error(job_invalid) }
	return canonical
}
