module testing

// Pi Roam test-server.ts NO_LANGUAGE_PICK and plugins/chrome/server.ts.
// Follow the language in the person's existing private preference feed.
// Without the chrome the page can render immediately in browser language.
import hashish.internal.chord
import hashish.internal.model
import json2

const locale_name = 'hashish.testing.locale-choice'
const language_key = 'pi.chrome.language'

fn locale_fingerprint() string {
	return model.sha('hashish.testing.locale-choice/1;params:none;follow:pick;choose:value')[7..23]
}

fn picked_language(args []json2.Any) !json2.Any {
	if args.len != 1 { return error(unavailable) }
	fields := args[0].as_map()
	if model.field(fields, 'version').int() != 1 { return json2.Any(json2.null) }
	return model.field(fields, 'value')
}

fn no_language(hub &PreferenceHub, actor Actor) !ObjectBinding {
	graph := chord.new_live_state()
	blank := graph.writable(json2.null)!
	return ObjectBinding{
		followed: {
			0: blank.signal()
		}
		methods:  [0]
		live:     fn [hub, actor] () bool { return hub.current(actor) }
		invoke:   fn (_ int, _ json2.Any) !json2.Any { return error(unavailable) }
		close:    fn [graph] () ! { graph.close()! }
	}
}

fn locale_object(mut hub PreferenceHub, enabled bool) TestObject {
	return TestObject{
		name:        locale_name
		version:     1
		fingerprint: locale_fingerprint()
		admit:       fn [mut hub, enabled] (actor Actor, params json2.Any) !ObjectBinding {
			if params !is map[string]json2.Any || params.as_map().len != 0 || !hub.current(actor) {
				return error(unavailable)
			}
			if !enabled || actor.kind != 'person' || actor.sign_in == '' {
				return no_language(hub, actor)!
			}
			user := model.sha(actor.id)
			scope := user + '/' + language_key
			feed := hub.acquire(user, language_key, scope)!
			pick := feed.language or {
				hub.release(scope)!
				return error(unavailable)
			}
			return ObjectBinding{
				observe_gate: hub.gate
				followed:     {
					0: pick
				}
				methods:      [0]
				live:         fn [hub, actor] () bool { return hub.current(actor) }
				invoke:       fn [mut hub, actor, user, scope] (_ int, value json2.Any) !json2.Any {
					return hub.save(actor, user, language_key, scope, {
						'version': json2.Any(1)
						'value':   value
					})!
				}
				close:        fn [mut hub, scope] () ! { hub.release(scope)! }
			}
		}
	}
}

@[noinit]
pub struct PageLanguage {
	held ClientObject
}

// The client cannot select whose preference supplies the language.
pub fn (client LocalClient) page_language() !PageLanguage {
	obj := client.hold_following(locale_name, 1, locale_fingerprint(), map[string]json2.Any{}, [0])!
	return PageLanguage{obj}
}

pub fn (p PageLanguage) pick() !json2.Any {
	updates := p.held.updates()!
	return updates.values[0] or { return error(unavailable) }
}

pub fn (p PageLanguage) choose(value json2.Any) ! {
	p.held.call(0, value)!
}

pub fn (p PageLanguage) close() ! {
	p.held.release()!
}
