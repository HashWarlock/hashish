module testing

// Pi Secrets owns exactly one record namespace in each test store.
// The queue never receives a key or any secret value bytes.
import hashish.internal.model
import hashish.internal.roomsecrets

const secrets_owner = 'pi.secrets'

fn secret_record(thing string, token string) ThingRecord {
	return ThingRecord{secrets_owner, thing, token}
}

// Capture promotion at reservation time. Replacing a pending make,
// an intervening store reload, or retirement invalidates that promotion.
@[heap]
struct SecretPromotion {
mut:
	row ?RecordPromotion
}

fn (r ThingRecordStore) secret_associations() roomsecrets.Associations {
	// A vault holds its cross-process journal guard through promotion.
	// Each linked host has only one outstanding put under that guard.
	mut promotion := &SecretPromotion{}
	return roomsecrets.Associations{
		reserve: fn [r, mut promotion] (thing string, token string) !string {
			key := secret_record(thing, token)
			reserved := r.reserve(key)!
			if reserved == 'reserved' { promotion.row = r.stage_commit(key)! }
			return reserved
		}
		commit:  fn [mut promotion] (thing string, token string) !string {
			row := promotion.row or { return error(unavailable) }
			promotion.row = none
			if row.key != secret_record(thing, token) { return error(unavailable) }
			return row.publish()!
		}
		cancel:  fn [r, mut promotion] (thing string, token string) ! {
			promotion.row = none
			r.cancel_pending(secret_record(thing, token))!
		}
		remove:  fn [r] (thing string, token string) ! {
			r.remove(secret_record(thing, token))!
		}
		bound:   fn [r] (thing string, token string) !bool {
			return r.is_bound(secret_record(thing, token))!
		}
		pending: fn [r] () ![]string {
			pending := r.pending(secrets_owner)!
			if pending.len == 0 { return []string{} }
			return [pending[0].thing, pending[0].token]
		}
	}
}

// One synthetic service identity per isolated server. This is opt-in
// because it uses the OS keystore. Point test runners at disposable
// keychains and remove synthetic items before disposing of the server.
pub fn (h Host) thing_secrets(policy fn (string, string) i64) !roomsecrets.Host {
	jobs := h.thing_jobs()!
	records := jobs.records()!
	s := h.instance
	if !s.allows_hooks(secrets_owner) { return error(unavailable) }
	return roomsecrets.linked_host(h.runtime.dirs.data, 'pi.things.fixture', model.sha(secrets_owner),
		fn [s, policy] (op string, thing string) i64 {
			if !s.allows_hooks(secrets_owner) || !s.tree.intact() { return 0 }
			return policy(op, thing)
		}, records.secret_associations())!
}

// Install as the cleanup contribution of pi.secrets. The durable
// retirement runner invokes this after the kind's deleted hook.
pub fn secret_cleanup(vault roomsecrets.Host) ThingHook {
	return thing_cleanup(fn [vault] (task ThingTask) ! {
		if !task.cleanup || task.owner != secrets_owner { return error(unavailable) }
		vault.reconcile()!
		vault.keep_only(task.thing, [])!
	})
}
