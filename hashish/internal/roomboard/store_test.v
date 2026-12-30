module roomboard

import hashish.internal.model { digest, field, parse_json, sha, str_field }
import hashish.internal.storage
import json2
import os
import rand

fn board_demo_grant(_ Scope) Grant {
	return Grant{ generation: 1, read: true, draw: true, wipe: true, make: true, retire: true }
}

fn inflate(data []json2.Any, id string) json2.Any {
	mut body := {
		'kind': json2.Any('rect')
	}
	if data.len > 2 {
		kind := data[2].str()
		match kind {
			'pencil' {
				mut points := []json2.Any{}
				for i in 0 .. (data[3].int() * 2) { points << json2.Any(f64(i % 7) / 7) }
				body = {
					'kind':   json2.Any('pencil')
					'points': json2.Any(points)
				}
			}
			'odd' {
				body = {
					'kind':   json2.Any('pencil')
					'points': data[3]
				}
			}
			'text' {
				body = {
					'kind': json2.Any('text')
					'text': data[3]
					'size': data[4]
				}
			}
			'fill' {
				body = {
					'kind': json2.Any('text')
					'text': 'a'.repeat(data[3].int())
					'size': 20
				}
			}
			else {
				assert false
			}
		}
	}
	return {
		'id':       json2.Any(id)
		'x':        data[1]
		'y':        0
		'w':        10
		'h':        10
		'rotation': 0
		'style':    {
			'color':  json2.Any('ink')
			'stroke': 'medium'
			'fill':   'none'
		}
		'body':     body
	}
}

fn contents(op string, data map[string]json2.Any) ![]json2.Any {
	mut result := []json2.Any{}
	if 'range' in data {
		r := field(data, 'range').as_array()
		first := r[1].str()
		for i in 0 .. r[0].int() {
			id := first[..1] + (first[1..].int() + i).str()
			if op == 'add' { result << inflate(r[1..], id) } else { result << json2.Any(id) }
		}
	} else if 'items' in data {
		for value in field(data, 'items').as_array() {
			if op == 'add' {
				result << inflate(value.as_array(), value.as_array()[0].str())
			} else {
				result << value
			}
		}
	}
	return result
}

fn assert_ids(actual []string, expected json2.Any) {
	if expected is []json2.Any {
		assert actual == expected.map(it.str())
	} else {
		assert actual.len == field(expected.as_map(), 'count').int()
		assert sha(actual.join('\n')) == 'sha256:' + str_field(expected.as_map(), 'digest')
	}
}

fn assert_read(page Page, expected json2.Any, agent string) {
	assert page.more == 0
	if expected is []json2.Any {
		assert page.items.len == expected.len
		for i, record in page.items {
			mut want := expected[i].as_map().clone()
			actor := field(want, 'author').as_map()
			match str_field(actor, 'kind') {
				'person' {
					want['author'] = {
						'kind':   json2.Any('person')
						'person': sha(str_field(actor, 'person'))
					}
				}
				'agent' {
					want['author'] = {
						'kind':    json2.Any('agent')
						'session': agent
					}
				}
				'server' {}
				else {
					assert false
				}
			}
			assert digest(record) == digest(want), record.str()
		}
	} else {
		assert_ids(page.items.map(str_field(it.as_map(), 'id')), expected)
	}
}

fn test_original_board_store_and_sqlite_query_plans() ! {
	root := os.join_path(os.temp_dir(), 'board-replay-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	raw := $embed_file('@VMODROOT/hashish/internal/roomboard/testdata/pi-board-store.json').to_string()
	input := parse_json(raw)!.as_map()
	assert str_field(input, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(input, 'cases').as_array()
	assert cases.len == 16
	room := rand.uuid_v4()
	agent := rand.uuid_v4()
	mut clients := map[string]Board{}
	mut retired := map[string]bool{}
	mut operations := 0
	mut failures := 0
	for c in cases {
		for raw_step in field(c.as_map(), 'steps').as_array() {
			operations++
			step := raw_step.as_map()
			name := str_field(step, 'board')
			op := str_field(step, 'op')
			if name !in clients {
				scope := Scope{ product: 'billing', room: room, board: rand.uuid_v4(), principal: sha('ann'), kind: 'person' }
				clients[name] = open(root, scope, true, board_demo_grant)!
			}
			client := clients[name] or { return error('missing fixture') }
			if op == 'read' {
				expected := field(step, 'rows')
				if name in retired {
					// V retains the deletion fence and refuses a held handle.
					if _ := client.read(Read{}) {
						assert false
					}
					mut db := storage.private_sqlite_reader(root, client.scope.file())!
					assert db.query('SELECT count(*) FROM items', [])! == [['0']]
					assert db.query('SELECT count(*) FROM erased', [])! == [['0']]
					db.close()
					assert expected.as_array().len == 0
					continue
				}
				reopened := open(root, client.scope, false, board_demo_grant)!
				assert_read(reopened.read(Read{})!, expected, agent)
				reopened.close()
				continue
			}
			if op == 'drop' {
				client.edit('retire', []json2.Any{}, -1)!
				retired[name] = true
				continue
			}
			actor := str_field(field(step, 'author').as_map(), 'kind')
			writer := if actor in ['agent', 'server'] {
				open(root, Scope{
					...client.scope
					principal: sha(actor)
					kind:      actor
					session:   if actor == 'agent' { agent } else { '' }
				}, false, board_demo_grant)!
			} else {
				client
			}
			values := contents(op, step)!
			denied := str_field(step, 'denied')
			result := writer.edit(op, values, -1) or {
				assert denied != '', '${operations} ${name} ${op} ${err.msg()}'
				assert err.msg() == if denied == 'invalid' { invalid } else { denied }
				failures++
				continue
			}
			assert denied == ''
			if 'answer' in step { assert_ids(result.ids, field(step, 'answer')) }
		}
	}
	assert operations == 94 && failures == 6
	plans := field(input, 'plans').as_array()
	assert plans.len == 2
	b := clients['b4'] or { return error('missing seeded fixture') }
	mut db := storage.private_sqlite_reader(root, b.scope.file())!
	defer { db.close() }
	for i, plan in plans {
		assert str_field(plan.as_map(), 'index').ends_with(':by_z')
		assert field(plan.as_map(), 'pages').int() == 2
		for second in [false, true] {
			seek := i == 1 || second
			statement := if seek { above } else { by_z }
			args := if seek { [if second { '100' } else { '-1' }] } else { []string{} }
			explain := db.query('EXPLAIN QUERY PLAN ' + statement, args)!
			assert explain.any(it[3].contains('by_z'))
			assert !explain.any(it[3].contains('TEMP B-TREE'))
		}
	}
}
