module broker

import hashish.internal.model { parse_json, sha }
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
	op['comments'] = []json2.Any{len: 50, init: comment}
	skill.validate_args(op)!
	for bad in [json2.Any([]json2.Any{len: 51, init: comment}), parse_json('[]')!,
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
