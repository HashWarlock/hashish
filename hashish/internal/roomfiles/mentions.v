module roomfiles

import hashish.internal.model { str_field }
import hashish.internal.roommentions
import json2

// The file binding uses the same confined mounts, current grants and
// image policy as a direct workspace send. A check never opens a file.
fn (w Workspace) file_ref(r roommentions.Request) !(string, string) {
	if r.scope.principal != w.scope.principal || r.scope.room != w.scope.room
		|| r.scope.product != w.scope.product || r.kind != 'pi.files.file'
		|| r.subject !is map[string]json2.Any {
		return error(unavailable)
	}
	obj := r.subject.as_map()
	machine := str_field(obj, 'machine')
	path := str_field(obj, 'path')
	if obj.len != 2 || machine.len !in 1 .. 201 || machine in ['.', '..']
		|| machine.bytes().any(it <= 32 || it in [`/`, `\\`, `?`, `#`, `%`]) || !clean(machine) {
		return error(unavailable)
	}
	parts(path)!
	return machine, path
}

fn (w Workspace) resolve_file(r roommentions.Request) roommentions.Subject {
	if r.kind != 'pi.files.file' { return roommentions.Subject{} }
	machine, path := w.file_ref(r) or { return roommentions.Subject{ known: true } }
	ids := {
		'machine': machine
		'path':    path
	}
	lease := w.acquire(machine, path, 'send') or {
		return roommentions.Subject{ known: true, valid: true, ids: ids }
	}
	return roommentions.Subject{
		known:      true
		valid:      true
		ids:        ids
		readable:   true
		generation: lease.grant.generation
	}
}

fn (w Workspace) read_file_mention(read roommentions.Read) !roommentions.Expansion {
	machine, path := w.file_ref(read.request)!
	lease := w.acquire(machine, path, 'send') or { return error('forbidden') }
	if lease.grant.generation != read.generation || read.control.stopped() {
		return error('forbidden')
	}
	value := w.expand(lease, read.bytes, read.lines, read.images)!
	w.recheck(lease) or { return error('forbidden') }
	mut info := map[string]string{}
	if machine != lease.grant.tools { info['note'] = elsewhere }
	if value.image_note != '' { info['imageNote'] = value.image_note }
	mut content := []json2.Any{}
	if value.mime != '' {
		content << json2.Any({
			'type':     json2.Any('image')
			'mimeType': value.mime
			'data':     value.image
		})
	} else if value.text != '' {
		content << text_block(value.text)
	}
	return roommentions.Expansion{ content: content, attributes: info, cut: value.cut }
}

pub fn (w Workspace) file_mentions(authorize fn (roommentions.Scope) roommentions.Grant) roommentions.Host {
	return roommentions.Host{
		authorize: authorize
		resolve:   fn [w] (req roommentions.Request) roommentions.Subject {
			return w.resolve_file(req)
		}
		read:      fn [w] (req roommentions.Read) !roommentions.Expansion {
			return w.read_file_mention(req)!
		}
	}
}
