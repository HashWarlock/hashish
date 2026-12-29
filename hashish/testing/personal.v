module testing

// A listener may opt into a real, private SQLite preference store.
// The fixture's contract adds a revision fence inside the server. Its
// wire projection contains only the declared version and current value.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomplugins
import json2
import sync

const preference_name = 'hashish.testing.preferences'

fn preference_fingerprint() string {
	return model.sha('hashish.testing.preferences/1;params:key;follow:current;set:version,value')[7..23]
}

@[heap]
struct PreferenceHub {
	server Host
	gate   &sync.Mutex = sync.new_mutex()
mut:
	feeds map[string]&PreferenceFeed
}

@[heap]
struct PreferenceFeed {
	graph  chord.LiveState
	source chord.LiveSource
	language ?chord.LiveSignal
mut:
	count int
}

fn preference_wire(value map[string]json2.Any) json2.Any {
	return {
		'version': model.field(value, 'version')
		'value':   model.field(value, 'value')
	}
}

fn (hub PreferenceHub) read(user string, key string) !map[string]json2.Any {
	return roomplugins.personal_preference(hub.server.runtime.dirs.data, user, false, {
		'key': json2.Any(key)
	})!.as_map()
}

fn (mut hub PreferenceHub) acquire(user string, key string, scope string) !&PreferenceFeed {
	hub.gate.lock()
	defer { hub.gate.unlock() }
	if mut known := hub.feeds[scope] {
		known.count++
		return known
	}
	value := hub.read(user, key)!
	graph := chord.new_live_state()
	source := graph.writable(preference_wire(value))!
	mut language := ?chord.LiveSignal(none)
	if key == language_key {
		language = graph.derive([source.signal()], picked_language) or {
			graph.close() or {}
			return error(unavailable)
		}
	}
	feed := &PreferenceFeed{graph, source, language, 1}
	hub.feeds[scope] = feed
	return feed
}

fn (mut hub PreferenceHub) release(scope string) ! {
	hub.gate.lock()
	defer { hub.gate.unlock() }
	mut feed := hub.feeds[scope] or { return error(unavailable) }
	feed.count--
	if feed.count > 0 { return }
	hub.feeds.delete(scope)
	feed.graph.close()!
}

fn (hub PreferenceHub) current(actor Actor) bool {
	s := hub.server.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active { return false }
	for _, session in s.issued {
		if session == actor { return true }
	}
	return false
}

fn (mut hub PreferenceHub) save(actor Actor, user string, key string, scope string, raw json2.Any) !json2.Any {
	fields := raw.as_map()
	if raw !is map[string]json2.Any || fields.len != 2 || 'version' !in fields || 'value' !in fields {
		return error(unavailable)
	}
	hub.gate.lock()
	defer { hub.gate.unlock() }
	feed := hub.feeds[scope] or { return error(unavailable) }
	row := hub.read(user, key)!
	args := {
		'key':      json2.Any(key)
		'version':  model.field(fields, 'version')
		'value':    model.field(fields, 'value')
		'revision': model.field(row, 'revision')
	}
	if !hub.current(actor) || !hub.server.instance.tree.intact() { return error(unavailable) }
	saved := roomplugins.personal_preference(hub.server.runtime.dirs.data, user, true, args)!.as_map()
	feed.source.set(preference_wire(saved))!
	return json2.Any(json2.null)
}

fn preference_object(mut hub PreferenceHub) TestObject {
	return TestObject{
		name:        preference_name
		version:     1
		fingerprint: preference_fingerprint()
		admit:       fn [mut hub] (actor Actor, params json2.Any) !ObjectBinding {
			if params !is map[string]json2.Any || params.as_map().len != 1
				|| !contracts.personal_access(actor.kind == 'person', actor.sign_in != '', hub.current(actor)) {
				return error(unavailable)
			}
			key := model.str_field(params.as_map(), 'key')
			user := model.sha(actor.id)
			scope := user + '/' + key
			feed := hub.acquire(user, key, scope)!
			return ObjectBinding{
				observe_gate: hub.gate
				followed:     {
					0: feed.source.signal()
				}
				methods:      [0]
				live:         fn [hub, actor] () bool { return hub.current(actor) }
				invoke:       fn [mut hub, actor, user, key, scope] (_ int, args json2.Any) !json2.Any {
					return hub.save(actor, user, key, scope, args)!
				}
				close:        fn [mut hub, scope] () ! { hub.release(scope)! }
			}
		}
	}
}

@[noinit]
pub struct PersonalPreference {
	held ClientObject
}

// One preference per binding, scoped to the authenticated person.
// Choosing a person or filesystem root is never a wire operation.
pub fn (client LocalClient) preference(key string) !PersonalPreference {
	binding := client.hold_following(preference_name, 1, preference_fingerprint(), {
		'key': json2.Any(key)
	}, [0])!
	return PersonalPreference{binding}
}

pub fn (p PersonalPreference) current() !json2.Any {
	changes := p.held.updates()!
	return changes.values[0] or { return error(unavailable) }
}

pub fn (p PersonalPreference) set(version int, value json2.Any) ! {
	p.held.call(0, {
		'version': json2.Any(version)
		'value':   value
	})!
}

pub fn (p PersonalPreference) close() ! {
	p.held.release()!
}
