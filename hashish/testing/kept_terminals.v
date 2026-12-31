module testing

// Port of Roam test/kept-terminals.ts (MIT, docs/vroom/PI-LICENSE).
// The test owns this workspace and a separate connection for teardown.
// Resource errors must never prevent other resources from being closed.
import hashish.internal.model

pub fn close_terminal_scope(workspace string, resources []Cleanup, list fn (string) ![]string,
	close fn (string, string) !) ! {
	if !model.valid_uuid(workspace) { return error(unavailable) }
	scope := 'pi.terminals.kept:' + workspace
	mut failed := []string{}
	for i, stop in resources {
		stop() or { failed << 'resource-' + i.str() }
	}
	ids := list(scope) or {
		failed << 'list'
		[]string{}
	}
	for i, id in ids {
		if id == '' || id.len > 256 || id.contains_u8(0) {
			failed << 'terminal-' + i.str()
			continue
		}
		close(scope, id) or { failed << 'terminal-' + i.str() }
	}
	if failed.len > 0 {
		return CaseFailure{ name: 'terminal teardown', report: CaseReport{ failed: failed } }
	}
}
