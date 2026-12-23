module chord

// Retain both handles while checking the exact backing queue, including
// consumed slots. This keeps the test independent of the GC's collection time.
fn test_memory_link_retains_only_live_payloads() {
	mut sender, mut reader := memory_link_pair()
	slab := []u8{len: 1024 * 1024, init: 42}
	mut log := &MemoryLinkProbe{}
	reader.on_message(fn [mut log, mut sender, slab] (data []u8) {
		assert data.len == slab.len && data[0] == 42
		assert sender.pending() == 1
		assert sender.lane.bytes == slab.len
		for slot in sender.lane.tasks[..sender.lane.head] {
			assert slot.data.len == 0
		}
		log.count++
		if log.count < 80 { sender.send(slab) }
	})
	sender.send(slab)
	sender.send(slab)
	assert log.count == 0
	assert reader.pump(80) == 80
	assert log.count == 80 && reader.pending() == 1
	sender.close()
	assert sender.is_closed() && !reader.is_closed()
	reader.close()
	assert reader.pump(12) == 3
	assert reader.pending() == 0 && reader.lane.bytes == 0 && log.count == 80
}

struct MemoryLinkProbe {
mut:
	events []string
	count  int
}

fn test_memory_link_callbacks_and_order_between_directions() {
	mut a, mut b := memory_link_pair()
	mut log := &MemoryLinkProbe{}
	a.on_message(fn [mut log] (v []u8) { log.events << 'a/' + v.bytestr() })
	b.on_message(fn [mut log, mut b] (v []u8) {
		log.events << 'b/' + v.bytestr()
		b.send('response'.bytes())
		assert b.pump(10) == 0
	})
	mut data := 'one'.bytes()
	a.send(data)
	data[0] = 32
	b.send('two'.bytes())
	assert a.pump(0) == 0 && a.pending() == 2
	assert a.pump(1) == 1 && log.events == ['b/one']
	assert b.pump(2) == 2 && log.events == ['b/one', 'a/two', 'a/response']
	a.close()
	assert a.lane.ends[0].receiver == none
	assert b.pump(1) == 1 && b.lane.ends[1].receiver == none
}

fn test_early_receiver_replacement_affects_only_new_arrivals() {
	mut a, mut b := memory_link_pair()
	mut log := &MemoryLinkProbe{}
	a.send([u8(1)])
	a.send([u8(2)])
	assert a.pump(2) == 2 && b.lane.ends[1].buffered == 2
	b.on_message(fn [mut b, mut log] (data []u8) {
		log.events << 'early/' + data[0].str()
		b.on_message(fn [mut log] (later []u8) { log.events << 'new/' + later[0].str() })
	})
	a.send([u8(3)])
	b.pump(1)
	assert log.events == ['early/1', 'early/2', 'new/3']
	assert b.lane.ends[1].waiting.len == 0 && b.lane.ends[1].buffered == 0
}

fn test_telling_releases_callback_owners_even_on_reentry() {
	for mode in ['local', 'peer', 'silent', 'prior'] {
		mut a, mut b := memory_link_pair()
		mut log := &MemoryLinkProbe{}
		if mode == 'prior' { a.close() }
		mut target := telling_link(mut a, TellingLinkEvents{
			link_lost:   fn [mut log] () { log.events << 'lost' }
			link_closed: fn [mut log] () { log.events << 'peer' }
		})
		target.on_message(fn [mut log] (data []u8) { log.events << 'data' })
		target.on_close(fn [mut log, mut target] () {
			log.events << 'closed'
			target.end()
			target.close()
		})
		match mode {
			'local' { target.close() }
			'peer' { b.close() }
			'silent' { target.end() }
			else {}
		}
		b.pump(10)
		target.on_close(fn [mut log] () { log.events << 'late' })
		target.on_message(fn [mut log] (v []u8) { log.events << 'unexpected' })
		assert target.closed && target.listener == none && target.events == none
		assert a.lane.ends[0].receiver == none && a.lane.ends[0].closer == none
		assert b.pending() == 0
		expected := match mode {
			'local' { ['lost', 'closed', 'late'] }
			'peer' { ['closed', 'peer', 'late'] }
			'prior' { ['peer', 'closed', 'late'] }
			else { ['closed', 'late'] }
		}
		assert log.events == expected
	}
}

fn test_memory_link_refuses_overflow_and_releases_early_messages() {
	mut a, mut b := memory_link_pair()
	packet := []u8{len: max_link_bytes}
	a.send(packet)
	a.send(packet)
	assert !a.is_closed() && a.lane.bytes == 8_388_608
	a.send([u8(1)])
	assert a.is_closed()
	assert b.pump(3) == 3 && b.is_closed()
	assert b.lane.ends[1].buffered == 0 && b.lane.ends[1].waiting.len == 0
	mut c, mut d := memory_link_pair()
	for _ in 0 .. 65_536 { c.send([]u8{}) }
	assert !c.is_closed() && c.pending() == 65_536
	assert d.pump(65_536) == 65_536
	c.send([]u8{})
	assert d.pump(1) == 1 && d.is_closed()
	assert d.lane.ends[1].waiting.len == 0
	assert c.pump(1) == 1 && c.is_closed()
}

fn test_link_buffers_keep_only_used_bytes() {
	mut a, mut b := memory_link_pair()
	mut spare := []u8{len: 1, cap: max_link_bytes}
	spare[0] = 7
	a.send(spare)
	assert a.lane.tasks[0].data.cap == 1
	spare[0] = 8
	assert b.pump(1) == 1
	assert b.lane.ends[1].waiting[0] == [u8(7)]
	assert b.lane.ends[1].waiting[0].cap == 1
	a.close()
	assert b.pump(1) == 1 && b.lane.ends[1].buffered == 0
}
