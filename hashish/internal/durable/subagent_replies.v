module durable

// Pi plugins/{subagents/{tasks,tool,outcome},harness/reply}.ts.
// MIT, docs/vroom/PI-LICENSE. No external callback supplies a verdict.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.schema
import json2

const sub_ask_reply = 'Call the reply tool with your result; your answer must be its arguments.'
const sub_missing_reply = 'It answered without calling reply.'
const sub_no_closing = 'It left no closing message.'
const sub_invalid_reply = 'The reply arguments do not match the requested schema.'

struct SubReply {
	source string
	shape  schema.CatalogSchema
}

// Keep descriptions and examples available to the model. Canonical
// key order makes a retried request independent of JSON whitespace.
fn sub_reply_definition(text string) !string {
	if text.len !in 1 .. 8193 { return error(sub_unavailable) }
	raw := doc_json(text)!
	if raw !is map[string]json2.Any || model.str_field(raw, 'type') != 'object' {
		return error(sub_unavailable)
	}
	return model.render(raw, .canonical)
}

fn (scope SubScope) with_reply(e SubEvent) !SubScope {
	if e.reply_schema == '' { return scope }
	if sub_reply_definition(e.reply_schema)! != e.reply_schema { return error(sub_unavailable) }
	raw := model.parse_json(e.reply_schema)!
	normal := doc_normal(raw)!
	direct := scope.tools.filter(it.namespace == '').len
	if !contracts.sub_reply_admit(e.op == 'spawn', e.wait, e.once,
		model.str_field(normal.as_map(), 'type') == 'object', direct) { return error(sub_unavailable) }
	rule := SubReply{e.reply_schema, schema.catalog_schema(model.encode(normal))!}
	return SubScope{...scope, reply: rule}
}

fn (rule SubReply) accepts(args json2.Any) bool {
	if args !is map[string]json2.Any || !task_value(args) { return false }
	rule.shape.validate(args, 'reply') or { return false }
	return true
}

fn (rule SubReply) outcome(args json2.Any) json2.Any {
	text := if rule.accepts(args) { 'Replied.' } else { sub_invalid_reply }
	return {'text': json2.Any(text)}
}

fn (rule SubReply) tool(version int) TurnTool {
	return TurnTool{
		name: 'reply'
		version: version
		replay_safe: true
		sequential: true
		// Malformed tool envelopes fail preflight. A well-formed call
		// with the wrong shape is a recoverable model error, as in Pi.
		accept: fn (args json2.Any) bool { return args is map[string]json2.Any && task_value(args) }
		execute: fn [rule] (_ string, args json2.Any) !json2.Any {
			return rule.outcome(args)
		}
	}
}

// Recompute the tool result during replay. Only validated arguments
// can terminate a round, and all neighboring calls must finish first.
fn (mut d TurnDraft) record_reply(rule SubReply, call TurnCall, result json2.Any,
	mut message map[string]json2.Any) ! {
	store_same(result, rule.outcome(call.args))!
	valid := rule.accepts(call.args)
	message['isError'] = !valid
	if contracts.sub_reply_take(call.name == 'reply', valid, d.reply != '') {
		d.reply = model.render(call.args, .canonical)
	}
}

// Settlement and reminder admission are one Chord transition. No
// request key supplied by the parent can collide with this private key.
fn (mut s SubState) finish_wait(mut ch SubChild, binding TurnBindings, key string) ! {
	decision := contracts.sub_reply_outcome(ch.waiting != '', ch.last.state == 'idle',
		ch.reminder != '', ch.last.reply != '')
	if decision == 1 {
		ch.reminder = 'internal.reply.' + ch.scope.address.id.str()
		s.submit(mut ch, binding, SubEvent{request: ch.reminder, text: sub_ask_reply, wait: true})!
		return
	}
	if key != ch.waiting { s.results[key] = ch.last }
	s.results[ch.waiting] = SubagentResult{...ch.last, missing: decision == 2}
	ch.waiting = ''
	ch.reminder = ''
}

pub fn (result SubagentResult) str() string {
	return 'SubagentResult(' + result.state + ')'
}

// Each reader gets a new tree. Editing the returned object cannot
// change a stored answer, a subsequent read or another child's input.
pub fn (result SubagentResult) structured() ?json2.Any {
	if result.reply == '' { return none }
	return model.parse_json(result.reply) or { return none }
}

// The Pi script-facing outcome. A model's final text is available from
// answer() even when its waiting parent needed a structured value.
pub fn (result SubagentResult) waited() !json2.Any {
	if result.state !in ['idle', 'failed', 'stopped'] { return error(sub_unavailable) }
	if result.missing { return {'error': json2.Any(sub_missing_reply)} }
	if result.state != 'idle' { return {'error': json2.Any(result.text)} }
	if value := result.structured() { return {'result': value} }
	return {'text': json2.Any(result.text)}
}
