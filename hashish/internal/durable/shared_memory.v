module durable

import hashish.internal.contracts
import json2
import sync

// One lock covers the live indexes, the lazy reader and ID allocation.
// Copies of the public handle share this exact owner, including close.
struct MemoryOwner {
mut:
	gate  &sync.Mutex = sync.new_mutex()
	store &MemoryStorage
}

@[noinit]
pub struct SharedMemory {
	owner &MemoryOwner
}

pub fn new_shared_memory() SharedMemory {
	return SharedMemory{ owner: &MemoryOwner{ store: new_memory_store() } }
}

pub fn open_shared_memory(files map[string]string) !SharedMemory {
	return SharedMemory{ owner: &MemoryOwner{ store: open_memory_store(files)! } }
}

pub fn (s SharedMemory) close() {
	mut owner := s.owner
	owner.gate.lock()
	defer { owner.gate.unlock() }
	owner.store.close()
}

pub fn (s SharedMemory) is_closed() bool {
	mut owner := s.owner
	owner.gate.lock()
	defer { owner.gate.unlock() }
	return owner.store.is_closed()
}

pub fn (s SharedMemory) mint_id() !i64 {
	mut owner := s.owner
	owner.gate.lock()
	defer { owner.gate.unlock() }
	return owner.store.mint_id()!
}

pub fn (s SharedMemory) query(request map[string]json2.Any) !json2.Any {
	mut owner := s.owner
	owner.gate.lock()
	defer { owner.gate.unlock() }
	return owner.store.query(request)!
}

fn (s SharedMemory) commit_locked(batches [][]json2.Any) !MemoryCommit {
	mut owner := s.owner
	owner.gate.lock()
	defer { owner.gate.unlock() }
	return owner.store.commit(batches, ignore_memory_receipt)!
}

// Publish every accepted batch before notifying the caller. A callback
// can read or write this store and may observe a later committed revision.
pub fn (s SharedMemory) commit(batches [][]json2.Any, receive fn (int, i64)) !MemoryCommit {
	result := s.commit_locked(batches)!
	for i, seq in result.receipts {
		receive(i, seq)
	}
	return result
}

// The preparation belongs to the caller. Neither a newer preparation
// nor a copy of this handle can redirect apply to another write set.
struct MemorySlot {
mut:
	pending ?MemoryDraft
	applied i64
}

@[noinit]
pub struct MemoryPlan {
	owner &MemoryOwner
	slot  &MemorySlot
pub:
	preview MemoryPreview
}

pub fn (s SharedMemory) prepare_commit(writes []json2.Any, seq ?i64) !MemoryPlan {
	mut owner := s.owner
	owner.gate.lock()
	defer { owner.gate.unlock() }
	d := owner.store.detached_draft(writes, seq)!
	return MemoryPlan{
		owner:   s.owner
		slot:    &MemorySlot{ pending: d }
		preview: d.preview()
	}
}

// Only a successful installation replaces a draft with its receipt.
// The base revision is checked inside install under the same store lock.
pub fn (p MemoryPlan) apply() !i64 {
	mut owner := p.owner
	owner.gate.lock()
	defer { owner.gate.unlock() }
	mut slot := p.slot
	d := slot.pending or {
		if contracts.memory_can_replay(owner.store.closed, owner.store.state.seq, slot.applied) {
			return slot.applied
		}
		return error(memory_refusal)
	}
	owner.store.install(d)!
	slot.applied = d.part.seq
	slot.pending = none
	return slot.applied
}
