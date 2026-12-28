module main

// A signed-in owner shares one billing room with a reviewer. The private
// test adapters copy frames in memory. They never dial an external host.
import hashish
import time

const room = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const origin = 'https://fixture.invalid'
const owner = 'sha256:' + '1'.repeat(64)
const reader = 'sha256:' + '2'.repeat(64)

struct Demo {
mut:
	allowed bool = true
	roster  []string
	wire    string
	closed  int
}

fn (d &Demo) permit(user string, product string, id string, action string) i64 {
	if product != 'billing' || id != room { return 0 }
	if (user == owner && action == 'manage') || (user == reader && action == 'read' && d.allowed) {
		return time.now().unix_milli() + 60000
	}
	return 0
}

fn (mut d Demo) deliver(channel hashish.VroomRelayChannel, to_relay bool, frame string) !string {
	if channel.forward(to_relay, frame.bytes(), false)! { return error('Unexpected pause') }
	channel.completed(to_relay, frame.len)!
	return d.wire
}

fn main() {
	run_demo() or {
		eprintln(err)
		exit(1)
	}
}

fn run_demo() ! {
	mut d := &Demo{}
	relay := hashish.new_vroom_relay(hashish.VroomRelayAdapter{
		owner:        owner
		account:      'owner'
		organization: 'demo'
		product:      'billing'
		room:         room
		origin:       origin
		current:      fn () string { return owner }
		locked:       fn () bool { return false }
		authorize:    fn [mut d] (u string, p string, r string, a string) i64 {
			return d.permit(u, p, r, a)
		}
		connect:      fn (protocol string, bridge string, _ string, tickets bool, _ bool) ! {
			if protocol != 'pi-server.host.v6' || bridge != 'pi-host' || !tickets {
				return error('Unexpected protocol')
			}
		}
		report:       fn [mut d] (users []string, _ []string) ! { d.roster = users.clone() }
		disconnect:   fn [mut d] () { d.wire = '' }
		attach:       fn (_ string, user string) !int {
			return if user == reader { 101 } else { 403 }
		}
		pair:         fn (_ string, protocol string, ticket string) !int {
			return if protocol == 'pi-server.channel.v1' && ticket == 'example' { 101 } else { 401 }
		}
		send:         fn [mut d] (_ string, _ bool, bytes []u8, binary bool) ! {
			if binary { return error('Expected bridge text') }
			d.wire = bytes.bytestr()
		}
		closed:       fn [mut d] (_ string, code int) {
			d.closed = code
			d.wire = ''
		}
	})!
	defer { relay.sign_out() }
	if relay.status() != 'off' { return error('Expected private room') }
	println('Billing  |  Remote access off')
	link := relay.enable([hashish.VroomRelayIdentity{ kind: 'user', subject: 'reviewer', principal: reader }])!
	if d.roster != ['reviewer'] { return error('Unexpected sharing list') }
	channel := link.open('{"version":2,"type":"connection_open","connection_id":"5711508b-ea4b-4cee-a639-36ac79701307","kind":"ws","channel_ticket":"example","public_origin":"https://fixture.invalid","principal":{"kind":"user","id":"reviewer","organization_id":"demo"},"request":{"method":"GET","path":"/chord","headers":[["Origin","https://fixture.invalid"]]}}')!
	binding := hashish.VroomBridgeBinding{
		principal: reader
		product:   'billing'
		room:      room
		origin:    origin
		authorize: fn [mut d] (u string, p string, r string, o string) i64 {
			if o != origin { return 0 }
			return d.permit(u, p, r, 'read')
		}
	}
	host := hashish.new_vroom_host_bridge(binding, '/billing')!
	page := hashish.new_vroom_page_bridge(binding)!
	defer {
		host.close()
		page.close()
	}
	host.observe(hashish.VroomWindowEvent{ kind: 'connected' })!
	host.observe(hashish.VroomWindowEvent{ kind: 'committed', document: true, settled: true })!
	host.observe(hashish.VroomWindowEvent{ kind: 'navigationEnded', settled: true })!
	host.observe(hashish.VroomWindowEvent{ kind: 'checked', result: 'valid', measured: true })!
	hello := host.receive(origin, true, d.deliver(channel, false, page.arrive('system')!)!)!
	if !hello.covered { return error('Premature display') }
	page.receive(origin, true, d.deliver(channel, true, hello.frames.first())!)!
	if page.frame(true)! != '' { return error('Expected another frame') }
	shown := host.receive(origin, true, d.deliver(channel, false, page.frame(true)!)!)!
	if shown.covered || shown.view.state != 'shown' { return error('Missing display') }
	println('Billing  |  Reviewer connected')
	move := page.receive(origin, true, d.deliver(channel, true, host.navigate('/billing/release', 'push')!)!)!
	report := page.route(move.route, 'Release review', move.entry)!
	seen := host.receive(origin, true, d.deliver(channel, false, report)!)!
	recovered := host.observe(hashish.VroomWindowEvent{ kind: 'browserGone' })!
	if seen.route != '/billing/release' || recovered.effects.last().route != seen.route {
		return error('Lost route')
	}
	page.close()
	replacement := hashish.new_vroom_page_bridge(binding)!
	defer { replacement.close() }
	hello_again := host.receive(origin, true, d.deliver(channel, false, replacement.arrive('system')!)!)!
	if !hello_again.covered { return error('Lost handshake') }
	replacement.receive(origin, true, d.deliver(channel, true, hello_again.frames.first())!)!
	replacement.frame(true)!
	resumed := host.receive(origin, true, d.deliver(channel, false, replacement.frame(true)!)!)!
	if resumed.covered || resumed.view.state != 'shown' {
		return error('Failed to restore display')
	}
	restored := replacement.route(recovered.effects.last().route, 'Release review', 'replace')!
	if host.receive(origin, true, d.deliver(channel, false, restored)!)!.route != seen.route {
		return error('Changed route')
	}
	println('Billing  |  Release view restored')
	d.allowed = false
	link.refresh([])!
	if d.roster.len != 0 || channel.code() != 1008 || d.closed != 1008 || d.wire != '' {
		return error('Expected revocation')
	}
	if _ := channel.forward(true, 'late'.bytes(), false) { return error('Stale message') }
	println('Billing  |  Reviewer disconnected')
}
