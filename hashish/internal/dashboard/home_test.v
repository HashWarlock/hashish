module dashboard

import hashish.internal.model { sha }
import hashish.internal.storage
import json2
import os
import rand

struct HomeReplay {
	revision string
	tests []string
	boards []HomeExample
	sizes []HomeSize
	steps []HomeStep
	states []string
	routes []HomePath
	actions []HomeAction
}

struct HomeExample {
	items []HomeItem
	providers []string
	through []string
	columns int
	order []string
	broken bool
}

struct HomeSize {
	n int
	defaults int
	columns int
	order string
	broken bool
}

struct HomeStep {
	id string
	thing bool
	talks bool
	next string
	previous string
	back bool
}

struct HomePath {
	parts []string
	valid bool
	step string
}

struct HomeAction {
	person string
	op string
	step string
	saved string
	workspace string
	finished bool
	total int
}

fn home_fixture() !HomeReplay {
	data := json2.decode[HomeReplay]($embed_file('@VMODROOT/hashish/internal/dashboard/testdata/pi-home.json').to_string(),strict:true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.tests.len == 17
	return data
}

fn test_provider_slot_survives_model_sign_in_and_one_row_defaults() ! {
	data := home_fixture()!
	for b in data.boards {
		mut items := b.items.map(HomeItem{...it,admitted:true,managed:it.id in b.through})
		for kind in b.providers {
			items << HomeItem{id:kind,kind:kind,provider:true,admitted:true}
		}
		items << HomeItem{id:'private',kind:'pi.notes.provider',provider:true}
		items << HomeItem{id:'hidden',kind:'pi.notes.notebook',admitted:true,hidden:true}
		floor := home_floor(items)!
		assert floor.cells == b.order
		assert floor.columns == b.columns
		assert floor.providers == b.providers
	}
	mut collisions := 0
	for size in data.sizes {
		items := []HomeItem{len:size.n,init:HomeItem{id:index.str(),kind:'pi.demo.card',defaults:index == size.defaults,admitted:true}}
		board := home_floor(items)!
		assert board.columns == size.columns
		assert board.cells.len == size.n + 1
		assert board.cells.filter(it == '').len == 1
		for item in items { assert item.id in board.cells }
		if size.broken {
			assert size.order.contains('?') && !size.order.contains('s')
			assert board.cells.last() == '' && board.cells[size.n - 1] == size.defaults.str()
			collisions++
		} else {
			assert board.cells.map(if it == '' { 's' } else { it }).join(',') == size.order
		}
	}
	assert collisions == 15 && data.sizes.len + data.boards.len == 257
	row := HomeItem{id:'a',kind:'pi.notes.demo',admitted:true}
	if _ := home_floor([row,row]) { assert false }
	if _ := home_floor([HomeItem{...row,id:''}]) { assert false }
}

fn test_each_route_and_all_combinations_of_known_unknown_and_missing_facts() ! {
	data := home_fixture()!
	for row in data.routes {
		r := tour_route(row.parts) or { assert !row.valid; continue }
		assert row.valid && row.step == r.step
		assert r.segments()! == row.parts
	}
	assert data.states.len == 81 && data.steps.len == 12 && data.routes.len == 20
	values := [TourFact.loading,.missing,.present]
	for k,expected in data.states {
		facts := TourFacts{values[k%3],values[k/3%3],values[k/9%3],values[k/27%3]}
		mut cases := []string{}
		for i,info in data.steps {
			s := tour_steps(info.id,facts)![i]
			other := tour_steps(data.steps[(i+1)%data.steps.len].id,facts)![i]
			assert info.id == s.id && info.next == s.next && info.previous == s.previous
			assert info.thing == s.thing && info.talks == s.talks && info.back == (s.previous != '')
			cases << [s.state,other.state,int(s.waiting).str(),s.blocked_by].join('/')
		}
		assert cases.join('|') == expected
	}
	if _ := tour_steps('other',TourFacts{}) { assert false }
}

fn tour_test_root() !string {
	root := os.join_path(os.temp_dir(),'owner-test-' + rand.uuid_v4())
	os.mkdir(root,mode:0o700)!
	return root
}

fn tour_call(root string, user string, host TourHost) !TourProgress {
	return owner_tour(root,user,host,'open','')!
}

fn test_two_owner_server_trace_with_archive_removal_and_parallel_open() ! {
	root := tour_test_root()!
	defer { os.rmdir_all(root) or {} }
	data := home_fixture()!
	keys := chan string{cap:32}
	mut old := map[string]string{}
	for a in data.actions {
		user := sha(a.person)
		known := old.clone()
		host := TourHost{
			authorize: fn [user] (_ string) TourGrant { return TourGrant{user,true,true} }
			status: fn [known] (id string) !string { return known[id] or { 'live' } }
			create: fn [keys] (key string) !string {
				keys <- key
				return 'session-' + keys.len.str()
			}
		}
		match a.op {
			'parallel' {
				first := spawn tour_call(root,user,host)
				second := spawn tour_call(root,user,host)
				left := first.wait()!
				right := second.wait()!
				assert left == right && left.workspace == a.workspace
			}
			'archive','remove' { old[a.workspace] = if a.op == 'archive' { 'archived' } else { 'removed' } }
			else { owner_tour(root,user,host,a.op,a.step)! }
		}
		progress := owner_tour(root,user,host,'read','')!
		assert progress.begun && progress.step == a.saved && progress.finished == a.finished
		assert progress.workspace == a.workspace && keys.len == a.total
	}
	assert keys.len == 4
	mut done := map[string]bool{}
	for keys.len != 0 {
		k := <-keys
		assert k !in done
		done[k] = true
	}
}

fn test_stale_grants_invalid_rows_and_indeterminate_session_health_fail_closed() ! {
	root := tour_test_root()!
	defer { os.rmdir_all(root) or {} }
	u := sha('alice')
	created := chan string{cap:8}
	host := TourHost{
		authorize: fn [u] (_ string) TourGrant { return TourGrant{u,true,true} }
		status: fn (_ string) !string { return 'timeout' }
		create: fn [created] (key string) !string { created <- key;return 'first' }
	}
	for grant in [TourGrant{u,false,true},TourGrant{u,true,false},TourGrant{sha('bob'),true,true}] {
		other := TourHost{...host,authorize:fn [grant] (_ string) TourGrant { return grant }}
		for op in ['read','open','reach','finish'] {
			if _ := owner_tour(root,u,other,op,if op == 'reach' { 'session' } else { '' }) { assert false }
		}
	}
	assert !os.exists(os.join_path(root,tour_db))
	if _ := owner_tour(root,u,host,'reach','other') { assert false }
	assert !owner_tour(root,u,host,'read','')!.begun
	calls := chan bool{cap:10}
	revoked := TourHost{...host,authorize:fn [calls,u] (_ string) TourGrant {
		calls <- true
		return TourGrant{u,true,calls.len <= 3}
	}}
	if _ := tour_call(root,u,revoked) { assert false }
	assert created.len == 1 && !owner_tour(root,u,host,'read','')!.begun
	progress := tour_call(root,u,host)!
	assert progress.workspace == 'first'
	if _ := tour_call(root,u,host) { assert false }
	assert created.len == 2
	first := <-created
	retry := <-created
	assert first == retry
	mut db := storage.private_sqlite_writer(root,tour_db)!
	db.exec("UPDATE progress SET step='hidden'")!
	db.close()
	if _ := tour_call(root,u,host) { assert false }
	assert created.len == 0
}
