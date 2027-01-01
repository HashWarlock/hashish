module roomgitcomments

import hashish.internal.durable
import hashish.internal.model { sha, str_field }
import hashish.internal.roomgit
import json2
import os
import rand
import time

struct Grants {
mut:
	checks  int
	limit   int = 1000000
	allowed bool = true
	seen    []string
}

fn fixture(mut g Grants) !Scope {
	root := os.join_path(os.temp_dir(), 'git-comments-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return Scope{
		root: root
		product: 'billing'
		session: rand.uuid_v4()
		machine: 'build'
		principal: sha('ann')
		kind: 'person'
		name: 'Ann'
		repo: roomgit.Host{
			mount: root
			folder: ['project']
			valid: fn (path string) bool { return path == 'a.txt' }
			clean: fn (text string) bool { return !text.contains('unsafe') }
			check: fn [mut g] () ! {
				g.checks++
				if g.checks > g.limit { return error('Revoked') }
			}
		}
		send: fn [mut g] () bool { return g.allowed }
	}
}

fn turns(s Scope, mode string, mut g Grants) !durable.TurnSession {
	return durable.open_turn_session(s.root, s.session, mode, s.product, durable.TurnHost{
		model: 'local'
		version: 1
		authorize: fn (action string, id string) bool { return action == 'model' && id == 'local' }
		generate: fn [mut g] (request json2.Any) !json2.Any {
			for msg in request.as_map()['messages']!.as_array() {
				if str_field(msg.as_map(), 'role') == 'user' {
					g.seen << str_field(msg.as_map(), 'content')
				}
			}
			return { 'answer': json2.Any('Noted') }
		}
	}, [])!
}

fn seed(s Session, body string) !string {
	db := s.begin(false)!
	defer { db.close() }
	a := Anchor{'build', '/project', 'a.txt', 'new', 2, 3, ['2', 'three'], Span{'working', 'working'}}
	return s.add(db, '', a, body)
}

fn test_recover_between_enqueue_and_acknowledgement() ! {
	mut g := &Grants{}
	scope := fixture(mut g)!
	defer { os.rmdir_all(scope.root) or {} }
	ann := open(scope)!
	ben := open(Scope{ ...scope, principal: sha('ben'), name: 'Ben' })!
	worker := open(Scope{ ...scope, kind: 'agent', name: '' })!
	start := seed(worker, 'Question')!
	id := ann.reply(start, 'Check <this>')!
	ben.reply(id, 'Ben only')!
	first := turns(scope, 'create', mut g)!
	d := ann.prepare('r1')!
	assert d.count == 1
	ann.enqueue(d, first)!
	first.close()
	// Drop the handle without acknowledgement. Even the thread starter
	// cannot invalidate a reply whose delivery is in doubt.
	if _ := worker.remove(start) { assert false }
	if _ := ann.edit(id, 'different') { assert false }
	if _ := ann.prepare('other') { assert false }
	if _ := worker.prepare('r1') { assert false }
	fresh := open(scope)!
	seed(fresh, 'Later draft')!
	second := turns(scope, 'write', mut g)!
	defer { second.close() }
	g.allowed = false
	if _ := fresh.send('r1', second) { assert false }
	g.allowed = true
	assert fresh.send('r1', second)! == 1
	assert fresh.send('r1', second)! == 1
	assert fresh.list()!.map(it.state) == ['open', 'open', 'draft', 'draft']
	second.step()!
	assert g.seen == [d.message]
	assert d.message.contains('Check &lt;this&gt;') && d.message.contains('reply="true"')
	assert !d.message.contains('Ben only') && !d.message.contains('Later draft')
	assert !d.message.contains(scope.root) && !d.message.contains(scope.principal)
	assert second.view()!.as_map()['submissions']!.as_array().len == 1
}

fn test_threads_and_authority_on_reopen() ! {
	mut g := &Grants{}
	base := fixture(mut g)!
	defer { os.rmdir_all(base.root) or {} }
	ann := open(base)!
	agent := open(Scope{ ...base, kind: 'agent', name: '' })!
	a := seed(agent, 'Start')!
	b := agent.reply(a, 'First')!
	c := ann.reply(b, 'Last')!
	assert ann.list()!.map(it.parent) == ['', a, a]
	assert ann.list()![2].marker().parent == a
	if _ := ann.remove(a) { assert false }
	if _ := agent.edit(c, 'bad') { assert false }
	ann.resolve(b, true)!
	assert ann.list()!.map(it.state) == ['resolved', 'resolved', 'draft']
	agent.resolve(c, false)!
	assert ann.list()!.map(it.state) == ['open', 'open', 'draft']
	agent.remove(b)!
	assert ann.list()!.map(it.body) == ['Start', 'Last']
	agent.remove(a)!
	assert ann.list()!.len == 0
	if _ := ann.reply(a, 'Gone') { assert false }
	if _ := ann.prepare('nothing') { assert false } else { assert err.msg() == 'nothingToSend' }
}

fn test_lost_grant_rolls_back_and_scopes_do_not_alias() ! {
	mut g := &Grants{}
	base := fixture(mut g)!
	defer { os.rmdir_all(base.root) or {} }
	s := open(base)!
	id := seed(s, 'Original')!
	g.limit = g.checks + 1
	if _ := s.edit(id, 'Updated') { assert false }
	if _ := s.list() { assert false }
	g.limit = 10000
	assert open(base)!.list()![0].body == 'Original'
	for other in [Scope{ ...base, session: rand.uuid_v4() }, Scope{ ...base, product: 'shop' },
		Scope{ ...base, machine: 'second' }, Scope{ ...base, repo: roomgit.Host{ ...base.repo, folder: ['elsewhere'] } }] {
		separate := open(other)!
		assert separate.list()!.len == 0
		if _ := separate.reply(id, 'Elsewhere') { assert false }
	}
	if _ := s.edit(id, 'unsafe') { assert false }
	if _ := s.edit(id, '🏔'.repeat(4001)) { assert false }
	s.edit(id, 'x'.repeat(8000))!
	if _ := s.prepare('oversize') { assert false }
	s.edit(id, 'Fits again')!
	assert s.list()![0].body == 'Fits again'
}

fn test_quotes_are_bounded_and_never_split_a_pair() ! {
	mut g := &Grants{}
	base := fixture(mut g)!
	defer { os.rmdir_all(base.root) or {} }
	dir := os.join_path(base.root, 'project')
	os.mkdir(dir)!
	path := os.join_path(dir, 'a.txt')
	long := 'a'.repeat(3999)
	os.write_file(path, long + '🏔\n' + 'b\n'.repeat(51))!
	s := open(base)!
	quoted := s.lines('a.txt', 1, 99999)!
	assert quoted.len == 50 && quoted[0] == long
	assert s.lines('a.txt', 53, 53)! == ['']
	if _ := s.lines('a.txt', 54, 54) { assert false }
	os.write_file(path, 'visible\nunsafe')!
	if _ := s.lines('a.txt', 1, 1) { assert false }
}

fn test_comment_timings() ! {
	if os.getenv('VROOM_COMMENT_BENCH') != '1' { return }
	mut g := &Grants{}
	base := fixture(mut g)!
	defer { os.rmdir_all(base.root) or {} }
	s := open(base)!
	id := seed(s, 'Start')!
	for i in 0 .. 20 { s.reply(id, 'Review ${i}')! }
	for i in 0 .. 20 {
		mut watch := time.new_stopwatch()
		assert open(base)!.list()!.len == 21
		read := watch.elapsed().microseconds()
		watch.restart()
		s.edit(id, 'Edit ${i}')!
		println('git-comments ${read} ${watch.elapsed().microseconds()}')
	}
}
