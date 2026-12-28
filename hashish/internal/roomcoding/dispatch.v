module roomcoding

import encoding.base64
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.roomenv
import json2
import os

// Describe files separately from the user's words. The model receives
// no bytes by default. It must request an authorized file explicitly.
fn (s Conversation) turn_host(work ?&Work) durable.TurnHost {
	return durable.TurnHost{
		model:      s.address.defaults.model
		version:    1
		sequential: true
		authorize:  fn [work] (action string, target string) bool {
			w := work or { return false }
			return w.current(action, target)
		}
		generate:   fn [work, s] (request json2.Any) !json2.Any {
			w := work or { return error(unavailable) }
			if !w.current('model', s.address.defaults.model) { return error(unavailable) }
			mut input := request.as_map().clone()
			mut files := []json2.Any{}
			for slot in s.files {
				files << json2.Any({
					'name':  json2.Any(slot.file.name)
					'bytes': slot.file.bytes
				})
			}
			input['uploads'] = files
			return w.project.owner.binding.host.generate(s.address, json2.Any(input)) or { return error(unavailable) }
		}
	}
}

fn (s Conversation) path(name string, args json2.Any) !string {
	if args !is map[string]json2.Any || args.as_map().len != 1 { return error(unavailable) }
	path := model.str_field(args.as_map(), 'path')
	if name == 'read_upload' && path in s.bytes { return path }
	if name != 'read' || path.len !in 1 .. 1025 || os.is_abs_path(path) || path.contains_any(':\\')
		|| path.split('/').any(it in ['', '.', '..', '.hashstack'] || !title(it)) {
		return error(unavailable)
	}
	return path
}

fn (s Conversation) tools(work ?&Work) []durable.TurnTool {
	mut tools := []durable.TurnTool{}
	for name in ['read', 'read_upload'] {
		if name == 'read_upload' && s.files.len == 0 { continue }
		tools << durable.TurnTool{
			name:        name
			version:     1
			replay_safe: true
			accept:      fn [s, name] (args json2.Any) bool {
				s.path(name, args) or { return false }
				return true
			}
			execute:     fn [s, work, name] (_ string, args json2.Any) !json2.Any {
				w := work or { return error(unavailable) }
				path := s.path(name, args)!
				if !w.current(name, path) { return error(unavailable) }
				text := if name == 'read' {
					w.env.project_text(path) or { return error(unavailable) }
				} else {
					base64.decode(s.bytes[path]!).bytestr()
				}
				if !w.current(name, path) || !utf8.validate_str(text) || text.contains_u8(0)
					|| text.trim_space() == '' || text.len > 2048 || model.encode(text).len > 2000 {
					return error(unavailable)
				}
				return {
					'text': json2.Any(text)
				}
			}
		}
	}
	return tools
}

// Remember the dependencies of every accepted tool call, including
// pending calls. Reauthorization covers the whole conversation on reuse.
fn (mut s Conversation) reduce_step(reply string) ! {
	s.turn = s.turn.apply_reply(s.turn_host(none), s.tools(none), reply)!
	if s.turn.phase() != 2 { return }
	s.reads = s.reads.clone()
	for call in s.turn.pending_calls() {
		name := model.str_field(call.as_map(), 'name')
		path := s.path(name, model.field(call.as_map(), 'arguments'))!
		if name == 'read' && path !in s.reads {
			if s.reads.len >= 64 { return error(unavailable) }
			s.reads << path
		}
	}
}

struct Work {
	project Workspace
	env     roomenv.Environment
	session Conversation
}

fn (w Work) current(action string, target string) bool {
	mut r := w.project.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	s := r.state.get(w.session.address.session) or { return false }
	if !r.can_publish(w, s) || !r.binding.ok(s.address, action, target) { return false }
	return action != 'read' || w.env.can_read(target)
}

fn (r &Runner) can_publish(w Work, s Conversation) bool {
	observed := w.env.placement() or { return false }
	before := w.session
	return contracts.coding_publish(!r.closing, r.active() && r.binding.check(s, 'step', ''),
		observed == s.pin && s.address == before.address, before.turn.run(), s.turn.run(),
		before.turn.phase(), s.turn.phase())
}

fn (p Workspace) begin(id string) !&Work {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	s := r.state.get(id)!
	if id in r.busy || !s.placed || s.turn.phase() !in [1, 2] || !r.active()
		|| !r.binding.check(s, 'step', '') {
		return error(unavailable)
	}
	env := r.binding.environment(s.address.defaults)!
	r.busy[id] = true
	return &Work{p, env, s}
}

fn (p Workspace) end(id string) {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	r.busy.delete(id)
	r.release()
}

// One callback round at a time per session. A follow-up may commit
// concurrently, but the active run and its placement must still match.
pub fn (p Workspace) step(id string) !View {
	w := p.begin(id)!
	defer { p.end(id) }
	before := w.session
	reply := before.turn.dispatch(before.turn_host(w), before.tools(w)) or { return error(unavailable) }
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	actual := r.state.get(id)!
	if !r.can_publish(w, actual) { return error(unavailable) }
	r.publish(Event{
		op:      'step'
		session: id
		pin:     before.pin
		run:     before.turn.run()
		phase:   before.turn.phase()
		data:    reply
	})!
	return r.state.get(id)!.view()
}
