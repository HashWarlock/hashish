module roomwarming

// Pi's provider worker (MIT, docs/vroom/PI-LICENSE). A host owns one Worker
// per conversation and serializes its events on the session loop. Only the
// host schedules timers, resolves credentials and sends authorized requests.
import hashish.internal.contracts

// The selected retention tier and current prices, in millionths of a
// dollar per million tokens. Never include provider secrets in this view.
pub struct Offer {
pub:
	harness     string
	provider    string
	model       string
	approved    bool
	warm        bool
	seconds     i64
	long_lived  bool
	bound       bool
	revision    string
	destination string
	anthropic   bool
	adaptive    bool
	input       i64
	output      i64
	read        i64
	write       i64
}

// Messages are canonical, byte-exact encodings in prompt order. Live is
// obtained from the trusted session, never supplied by a transport peer.
pub struct Live {
pub:
	offer      Offer
	messages   []string
	child      bool
	running    bool
	generating bool
	compacting bool
}

pub struct Request {
pub:
	model     Offer
	messages  []string
	session   string
	reasoning string
}

pub struct Dispatch {
pub:
	provider             string
	model                string
	messages             []string
	session              string
	reasoning            string
	long_lived           bool
	max_tokens           int
	max_retries          int
	disable_continuation bool
}

pub struct Usage {
pub:
	input i64
	read  i64
	write i64
}

fn (u Usage) size() i64 {
	if u.input < 0 || u.input > 100000000 || u.read < 0 || u.read > 100000000
		|| u.write < 0 || u.write > 100000000 {
		return 0
	}
	return u.input + u.read + u.write
}

fn (o Offer) available() bool {
	return o.approved && o.warm && o.harness != '' && o.model != '' && o.provider != ''
		&& if o.bound {
			o.revision != '' && o.destination != ''
		} else {
			o.revision == '' && o.destination == ''
		}
}

fn (o Offer) same(b Offer) bool {
	return o.harness == b.harness && o.provider == b.provider && o.model == b.model
		&& o.bound == b.bound && o.revision == b.revision && o.destination == b.destination
		&& o.seconds == b.seconds && o.long_lived == b.long_lived && o.anthropic == b.anthropic
}

fn (o Offer) replayable(reasoning string) bool {
	return reasoning == '' || !o.anthropic || o.adaptive
}

fn (o Offer) beneficial(tokens i64, idle bool) bool {
	return contracts.warm_benefit(tokens, o.input, o.output, o.read, o.write, idle)
}

fn matches(messages []string, prefix []string) bool {
	if prefix.len == 0 || messages.len < prefix.len { return false }
	for n, message in prefix {
		if message == '' || messages[n] != message { return false }
	}
	return true
}

@[heap]
struct CacheNonce {
	tag bool
}

// The receipt owns no messages. Matching it consumes the worker's only copy.
pub struct Receipt {
	key &CacheNonce = &CacheNonce{}
}

struct Original {
	key     &CacheNonce
	at      i64
	request Request
}

@[heap]
struct Claim {
	owner   &CacheNonce
	harness string
	at      i64
	stop    chan bool
mut:
	dispatched bool
	answered   bool
}

// Handle for one attempt. No prompt or authentication data is exposed
// while authorization is pending. All copies share the same spend fence.
@[noinit]
pub struct Attempt {
	claim &Claim
}

// A transport can monitor this signal while the owner loop handles events.
pub fn (a Attempt) cancelled() bool {
	return a.claim.stop.closed
}

@[heap]
struct Run {
	first    Original
	tokens   i64
	lifetime i64
	delay    i64
mut:
	entry    i64
	ended    bool
	detached bool
	waiting  ?&Claim
}

@[heap]
struct Session {
	id &CacheNonce
mut:
	original  ?Original
	run       ?&Run
	closed    bool
	checked   i64
	published bool
	aborted   int
}

// All copies address the same session. A closed session cannot restart.
@[noinit]
pub struct Worker {
mut:
	state &Session
}

pub fn new_worker() Worker {
	return Worker{ state: &Session{ id: &CacheNonce{} } }
}

pub struct Status {
pub:
	active bool
	// Last published busy state. Closing detaches the host before cleanup.
	busy    bool
	aborted int
	// Next wake or cancellation deadline on the host's monotonic ms clock.
	wake_at i64
}

fn (r Run) deadline() i64 {
	return contracts.warm_deadline(r.first.at, r.entry, r.lifetime, r.ended)
}

fn (r Run) next() i64 {
	end := r.deadline()
	if r.detached || r.waiting != none || r.entry + r.delay > end { return end }
	return r.entry + r.delay
}

pub fn (w Worker) status() Status {
	s := w.state
	mut status := Status{ busy: s.published, aborted: s.aborted }
	if r := s.run {
		status = Status{ ...status, active: true, wake_at: r.next() }
	}
	return status
}

fn (mut s Session) stop() {
	if run := s.run {
		if claim := run.waiting {
			claim.stop.close()
			s.aborted++
		}
	}
	s.run = none
	if !s.closed { s.published = false }
}

fn (mut s Session) advance(at i64) bool {
	if s.closed { return false }
	if at < s.checked || at > 9007199254740991 {
		s.stop()
		s.original = none
		return false
	}
	s.checked = at
	return true
}

// Remember a foreground send until its matching response. No authorization,
// hook, stream, live session or telemetry object is retained.
pub fn (mut w Worker) sent(at i64, req Request) Receipt {
	receipt := Receipt{}
	w.state.original = none
	if w.state.advance(at) && req.model.available() && req.model.replayable(req.reasoning)
		&& matches(req.messages, req.messages) {
		w.state.original = Original{ key: receipt.key, at: at, request: Request{ ...req, messages: req.messages.clone() } }
	}
	return receipt
}

fn (mut s Session) arm() {
	r := s.run or { return }
	end := r.deadline()
	if end <= s.checked || r.entry + r.delay > end { s.stop() }
}

fn success(status string) bool {
	return status in ['stop', 'length', 'toolUse']
}

// An unmatched, duplicate or failed response ends any prior run.
pub fn (mut w Worker) answer(at i64, receipt Receipt, outcome string, usage Usage, live Live) {
	mut s := w.state
	s.stop()
	if !s.advance(at) { return }
	first := s.original or { return }
	if voidptr(first.key) != voidptr(receipt.key) { return }
	s.original = none
	model := first.request.model
	tokens := usage.size()
	delay := contracts.model_cache_delay(model.warm, model.seconds)
	if !success(outcome) || !live.offer.available() || !model.same(live.offer) || delay <= 0
		|| !model.beneficial(tokens, false) {
		return
	}
	s.run = &Run{
		first:    first
		tokens:   tokens
		lifetime: contracts.model_cache_ttl(true, true, model.seconds)
		delay:    delay
		entry:    first.at
	}
	s.published = true
	s.arm()
}

// Called before any foreground request or compaction.
pub fn (mut w Worker) interrupt() {
	w.state.stop()
}

pub fn (mut w Worker) reconcile(offer Offer) {
	if run := w.state.run {
		if !offer.available() || !run.first.request.model.same(offer) { w.state.stop() }
	}
}

pub fn (mut w Worker) run_ended(at i64, child bool) {
	if !w.state.advance(at) { return }
	mut run := w.state.run or { return }
	if child {
		w.state.stop()
		return
	}
	run.ended = true
	w.state.arm()
}

pub fn (mut w Worker) close() {
	w.state.closed = true
	w.state.original = none
	w.state.stop()
}

fn (r Run) wanted(at i64, live Live) bool {
	req := r.first.request
	phase := contracts.warm_phase(!live.child, r.ended, live.running, live.generating, live.compacting)
	idle := phase == 2
	end := contracts.warm_deadline(r.first.at, r.entry, r.lifetime, idle)
	return contracts.warm_allowed(phase != 0, live.offer.available(), req.model.same(live.offer),
		matches(live.messages, req.messages), live.offer.replayable(req.reasoning),
		contracts.warm_dispatch_time(at, r.entry, r.delay, r.lifetime, end),
		live.offer.beneficial(r.tokens, idle))
}

// An early wake is harmless. While a request is outstanding the host keeps
// the deadline timer armed, including during credential resolution.
pub fn (mut w Worker) tick(at i64, live Live) ?Attempt {
	mut s := w.state
	if !s.advance(at) { return none }
	mut r := s.run or { return none }
	if at >= r.deadline() {
		s.stop()
		return none
	}
	if r.detached || r.waiting != none || at < r.entry + r.delay { return none }
	if !r.wanted(at, live) {
		s.stop()
		return none
	}
	claim := &Claim{ owner: s.id, harness: r.first.request.model.harness, at: at, stop: chan bool{} }
	r.waiting = claim
	return Attempt{ claim: claim }
}

fn (s Session) pending(a Attempt) bool {
	r := s.run or { return false }
	current := r.waiting or { return false }
	return voidptr(current) == voidptr(a.claim)
}

// After obtaining fresh credentials, re-read the live model and grant and
// call immediately before sending. A refusal never yields the prompt.
pub fn (mut w Worker) authorize(at i64, a Attempt, live Live) ?Dispatch {
	mut s := w.state
	if !s.pending(a) || a.claim.dispatched || !s.advance(at) { return none }
	mut r := s.run or { return none }
	mut claim := a.claim
	if !r.wanted(at, live) {
		r.waiting = none
		s.stop()
		return none
	}
	claim.dispatched = true
	req := r.first.request
	return Dispatch{
		provider:             req.model.provider
		model:                req.model.model
		session:              req.session
		reasoning:            req.reasoning
		long_lived:           req.model.long_lived
		messages:             req.messages.clone()
		max_tokens:           1
		max_retries:          0
		disable_continuation: true
	}
}

// The host failed to resolve credentials or the transport returned no
// provider response. Settle without charging, cancelling a newer attempt,
// or retrying an entry that might have expired.
pub fn (mut w Worker) failed(a Attempt) {
	if voidptr(a.claim.owner) != voidptr(w.state.id) || a.claim.answered { return }
	mut claim := a.claim
	claim.answered = true
	if !w.state.pending(a) { return }
	mut run := w.state.run or { return }
	run.waiting = none
	w.state.stop()
}

// Settle even an error or a late cancellation. True instructs the host to
// record this provider response's usage once in the original harness.
pub fn (mut w Worker) reply(at i64, a Attempt, outcome string, harness string) bool {
	mut s := w.state
	mut claim := a.claim
	if voidptr(claim.owner) != voidptr(s.id) || claim.answered { return false }
	current := s.pending(a) && s.advance(at)
	same := harness == claim.harness
	action := contracts.warm_reply(claim.dispatched, claim.answered, same, current, success(outcome))
	claim.answered = true
	if current {
		mut r := s.run or { return action > 0 }
		r.waiting = none
		if action == 2 && at < r.deadline() {
			r.entry = claim.at
			s.arm()
		} else if !same && claim.dispatched && success(outcome) {
			// The host was replaced without reconciliation. Keep only the
			// cancellation deadline, never send or transfer usage to its successor.
			r.detached = true
		} else {
			s.stop()
		}
	}
	return action > 0
}
