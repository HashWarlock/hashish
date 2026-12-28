module main

// A fixed billing program in a separate process. The only commands are
// status and close. No remote command, path or credential is accepted.
import encoding.base64
import encoding.binary
import hashish
import json2
import os
import time

const room = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const terminal = '5711508b-ea4b-4cee-a639-36ac79701307'
const principal = 'sha256:' + '1'.repeat(64)
const banner = 'Billing  |  Terminal connected\r\n'
const review = 'Billing  |  Review complete\r\n'
const resized = 'Billing  |  Resized to 112 x 34\r\n'

fn allowed(user string, product string, id string, kind string, target string) i64 {
	if user == principal && product == 'billing' && id == room && kind == 'terminal' && target == terminal {
		return time.now().unix_milli() + 60000
	}
	return 0
}

// The private pipe carries one base64-encoded Chord frame per line.
fn reply(header string, body []u8) {
	mut frame := []u8{len: 8}
	binary.big_endian_put_u32(mut frame, u32(header.len + body.len + 4))
	binary.big_endian_put_u32_at(mut frame, u32(header.len), 4)
	frame << header.bytes()
	frame << body
	println(base64.encode(frame))
	flush_stdout()
}

fn packet(kind string, width int, height int) ![]u8 {
	line := os.get_raw_line().trim_space()
	if line.len > 1024 { return error('Frame too long') }
	data := base64.decode(line)
	if data.len < 8 || binary.big_endian_u32(data) != u32(data.len - 4) {
		return error('Invalid frame')
	}
	n := binary.big_endian_u32_at(data, 4)
	if n > u32(data.len - 8) { return error('Invalid header') }
	end := 8 + int(n)
	h := json2.decode[json2.Any](data[8..end].bytestr(), strict: true)!.as_map()
	if h['kind']!.str() != kind { return error('Unexpected command') }
	if kind == 'resize' && (h['columns']!.int() != width || h['rows']!.int() != height) {
		return error('Unexpected dimensions')
	}
	return data[end..].clone()
}

struct Machine {
mut:
	screen  []u8
	command string
	width   int
	height  int
}

fn serve() ! {
	mut m := &Machine{}
	program := hashish.new_vroom_terminal(hashish.VroomTerminalMachine{
		product:   'billing'
		room:      room
		terminal:  terminal
		authorize: fn (t hashish.VroomTerminalTarget) hashish.VroomTerminalGrant {
			expiry := allowed(t.principal, t.product, t.room, 'terminal', t.terminal)
			return hashish.VroomTerminalGrant{ read: expiry > 0, use: expiry > 0, expires: expiry }
		}
		apply:     fn [mut m] (s hashish.VroomTerminalStep) ![]u8 {
			if s.kind == 'reset' { m.screen.clear() }
			if s.kind == 'bytes' { m.screen << s.bytes }
			return []u8{}
		}
		snapshot:  fn [mut m] () ![]u8 { return m.screen.clone() }
		write:     fn [mut m] (data []u8) ! { m.command = data.bytestr() }
		resize:    fn [mut m] (w int, h int) ! { m.width, m.height = w, h }
		finish:    fn [mut m] (_ bool) { m.screen.clear() }
	})!
	defer { program.release() }
	first := program.connect(0, 0, 80, 24)!
	viewer := program.watch(principal)!
	drive := viewer.poll()!.events.last().drive
	packet('resize', 100, 28)!
	if !viewer.resize(drive, 100, 28)! || m.width != 100 || m.height != 28 {
		return error('Initial size rejected')
	}
	reply('{"kind":"write"}', banner.bytes())
	if !viewer.input(packet('input', 0, 0)!)! || m.command != 'status\r' {
		return error('Expected status')
	}
	viewer.disconnect()
	// The job finishes while the viewer is away. The machine then
	// reconnects and retransmits its last block.
	first.output(0, review.bytes())!
	first.detach()!
	cursor := program.next_offset()
	second := program.connect(cursor, cursor, 100, 28)!
	if second.output(0, review.bytes())! != 0 { return error('Repeated output') }
	back := program.watch(principal)!
	batch := back.poll()!
	snapshot := batch.events.first()
	if snapshot.kind != 'snapshot' || snapshot.data != back.history(0)!.data {
		return error('History mismatch')
	}
	reply('{"kind":"write"}', snapshot.data)
	back.acknowledge(snapshot.data.len)!
	packet('resize', 112, 34)!
	if !back.resize(batch.events.last().drive, 112, 34)! || m.width != 112 || m.height != 34 {
		return error('Resize rejected')
	}
	reply('{"kind":"write"}', resized.bytes())
	if !back.input(packet('input', 0, 0)!)! || m.command != 'close\r' {
		return error('Expected close')
	}
	second.end(0)!
	end := back.poll()!
	if end.code != 4000 || !end.events.last().known { return error('Missing exit') }
	reply('{"kind":"exit","code":${end.events.last().exit_code}}', [])
}

struct Link {
mut:
	child  &os.Process
	output string
	raw    bool
	closed bool
}

fn (mut link Link) read(client hashish.VroomTerminalClient) ! {
	timer := time.new_stopwatch()
	mut line := ''
	for timer.elapsed() < 10 * time.second {
		line += link.child.stdout_read()
		if line.len > 2048 { return error('Oversized response') }
		if line.ends_with('\n') {
			client.receive(base64.decode(line.trim_space()))!
			return
		}
		client.tick()!
		time.sleep(time.millisecond)
	}
	return error('Program timed out')
}

fn keyboard() !string {
	print('Type status and press Enter\r\n')
	flush_stdout()
	mut stream := os.stdin()
	mut buf := []u8{len: 1}
	mut data := []u8{}
	for data.len <= 6 {
		if stream.read(mut buf)! != 1 || buf[0] == 3 { return error('Cancelled') }
		if buf[0] in [u8(10), 13] && data.bytestr() == 'status' { return 'status\r' }
		data << buf[0]
	}
	return error('Expected status')
}

fn main() {
	run_demo() or {
		eprintln(err)
		exit(1)
	}
}

fn run_demo() ! {
	if '--fixture' in os.args {
		serve()!
		return
	}
	console := '--console' in os.args
	control := hashish.vroom_console_control()
	mut link := &Link{ child: os.new_process(os.executable()) }
	link.child.set_args(['--fixture'])
	link.child.set_redirect_stdio()
	defer {
		if link.child.is_alive() { link.child.signal_kill() }
		if link.child.status != .not_started { link.child.wait() }
		link.child.close()
	}
	client := hashish.launch_vroom_client(hashish.VroomClientHost{
		terminal:   terminal
		actions:    hashish.VroomActionHost{
			principal: principal
			product:   'billing'
			room:      room
			authorize: allowed
			post:      fn [mut link] (data []u8) ! {
				link.child.stdin_write(base64.encode(data) + '\n')
			}
			display:   fn [mut link, console] (text string) ! {
				link.output += text
				if console {
					print(text)
					flush_stdout()
				}
			}
			clipboard: fn (_ string) ! { return error('No clipboard') }
			opener:    fn (_ string) ! { return error('No opener') }
		}
		connect:    fn [mut link] () ! { link.child.run() }
		disconnect: fn [mut link] () { link.closed = true }
		raw:        fn [control, console, mut link] (active bool) ! {
			if console { control(active)! }
			link.raw = active
		}
	}, 100, 28)!
	defer { client.stop() }
	link.read(client)!
	command := if console { keyboard()! } else { 'status\r' }
	client.input(command)!
	link.read(client)!
	client.resize(112, 34)!
	link.read(client)!
	client.input('close\r')!
	link.read(client)!
	code := client.exited() or { return error('Missing exit') }
	if code != 0 || !link.closed || link.raw || !link.output.starts_with(banner + review + resized)
		|| !link.output.ends_with('\x1b[?1049l\x1b[0m') {
		return error('Unexpected session state')
	}
	link.child.wait()
	if link.child.code != 0 { return error('Program failed') }
	if !console { print((banner + review + resized).replace('\r', '')) }
	println('Billing  |  Terminal restored')
}
