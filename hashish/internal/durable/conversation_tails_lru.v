module durable

// Each index keeps only its current nodes. Links use conversation IDs so
// neither a map reallocation nor an unrelated eviction invalidates a link.
struct TailSlot[T] {
mut:
	older i64
	newer i64
	value T
}

struct TailLru[T] {
mut:
	nodes  map[i64]TailSlot[T]
	oldest i64
	newest i64
}

fn (mut lru TailLru[T]) unlink(slot TailSlot[T]) {
	if slot.older != 0 {
		lru.nodes[slot.older].newer = slot.newer
	} else {
		lru.oldest = slot.newer
	}
	if slot.newer != 0 {
		lru.nodes[slot.newer].older = slot.older
	} else {
		lru.newest = slot.older
	}
}

fn (mut lru TailLru[T]) append(id i64, value T) {
	if lru.newest == 0 {
		lru.oldest = id
	} else {
		lru.nodes[lru.newest].newer = id
	}
	lru.nodes[id] = TailSlot[T]{ older: lru.newest, value: value }
	lru.newest = id
}

fn (mut lru TailLru[T]) use(id i64) ?T {
	slot := lru.nodes[id] or { return none }
	if id != lru.newest {
		lru.unlink(slot)
		lru.append(id, slot.value)
	}
	return slot.value
}

fn (mut lru TailLru[T]) put(id i64, value T, capacity int) {
	if slot := lru.nodes[id] {
		lru.unlink(slot)
	} else if lru.nodes.len == capacity {
		drop := lru.oldest
		lru.unlink(lru.nodes[drop])
		lru.nodes.delete(drop)
	}
	lru.append(id, value)
}
