module roomsecrets

// Server-only Secrets. The policy is a trusted, synchronous grant lookup,
// never a plugin callback. Every regrant needs its own positive generation.
import crypto.rand as secure
import crypto.sha256
import crypto.subtle
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.model
import os

const failed = 'pi.secrets.vault-failed'
const denied = 'pi.secrets.access-denied'
const missing = 'pi.secrets.item-missing'
const damaged = 'pi.secrets.item-unreadable'
const key_missing = 'pi.secrets.key-missing'

struct Refusal {
	Error
	reason string
}

fn (e Refusal) msg() string {
	return e.reason
}

fn refusal(reason string) IError {
	return Refusal{ reason: reason }
}

pub fn value_unavailable(err IError) bool {
	return err is Refusal && err.msg() in [missing, damaged, key_missing, denied]
}

pub fn value_damaged(err IError) bool {
	return err is Refusal && err.msg() == damaged
}

fn sanitized(err IError) IError {
	if err is keystore.VaultKeyMissing { return refusal(key_missing) }
	return refusal(failed)
}

fn opaque() !string {
	bytes := secure.bytes(32) or { return refusal(failed) }
	return bytes.hex()
}

fn identifier(value string) bool {
	return value.len > 0 && value.len <= 256 && value.trim_space() == value
		&& utf8.validate_str(value) && value.bytes().all(it >= 32 && it != 127)
}

// No public backend injection. Tests use disposable in-memory accounts.
struct Backend {
	provision fn (string) !string       @[required]
	load      fn (string, string) ![]u8 @[required]
	store     fn (string, int, []u8) !  @[required]
	read      fn (string, int) ![]u8    @[required]
	erase     fn (string, int) !        @[required]
}

pub type Policy = fn (string, string) i64

@[noinit]
pub struct Host {
	root    string
	scope   string
	policy  Policy @[required]
	backend Backend
	records ?Associations
}

pub fn (_ Host) str() string {
	return '[private secrets host]'
}

pub fn scope_for(product string, principal string) !string {
	if !identifier(product) || !model.valid_principal(principal) { return refusal(denied) }
	return sha256.hexhash('vroom-secrets-v1\x00' + product + '\x00' + principal)
}

pub fn host(root string, product string, principal string, policy Policy) !Host {
	scope := scope_for(product, principal)!
	v := keystore.system_vault(root, scope) or { return refusal(failed) }
	return Host{os.real_path(root), scope, policy, Backend{
		provision: fn [v] (name string) !string { return v.provision(name)! }
		load:      fn [v] (name string, fp string) ![]u8 { return v.load(name, fp)! }
		store:     fn [v] (slot string, part int, data []u8) ! { v.store_part(slot, part, data)! }
		read:      fn [v] (slot string, part int) ![]u8 { return v.read_part(slot, part)! }
		erase:     fn [v] (slot string, part int) ! { v.erase_part(slot, part)! }
	}, none}
}

struct Grant {
	op         string
	thing      string
	generation i64
}

fn (h Host) admit(op string, thing string) !Grant {
	if thing != '' && !identifier(thing) { return refusal(denied) }
	generation := h.policy(op, thing)
	if generation <= 0 { return refusal(denied) }
	return Grant{op, thing, generation}
}

fn (h Host) live(g Grant) bool {
	return contracts.vault_authorized(g.generation, h.policy(g.op, g.thing))
}

fn (h Host) check(g Grant) ! {
	if !h.live(g) { return refusal(denied) }
}

fn (v Backend) verify(reg Registration) ! {
	mut key := v.load(reg.vault, reg.fingerprint) or { return sanitized(err) }
	defer { subtle.secure_zero(mut key) }
	reg.validate(key)!
}

fn (v Backend) register(id string) !Registration {
	fp := v.provision(id) or { return refusal(failed) }
	if !digest(fp) { return refusal(failed) }
	reg := Registration{id, fp}
	v.verify(reg)!
	return reg
}

pub fn (h Host) seal(value []u8) !Sealed {
	if value.len > max_value { return refusal(failed) }
	g := h.admit('seal', '')!
	session := h.session(g)!
	defer { session.close() }
	reg := session.selection()!.primary
	blob := h.backend.wrap(reg, Binding{}, value)!
	h.check(g)!
	return blob
}

// A carried value uses its own registered key even after a rotation.
// The callback borrows plaintext and must never retain it or log it.
pub fn (h Host) unseal(blob Sealed, use fn ([]u8) !) ! {
	g := h.admit('unseal', '')!
	mut value := h.backend.unwrap(blob, Binding{})!
	defer { subtle.secure_zero(mut value) }
	h.check(g)!
	use(value) or { return refusal(failed) }
}
