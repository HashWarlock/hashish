module roommodels

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import json2

// Snapshot the authorized catalog revision, not credentials. A replay must
// still have the same actor, place, offer incarnation and provider grants.
pub fn (w Worker) code_tools() ![]durable.CodeTool {
	names := w.tools()
	mut catalog := ''
	if names.any(operation(it) <= 3) { catalog = w.catalog()!.binding }
	mut tools := []durable.CodeTool{}
	for name in names {
		op := operation(name)
		expected := if op <= 3 { catalog } else { '' }
		identity := model.sha([w.offer.binding(), expected, w.host.uploads].join('\x00'))
		tools << durable.CodeTool{
			name:         name
			version:      1
			script:       true
			replay_safe:  contracts.model_call_replay(op)
			binding:      identity
			image_output: op == 3
			available:    fn [w, name, expected] (actor string, product string, room string) bool {
				if actor != w.scope.principal || product != w.scope.product || room != w.scope.room
					|| !w.held(name) {
					return false
				}
				if expected == '' { return true }
				index := w.catalog() or { return false }
				return expected == index.binding
			}
			accept:       fn [w, op] (args json2.Any) bool {
				return accepts(op, args, w.scope.thing)
			}
			execute:      fn [w, name, expected] (id string, args json2.Any) !json2.Any {
				r := w.invoke(id, name, args, expected)!
				// Keep binary data out of the bounded durable code journal.
				// The scoped host has the original bytes at the returned paths.
				return r.shown
			}
		}
	}
	return tools
}
