module roomterminal

import encoding.binary
import hashish.internal.chord
import hashish.internal.model { encode }
import time
import json2
import os
import rand

struct ActionFixture {
	revision string
	cases    []ActionCase
}

struct ActionCase {
	id      i64
	kind    string
	input   string
	answer  string
	asked   bool
	changed bool
	effects []string
	wire    string
}

const approval_room = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const approval_principal = 'sha256:' + '1'.repeat(64)

struct DisplayTest {
mut:
	clock   i64 = 1
	now     i64 = 1000
	expiry  i64 = 5000
	grants  []string
	display []string
	events  []string
	frames  []string
	fail    string
}

fn new_action_dir() !string {
	path := os.join_path(os.temp_dir(), 'vroom-approve-' + rand.uuid_v4())
	os.mkdir(path, mode: 0o700)!
	return os.real_path(path)
}

fn action_host(root string, mut p DisplayTest) ActionHost {
	return ActionHost{
		principal: approval_principal
		product:   'billing'
		room:      approval_room
		root:      root
		authorize: fn [mut p] (who string, product string, room string, kind string, value string) i64 {
			assert who == approval_principal && product == 'billing' && room == approval_room
			p.grants << kind + ' ' + value
			return p.expiry
		}
		display:   fn [mut p] (value string) ! {
			p.display << value
			if p.fail == 'display' { return error('Private display error') }
			if p.fail == 'slow' { p.clock += 350 }
		}
		post:      fn [mut p] (frame []u8) ! {
			if p.fail == 'post' { return error('Private write error') }
			if frame == chord.launcher_frame(kind: 'resize', columns: 80, rows: 24)! { return }
			p.frames << frame.hex()
		}
		clipboard: fn [mut p] (value string) ! {
			p.events << value
			if p.fail == 'clipboard' { return error('Private adapter error') }
			if p.fail == 'revoked' { p.expiry = 0 }
		}
		opener:    fn [mut p] (url string) ! {
			p.events << url
			if p.fail == 'opener' { return error('Private adapter error') }
			if p.fail == 'late' { p.now = p.expiry }
		}
	}
}

fn create_actions(host ActionHost, mut p DisplayTest) !Actions {
	return actions_with_clock(host, fn [mut p] () i64 { return p.now },
		fn [mut p] () i64 { return p.clock })!
}

fn test_actions_replay_pinned_launcher_with_local_files() ! {
	f := json2.decode[ActionFixture]($embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-tui-action.json').to_string(),
		strict: true
	)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.cases.len == 27
	root := new_action_dir()!
	defer { os.rmdir_all(root) or {} }
	mut exact := 0
	mut refused := 0
	for c in f.cases {
		mut p := &DisplayTest{}
		s := create_actions(action_host(root, mut p), mut p)!
		path := os.join_path(root, c.input)
		if c.kind == 'attach' {
			os.write_file_array(path, if c.input == 'empty.bin' {
				[]u8{}
			} else {
				[u8(0), 1, 255, 97, 0]
			})!
		}
		req := match c.kind {
			'copy' { chord.BridgeRequest{ kind: 'copy', text: c.input } }
			'open' { chord.BridgeRequest{ kind: 'open', url: c.input } }
			else { chord.BridgeRequest{ kind: 'attach', path: path } }
		}
		frame := chord.sandbox_frame(kind: 'request', id: c.id, request: req)!
		view := s.receive(frame)!
		assert (view.status == 'asking') == c.asked, c.id.str()
		if c.asked {
			assert p.frames.len == 0 && p.events.len == 0
			p.clock += 299
			assert s.key(view.ticket, 'y')!.status == 'asking'
			assert p.frames.len == 0 && p.events.len == 0
			p.clock++
			reply := s.key(view.ticket, c.answer)!
			if c.changed {
				os.rename(path, path + '.old')!
				os.write_file_array(path, [u8(0), 1, 255, 97, 0])!
			}
			if reply.status == 'ready' {
				assert reply.ticket == view.ticket && p.events.len == 0
				assert s.dispatch(reply.ticket)!.status == 'idle'
			}
		}
		assert p.events == c.effects, c.id.str()
		assert p.frames.len == 1
		if c.wire == '' {
			assert p.frames[0] == action_refusal(c.id)!
			refused++
		} else {
			assert p.frames[0] == c.wire, c.id.str()
			exact++
		}
		s.close()
	}
	assert refused == 8 && exact == 19
}

fn action_refusal(id i64) !string {
	return chord.launcher_frame(kind: 'refused', id: id, message: action_denied)!.hex()
}

fn test_actions_bind_current_scope_guard_and_original_ticket() ! {
	mut p := &DisplayTest{ fail: 'slow' }
	h := action_host('', mut p)
	s := create_actions(h, mut p)!
	defer { s.close() }
	other := create_actions(h, mut p)!
	t := other.request(1, 'copy', 'text')!
	other.close()
	ask := s.request(1, 'open', 'https://billing.example')!
	assert t.ticket != ask.ticket
	assert p.grants.last() == 'open https://billing.example/'
	if _ := s.key(t.ticket, 'y') {
		assert false
	}
	if _ := s.dispatch(ask.ticket) {
		assert false
	}
	assert s.key(ask.ticket, 'y')!.status == 'asking'
	assert s.request(2, 'copy', 'other')!.ticket == ask.ticket
	assert p.frames == [action_refusal(2)!]
	assert s.request(1, 'copy', 'replace')!.ticket == ask.ticket
	p.clock += 300
	assert s.key(ask.ticket, 'Y')!.status == 'ready'
	assert p.events.len == 0
	if _ := s.key(ask.ticket, 'y') {
		assert false
	}
	if _ := s.dispatch(t.ticket) {
		assert false
	}
	assert s.dispatch(ask.ticket)!.status == 'idle'
	if _ := s.dispatch(ask.ticket) {
		assert false
	}
	assert p.events == ['https://billing.example/']
	assert s.request(1, 'copy', 'repeat')!.status == 'idle'
	assert s.request(2, 'copy', 'repeat')!.status == 'idle'
	assert s.request(3, 'copy', 'new')!.status == 'asking'
	assert p.frames.len == 2
}

fn test_actions_refuse_hidden_values_untrusted_frames_and_stale_grants() ! {
	mut p := &DisplayTest{}
	s := create_actions(action_host('', mut p), mut p)!
	for i, text in ['x\ty', 'x\u200dy', 'x\u2028y', 'a'.repeat(385), '1\n2\n3\n4\n5\n6', ''] {
		assert s.request(i + 1, 'copy', text)!.status == 'idle'
	}
	for i, url in ['https://example.org/%', 'https://example.org/%0G', 'https://example.org/%2e./x',
		'https://127.0.0.1/', 'https://example.org\\other', 'http://bad name'] {
		assert s.request(i + 7, 'open', url)!.status == 'idle'
	}
	assert p.display.len == 0 && p.events.len == 0 && p.grants.len == 0 && p.frames.len == 12
	p.expiry = p.now
	assert s.request(13, 'copy', 'private')!.status == 'idle'
	assert p.frames.last() == action_refusal(13)! && p.display.len == 0
	p.expiry = 10000
	t := s.request(14, 'copy', 'next')!
	p.clock += 300
	packet := chord.launcher_frame(kind: 'input', data: 'y')!
	if _ := s.receive(packet) {
		assert false
	}
	if _ := s.key(t.ticket, 'y') {
		assert false
	}
	assert p.events.len == 0 && p.frames.len == 13
	for invalid in [[u8(0)], chord.sandbox_frame(kind: 'exit', code: 0)!,
		chord.sandbox_frame(kind: 'write', data: 'first')!.repeat(2)] {
		before := p.display.len
		other := create_actions(action_host('', mut p), mut p)!
		if _ := other.receive(invalid) {
			assert false
		}
		assert p.display.len == before + 1 && !p.display.last().contains('first')
	}
}

fn test_actions_never_extend_a_grant_or_publish_after_revocation() ! {
	for mode in ['expired', 'cut', 'changed', 'revoked', 'late', 'clipboard', 'opener', 'backward'] {
		mut p := &DisplayTest{ fail: mode }
		s := create_actions(action_host('', mut p), mut p)!
		browser := mode in ['late', 'opener']
		t := if browser {
			s.request(1, 'open', 'https://billing.example')!
		} else {
			s.request(1, 'copy', 'review')!
		}
		p.clock += 300
		if mode == 'cut' { p.expiry = 0 }
		if mode == 'changed' { p.expiry = 1200 }
		state := s.key(t.ticket, 'y')!
		if mode != 'cut' {
			assert state.status == 'ready'
			if mode == 'expired' {
				p.now = 5000
				p.expiry = 6000
			}
			if mode == 'backward' { p.now = 999 }
			if mode == 'changed' {
				p.now = 1200
				p.expiry = 9000
			}
			assert s.dispatch(t.ticket)!.status == 'idle'
		}
		assert p.events.len == if mode in ['revoked', 'late', 'clipboard', 'opener'] {
			1
		} else {
			0
		}
		assert p.frames == [action_refusal(1)!]
		if _ := s.dispatch(t.ticket) {
			assert false
		}
		s.close()
	}
}

fn test_actions_require_exact_regular_files_before_delivery() ! {
	root := new_action_dir()!
	defer { os.rmdir_all(root) or {} }
	folder := os.join_path(root, 'files')
	os.mkdir(folder)!
	path := os.join_path(folder, 'review.txt')
	mut p := &DisplayTest{}
	s := create_actions(action_host(root, mut p), mut p)!
	defer { s.close() }
	// A decline is indistinguishable for a missing file. No existence
	// check occurs when the question is drawn.
	t := s.request(1, 'attach', path)!
	assert t.status == 'asking'
	p.clock += 300
	assert s.key(t.ticket, 'n')!.status == 'idle'
	assert p.frames == [chord.launcher_frame(kind: 'reply', id: 1, value: json2.null)!.hex()]
	for i, mode in ['missing', 'edit', 'replace', 'remove', 'link', 'grow', 'revoke', 'directory',
		'oversize'] {
		id := i + 2
		if mode != 'missing' { os.write_file(path, 'hold')! }
		if mode == 'oversize' {
			os.write_file_array(path, []u8{len: chord.max_terminal_attachment + 1})!
		}
		req := s.request(id, 'attach', if mode == 'directory' { folder } else { path })!
		p.clock += 300
		selected := s.key(req.ticket, 'y')!
		if mode in ['missing', 'directory', 'oversize'] {
			assert selected.status == 'idle'
		} else {
			assert selected.status == 'ready'
			match mode {
				'edit' { os.write_file(path, 'ship')! }
				'replace' {
					os.rename(path, path + '.original')!
					os.write_file(path, 'hold')!
				}
				'remove' { os.rm(path)! }
				'link' { os.link(path, path + '.link')! }
				'grow' { os.write_file(path, 'larger')! }
				'revoke' { p.expiry = 0 }
				else {
					assert false
				}
			}
			s.dispatch(req.ticket)!
			if mode == 'link' { os.rm(path + '.link')! }
			p.expiry = 5000
		}
		assert p.frames.len == id && p.frames.last() == action_refusal(id)!
		assert s.runner.pending.selection.digest.len == 0
	}
	before := p.grants.len
	for i, value in [root + '-other' + os.path_separator + 'x',
		root + os.path_separator + '..' + os.path_separator + 'other', 'relative', '~/item',
		root + os.path_separator + 'two  spaces'] {
		assert s.request(i + 11, 'attach', value)!.status == 'idle'
	}
	assert p.grants.len == before
	$if !windows {
		os.symlink(path, os.join_path(root, 'alias'))!
		os.symlink(folder, os.join_path(root, 'redirect'))!
		for i, untrusted in [os.join_path(root, 'alias'), os.join_path(root, 'redirect', 'review.txt')] {
			link := s.request(i + 16, 'attach', untrusted)!
			p.clock += 300
			assert s.key(link.ticket, 'y')!.status == 'idle'
			assert p.frames.last() == action_refusal(i + 16)!
		}
	}
}

fn test_actions_inclusive_file_limit_and_windows_spellings() ! {
	for value in [r'\\server\share\a', r'C:\file:other', r'C:\folder\CON.txt', r'C:\AUX .txt',
		r'c:\com¹.log', r'C:\folder.\a', r'C:\x\*', r'C:\..\a'] {
		if _ := chord.consent_target(chord.BridgeRequest{ kind: 'attach', path: value }, 80, true) {
			assert false, value
		}
	}
	assert chord.consent_target(chord.BridgeRequest{ kind: 'attach', path: r'C:\notes\release.txt' }, 80, true)! == r'C:\notes\release.txt'
	root := new_action_dir()!
	defer { os.rmdir_all(root) or {} }
	file := os.join_path(root, 'max.bin')
	mut bytes := []u8{len: chord.max_terminal_attachment}
	bytes[0] = 173
	bytes[bytes.len - 1] = 238
	os.write_file_array(file, bytes)!
	mut p := &DisplayTest{}
	base := action_host(root, mut p)
	results := chan int{cap: 3}
	h := ActionHost{
		...base
		post: fn [results] (packet []u8) ! {
			n := int(binary.big_endian_u32_at(packet, 4))
			if packet.len > 8 + n {
				assert packet[8 + n] == 173 && packet.last() == 238
				assert packet[9 + n..packet.len - 1].all(it == 0)
				results <- packet.len - 8 - n
			}
		}
	}
	s := create_actions(h, mut p)!
	defer { s.close() }
	t := s.request(1, 'attach', file)!
	p.clock += 300
	assert s.key(t.ticket, 'y')!.status == 'ready'
	assert results.len == 0
	assert s.dispatch(t.ticket)!.status == 'idle'
	assert results.len == 1
	n := <-results
	assert n == chord.max_terminal_attachment
}

fn test_actions_filter_output_hold_frames_and_reset_the_guard() ! {
	mut p := &DisplayTest{}
	s := create_actions(action_host('', mut p), mut p)!
	ask := s.request(1, 'copy', 'ready')!
	queued := chord.sandbox_frame(kind: 'write', data: 'before\x1b]52;c;SGk=\x07after')!
	s.receive(queued)!
	assert p.display.len == 1 && p.display[0].contains('Copy these')
	p.clock += 400
	assert s.resize(80, 24)!.status == 'asking'
	assert s.key(ask.ticket, 'y')!.status == 'asking'
	p.clock += 300
	assert s.key(ask.ticket, 'y')!.status == 'ready'
	assert p.display.len == 3
	s.dispatch(ask.ticket)!
	assert !p.display.join('').contains('SGk=')
	assert p.display.last().contains('after')
	assert p.events == ['ready']
	b := s.request(2, 'copy', 'never')!
	p.clock += 100
	stopped := s.key(b.ticket, '\x03')!
	assert stopped.code == 130 && stopped.status == 'closed'
	if _ := s.dispatch(b.ticket) {
		assert false
	}
	assert p.events == ['ready']
}

fn test_actions_close_from_callback_and_suppress_failed_writes() ! {
	for fail in ['display', 'post', 'close'] {
		mut p := &DisplayTest{ fail: fail }
		base := action_host('', mut p)
		handles := chan Actions{cap: 1}
		h := ActionHost{
			...base
			clipboard: fn [handles, fail] (_ string) ! {
				if fail == 'close' {
					s := <-handles
					if _ := s.request(2, 'copy', 'nested') {
						assert false
					}
					s.close()
				}
			}
		}
		s := create_actions(h, mut p)!
		handles <- s
		if fail == 'display' {
			if _ := s.request(1, 'copy', 'once') {
				assert false
			} else {
				assert err.msg() == action_denied
			}
		} else {
			t := s.request(1, 'copy', 'once')!
			p.clock += 300
			s.key(t.ticket, 'y')!
			if _ := s.dispatch(t.ticket) {
				assert false
			} else {
				assert err.msg() == action_denied
			}
		}
		if _ := s.request(3, 'copy', 'closed') {
			assert false
		}
		assert p.frames.len == 0
		s.close()
	}
}

fn test_measure_terminal_actions() ! {
	if os.getenv('HASHISH_TUI_ACTION_BENCH') != '1' { return }
	root := new_action_dir()!
	defer { os.rmdir_all(root) or {} }
	file := os.join_path(root, 'review.bin')
	os.write_file_array(file, []u8{len: 4096, init: u8(42)})!
	mut p := &DisplayTest{}
	mut totals := &ActionCounters{}
	base := action_host(root, mut p)
	host := ActionHost{
		...base
		post: fn [mut totals] (packet []u8) ! {
			n := int(binary.big_endian_u32_at(packet, 4))
			if packet.len == 8 + n {
				totals.headers++
			} else {
				assert packet.len == 8 + n + 4096 && packet.last() == 42
				totals.files++
			}
		}
	}
	mut report := map[string]json2.Any{}
	for mode, kind in ['copy', 'open', 'attach'] {
		s := create_actions(host, mut p)!
		mut ns := []i64{cap: 100}
		for i in 0 .. 110 {
			req := match kind {
				'copy' { chord.BridgeRequest{ kind: kind, text: 'Billing is ready for review.' } }
				'open' { chord.BridgeRequest{ kind: kind, url: 'https://billing.example/review' } }
				else { chord.BridgeRequest{ kind: kind, path: file } }
			}
			frame := chord.sandbox_frame(kind: 'request', id: i + 1, request: req)!
			watch := time.new_stopwatch()
			q := s.receive(frame)!
			p.clock += 300
			a := s.key(q.ticket, 'y')!
			done := s.dispatch(a.ticket)!
			elapsed := watch.elapsed().nanoseconds()
			assert done.status == 'idle'
			if i >= 10 { ns << elapsed }
		}
		s.close()
		assert p.events.len == if mode == 0 { 110 } else { 220 }
		mut sorted := ns.clone()
		sorted.sort()
		report[kind] = {
			'samples': json2.Any(ns.len)
			'warmup':  10
			'ns':      json2.Any(ns.map(json2.Any(it)))
			'p50Ns':   sorted[49]
			'p95Ns':   sorted[94]
			'p99Ns':   sorted[98]
		}
	}
	assert totals.headers == 550 && totals.files == 110
	println(encode(report))
}

struct ActionCounters {
mut:
	headers int
	files   int
}
