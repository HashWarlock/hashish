module engine

import crypto.rand
import crypto.subtle
import hashish.internal.canvas
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, str_field }
import json2
import os
import time

// One serial owner per map launcher. Keys live only in this process, never
// in product data, command arguments, environment variables or audit events.
struct RemoteHost {
	session MapSession
	clock   time.StopWatch
mut:
	links []&RemoteLink
}

fn (host &RemoteHost) now() i64 {
	return host.clock.elapsed().milliseconds()
}

fn (host &RemoteHost) find(key string) ?&RemoteLink {
	if key.len != 64 { return none }
	for link in host.links {
		if subtle.constant_time_compare(link.key.bytes(), key.bytes()) == 1 { return link }
	}
	return none
}

fn (mut host RemoteHost) sweep(now i64) {
	for i := host.links.len - 1; i >= 0; i-- {
		mut link := host.links[i]
		if link.closed || !contracts.remote_live(link.renewed, now) {
			host.links.delete(i)
			link.close()
		}
	}
}

fn (host &RemoteHost) make_link(origin string, address RemoteAddress, now i64) !&RemoteLink {
	if host.links.len >= 8 || origin == '' { return error(remote_denied) }
	for source in host.session.sources {
		if source.product != address.product { continue }
		key := rand.bytes(32)!.hex()
		if _ := host.find(key) { return error(remote_denied) }
		return &RemoteLink{
			source: source
			origin: origin
			room: address.room
			key: key
			renewed: now
			cursor: address.since
		}
	}
	return error(remote_denied)
}

// An address selects a previously approved source. Every check opens the
// current policy and the signed-in user's current grants. A failed check
// invalidates other holds on that product before they can be reused.
fn (mut host RemoteHost) admit(link &RemoteLink, origin string) ! {
	source := link.source
	same := host.session.sources.len > 0 && source.host.user != ''
		&& host.session.sources[0].host.user == source.host.user
	allowed := source.host.call(source.root, Operation{
		action: 'vroom.route'
		request: {'product': json2.Any(source.product)}
	}) or { json2.Any(false) }
	if !contracts.remote_route(link.origin == origin, same, source.product != '',
		allowed == json2.Any(true), !link.closed && contracts.remote_live(link.renewed, host.now())) {
		for mut other in host.links {
			if contracts.remote_revokes(other.source.host.user == source.host.user,
				other.source.product == source.product, source.host.user != '' && source.product != '') { other.closed = true }
		}
		return error(remote_denied)
	}
}

fn (mut host RemoteHost) handle(origin string, key string, body string) !string {
	request := chord.decode_link_batch(body)!
	host.sweep(host.now())
	first := key == ''
	mut link := if first {
		if request.frames.len != 2 || request.frames[0].tuple[0].str() != 'h' {
			return error(remote_denied)
		}
		host.make_link(origin, remote_address(request.frames[1])!, host.now())!
	} else {
		host.find(key) or { return error(remote_denied) }
	}
	next := contracts.remote_turn(link.turn, request.sequence, !first, request.frames.len)
	if next == 0 || origin != link.origin { return error(remote_denied) }
	// Any error after admission, including a partial send or malformed
	// frame later in this turn, retires the binding and the private pipe.
	mut keep := false
	defer {
		if !keep {
			if first { link.close() } else { link.closed = true }
			host.sweep(host.now())
		}
	}
	host.admit(link, origin)!
	frames := link.exchange(request.frames, host.now())!
	mut response := {
		'next':   json2.Any(next)
		'frames': json2.Any(frames)
		'closed': json2.Any(link.closed)
	}
	if first { response['link'] = link.key }
	body_out := encode(response)
	if !link.closed {
		// A child read or serialization may overlap revocation. Recheck
		// after assembling the complete response, before returning it.
		host.admit(link, origin)!
		link.turn = next
		link.renewed = host.now()
		if first { host.links << link }
		keep = true
	}
	return body_out
}

struct RemoteRequest {
	origin string
	key    string
	body   string
	reply  chan string
}

fn serve_remote_links(session MapSession, inbox chan RemoteRequest) {
	mut host := RemoteHost{session: session, clock: time.new_stopwatch()}
	defer {
		for mut link in host.links { link.close() }
	}
	for {
		select {
			request := <-inbox {
				if request.origin == '' { return }
				result := host.handle(request.origin, request.key, request.body) or { '' }
				request.reply <- result
			}
			250 * time.millisecond {}
		}
		host.sweep(host.now())
	}
}

// Pairing inherits the launcher's authenticated scope across the entire
// portfolio. The browser cannot choose another user, product or agent.
fn (session MapSession) check_pair(action string) !string {
	if session.sources.len == 0 { return error(remote_denied) }
	user := session.sources[0].host.user
	for source in session.sources {
		if user == '' || source.host.user != user { return error(remote_denied) }
		bound := source.host.call(source.root, Operation{ action: action })!.as_map()
		if str_field(bound, 'user') != user || str_field(bound, 'product') != source.product {
			return error(remote_denied)
		}
	}
	return user
}

fn serve_map_endpoints(session MapSession, handler canvas.Handler, control ?canvas.Lifecycle) ! {
	check := fn [session] (action string) !string { return session.check_pair(action) }
	if os.getenv('HASHISH_VROOM_LINKS') != '1' {
		return canvas.serve_browser(handler, none, control, check)
	}
	$if !windows { os.signal_ignore(.pipe) }
	inbox := chan RemoteRequest{}
	owner := spawn serve_remote_links(session, inbox)
	defer {
		inbox <- RemoteRequest{}
		owner.wait()
	}
	links := fn [inbox] (origin string, key string, body string) !string {
		reply := chan string{cap: 1}
		inbox <- RemoteRequest{origin, key, body, reply}
		result := <-reply
		if result == '' { return error(remote_denied) }
		return result
	}
	canvas.serve_browser(handler, links, control, check)!
}
