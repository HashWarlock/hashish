module testing

import hashish.internal.contracts
import hashish.internal.model
import json2
import net

struct ObjectPush {
	ids  []i64
	gone bool
	data []u8
}

fn (mut o ObjectSession) collect() ![]ObjectPush {
	mut frames := []ObjectPush{}
	for id in o.handles.keys() {
		obj := o.handles[id] or { return error(unavailable) }
		if !obj.live() {
			o.release(id)
			o.gone << id
			continue
		}
		if o.pending >= 2 { continue }
		if refresh := obj.refresh {
			refresh() or {
				o.release(id)
				o.gone << id
				continue
			}
		}
		stream := o.streams[id] or { return error(unavailable) }
		data := stream.state(id)!
		if data.len == 0 { continue }
		if !contracts.fixture_stream_push(o.active(), id in o.handles, obj.live(), false, o.pending) {
			return error(unavailable)
		}
		o.pending++
		frames << ObjectPush{[id], false, data}
	}
	for id in o.gone {
		frames << ObjectPush{[id], true, site_message([json2.Any('g'), json2.Any(id), object_error()])!}
	}
	o.gone.clear()
	events, pending := o.events.take()
	for i, event in events {
		mut ids := []i64{}
		mut entries := []json2.Any{}
		value := site_part(model.parse_json(event.data)!)
		for recipient in event.recipients {
			id := recipient.hold
			obj := o.handles[id] or { return error(unavailable) }
			if !contracts.fixture_stream_push(o.active(), recipient.member in obj.events, obj.live(), true, pending + i) {
				return error(unavailable)
			}
			ids << id
			entries << json2.Any([json2.Any(id), json2.Any(recipient.member), json2.Any(event.at),
				value])
		}
		wire := site_message([json2.Any('E'), json2.Any(entries)])!
		frames << ObjectPush{ids, false, wire}
	}
	return frames
}

// This is the only writer. Recheck current access for every frame,
// including queued changes that raced a role change or server restart.
fn (mut o ObjectSession) flush(mut conn net.TcpConn) ! {
	if o.handles.len == 0 && o.gone.len == 0 { return }
	instance := o.site.host.instance
	instance.enter()!
	defer { instance.work.done() }
	if !o.active() { return error(unavailable) }
	for frame in o.collect()! {
		if !frame.gone {
			for id in frame.ids {
				obj := o.handles[id] or { return error(unavailable) }
				if !obj.live() { return error(unavailable) }
			}
		}
		if !instance.live() || !o.active() { return error(unavailable) }
		site_write(mut conn, 2, frame.data)!
	}
}
