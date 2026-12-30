module auth

// Per-person sign-in lifetime and one-shot adoption from Pi Auth's
// credential-sign-ins.ts and contract.server.ts. See docs/vroom/PI-LICENSE.
// The host supplies a verified principal and read-only policy. Browser
// data may never select a principal, approve an item or supply a callback.
import crypto.rand as secure
import crypto.subtle
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.model
import sync
import time

const no_attempt = 'No active sign-in for this destination'
const credential_failed = 'Credential unavailable'
const credential_too_large = 'Sign-in credential is too large'

// Return a positive, non-recycled grant generation, or zero to refuse.
// Lookup is scoped to the host's product and principal. It must not
// reenter the host. Operations are start, hold, save, read and erase.
pub type SignInPolicy = fn (string, string, string, string, string) i64

pub struct SignInDestination {
pub:
	person  string
	attempt string
	flow    string
	thing   string
	target  string
	binding string
}

pub fn (_ SignInDestination) str() string { return '[private sign-in destination]' }

// The callback transfers ownership of value to the host for wiping.
// metadata is explicitly public JSON. It must contain no secret fields.
pub struct PreparedCredential {
pub:
	metadata string = 'null'
pub mut:
	value []u8
}

pub fn (_ PreparedCredential) str() string { return '[private credential]' }

pub struct SignInCandidate {
pub:
	token    string
	metadata string
}

pub fn (_ SignInCandidate) str() string { return '[credential reference]' }

pub type SignInPrepare = fn ([]u8) !PreparedCredential

// Only tests in this module can substitute a disposable backend.
struct SignInVault {
	put   fn (string, []u8) !string = keystore.put_sign_in
	read  fn (string, string) ![]u8 = keystore.get_sign_in
	erase fn (string, string) !     = keystore.erase_sign_in
}

@[heap]
struct SignInEntry {
	id        string
	flow      string
	method    string
	thing     string
	target    string
	operation string
	issued    i64
	stop      chan int = chan int{}
mut:
	page ProviderProgress
	started  i64
	done     bool
	taken    bool
	value    []u8
	verifier []u8
}

@[heap]
struct SignInState {
	scope  string
	person string
	grant  SignInPolicy @[required]
	clock  fn () i64    @[required]
	vault  SignInVault
	gate   &sync.Mutex = sync.new_mutex()
mut:
	open    bool = true
	current string
	entries map[string]&SignInEntry
}

@[noinit]
pub struct SignIns {
	state &SignInState
}

pub fn (_ SignIns) str() string { return '[private sign-in host]' }

fn sign_in_clock() i64 {
	return i64(time.sys_mono_now() / 1000000)
}

fn sign_in_name(value string) bool {
	return value.len > 0 && value.len <= 256 && value.trim_space() == value && utf8.validate_str(value)
		&& value.bytes().all(it >= 32 && it != 127)
}

pub fn sign_ins(scope string, person string, grant SignInPolicy) !SignIns {
	return new_sign_ins(scope, person, grant, sign_in_clock, SignInVault{})!
}

fn new_sign_ins(scope string, person string, grant SignInPolicy, clock fn () i64, vault SignInVault) !SignIns {
	if !sign_in_name(scope) || !model.valid_principal(person) { return error(no_attempt) }
	return SignIns{&SignInState{ scope: scope, person: person, grant: grant, clock: clock, vault: vault }}
}

fn credential_json(raw []u8, max_bytes int) bool {
	if raw.len < 1 || raw.len > max_bytes || 0 in raw { return false }
	text := raw.bytestr()
	if !utf8.validate_str(text) { return false }
	value := model.parse_json(text) or { return false }
	return model.unique_json_keys(text, value)
}

fn (s &SignInState) valid(entry &SignInEntry) bool {
	key := entry.id
	current := s.entries[key] or { return false }
	epoch := s.grant(entry.operation, entry.flow, entry.method, entry.thing, entry.target)
	return contracts.sign_in_live(s.open, current == entry, entry.issued, epoch, entry.started, s.clock(), entry.done)
}

fn (mut s SignInState) remove(id string) {
	mut entry := s.entries[id] or { return }
	s.entries.delete(id)
	entry.page = ProviderProgress{}
	if s.current == id { s.current = '' }
	if !entry.stop.closed { entry.stop.close() }
	subtle.secure_zero(mut entry.verifier)
	entry.verifier.clear()
	subtle.secure_zero(mut entry.value)
	entry.value.clear()
}

fn (mut s SignInState) sweep() {
	for key in s.entries.keys() {
		entry := s.entries[key] or { continue }
		if !s.valid(entry) { s.remove(key) }
	}
}

pub fn (host SignIns) sweep() {
	mut s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.sweep()
}

pub fn (host SignIns) close() {
	mut s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.open = false
	for key in s.entries.keys() { s.remove(key) }
}

pub fn (host SignIns) cancel(id string) {
	mut s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.remove(id)
}

fn (host SignIns) create(flow string, method string, thing string, target string, held []u8) !string {
	mut s := host.state
	s.gate.lock()
	defer {s.gate.unlock()}
	return s.create_entry(flow, method, thing, target, held)!
}

fn (mut s SignInState) create_entry(flow string, method string, thing string, target string, held []u8) !string {
	if !sign_in_name(flow) || !sign_in_name(method) || (thing != '' && !sign_in_name(thing))
		|| (target != '' && (thing == '' || !sign_in_name(target))) {
		return error(no_attempt)
	}
	hold := held.len > 0
	operation := if hold { 'hold' } else { 'start' }
	id := secure.bytes(32)!.hex()
	if !s.open { return error(no_attempt) }
	grant := s.grant(operation, flow, method, thing, target)
	if grant <= 0 || id in s.entries { return error(no_attempt) }
	s.sweep()
	if !hold && s.current != '' { s.remove(s.current) }
	if s.entries.len >= 32 { return error(no_attempt) }
	entry := &SignInEntry{
		id:        id
		flow:      flow
		method:    method
		thing:     thing
		target:    target
		operation: operation
		issued:    grant
		started:   s.clock()
		done:      hold
		value:     held.clone()
	}
	s.entries[id] = entry
	if !hold { s.current = id }
	return id
}

pub fn (host SignIns) start(flow string, method string, thing string, target string) !string {
	return host.create(flow, method, thing, target, [])!
}

// Only trusted server code can hold a credential before an item exists.
// The caller owns and must clear its original bytes.
pub fn (host SignIns) hold(flow string, value []u8) !string {
	if !credential_json(value, 65536) { return error(credential_failed) }
	return host.create(flow, 'hold', '', '', value)!
}

pub fn (host SignIns) finish(id string, value []u8) ! {
	if !credential_json(value, 65536) { return error(credential_failed) }
	mut s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.finish_entry(id,value)!
}

fn (mut s SignInState) finish_entry(id string, value []u8) ! {
	s.sweep()
	mut entry := s.entries[id] or { return error(no_attempt) }
	if entry.done || entry.taken || s.current != id { return error(no_attempt) }
	entry.value = value.clone()
	entry.page = ProviderProgress{}
	entry.done = true
	entry.started = s.clock()
	if !entry.stop.closed { entry.stop.close() }
	subtle.secure_zero(mut entry.verifier)
	entry.verifier.clear()
}

// A replacement, revocation, timeout sweep or cancel closes any pending
// redirect. The caller supplies the trusted transport origin and flow state.
pub fn (host SignIns) redirect(id string, returns OAuthReturns, origin string, kind string, path string, state string, flow chan int) !RedirectChoice {
	mut s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.sweep()
	entry := s.entries[id] or { return error(no_attempt) }
	if entry.done || entry.taken || s.current != id { return error(no_attempt) }
	return returns.catch_redirect(origin, kind, path, state, flow, entry.stop)!
}

fn (s &SignInState) slot(flow string, thing string, target string) !string {
	if !sign_in_name(flow) || !sign_in_name(thing) || (target != '' && !sign_in_name(target)) {
		return error(credential_failed)
	}
	return model.sha([s.scope, s.person, flow, thing, target].join('\x00'))[7..]
}

struct SignInClaim {
	id    string
	scope string
	epoch i64
	thing string
}

fn (host SignIns) take(dest SignInDestination) !(SignInClaim, []u8) {
	mut s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if dest.binding !in ['thing', 'unbound'] || dest.person != s.person { return error(no_attempt) }
	scope := s.slot(dest.flow, dest.thing, dest.target) or { return error(no_attempt) }
	s.sweep()
	mut entry := s.entries[dest.attempt] or { return error(no_attempt) }
	epoch := s.grant('save', entry.flow, entry.method, dest.thing, entry.target)
	if !contracts.sign_in_adopt(s.valid(entry), entry.done, dest.person == s.person,
		entry.flow == dest.flow, entry.id == dest.attempt, entry.thing != '', dest.binding == 'thing',
		entry.thing == dest.thing, entry.target == dest.target, epoch > 0) {
		return error(no_attempt)
	}
	if contracts.sign_in_save(0, entry.taken, epoch > 0, false, 0, false) != 1 {
		return error(no_attempt)
	}
	entry.taken = true
	owned := entry.value.clone()
	subtle.secure_zero(mut entry.value)
	entry.value.clear()
	return SignInClaim{entry.id, scope, epoch, dest.thing}, owned
}

fn (host SignIns) live(claim SignInClaim) bool {
	s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	entry := s.entries[claim.id] or { return false }
	return entry.taken && s.valid(entry) && claim.epoch == s.grant('save', entry.flow, entry.method, claim.thing, entry.target)
}

// A mismatch leaves the grant available. Matching consumes it before
// any user code runs, even if preparation or the OS keychain fails.
pub fn (host SignIns) save(dest SignInDestination, prepare SignInPrepare) !SignInCandidate {
	claim, mut raw := host.take(dest)!
	defer {
		subtle.secure_zero(mut raw)
		host.cancel(claim.id)
	}
	mut prepared := prepare(raw) or { return error(credential_failed) }
	defer { subtle.secure_zero(mut prepared.value) }
	if prepared.value.len > 65536 { return error(credential_too_large) }
	valid := credential_json(prepared.value, 65536) && credential_json(prepared.metadata.bytes(), 4096)
	if contracts.sign_in_save(1, true, host.live(claim), valid, prepared.value.len, false) != 2 {
		return error(credential_failed)
	}
	token := host.state.vault.put(claim.scope, prepared.value) or { return error(credential_failed) }
	if contracts.sign_in_save(2, true, host.live(claim), valid, prepared.value.len, true) != 3 {
		host.state.vault.erase(claim.scope, token) or { return error(credential_failed) }
		return error(credential_failed)
	}
	return SignInCandidate{token, prepared.metadata}
}

fn (host SignIns) access(operation string, flow string, thing string, target string) !(string, i64) {
	s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.open { return error(credential_failed) }
	scope := s.slot(flow, thing, target)!
	epoch := s.grant(operation, flow, '', thing, target)
	if epoch <= 0 { return error(credential_failed) }
	return scope, epoch
}

// The callback borrows the OS buffer only while it runs. Never log,
// retain or forward the bytes. Errors are sanitized at this boundary.
pub fn (host SignIns) with_credential(flow string, thing string, target string, token string, use fn ([]u8) !) ! {
	scope, epoch := host.access('read', flow, thing, target)!
	mut bytes := host.state.vault.read(scope, token) or { return error(credential_failed) }
	defer { subtle.secure_zero(mut bytes) }
	_, live := host.access('read', flow, thing, target)!
	if epoch != live || !credential_json(bytes, 65536) { return error(credential_failed) }
	use(bytes) or { return error(credential_failed) }
}

pub fn (host SignIns) forget(flow string, thing string, target string, token string) ! {
	scope, _ := host.access('erase', flow, thing, target)!
	host.state.vault.erase(scope, token) or { return error(credential_failed) }
}
