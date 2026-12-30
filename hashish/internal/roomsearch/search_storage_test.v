module roomsearch

import hashish.internal.model { field, parse_json, sha, str_field }
import hashish.internal.storage
import json2
import os
import rand

struct StoragePlaces {
mut:
	values map[string]json2.Any
}

fn compare_storage_hit(row SearchHit, data map[string]json2.Any) {
	assert row.session == str_field(data, 'session')
	assert row.conversation == str_field(data, 'conversation').i64()
	assert row.entry == field(data, 'entry').i64()
	assert row.message_at == field(data, 'messageAt').i64()
	assert row.snippet == str_field(data, 'snippet')
	assert row.role == str_field(data, 'role')
}

fn compare_storage_steps(steps []json2.Any) ! {
	if steps.len == 0 { return }
	root := os.join_path(os.temp_dir(), 'vroom-storage-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut places := &StoragePlaces{}
	mut index := HistoryIndex{}
	mut generations := []string{}
	mut client := ?SearchClient(none)
	defer {
		if c := client { c.server.close() }
	}
	for value in steps {
		step := value.as_map()
		op := str_field(step, 'op')
		denied := field(step, 'denied').bool()
		input := field(step, 'input')
		args := input.as_map()
		answer := field(step, 'answer')
		key := HistoryKey{str_field(args, 'session'), str_field(args, 'conversation').i64()}
		query := str_field(args, 'query')
		limit := int(field(args, 'limit').i64())
		match op {
			'open' {
				startup := str_field(step, 'phase') == 'startup'
				index = new_index(root, 'billing', startup) or {
					assert denied && !startup
					if index.instance == '' {
						assert !os.exists(os.join_path(root, history_file('billing')))
					} else {
						mut db := storage.private_sqlite_reader(root, history_file('billing'))!
						assert db.query('PRAGMA user_version', [])! == [['0']]
						db.close()
					}
					continue
				}
				assert !denied
			}
			'incompatible' {
				mut db := storage.private_sqlite_writer(root, history_file('billing'))!
				db.exec('PRAGMA user_version=0')!
				db.close()
			}
			'bookmark', 'index', 'trim' {
				mut result := index.lookup(key)!
				if op != 'bookmark' {
					prior := if op == 'trim' {
						field(args, 'bookmark').as_map()
					} else {
						args.clone()
					}
					pos := field(prior, if op == 'trim' { 'through' } else { 'after' }).i64()
					id := int(field(prior, 'generation').i64()) - 1
					fence := generations[id].split('/')
					held := Bookmark{pos, result.marker, fence[0], fence[1], false}
					next := field(args, 'through').i64()
					if op == 'trim' {
						result = index.trim(key, held, next, '')!
					} else {
						mut messages := []Spoken{}
						for item in field(args, 'messages').as_array() {
							row := item.as_map()
							messages << Spoken{field(row, 'entry').i64(), str_field(row, 'role'), field(row, 'messageAt').i64(), str_field(row, 'text')}
						}
						result = index.publish(key, HistoryBatch{held, next, sha(next.str()), messages}) or {
							assert denied
							continue
						}
					}
				}
				assert !denied
				assert result.removed == (answer is json2.Null)
				if result.removed { continue }
				actual := result.generation + '/' + result.opening
				if actual !in generations { generations << actual }
				assert generations.index(actual) + 1 == int(field(answer.as_map(), 'generation').i64())
				assert result.through == field(answer.as_map(), 'through').i64()
			}
			'remove' { index.remove(input.str())! }
			'history' {
				_, result := index.history(key, query, field(args, 'before').i64(), limit)!
				data := answer.as_map()
				assert result.indexed_through == field(data, 'indexedThrough').i64()
				assert result.more == field(data, 'more').bool()
				expected := field(data, 'hits').as_array()
				assert result.hits.len == expected.len
				for i, row in result.hits {
					want := expected[i].as_map()
					assert row == HistoryHit{field(want, 'entry').i64(), str_field(want, 'role'), str_field(want, 'snippet')}
				}
			}
			'matchingSessions' {
				assert index.matching(message_match(input.str()))! == answer.as_array().map(it.str())
			}
			'matches', 'visibleMatches' {
				expr := message_match(query)
				sessions := if op == 'matches' {
					assert field(args, 'offset').i64() == 0
					index.matching(expr)!
				} else {
					field(args, 'sessions').as_array().map(it.str())
				}
				rows := index.visible(expr, sessions, limit)!
				assert rows.len == answer.as_array().len
				for i, row in rows {
					t := row.target
					compare_storage_hit(SearchHit{
						session:      t.session
						conversation: t.room
						entry:        t.entry
						role:         row.speaker
						message_at:   row.at
						snippet:      row.snippet
					}, answer.as_array()[i].as_map())
				}
			}
			'person', 'refused' {
				if client == none {
					server := open_sessions(root, 'billing', 'running', fn [places] (_ string, _ string, session string, _ i64, action string) SearchAccess {
						if action == 'search' { return SearchAccess{ allowed: true } }
						metadata := places.values[session] or { return SearchAccess{} }
						return SearchAccess{
							allowed: action == 'read' && field(metadata.as_map(), 'read').bool()
							title:   str_field(metadata.as_map(), 'name')
						}
					})!
					if op == 'refused' {
						if _ := server.person(SearchIdentity{sha('worker'), str_field(step, 'kind'), str_field(step, 'session')}) {
							assert false
						}
						server.close()
						continue
					}
					view := server.person(SearchIdentity{sha('reader'), 'person', ''})!
					view.register(fn (_ string, _ i64, _ i64) ! {})!
					client = view
				}
				places.values = field(step, 'places').as_map().clone()
				request := field(step, 'args').as_map()
				view := client or { return error('missing search client') }
				hits := view.search(str_field(request, 'query'), int(field(request, 'limit').i64()))!
				expected := field(step, 'hits').as_array()
				assert hits.len == expected.len
				for i, hit in hits {
					want := expected[i].as_map()
					compare_storage_hit(hit, want)
					where := field(want, 'place').as_map()
					assert hit.title == str_field(where, 'title')
					assert hit.path == field(where, 'path').as_array().map(it.str())
					assert hit.archived == (str_field(field(where, 'placement').as_map(), 'kind') == 'archived')
					view.open(hit.id)!
				}
			}
			else { return error('unknown operation ' + op) }
		}
	}
}

fn test_original_database_server_history_and_session_search_operations() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomsearch/testdata/pi-search-storage.json').to_string()
	trace := parse_json(raw)!.as_map()
	assert str_field(trace, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	terms := field(trace, 'terms').as_array()
	assert terms.len == 6
	for row in terms {
		assert history_match(str_field(row.as_map(), 'text')) == str_field(row.as_map(), 'match')
	}
	groups := field(trace, 'cases').as_array()
	assert groups.len == 18
	mut operations := 0
	for item in groups {
		steps := field(item.as_map(), 'steps').as_array()
		operations += steps.len
		compare_storage_steps(steps)!
	}
	assert operations == 131
}
