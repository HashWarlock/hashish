module roomtranscript

// Adapted from Pi transcript/live-store.ts and row-cache.ts (MIT,
// docs/vroom/PI-LICENSE). A host assigns stable positive identities to
// immutable objects in one authorized conversation. Zero means absent.
// No message, token text, tool argument or model payload is cached here.
import hashish.internal.contracts

pub struct LiveSlot {
pub:
	key string // call ID, or parent call ID for a nested slot
	ref i64
}

pub struct LiveUpdate {
pub:
	answer      i64
	busy        bool
	failure     i64
	compactions i64
	queued      i64
	tools       []LiveSlot
	nested      []LiveSlot
}

pub struct LiveSnapshot {
pub:
	answer      i64
	busy        bool
	failure     i64
	compactions i64
	queued      i64
	slots       map[string]i64
	nested      map[string][]i64
}

pub struct Frames {
mut:
	ready     LiveSnapshot
	next      LiveSnapshot
	dirty     map[string]bool
	listeners map[i64]string
	serial    i64
	pending   i64
	newest    i64
}

// Dispatch returned listener IDs in order. Registrations end independently.
pub fn (mut f Frames) subscribe(key string) !i64 {
	if key !in ['answer', 'busy', 'failure', 'compactions', 'queued', 'slots', 'nested']
		&& !(key.starts_with('slot:') && key.len > 5)
		&& !(key.starts_with('nested:') && key.len > 7) {
		return error('Unknown transcript slice')
	}
	id := contracts.transcript_ticket(f.newest, 0, true)
	if id < 1 { return error('Transcript subscriptions exhausted') }
	f.newest = id
	f.listeners[id] = key
	return id
}

pub fn (mut f Frames) unsubscribe(id i64) {
	f.listeners.delete(id)
}

fn snapshot(input LiveUpdate) !LiveSnapshot {
	if input.answer < 0 || input.failure < 0 || input.compactions < 0 || input.queued < 0 {
		return error('Invalid transcript reference')
	}
	mut slots := map[string]i64{}
	for tool in input.tools {
		if tool.key == '' || tool.ref <= 0 || tool.key in slots {
			return error('Invalid transcript slot')
		}
		slots[tool.key] = tool.ref
	}
	mut nested := map[string][]i64{}
	for child in input.nested {
		if child.key == '' || child.ref <= 0 { return error('Invalid nested transcript slot') }
		nested[child.key] << child.ref
	}
	return LiveSnapshot{input.answer, input.busy, input.failure, input.compactions, input.queued, slots, nested}
}

fn changed(before LiveSnapshot, after LiveSnapshot) []string {
	mut keys := []string{}
	if after.answer != before.answer { keys << 'answer' }
	if after.busy != before.busy { keys << 'busy' }
	if after.failure != before.failure { keys << 'failure' }
	if after.compactions != before.compactions { keys << 'compactions' }
	if after.queued != before.queued { keys << 'queued' }
	slots := before.slots != after.slots
	nested := before.nested != after.nested
	if slots { keys << 'slots' }
	if nested { keys << 'nested' }
	if slots {
		for key, value in after.slots {
			if before.slots[key] != value { keys << 'slot:' + key }
		}
		for key, _ in before.slots {
			if key !in after.slots { keys << 'slot:' + key }
		}
	}
	if nested {
		for key, value in after.nested {
			if before.nested[key] != value { keys << 'nested:' + key }
		}
		for key, _ in before.nested {
			if key !in after.nested { keys << 'nested:' + key }
		}
	}
	return keys
}

// Schedule a callback only when publish returns a positive ticket.
pub fn (mut f Frames) publish(input LiveUpdate) !i64 {
	after := snapshot(input)!
	keys := changed(f.next, after)
	ticket := contracts.transcript_ticket(f.serial, f.pending, keys.len > 0)
	if ticket < 0 { return error('Transcript frames exhausted') }
	if keys.len == 0 { return 0 }
	for key in keys { f.dirty[key] = true }
	f.next = after
	if ticket > 0 {
		f.pending = ticket
		f.serial = ticket
	}
	return ticket
}

// Give the host a detached view of the last delivered frame only.
pub fn (f &Frames) shown() LiveSnapshot {
	mut nested := map[string][]i64{}
	for key, group in f.ready.nested { nested[key] = group.clone() }
	return LiveSnapshot{
		...f.ready
		slots:  f.ready.slots.clone()
		nested: nested
	}
}

fn (mut f Frames) flush(ticket i64, settle bool) []i64 {
	if !contracts.transcript_frame(f.pending, ticket, settle) { return []i64{} }
	f.pending = 0
	f.ready = f.next
	mut targets := map[string][]i64{}
	for id, key in f.listeners {
		if key in f.dirty { targets[key] << id }
	}
	mut ids := []i64{}
	for key, _ in f.dirty { ids << targets[key] }
	f.dirty.clear()
	return ids
}

pub fn (mut f Frames) frame(ticket i64) []i64 {
	return f.flush(ticket, false)
}

pub fn (mut f Frames) settle() []i64 {
	return f.flush(0, true)
}

// System replies carry agent-only content even in a visible inbox.
pub fn show_queued_input(mode string, kind string) bool {
	return contracts.transcript_queue(mode == 'steer', mode == 'followUp', kind == 'pi.things.reply',
		kind == 'pi.things.request-status', kind == 'pi.things.elevation-ended')
}

struct CachedRow {
	inputs []i64
	row    i64
}

pub struct RowCache {
mut:
	prior map[string]CachedRow
	seen  map[string]CachedRow
}

pub fn (mut cache RowCache) row(key string, inputs []i64, build fn () i64) i64 {
	kept := cache.prior[key] or { cache.seen[key] or { CachedRow{} } }
	if contracts.transcript_reuse(key in cache.prior || key in cache.seen, kept.inputs == inputs) {
		cache.seen[key] = kept
		return kept.row
	}
	identity := build()
	cache.seen[key] = CachedRow{inputs.clone(), identity}
	return identity
}

pub fn (mut cache RowCache) sweep() {
	cache.prior = cache.seen.move()
}
