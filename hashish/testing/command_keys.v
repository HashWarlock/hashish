module testing

// Opt-in Commands objects on the existing private Chord listener.
// A host supplies roles for issued actors. A client can submit no path,
// role, principal, preference or replacement value through these handles.
import hashish.internal.chord
import hashish.internal.model
import hashish.internal.roomregistry
import json2
import time

const defaults_object = 'pi.commands.pi-keys'
const status_object = 'pi.commands.pi-keys-file'

pub struct KeyPermission {
pub:
	member     bool
	owner      bool
	generation i64
	expires_ms i64
}

struct KeyReader {
	host      Host
	authorize fn (Actor) KeyPermission @[required]
}

fn (r KeyReader) access(token string) roomregistry.KeyGrant {
	s := r.host.instance
	s.gate.lock()
	mut actor := Actor{}
	if s.active {
		for _, session in s.issued {
			if session.kind == 'person' && session.sign_in != '' && model.sha(session.sign_in) == token {
				actor = session
				break
			}
		}
	}
	s.gate.unlock()
	if actor.sign_in == '' || !s.tree.intact() { return roomregistry.KeyGrant{} }
	p := r.authorize(actor)
	return roomregistry.KeyGrant{roomregistry.Grant{p.member, true, true, p.generation, p.expires_ms}, true, p.owner}
}

fn (r KeyReader) live(token string, diagnostics bool, admitted KeyPermission) bool {
	now := r.access(token)
	t := time.now().unix_milli()
	return now.person && now.grant.member && (!diagnostics || now.owner)
		&& admitted.generation > 0 && admitted.generation == now.grant.generation
		&& admitted.expires_ms > t && now.grant.expires_ms > t
}

fn keys_fingerprint(name string) string {
	return model.sha(name + '/1/readonly')[7..23]
}

@[heap]
struct HeldKeys {
	files       roomregistry.KeyFiles
	person      string
	diagnostics bool
	graph       chord.LiveState
	sources     []chord.LiveSource
mut:
	generation i64
}

fn (mut feed HeldKeys) refresh() ! {
	if feed.diagnostics {
		status := feed.files.inspect(feed.person)!
		if status.generation == feed.generation { return }
		feed.graph.commit([feed.sources[0].write(status.layers), feed.sources[1].write(status.file)])!
		feed.generation = status.generation
	} else {
		active := feed.files.read(feed.person)!
		if active.generation == feed.generation { return }
		feed.graph.commit([
			feed.sources[0].write(model.parse_json(active.pi.export_json()!)!),
			feed.sources[1].write(model.parse_json(active.admin.export_json()!)!),
		])!
		feed.generation = active.generation
	}
}

fn (r KeyReader) object(files roomregistry.KeyFiles, diagnostics bool) TestObject {
	name := if diagnostics { status_object } else { defaults_object }
	return TestObject{
		name: name
		version: 1
		fingerprint: keys_fingerprint(name)
		admit: fn [r, files, diagnostics] (actor Actor, params json2.Any) !ObjectBinding {
			if params !is map[string]json2.Any || params.as_map().len != 0 || actor.kind != 'person'
				|| actor.sign_in == '' { return error('forbidden') }
			token := model.sha(actor.sign_in)
			grant := r.authorize(actor)
			if !grant.member || (diagnostics && !grant.owner) || !r.live(token, diagnostics, grant) {
				return error('forbidden')
			}
			graph := chord.new_live_state()
			mut ready := false
			defer { if !ready { graph.close() or {} } }
			first := graph.writable(json2.Any(json2.null))!
			second := graph.writable(json2.Any(json2.null))!
			mut feed := &HeldKeys{files, token, diagnostics, graph, [first, second], 0}
			feed.refresh()!
			ready = true
			return ObjectBinding{
				followed: {0: first.signal(), 1: second.signal()}
				live: fn [r, token, diagnostics, grant] () bool { return r.live(token, diagnostics, grant) }
				refresh: fn [mut feed] () ! { feed.refresh()! }
				invoke: fn (_ int, _ json2.Any) !json2.Any { return error(unavailable) }
				close: fn [graph] () ! { graph.close()! }
			}
		}
	}
}

pub fn (host Host) command_keys(admin string, authorize fn (Actor) KeyPermission) ![]TestObject {
	reader := KeyReader{host, authorize}
	files := roomregistry.new_key_files(admin, host.runtime.dirs.config,
		fn [reader] (id string) roomregistry.KeyGrant { return reader.access(id) })!
	host.on_close(fn [files] () ! { files.close() })!
	return [reader.object(files, false), reader.object(files, true)]
}

@[noinit]
pub struct CommandKeys {
	binding ClientObject
	diagnostics bool
}

fn (client LocalClient) keys_binding(name string) !CommandKeys {
	binding := client.hold_following(name, 1, keys_fingerprint(name), map[string]json2.Any{}, [0, 1])!
	return CommandKeys{binding, name == status_object}
}

pub fn (client LocalClient) command_keys() !CommandKeys {
	return client.keys_binding(defaults_object)
}

pub fn (client LocalClient) command_keys_file() !CommandKeys {
	return client.keys_binding(status_object)
}

pub fn (held CommandKeys) current() !json2.Any {
	now := held.binding.updates()!
	if now.values.len != 2 || now.failed.len != 0 { return error(unavailable) }
	if held.diagnostics { return {'layers': now.values[0]!, 'file': now.values[1]!} }
	return {'keys': now.values[0]!, 'admin': now.values[1]!}
}

pub fn (held CommandKeys) close() ! {
	held.binding.release()!
}
