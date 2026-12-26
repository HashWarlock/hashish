module chord

// Transport-independent port of Pi packages/chord/src/link/channel.ts
// (MIT, see docs/vroom/PI-LICENSE). The owner supplies a monotonic clock,
// serializes calls, and applies each returned batch of effects in order.
import hashish.internal.contracts
import json2

const channel_queue_frames = 131_072
const channel_queue_bytes = 8_388_608
const channel_max_fences = 1_024

pub enum LinkCodec {
	text
	binary
}

pub enum LinkState {
	idle
	greeting
	open
	closed
}

pub enum LinkCloseReason {
	active
	local
	peer
	heartbeat
	protocol
}

pub enum LinkEffectKind {
	write
	opened
	message
	fenced
	closed
}

// Write data to the transport for .write. Dispatch frame for .message, then
// call resume(token, ok) when processing finishes. A .fenced effect carries
// the original fence token. Close the transport once for .closed. Protocol
// diagnostics never include message contents, codec errors or handler errors.
pub struct LinkEffect {
pub:
	kind    LinkEffectKind
	data    []u8
	frame   LinkFrame
	token   u64
	reason  LinkCloseReason
	problem string
}

// Limits may be lowered. Outgoing messages waiting for hello and received
// messages behind a handler use the same limits in disjoint channel states.
pub struct LinkChannelOptions {
pub:
	codec            LinkCodec
	incarnation      string
	calls            ?i64
	ping_ms          i64 = 15_000
	close_ms         i64 = 30_000
	max_queue_frames int = channel_queue_frames
	max_queue_bytes  int = channel_queue_bytes
	max_fences       int = channel_max_fences
}

// Byte counters include control traffic. Count accepted sends when encoded
// (queued sends only once), and receives on arrival, including rejected data.
// Pi's channel.ts sends heartbeat pings and automatic pongs directly without
// recording them. We count both to honor its documented all-message metric.
pub struct LinkStatus {
pub:
	state          LinkState
	reason         LinkCloseReason
	peer           string
	peer_calls     ?i64
	sent_bytes     u64
	received_bytes u64
	queued_frames  int
	queued_bytes   int
	fences         int
	waiting        bool
}

struct LinkPending {
	data  []u8
	pings u64
}

struct LinkFence {
	token u64
	ping  u64
}

@[noinit]
pub struct LinkChannel {
	options LinkChannelOptions
	hello   []u8
	ping    []u8
	pong    []u8
mut:
	state          LinkState
	reason         LinkCloseReason
	peer           string
	peer_calls     ?i64
	sent_bytes     u64
	received_bytes u64
	now_ms         i64
	last_tick_ms   i64
	silent_ms      i64
	pinged         bool
	pings          u64
	pongs          u64
	fences         []LinkFence
	deliveries     u64
	waiting        bool
	queue          []LinkPending
	first          int
	queued_bytes   int
}

fn (codec LinkCodec) encode(frame LinkFrame) ![]u8 {
	return match codec {
		.text { encode_text(frame)! }
		.binary { encode_binary(frame)! }
	}
}

fn (codec LinkCodec) decode(data []u8) !LinkFrame {
	return match codec {
		.text { decode_text(data)! }
		.binary { decode_binary(data)! }
	}
}

// Construction validates even locally generated frames through the codec.
// No trusted-link bypass. The owner calls start once its handler is ready.
pub fn link_channel(options LinkChannelOptions, now_ms i64) !LinkChannel {
	if now_ms < 0 || options.ping_ms < 1 || options.close_ms <= options.ping_ms
		|| options.max_queue_frames < 1 || options.max_queue_frames > channel_queue_frames
		|| options.max_queue_bytes < 1 || options.max_queue_bytes > channel_queue_bytes
		|| options.max_fences < 1 || options.max_fences > channel_max_fences {
		return error('Invalid link channel limits or clock')
	}
	mut tuple := [json2.Any('h'), json2.Any(link_protocol), json2.Any(options.incarnation)]
	if calls := options.calls {
		tuple << json2.Any(calls)
	}
	hello := options.codec.encode(LinkFrame{ tuple: tuple }) or { return error('Invalid link hello') }
	return LinkChannel{
		options:      options
		hello:        hello
		ping:         options.codec.encode(LinkFrame{ tuple: [json2.Any('p')] })!
		pong:         options.codec.encode(LinkFrame{ tuple: [json2.Any('P')] })!
		now_ms:       now_ms
		last_tick_ms: now_ms
	}
}

pub fn (c LinkChannel) status() LinkStatus {
	return LinkStatus{
		state:          c.state
		reason:         c.reason
		peer:           c.peer
		peer_calls:     c.peer_calls
		sent_bytes:     c.sent_bytes
		received_bytes: c.received_bytes
		queued_frames:  c.queue.len - c.first
		queued_bytes:   c.queued_bytes
		fences:         c.fences.len
		waiting:        c.waiting
	}
}

pub fn (mut c LinkChannel) start() ![]LinkEffect {
	if c.state == .closed { return [] }
	if c.state != .idle || c.hello.len == 0 { return error('Link channel cannot start') }
	c.state = .greeting
	c.sent_bytes += u64(c.hello.len)
	return [LinkEffect{ kind: .write, data: c.hello.clone() }]
}

fn (mut c LinkChannel) finish(reason LinkCloseReason, problem string) LinkEffect {
	c.state = .closed
	c.reason = reason
	c.peer = ''
	c.peer_calls = none
	c.waiting = false
	c.queue = []
	c.first = 0
	c.queued_bytes = 0
	c.fences = []
	return LinkEffect{ kind: .closed, reason: reason, problem: problem }
}

pub fn (mut c LinkChannel) close() ![]LinkEffect {
	if c.state == .closed { return [] }
	return [c.finish(.local, '')]
}

pub fn (mut c LinkChannel) peer_closed() ![]LinkEffect {
	if c.state == .closed { return [] }
	return [c.finish(.peer, '')]
}

fn (c LinkChannel) fits(size int) bool {
	return contracts.channel_room(c.queue.len - c.first, c.queued_bytes, size,
		c.options.max_queue_frames, c.options.max_queue_bytes)
}

fn (mut c LinkChannel) transmit(data []u8) ![]LinkEffect {
	if c.state != .open {
		if !c.fits(data.len) { return error('Link greeting queue full') }
		c.queue << LinkPending{ data: data }
		c.queued_bytes += data.len
	}
	c.sent_bytes += u64(data.len)
	if c.state != .open { return [] }
	return [LinkEffect{ kind: .write, data: data }]
}

// The channel owns control traffic. Application frames cannot introduce
// another hello or bypass ping accounting. A local refusal has no effects.
pub fn (mut c LinkChannel) send(frame LinkFrame) ![]LinkEffect {
	if c.state == .closed { return [] }
	data := c.options.codec.encode(frame) or { return error('Invalid outgoing link message') }
	if frame.tuple[0].str() in ['h', 'p', 'P'] { return error('Reserved link control message') }
	return c.transmit(data)!
}

// A unique nonzero caller token identifies an outstanding fence. The ping
// sequence includes heartbeat pings and cancelled fences, so an older pong
// cannot finish a later fence.
pub fn (mut c LinkChannel) fence(token u64) ![]LinkEffect {
	if c.state == .closed { return [] }
	if token == 0 || c.fences.any(it.token == token) { return error('Invalid link fence token') }
	if c.fences.len >= c.options.max_fences { return error('Link fence limit reached') }
	if c.pings == max_u64 { return error('Link ping sequence exhausted') }
	out := c.transmit(c.ping.clone())!
	c.pings++
	c.fences << LinkFence{ token: token, ping: c.pings }
	return out
}

pub fn (mut c LinkChannel) cancel_fence(token u64) {
	for i, fence in c.fences {
		if fence.token == token {
			c.fences.delete(i)
			return
		}
	}
}

// Account for a suspended process without giving an unanswered ping a new
// full timeout. Keep at least ping_ms of silence after a pause. The greeting
// can expire but never triggers a heartbeat ping.
pub fn (mut c LinkChannel) tick(now_ms i64, paused_ms i64) ![]LinkEffect {
	if c.state == .closed { return [] }
	if c.state == .idle || now_ms < c.now_ms || paused_ms < 0 || paused_ms > now_ms - c.last_tick_ms {
		return error('Invalid link tick')
	}
	elapsed := now_ms - c.now_ms - paused_ms
	c.now_ms = now_ms
	c.last_tick_ms = now_ms
	c.silent_ms = contracts.channel_silence(c.silent_ms, elapsed, paused_ms > 0, c.options.ping_ms)
	action := contracts.channel_heartbeat(c.state == .open, c.pinged, c.silent_ms,
		c.options.ping_ms, c.options.close_ms)
	if action == 2 { return [c.finish(.heartbeat, '')] }
	if action == 1 {
		if c.pings == max_u64 { return [c.finish(.protocol, 'Link ping sequence exhausted')] }
		c.pinged = true
		c.pings++
		return c.transmit(c.ping.clone())!
	}
	return []
}

// Record liveness on arrival, including when an application message is being
// handled. Retain an owned copy of held bytes and defer decoding in order.
pub fn (mut c LinkChannel) receive(data []u8, now_ms i64) ![]LinkEffect {
	if c.state == .closed { return [] }
	if c.state == .idle || now_ms < c.now_ms { return error('Invalid link receive clock or state') }
	c.now_ms = now_ms
	c.silent_ms = 0
	c.pinged = false
	c.received_bytes += u64(data.len)
	if data.len > max_link_bytes { return [c.finish(.protocol, 'Link message too large')] }
	if c.waiting {
		if !c.fits(data.len) { return [c.finish(.protocol, 'Link receive queue full')] }
		// V clones spare capacity too. Slice so a large reusable receive buffer
		// cannot defeat the queue's byte limit with tiny frames.
		c.queue << LinkPending{ data: data[..data.len].clone(), pings: c.pings }
		c.queued_bytes += data.len
		return []
	}
	mut out := []LinkEffect{}
	c.handle(data, c.pings, mut out)
	return out
}

fn (mut c LinkChannel) handle(data []u8, pings_at_arrival u64, mut out []LinkEffect) {
	frame := c.options.codec.decode(data) or {
		problem := if c.state == .greeting {
			'Expected a valid ${c.options.codec} hello'
		} else {
			'Invalid link message'
		}
		out << c.finish(.protocol, problem)
		return
	}
	tag := frame.tuple[0].str()
	if c.state == .greeting {
		if tag != 'h' {
			out << c.finish(.protocol, 'Message before link hello')
			return
		}
		if frame.tuple[1].i64() != link_protocol {
			out << c.finish(.protocol, 'Link protocol mismatch')
			return
		}
		c.state = .open
		c.peer = frame.tuple[2].str()
		if frame.tuple.len == 4 { c.peer_calls = frame.tuple[3].i64() }
		for pending in c.queue {
			out << LinkEffect{ kind: .write, data: pending.data }
		}
		c.queue = []
		c.queued_bytes = 0
		out << LinkEffect{ kind: .opened }
		return
	}
	match tag {
		'h' { out << c.finish(.protocol, 'Duplicate link hello') }
		'p' {
			c.sent_bytes += u64(c.pong.len)
			out << LinkEffect{ kind: .write, data: c.pong.clone() }
		}
		'P' {
			// Never credit unsolicited or already held pongs to future pings.
			fence := if c.fences.len > 0 { c.fences[0].ping } else { u64(0) }
			credited, release := contracts.channel_pong(c.pongs, pings_at_arrival, fence)
			c.pongs = credited
			if release {
				out << LinkEffect{ kind: .fenced, token: c.fences[0].token }
				c.fences.delete(0)
			}
		}
		else {
			if c.deliveries == max_u64 {
				out << c.finish(.protocol, 'Link delivery sequence exhausted')
				return
			}
			c.waiting = true
			c.deliveries++
			out << LinkEffect{ kind: .message, frame: frame, token: c.deliveries }
		}
	}
}

// Complete exactly the current .message. A failure closes the channel. On
// success drain through the next application frame, preserving control order.
// Late callbacks after a close are harmless. A stale callback while another
// handler is active cannot resume that handler.
pub fn (mut c LinkChannel) resume(token u64, ok bool) ![]LinkEffect {
	if c.state == .closed { return [] }
	if !c.waiting || !contracts.connection_callback(c.deliveries, token) {
		return error('Invalid link delivery token')
	}
	if !ok { return [c.finish(.protocol, 'Link message handler failed')] }
	c.waiting = false
	mut out := []LinkEffect{}
	for c.first < c.queue.len && !c.waiting {
		pending := c.queue[c.first]
		c.queue[c.first] = LinkPending{}
		c.first++
		c.queued_bytes -= pending.data.len
		c.handle(pending.data, pending.pings, mut out)
	}
	// Reclaim the consumed prefix without shifting every remaining element
	// per delivery, even when the queue is continually replenished.
	if c.first > 0 && c.first * 2 >= c.queue.len {
		c.queue = c.queue[c.first..].clone()
		c.first = 0
	}
	return out
}
