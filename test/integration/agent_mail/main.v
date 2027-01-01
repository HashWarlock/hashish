module main

// Synthetic directory and worker transport for the pinned Pi callbacks.
// Run only with a fresh, private temporary root. No real user or model.
import hashish
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.roomplugins as plugins
import hashish.internal.roomroles
import hashish.internal.storage
import json2
import os

const room = '38ab09a4-a3b4-4d2a-a345-2448f6884b40'

struct Command {
	op       string
	id       string
	name     string
	at       string
	party    string
	who      string
	role     string
	net      string
	disabled []string
	hidden   bool
	on       bool
	mode     string
	text     string
	call     string
	steer    bool
	cursor   string
	entries  int = 1
	main     string
	known    bool
	tools    []string
	sub      bool
	rows     []hashish.VroomMailNetwork
}

// Deliberately omit the main-only flag on every tool. The Durable
// dispatcher must still withhold the broker, including its namespace.
fn child_catalog(root string, names []string) !string {
	mut tools := []durable.SubagentTool{}
	mut scopes := map[string]string{}
	for name in names {
		item := durable.SubagentTool{
			name: name
			namespace: 'pi__agent_to_agent__messages'
			version: 1
			replay_safe: true
			accept: fn (_ json2.Any) bool { return false }
			execute: fn (_ durable.SubagentAddress, _ string, _ json2.Any) !string {
				return error('unexpected invocation')
			}
		}
		scopes[name] = if item.restricted_to_main() { 'main' } else { 'all' }
		tools << item
	}
	host := durable.SubagentHost{
		principal: model.sha('worker')
		product: 'billing'
		room: room
		models: ['local']
		version: 1
		authorize: fn (_ durable.SubagentCheck) durable.SubagentGrant {
			return durable.SubagentGrant{
				member: true
				live: true
				active: true
				approved: true
				use: true
				enabled: true
				generation: 1
				expires_ms: 4102444800000
			}
		}
		generate: fn (_ durable.SubagentAddress, _ json2.Any) !json2.Any {
			return error('unexpected turn')
		}
	}
	s := durable.open_subagents(root, 'children', 'create', 'billing', host, tools)!
	defer { s.close() }
	view := s.spawn_child('child', durable.SubagentOptions{name: 'reader', task: 'Check'})!
	return '{"scopes":' + json2.encode(scopes) + ',"names":' + json2.encode(view.tools) + '}'
}

struct Space {
mut:
	name     string
	parent   string
	session  bool
	hidden   bool
	archived bool
	network  string
	blocked  []string
}

struct World {
	root string
mut:
	spaces map[string]Space
	roles  map[string]roomroles.Grant
	held   map[string]hashish.VroomAgentMail
	notes  map[string]plugins.MailWatch
	followers map[string]hashish.VroomMailFollower
	events map[string]chan WatchEvent
	answers map[string]string
}

struct WatchEvent {
	op string
	thing string
	place string
}

fn (mut f World) follow(c Command) !string {
	mut follower := f.followers[c.id] or { hashish.VroomMailFollower{} }
	events := f.events[c.id] or { chan WatchEvent{cap: 3} }
	// Each hold installs a release callback. Use the same event sink until
	// detach so a release happens in the command that superseded the hold.
	if c.mode == 'close' {
		follower.close()
		f.followers.delete(c.id)
		f.events.delete(c.id)
	} else {
		follower.observe(true, c.on, c.rows, fn [events] (ref hashish.VroomMailReference) !fn () {
			events <- WatchEvent{'start', ref.network.thing, ref.network.place}
			return fn [events, ref] () { events <- WatchEvent{'stop', ref.network.thing, ref.network.place} }
		}) or {
			if c.on { return err }
		}
		f.followers[c.id] = follower
		f.events[c.id] = events
	}
	mut out := []WatchEvent{}
	for events.len > 0 {
		item := <-events
		out << item
	}
	return json2.encode(out)
}

fn (f &World) walk(id string) []roomroles.Step {
	mut at := id
	mut steps := []roomroles.Step{}
	for at != '' {
		row := f.spaces[at] or { return []roomroles.Step{} }
		if row.archived || steps.len >= 131 { return []roomroles.Step{} }
		steps << roomroles.Step{at, row.hidden}
		at = row.parent
	}
	return steps
}

fn (f &World) session(id string) bool {
	return f.spaces[id].session && f.walk(id).len != 0
}

fn (f &World) role(who string, id string) string {
	steps := f.walk(id)
	return (roomroles.decide(who, [], steps, f.roles.values()) or { return 'none' }).role
}

fn (f &World) rows(id string) []plugins.MailNetwork {
	steps := f.walk(id)
	mut hidden := []string{}
	mut rows := []plugins.MailNetwork{}
	for s in steps {
		row := f.spaces[s.at]
		hidden << row.blocked
		if row.network != '' {
			// Pi's things list also hides ancestors superseded by a
			// nearer override, including when that override is disabled.
			rows << plugins.MailNetwork{row.network, s.at, rows.len > 0 || row.network in hidden}
		}
	}
	return rows.reverse()
}

fn (f &World) network(id string) plugins.MailNetwork {
	return plugins.mail_network(f.rows(id)) or { plugins.MailNetwork{} }
}

fn (f &World) family(net string, actor string, agent bool, sub bool) !hashish.VroomToolFamily {
	role := if actor == 'server' { 'admin' } else {
		f.role(actor, if agent { actor } else { f.home(net) })
	}
	nearest := if agent { f.network(actor).thing } else { net }
	return hashish.vroom_tool_family(f.root, hashish.VroomToolScope{
		principal: model.sha(actor)
		product: 'billing'
		room: room
		kind: hashish.vroom_mail_tools
		thing: net
		agent: agent
	}, fn [role, nearest, sub] (_ hashish.VroomToolCheck) hashish.VroomToolAccess {
		return hashish.VroomToolAccess{role: role, approved: true, live: true, main: !sub, nearest: nearest}
	}, none)!
}

fn (f &World) home(net string) string {
	for id, row in f.spaces {
		if row.network == net { return id }
	}
	return ''
}

fn (f &World) access(actor string, party string, id string) hashish.VroomMailAccess {
	role := f.role(actor, id)
	return hashish.VroomMailAccess{
		party: party
		role: role
		authorized: role != 'none' || (actor == 'server' && party == 'server')
		live: f.session(id)
		hidden: f.spaces[id].hidden
	}
}

fn (f &World) check(q hashish.VroomMailCheck, seed bool) hashish.VroomMailGrant {
	net := f.network(q.sender).thing
	settings := (f.family(net, 'server', false, false) or { return hashish.VroomMailGrant{} }).read() or {
		return hashish.VroomMailGrant{}
	}
	return hashish.VroomMailGrant{
		agent: true
		active: f.session(q.sender) && settings.present
		approved: true
		network: net
		enabled: seed || q.verb !in settings.disabled
		target_live: f.session(q.target)
		target_network: f.network(q.target).thing
		target_private: f.spaces[q.target].hidden
		target_name: f.spaces[q.target].name
		admin: seed || f.role(q.sender, q.target) == 'admin'
		name: f.spaces[q.sender].name
	}
}

fn (f &World) candidates(who string, pass string, after string, limit int) []string {
	place := f.network(who).place
	mut ids := []string{}
	for id, row in f.spaces {
		if !row.session || id <= after { continue }
		if pass == 'network' {
			if place !in f.walk(id).map(it.at) { continue }
		} else if id == who || f.role(who, id) != 'admin' { continue }
		ids << id
	}
	ids.sort()
	return ids[..if ids.len > limit { limit } else { ids.len }].clone()
}

struct Author {
	kind    string
	session string
	name    string
}

struct Delivery {
	session string
	request string
	author  Author
	busy    string
}

fn (mut f World) broker(who string, net string, seed bool) !hashish.VroomAgentMail {
	key := who + '/' + net
	if !seed {
		if held := f.held[key] { return held }
	}
	broker := hashish.vroom_agent_mail(f.root, who, net, hashish.VroomMailHost{
		authorize: fn [f, seed] (q hashish.VroomMailCheck) hashish.VroomMailGrant {
			return f.check(q, seed)
		}
		candidates: fn [f, who] (pass string, after string, limit int) ![]string {
			return f.candidates(who, pass, after, limit)
		}
		deliver: fn [mut f, seed] (msg hashish.VroomMailMessage) !string {
			if seed { return 'placed' }
			author := Author{'agent', msg.sender, msg.author}
			println('{"delivery":' + json2.encode(Delivery{msg.target, msg.request, author, msg.busy}) + '}')
			flush_stdout()
			// Run nested calls before settling the pending SQLite receipt.
			for {
				line := os.get_raw_line()
				if line.len == 0 { return error('lost') }
				if line.trim_space() in ['placed', 'refused', 'lost', 'unreachable'] {
					outcome := line.trim_space()
					if outcome == 'placed' {
						f.answers[msg.target] = '{"state":"idle","answers":[{"text":"Seen.","author":' +
							json2.encode(author) + '}]}'
					}
					if outcome == 'unreachable' { return 'refused' }
					return outcome
				}
				f.respond(line)!
			}
			return error('lost')
		}
		answer: fn [f] (target string, _ int) !string {
			return f.answers[target] or { '{"state":"idle","answers":[]}' }
		}
		stop: fn (_ string) !bool { return false }
	})!
	if !seed { f.held[key] = broker }
	return broker
}

// Inspect actual private rows, including after cleanup. Never exported to a tool.
fn (f &World) inspect(c Command) !string {
	mut db := storage.private_sqlite_reader(f.root, '.hashstack/agent-mail.sqlite')!
	defer { db.close() }
	if c.op == 'owed' {
		return (db.query("SELECT 1 FROM mail WHERE sender=? AND target=? AND outcome='message' AND spent='' LIMIT 1",
			[c.who, c.id])!.len == 1).str()
	}
	if c.op == 'saved' {
		rows := db.query("SELECT mode,hidden FROM mail_sessions WHERE session=? AND mode!='removed'", [model.sha(c.id)])!
		if rows.len == 0 { return 'null' }
		return '{"inbox":' + json2.encode(rows[0][0]) + ',"whilePrivate":' + (rows[0][1] == '1').str() + '}'
	}
	rows := db.query('SELECT outcome FROM mail WHERE request=?', [c.call])!
	return if rows.len == 0 { 'null' } else { json2.encode(rows[0][0]) }
}

fn (mut f World) handle(c Command) !string {
	match c.op {
		'place', 'session' {
			f.spaces[c.id] = Space{name: c.name, session: c.op == 'session', parent: c.at, hidden: c.hidden}
			if c.op == 'session' {
				f.roles[c.id + '/' + c.id] = roomroles.Grant{at: c.id, party: c.id, role: 'editor'}
			}
		}
		'grant' { f.roles[c.who + '/' + c.at] = roomroles.Grant{at: c.at, party: c.who, role: c.role} }
		'rename' { f.spaces[c.id].name = c.name }
		'private' { f.spaces[c.id].hidden = c.on }
		'archive' { f.spaces[c.id].archived = c.on }
		'move' { f.spaces[c.id].parent = c.at }
		'forget' {
			hashish.forget_vroom_agent_mail(f.root, c.id)!
			f.spaces.delete(c.id)
			f.answers.delete(c.id)
		}
		'install' {
			f.family(c.net, 'server', false, false)!.make(c.disabled, hashish.VroomToolChange{})!
			f.spaces[c.at].network = c.net
		}
		'remove' {
			f.family(c.net, c.who, false, false)!.remove()!
			f.spaces[f.home(c.net)].network = ''
		}
		'relocate' {
			f.spaces[f.home(c.net)].network = ''
			f.spaces[c.at].network = c.net
		}
		'hide' {
			if c.who != 'server' && f.role(c.who, c.at) != 'admin' { return error('needsAdmin') }
			f.spaces[c.at].blocked << c.net
		}
		'switch' { f.family(c.net, c.who, false, false)!.switch_tool(c.name, c.on)! }
		'network' { return json2.encode(f.network(c.id).thing) }
		'children' { return child_catalog(f.root, c.tools)! }
		'card' {
			args := json2.decode[json2.Any](c.text)!
			return json2.encode(hashish.vroom_mail_card(c.name, c.on, args, c.known)!)
		}
		'fragment' {
			if c.mode == 'share' {
				return json2.encode(hashish.vroom_mail_share(c.known, c.on, c.sub, c.name))
			}
			switches := hashish.VroomToolSettings{present: true}
			if !c.known || !c.on {
				return json2.encode(hashish.vroom_mail_panel(c.id, switches, false, c.on, none)!)
			}
			state := hashish.VroomMailSettings{
				editable: c.role == 'edit'
				value: plugins.MailInbox{c.name, c.steer, c.hidden}
			}
			return json2.encode(hashish.vroom_mail_panel(c.id, switches, false, true, state)!)
		}
		'follow' { return f.follow(c)! }
		'panel' {
			net := f.network(c.id).thing
			flags := f.family(net, 'server', false, false)!.read()!
			bind := fn [f, c] (id string) hashish.VroomMailAccess { return f.access(c.who, 'person', id) }
			edit := f.role(c.who, f.home(net)) == 'admin'
			current := hashish.vroom_mail_settings(f.root, c.id, '', bind) or {
				return json2.encode(hashish.vroom_mail_panel(c.id, flags, edit, f.session(c.id), none)!)
			}
			return json2.encode(hashish.vroom_mail_panel(c.id, flags, edit, true, current)!)
		}
		'share' {
			mut watch := plugins.MailWatch{}
			ref := watch.follow(f.role(c.who, c.id) != 'none', true, f.rows(c.id)) or {
				return json2.encode(hashish.vroom_mail_share(false, false, false, ''))
			}
			if ref.network.thing == '' { return json2.encode('') }
			flags := f.family(ref.network.thing, 'server', false, false)!.read()!
			place := if f.spaces[ref.network.place].parent == '' { 'Global' } else { f.spaces[ref.network.place].name }
			shown := if watch.show(ref, flags) { place } else { '' }
			return json2.encode(hashish.vroom_mail_share(true, f.session(c.id), false, shown))
		}
		'facts' {
			if !f.session(c.id) { return 'null' }
			return '{"name":' + json2.encode(f.spaces[c.id].name) + ',"private":' + f.spaces[c.id].hidden.str() + '}'
		}
		'note' {
			mut watcher := f.notes[c.name] or { plugins.MailWatch{} }
			ref := watcher.follow(f.role(c.who, c.at) != 'none', true, f.rows(c.at))!
			f.notes[c.name] = watcher
			if ref.network.thing == '' { return '{"kind":"none"}' }
			current := f.family(ref.network.thing, 'server', false, false)!.read()!
			if !watcher.show(ref, current) { return '{"kind":"none"}' }
			return '{"kind":"network","thing":' + json2.encode(ref.network.thing) +
				',"place":{"workspace":' + json2.encode(ref.network.place) +
				',"kind":"place","name":' + json2.encode(f.spaces[ref.network.place].name) + '}}'
		}
		'unwatch' {
			if mut watcher := f.notes[c.name] { watcher.close() }
			f.notes.delete(c.name)
		}
		'watchers' { return json2.encode(f.notes.values().map(it.current().network).filter(it.thing != '')) }
		'members' {
			where := if c.party == 'worker' { c.who } else { c.at }
			role := f.role(c.who, where)
			return json2.encode(hashish.vroom_mail_members(c.party, role, role != 'none', !c.sub))
		}
		'callable' {
			family := f.family(f.network(c.who).thing, c.who, true, c.sub)!
			offer := family.offer() or { return '[]' }
			return json2.encode(offer.tools())
		}
		'receiver' {
			return json2.encode(hashish.vroom_mail_receiver(c.known, c.main, c.id, c.tools))
		}
		'settings' {
			bind := fn [f, c] (id string) hashish.VroomMailAccess { return f.access(c.who, c.party, id) }
			state := hashish.vroom_mail_settings(f.root, c.id, c.mode, bind)!
			return json2.encode(state)
		}
		'owed', 'saved', 'sent' { return f.inspect(c)! }
		'reload' { f.held.clear() }
		'list', 'send', 'seed', 'answer', 'stop' {
			mail := f.broker(c.who, c.net, c.op == 'seed')!
			match c.op {
				'list' { return json2.encode(mail.list(c.cursor)!) }
				'answer' { return mail.answer(c.id, c.entries)! }
				'stop' { return mail.stop(c.id)!.str() }
				else { return json2.encode(mail.send(c.id, c.call, c.text, c.steer)!) }
			}
		}
		else { return error('unknown synthetic command') }
	}
	return 'null'
}

fn (mut f World) respond(line string) ! {
	cmd := json2.decode[Command](line)!
	result := f.handle(cmd) or {
		println(json2.encode({'error': err.msg()}))
		flush_stdout()
		return
	}
	println('{"value":' + result + '}')
	flush_stdout()
}

fn main() {
	mut f := &World{root: os.args[1]}
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		f.respond(line) or { panic(err) }
	}
}
