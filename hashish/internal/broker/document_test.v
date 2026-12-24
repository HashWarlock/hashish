module broker

import hashish.internal.model { encode, field, parse_json, sha }
import json2

fn test_document_tool_schema_has_closed_nested_items_and_accepts_deletions() ! {
	skill := Skill{ steps: ['vroom.write'] }
	mut op := {
		'id':        json2.Any('121da821-1ce8-445e-980f-4e068102c90a')
		'requestId': '821df65e-87f7-48c6-9a5b-babdd24384a7'
		'action':    'edit_file'
		'revision':  3
		'hash':      sha('one')
		'path':      'plan/outcome.md'
	}
	edit := parse_json('{"old":"one","new":""}')!
	op['edits'] = []json2.Any{len: 100, init: edit}
	skill.validate_args(op)!
	for bad in [json2.Any([]json2.Any{len: 101, init: edit}), parse_json('[{"old":"","new":"one"}]')!,
		parse_json('[{"old":"a","new":"b","path":"a"}]')!, parse_json('[{"old":"a"}]')!,
		parse_json('[{"old":"a","new":5}]')!, parse_json('null')!] {
		op['edits'] = bad
		if _ := skill.validate_args(op) {
			assert false, 'Invalid edit shape accepted'
		}
	}
	op.delete('edits')
	op['action'] = 'comment_file'
	comment := parse_json('{"start":0,"end":2,"text":"Check owner."}')!
	deleted := parse_json('{"text":"Retain this note."}')!
	op['comments'] = []json2.Any{len: 50, init: comment}
	skill.validate_args(op)!
	op['comments'] = []json2.Any{len: 50, init: deleted}
	skill.validate_args(op)!
	op['comments'] = [deleted, comment, deleted]
	skill.validate_args(op)!
	// The last step selects the input schema even for a composite skill.
	composite := Skill{ steps: ['vroom.read', 'vroom.write'] }
	composite.validate_args(op)!
	op['comments'] = parse_json('[{"text":"Missing endpoint","start":0}]')!
	if _ := composite.validate_args(op) {
		assert false, 'An unpaired offset passed the composite skill schema'
	}
	for bad in [json2.Any([]json2.Any{len: 51, init: comment}), parse_json('[]')!,
		json2.Any([]json2.Any{len: 51, init: deleted}),
		parse_json('[{"text":"Check","start":0}]')!, parse_json('[{"text":"Check","end":2}]')!,
		parse_json('[{"text":"Check","quote":""}]')!, parse_json('[{"text":"Check","deleted":true}]')!,
		parse_json('[{"text":"Check","start":null,"end":null}]')!,
		parse_json('[{"text":"  "}]')!, parse_json('[{"text":false}]')!,
		parse_json('[{"start":-1,"end":3,"text":"Check"}]')!,
		parse_json('[{"start":0,"end":4097,"text":"Check"}]')!,
		parse_json('[{"start":0,"end":3,"text":"Check","quote":"four"}]')!,
		parse_json('[{"start":0,"end":3,"text":" "}]')!, parse_json('[{"start":1,"end":3}]')!] {
		op['comments'] = bad
		if _ := skill.validate_args(op) {
			assert false, 'Invalid comment shape accepted'
		}
	}
}

fn test_review_tool_discovery_pairs_optional_offsets_only_on_comments() ! {
	if _ := Skill{}.validate_args(map[string]json2.Any{}) { assert false }
	b := Broker{
		master: 'master'
		agents: { 'master': []string{} }
		skills: { 'write': Skill{ steps: ['vroom.write'] } }
	}
	contract := parse_json(encode(b.contract('master')))!
	tools := field(contract.as_map(), 'tools').as_array()
	assert tools.len == 1
	schema := field(tools[0].as_map(), 'inputSchema').as_map()
	properties := field(schema, 'properties').as_map()
	comments := field(properties, 'comments').as_map()
	assert field(comments, 'minItems').int() == 1 && field(comments, 'maxItems').int() == 50
	item := field(comments, 'items').as_map()
	assert field(item, 'additionalProperties') == json2.Any(false)
	assert field(item, 'required') == parse_json('["text"]')!
	assert field(item, 'dependencies') == parse_json('{"start":["end"],"end":["start"]}')!
	assert field(item, 'properties') == parse_json('{"start":{"type":"integer","minimum":0,"maximum":4095},' +
		'"end":{"type":"integer","minimum":1,"maximum":4096},' +
		'"text":{"type":"string","pattern":"\\\\S","maxLength":4000}}')!
	edits := field(field(properties, 'edits').as_map(), 'items').as_map()
	assert 'dependencies' !in edits
	assert field(edits, 'required') == parse_json('["old","new"]')!
}

fn test_attachment_selection_is_closed_and_limited_to_preview_and_generation() ! {
	item := json2.Any({'path': json2.Any('plan/outcome.md'), 'revision': 3, 'digest': sha('one')})
	for name in ['vroom.context', 'vroom.generate'] {
		skill := Skill{steps: [name]}
		mut req := {'id': json2.Any('121da821-1ce8-445e-980f-4e068102c90a'), 'revision': 3}
		if name == 'vroom.generate' {
			req['requestId'] = '821df65e-87f7-48c6-9a5b-babdd24384a7'
			req['provider'] = 'local_reply'
			req['prompt'] = 'Review this file'
		}
		skill.validate_args(req)!
		for n in [1, 4] {
			req['attachments'] = []json2.Any{len: n, init: item}
			skill.validate_args(req)!
		}
		for value in [parse_json('null')!, parse_json('[]')!, item,
			json2.Any([]json2.Any{len: 5, init: item}), parse_json('[{"path":"plan/outcome.md"}]')!] {
			req['attachments'] = value
			if _ := skill.validate_args(req) { assert false, 'Invalid attachment shape accepted' }
		}
		for key in ['content', 'trust', 'product', 'id', 'revision', 'path', 'digest'] {
			mut invalid := item.as_map().clone()
			invalid[key] = if key == 'path' { json2.Any('') } else { json2.Any('bad') }
			req['attachments'] = [json2.Any(invalid)]
			if _ := skill.validate_args(req) { assert false, 'Invalid attachment field accepted: ' + key }
		}
	}
	for name in ['vroom.write', 'vroom.read', 'vroom.run', 'vroom.handoff'] {
		schema := Skill{steps: [name]}.input_schema()
		assert 'attachments' !in field(schema, 'properties').as_map()
	}
}
