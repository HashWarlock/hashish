module roomterminal

import encoding.binary
import encoding.hex
import hashish.internal.model
import json2
import os
import rand
import time

const kept_room = '11111111-1111-4111-8111-111111111111'
const kept_archive = '22222222-2222-4222-8222-222222222222'
const kept_workspace = '33333333-3333-4333-8333-333333333333'

struct MachineAdmission {
	person  bool
	use     bool
	allowed bool
}

struct MachineShape {
	raw   string
	valid bool
}

struct MachineExpected {
	id        string
	session   string
	archived  bool
	number    int
	name      string
	folder    string
	started   i64
	exit_code ?int
}

struct MachinePass {
	start   i64
	due     i64
	body    string
	failure string
	lookups int
	kind    string
	rows    []MachineExpected
	changes [][]int
}

struct MachineKill {
	key   string
	error string
	ok    bool
	via   string
}

struct MachineFrame {
	kind    int
	id      i64
	text    string
	payload string
	hex     string
}

struct MachineTrace {
	revision  string
	admission []MachineAdmission
	shapes    []MachineShape
	passes    []MachinePass
	kills     []MachineKill
	frames    []MachineFrame
}

fn machine_trace() !MachineTrace {
	data := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-terminal-machines.json').to_string()
	trace := json2.decode[MachineTrace](data)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return trace
}

@[heap]
struct KeptLab {
	root string
mut:
	now     i64
	epoch   i64  = 1
	expires i64  = 1000000
	worker  i64  = 1
	person  bool = true
	use     bool = true
	edit    bool = true
	reads   int
	lookups int
	denied  string
	change  string
	body    string = '{"terminals":[]}'
	reply   string
	closes  []string
	writes  []string
	resets  int
}

fn kept_lab() !&KeptLab {
	root := os.join_path(os.temp_dir(), 'kept-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return &KeptLab{ root: root }
}

fn (mut f KeptLab) device(request []u8) ![]u8 {
	id := i64(binary.big_endian_u32_at(request, 5))
	p := kept_packet(request, id)!
	assert p.kind == 1 && p.payload.len == 0
	op := model.str_field(p.body, 'op')
	if op == 'hello' {
		assert p.body['protocol']!.int() == 1
		return kept_encode(2, id, {
			'protocol': json2.Any(1)
			'features': json2.Any(model.strings_any(['keptPty']))
		}, [])!
	}
	assert model.str_field(p.body, 'scope') == 'pi.terminals.kept:' + kept_workspace
	if op == 'ptyList' {
		f.reads++
		f.now += 7
		if f.change == 'during' { f.epoch++ }
		obj := model.parse_json(f.body)!.as_map()
		return kept_encode(if 'code' in obj { 3 } else { 2 }, id, obj, [])!
	}
	assert op == 'ptyClose'
	f.closes << model.str_field(p.body, 'id')
	if f.reply == 'lost' { return error('lost') }
	if f.reply == 'bad' { return [u8(0)] }
	if f.reply !in ['', 'ENOENT'] {
		return kept_encode(3, id, {
			'code': json2.Any(f.reply)
		}, [])!
	}
	f.body = '{"terminals":[]}'
	if f.reply == 'ENOENT' {
		return kept_encode(3, id, {
			'code': json2.Any('ENOENT')
		}, [])!
	}
	return kept_encode(2, id, {}, [])!
}

fn (mut f KeptLab) open_store(room string) !TerminalStore {
	return store_with_clock(TerminalScope{f.root, 'catalog', room, model.sha('worker')},
		fn [mut f] (q TerminalCheck) TerminalApproval {
			return TerminalApproval{true, true, q.action != f.denied, true, true, f.worker, 9007199254740991}
		}, fn [mut f] () i64 { return f.now })!
}

fn (mut f KeptLab) machine(stores []TerminalStore) !KeptHost {
	return kept_host_with_clock(KeptHostConfig{
		product:   'catalog'
		workspace: kept_workspace
		machine:   'device'
		exchange:  fn [mut f] (request []u8) ![]u8 { return f.device(request)! }
		authorize: fn [mut f] (q KeptCheck) KeptGrant {
			assert q.product == 'catalog' && q.workspace == kept_workspace && q.machine == 'device'
			return KeptGrant{f.person, true, f.use, f.edit && q.principal == model.sha('self'), f.epoch, f.expires}
		}
		live:      fn [mut f] (room string) !bool {
			f.lookups++
			return room != kept_archive
		}
		name:      fn [mut f] (principal string, room string) !string {
			assert room == kept_room
			if f.change == 'name' { f.use = false }
			return if principal == model.sha('self') { 'Project' } else { '' }
		}
	}, stores, fn [mut f] () i64 { return f.now })!
}

fn (mut f KeptLab) setup() !KeptHost {
	s := f.open_store(kept_room)!
	s.register_window('one', 'device', '/code', 'Server', 'a')!
	s.register_window('two', 'device', '/repo', 'Shell', 'b')!
	other := f.open_store(kept_archive)!
	other.register_window('three', 'device', '/old', 'Archive', 'c')!
	return f.machine([s, other])!
}

fn test_pi_machine_wire() ! {
	trace := machine_trace()!
	assert trace.shapes.len == 23 && trace.frames.len == 8
	for shape in trace.shapes {
		value := model.parse_json(shape.raw)!
		if _ := kept_tag(value) {
			assert shape.valid, shape.raw
		} else {
			assert !shape.valid, shape.raw
		}
	}
	for frame in trace.frames {
		data := hex.decode(frame.hex)!
		packet := kept_packet(data, frame.id)!
		assert packet.kind == frame.kind && packet.payload.hex() == frame.payload
		assert model.encode(json2.Any(packet.body)) == frame.text
		assert kept_encode(frame.kind, frame.id, packet.body, packet.payload)! == data
		if _ := kept_packet(data, frame.id + 1) {
			assert false
		}
		if _ := kept_packet(data[..data.len - 1], frame.id) {
			assert false
		}
		for at in [0, 9, 13] {
			mut invalid := data.clone()
			invalid[at] = 255
			if _ := kept_packet(invalid, frame.id) {
				assert false
			}
		}
	}
	for invalid in ['{}', '{"terminals":[{}]}', '{"terminals":[{"id":"a"},{"id":"a"}]}'] {
		if _ := kept_entries(model.parse_json(invalid)!.as_map()) {
			assert false
		}
	}
	println('PASS Pi machine tags, frame round trips, binary payloads and malformed packets')
}

fn test_pi_machine_reader() ! {
	trace := machine_trace()!
	mut f := kept_lab()!
	defer { os.rmdir_all(f.root) or {} }
	h := f.setup()!
	words := terminal_messages('en', [])!
	assert trace.admission.len == 12
	for q in trace.admission {
		f.person, f.use = q.person, q.use
		if owner := h.follow(model.sha('self')) {
			assert q.allowed
			owner.detach()
		} else {
			assert !q.allowed
		}
	}
	f.person, f.use = true, true
	reader := h.follow(model.sha('self'))!
	guest := h.follow(model.sha('guest'))!
	assert trace.passes.len == 15
	mut before := []KeptItem{}
	for i, step in trace.passes {
		f.lookups = 0
		f.now = step.start
		f.body = step.body
		if update := reader.poll(words) {
			assert update.kind == step.kind, i.str()
			assert update.next_ms == step.due
			actual := h.state.rows
			if step.kind != 'unchanged' {
				assert actual.len == step.rows.len
				for j, expected in step.rows {
					b := actual[j]
					row := b.row
					got := MachineExpected{b.entry.id, row.session, row.archived, row.number, row.name, row.folder, row.started, row.exit_code}
					assert got == expected
					assert update.rows[j].id == row.id && row.id.len == 64
				}
			}
			assert update.changes.len == step.changes.len
			if update.kind == 'replace' { before = update.rows.clone() }
			for j, op in update.changes {
				assert [op.at, op.remove, op.items.len] == step.changes[j]
				before.delete_many(op.at, op.remove)
				before.insert(op.at, op.items)
			}
			assert before == update.rows
			if i == 0 {
				other := guest.poll(words)!
				assert other.rows[1].session == '' && other.rows[1].kill == ''
				assert !json2.encode(other).contains('Project') && !json2.encode(other).contains(kept_room)
				assert update.rows[1].label == 'Project' && update.rows[1].session == kept_room
				if _ := guest.ask(other.rows[1].id, words) {
					assert false
				}
			}
			if i == 7 {
				assert guest.poll(words)!.kind == 'replace'
			}
			assert reader.poll(words)!.kind == 'unchanged'
		} else {
			assert step.kind == 'failed' && err.msg() == step.failure, err.msg()
			if _ := reader.poll(words) {
				assert false
			} else {
				assert err.msg() == step.failure
			}
		}
		assert reader.next_read()! == step.due && f.lookups == step.lookups && f.reads == i + 1
	}
	guest.detach()
	reader.detach()
	reader.detach()
	assert h.state.attached == 0 && h.state.due == 0
	if _ := reader.poll(words) {
		assert false
	}
	println('PASS Pi admission, 15 shared polls, deadlines, visibility, patches, failures and recovery')
}

fn test_pi_machine_close() ! {
	trace := machine_trace()!
	words := terminal_messages('en', [])!
	assert trace.kills.len == 6
	for kill in trace.kills {
		mut f := kept_lab()!
		defer { os.rmdir_all(f.root) or {} }
		h := f.setup()!
		reader := h.follow(model.sha('self'))!
		f.body, f.reply = trace.passes[0].body, kill.error
		view := reader.poll(words)!
		mut via := 'device:'
		mut done := true
		if kill.key == 'absent' {
			// An unknown row cannot be addressed by a visitor. The trusted
			// machine adapter treats an already absent handle as closed.
			if _ := reader.ask(kill.key, words) {
				assert false
			}
			mut m := h.state
			done = m.close_device(kill.key) == 1
		} else {
			at := h.state.rows.map(it.entry.id).index(kill.key)
			assert at >= 0
			if h.state.rows[at].store >= 0 { via = 'host:' }
			ticket := reader.ask(view.rows[at].id, words)!.ticket
			reader.confirm(ticket) or {
				assert err.msg() == terminal_kill_refused
				done = false
			}
			if _ := reader.confirm(ticket) {
				assert false
			}
			assert h.state.stores[0].list_windows()!.len == if via == 'host:' && done {
				1
			} else {
				2
			}
		}
		assert done == kill.ok && f.closes == [kill.key] && via + f.closes[0] == kill.via
		reader.detach()
	}
	println('PASS Pi close dispatch, refusal, already absent, one-use confirmations and retained rows')
}

fn test_shared_machine_read_cost() ! {
	if os.getenv('HASHISH_KEPT_BENCH') != '1' { return }
	mut f := kept_lab()!
	defer { os.rmdir_all(f.root) or {} }
	h := f.setup()!
	words := terminal_messages('en', [])!
	reader := h.follow(model.sha('self'))!
	guest := h.follow(model.sha('guest'))!
	// Two SQLite-backed rooms, three held rows and thirteen detached rows.
	data := machine_trace()!.passes[0].body
	mut rows := model.field(model.parse_json(data)!.as_map(), 'terminals').as_array()
	for i in 1 .. 13 {
		mut row := rows[3].as_map().clone()
		row['id'] = json2.Any('detached-' + i.str())
		rows << json2.Any(row)
	}
	f.body = model.encode(json2.Any({
		'terminals': json2.Any(rows)
	}))
	mut fresh := []i64{}
	mut shared := []i64{}
	for i in 0 .. 110 {
		f.now += 5100
		mut watch := time.new_stopwatch()
		first := reader.poll(words)!
		one := watch.elapsed().microseconds()
		watch.restart()
		other := guest.poll(words)!
		two := watch.elapsed().microseconds()
		assert first.rows.len == 16 && other.rows.len == 16 && f.reads == i + 1
		if i < 10 { continue }
		assert first.kind == 'unchanged' && other.kind == 'unchanged'
		fresh << one
		shared << two
	}
	fresh.sort()
	shared.sort()
	println('machine_us samples=100 rows=16 fresh_p50=' + fresh[49].str() + ' fresh_p95=' + fresh[94].str() + ' shared_p50=' + shared[49].str() + ' shared_p95=' + shared[94].str())
	reader.detach()
	guest.detach()
}

fn test_machine_permission_changes_and_mutated_rows() ! {
	mut f := kept_lab()!
	defer { os.rmdir_all(f.root) or {} }
	h := f.setup()!
	words := terminal_messages('en', [])!
	who := model.sha('self')
	original := machine_trace()!.passes[0].body
	f.body = original
	reader := h.follow(who)!
	list := reader.poll(words)!
	id := list.rows[1].id
	ticket := reader.ask(id, words)!.ticket
	f.edit = false
	if _ := reader.confirm(ticket) {
		assert false
	}
	assert reader.poll(words)!.rows[1].kill == ''
	f.edit = true
	if _ := reader.confirm(ticket) {
		assert false
	}
	again := reader.ask(id, words)!.ticket
	f.body = original.replace('"startedAt":100', '"startedAt":101')
	if _ := reader.confirm(again) {
		assert false
	}
	assert f.closes.len == 0
	for bad in [original.replace('"terminal":"one"', '"terminal":"two"'),
		original.replace(kept_room, kept_archive)] {
		f.body = bad
		f.now += 5100
		if _ := reader.poll(words) {
			assert false
		}
	}
	f.body = original
	f.now += 5100
	f.denied = 'kept_index'
	if _ := reader.poll(words) {
		assert false
	}
	f.denied = ''
	f.now += 5100
	assert reader.poll(words)!.kind == 'replace'
	f.change = 'name'
	if _ := reader.poll(words) {
		assert false
	}
	f.use = true
	f.change = ''
	if _ := reader.poll(words) {
		assert false
	}
	f.change = 'during'
	during := h.follow(who)!
	if _ := during.poll(words) {
		assert false
	}
	assert h.state.attached == 0
	f.change = ''
	f.expires = f.now + 2
	soon := h.follow(who)!
	f.expires += 9000
	if _ := soon.poll(words) {
		assert false
	}
	assert h.state.attached == 0
	rollback := h.follow(who)!
	f.now--
	if _ := rollback.poll(words) {
		assert false
	}
	assert h.state.attached == 0
	println('PASS roles, revoked names, in-flight expiry, rollback, owner conflict and replaced row')
}

fn test_machine_lost_close_preserves_fence() ! {
	words := terminal_messages('en', [])!
	for fault in ['lost', 'bad', 'UNKNOWN'] {
		mut f := kept_lab()!
		defer { os.rmdir_all(f.root) or {} }
		h := f.setup()!
		f.body = machine_trace()!.passes[0].body
		f.reply = fault
		reader := h.follow(model.sha('self'))!
		id := reader.poll(words)!.rows[1].id
		ticket := reader.ask(id, words)!.ticket
		if _ := reader.confirm(ticket) {
			assert false
		} else {
			assert err.msg() == store_uncertain
		}
		s := f.open_store(kept_room)!
		task := 'kept-close-' + ticket
		pending := s.interrupted(task)!
		assert pending.kind == 'close' && pending.kept == 'a'
		next := reader.ask(id, words)!.ticket
		if _ := reader.confirm(next) {
			assert false
		}
		assert f.closes == ['a'] && s.list_windows()!.len == 2
		s.reconcile(task, TerminalOutcome{ token: pending.token, applied: true })!
		assert s.list_windows()!.len == 1
		reader.detach()
	}
	println('PASS ambiguous close replies retain the durable reservation across reopen')
}

fn test_machine_interrupted_open_requires_unique_proof() ! {
	mut f := kept_lab()!
	defer { os.rmdir_all(f.root) or {} }
	s := f.open_store(kept_room)!
	h := f.machine([s])!
	task := TerminalCall{ kind: 'open', task: 'once', name: 'Compile', machine: 'device', folder: '/repo' }
	receipt := s.reserve(task)!
	effect := s.interrupted(task.task)!
	tag := s.open_tag(effect)!
	assert !tag.contains(receipt.token)
	if _ := s.open_tag(TerminalEffect{ ...effect, token: rand.uuid_v4() }) {
		assert false
	}
	if _ := h.recover_open(kept_archive, task) {
		assert false
	}
	if _ := h.recover_open(kept_room, TerminalCall{ ...task, name: 'Changed' }) {
		assert false
	}
	if _ := h.recover_open(kept_room, TerminalCall{ ...task, input: 'x'.bytes() }) {
		assert false
	}
	if _ := h.recover_open(kept_room, TerminalCall{ ...task, kind: 'send' }) {
		assert false
	}
	assert f.reads == 0
	row := '{"id":"unique","startedAt":100,"exitCode":null,"tag":' + tag + '}'
	for invalid in ['', row.replace(kept_room, kept_archive), row.replace('Compile', 'Other'),
		row.replace('/repo', '/home'), row + ',' + row.replace('unique', 'duplicate')] {
		f.body = '{"terminals":[' + invalid + ']}'
		if _ := h.recover_open(kept_room, task) {
			assert false
		}
		assert s.interrupted(task.task)!.token == receipt.token
	}
	f.body = '{"terminals":[' + row + ']}'
	f.denied = 'adopt'
	if _ := h.recover_open(kept_room, task) {
		assert false
	}
	f.denied = ''
	id := h.recover_open(kept_room, task)!
	assert id == effect.window.terminal && s.restore_window(id)!.kept == 'unique'
	if _ := s.open_tag(effect) {
		assert false
	}
	if _ := h.recover_open(kept_room, task) {
		assert false
	}
	assert s.reserve(task)!.done
	with_input := TerminalCall{ ...task, task: 'input', input: 'x'.bytes() }
	s.reserve(with_input)!
	if _ := h.recover_open(kept_room, with_input) {
		assert false
	}
	if _ := h.recover_open(kept_room, TerminalCall{ ...task, task: 'input' }) {
		assert false
	}
	assert s.interrupted('input')!.kind == 'open'
	println('PASS adopt only an exact, unique interrupted open without initial input')
}

const kept_program_id = '44444444-4444-4444-8444-444444444444'

fn (mut f KeptLab) program() !TerminalProgram {
	return program_with_clock(TerminalMachine{
		product:   'catalog'
		room:      kept_room
		terminal:  kept_program_id
		authorize: fn (_ TerminalTarget) TerminalGrant {
			return TerminalGrant{true, true, 9007199254740991}
		}
		apply:     fn [mut f] (step TerminalStep) ![]u8 {
			if step.kind == 'reset' { f.resets++ }
			if step.kind == 'bytes' { return step.bytes.clone() }
			return []u8{}
		}
		snapshot:  fn () ![]u8 { return []u8{} }
		write:     fn [mut f] (data []u8) ! { f.writes << data.bytestr() }
		resize:    fn (_ int, _ int) ! {}
		finish:    fn (_ bool) {}
	}, fn [mut f] () i64 { return f.now })!
}

fn attach_request(stream KeptReplay, from i64) !i64 {
	req := stream.request()!
	id := i64(binary.big_endian_u32_at(req, 5))
	packet := kept_packet(req, id)!
	assert model.str_field(packet.body, 'op') == 'ptyAttach'
	assert model.str_field(packet.body, 'scope') == 'pi.terminals.kept:' + kept_workspace
	assert model.str_field(packet.body, 'id') == 'box'
	assert kept_int(packet.body, 'from', 0, 9007199254740991)! == from
	return id
}

fn attach_event(id i64, start int, end int, skip int) ![]u8 {
	return kept_encode(4, id, {
		'kind':    json2.Any('attached')
		'from':    json2.Any(start)
		'end':     json2.Any(end)
		'skipped': json2.Any(skip)
		'cols':    json2.Any(80)
		'rows':    json2.Any(24)
	}, [])!
}

fn test_machine_reconnect_and_retain_output() ! {
	mut f := kept_lab()!
	defer { os.rmdir_all(f.root) or {} }
	s := f.open_store(kept_room)!
	s.register_window(kept_program_id, 'device', '/repo', 'Compile', 'box')!
	h := f.machine([s])!
	p := f.program()!
	defer { p.release() }
	if _ := h.recovery(kept_archive, kept_program_id, p) {
		assert false
	}
	stream := h.recovery(kept_room, kept_program_id, p)!
	other := h.recovery(kept_room, kept_program_id, p)!
	for delay in [1000, 2000, 4000, 8000, 16000, 30000, 30000] {
		attach_request(stream, 0)!
		if _ := other.request() {
			assert false
		}
		assert stream.lost()! == delay
		assert stream.retry_at() == f.now + delay
		if _ := stream.request() {
			assert false
		}
		f.now = stream.retry_at()
	}
	id := attach_request(stream, 0)!
	if _ := stream.accept(attach_event(id - 1, 0, 4, 0)!) {
		assert false
	}
	if _ := stream.accept(attach_event(id, 1, 4, 0)!) {
		assert false
	}
	assert stream.accept(attach_event(id, 0, 4, 0)!)! == 'attached'
	if _ := stream.accept(kept_encode(2, id, {
		'exitCode': json2.Any(7)
	}, [])!) {
		assert false
	}
	data := kept_encode(4, id, {
		'kind':   json2.Any('output')
		'offset': json2.Any(0)
	}, 'abcdEF'.bytes())!
	assert stream.accept(data)! == 'output'
	assert stream.accept(data)! == 'output'
	assert p.next_offset() == 6 && f.writes == ['EF']
	assert stream.lost()! == 1000
	f.now += 1000
	next := attach_request(stream, 6)!
	assert stream.accept(attach_event(next, 9, 10, 3)!)! == 'attached'
	assert f.resets == 2
	assert stream.accept(kept_encode(4, next, {
		'kind':   json2.Any('output')
		'offset': json2.Any(9)
	}, 'X'.bytes())!)! == 'output'
	assert p.next_offset() == 10 && f.writes == ['EF']
	cancel := kept_packet(stream.stop()!, next)!
	assert cancel.kind == 5 && cancel.payload.len == 0 && !p.state.attached
	assert stream.stop()!.len == 0
	last := attach_request(other, 10)!
	assert other.accept(kept_encode(3, last, {
		'code': json2.Any('EIO')
	}, [])!)! == 'retry'
	f.now = other.retry_at()
	reset := attach_request(other, 10)!
	assert other.accept(kept_encode(3, reset, {
		'code': json2.Any('ECONNRESET')
	}, [])!)! == 'retry'
	assert !p.state.ended
	f.now = other.retry_at()
	missing := attach_request(other, 10)!
	assert other.accept(kept_encode(3, missing, {
		'code': json2.Any('ENOENT')
	}, [])!)! == 'missing'
	assert p.state.ended && !p.state.known
	assert s.restore_window(kept_program_id)!.window.ended == f.now
	println('PASS reconnect, 30 s ceiling, cancellation, missed bytes, deduplication and silent replay')
}

fn test_machine_stale_reply_cannot_end_replacement() ! {
	mut f := kept_lab()!
	defer { os.rmdir_all(f.root) or {} }
	s := f.open_store(kept_room)!
	s.register_window(kept_program_id, 'device', '/repo', 'Compile', 'box')!
	h := f.machine([s])!
	p := f.program()!
	defer { p.release() }
	stale := h.recovery(kept_room, kept_program_id, p)!
	id := attach_request(stale, 0)!
	newer := p.connect(0, 0, 80, 24)!
	if _ := stale.accept(kept_encode(3, id, {
		'code': json2.Any('ENOENT')
	}, [])!) {
		assert false
	}
	assert s.restore_window(kept_program_id)!.window.ended < 0 && !p.state.ended
	newer.detach()!
	revoked := h.recovery(kept_room, kept_program_id, p)!
	next := attach_request(revoked, 0)!
	f.worker++
	if _ := revoked.accept(attach_event(next, 0, 0, 0)!) {
		assert false
	}
	assert !p.state.attached
	final := h.recovery(kept_room, kept_program_id, p)!
	last := attach_request(final, 0)!
	s.record_end(kept_program_id, 15)!
	assert final.accept(kept_encode(3, last, {
		'code': json2.Any('ENOENT')
	}, [])!)! == 'missing'
	assert p.state.ended && p.state.known && p.state.exit_code == 15
	println('PASS late missing event, worker revocation and first durable exit status')
}
