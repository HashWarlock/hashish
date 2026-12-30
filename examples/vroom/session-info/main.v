module main

// Offline review with synthetic entries. Log counts and outcomes only.
import hashish
import os
import rand

struct Grant {
mut:
	configure bool
}

fn review() ! {
	root := os.join_path(os.temp_dir(), 'vroom-review-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut grant := &Grant{}
	host := hashish.VroomConversationHost{
		authorize: fn [mut grant] (operation string, target string) bool {
			return match operation {
				'session' { target == 'billing' }
				'read', 'append', 'create' { target == '1' }
				'configure' { target == '1' && grant.configure }
				else { false }
			}
		}
	}
	first := hashish.open_vroom_conversations(root, 'billing', 'create', 'review', host)!
	defer { first.close() }
	room := first.root(hashish.VroomConversationOptions{})!
	id := first.append(room, 'Review the invoice export')!
	first.append(room, 'Check the retention policy')!
	if _ := hashish.vroom_session_info(first, room) { return error('Unexpected debug access') }
	println('Billing  | Transcript access alone could not open Session Info.')
	grant.configure = true
	info := hashish.vroom_session_info(first, room)!
	mut timeline := info.timeline()
	defer { timeline.close() }
	history := timeline.refresh()!.as_map()['trace']!
	count := history.as_map()['runs']!.as_array().len
	if count != 2 { return error('Missing runs') }
	mut panel := info.panel()
	panel.select_entry(id)!
	if panel.show()!.as_map()['id']!.i64() != id { return error('Wrong entry') }
	panel.hide()
	println('Review   | ' + count.str() + ' runs. One entry opened on demand and closed.')
	first.close()
	next := hashish.open_vroom_conversations(root, 'billing', 'write', 'review', host)!
	defer { next.close() }
	if info.active() { return error('Stale reader') }
	fresh := hashish.vroom_session_info(next, room)!
	if fresh.trace(0, 200)! != history { return error('Trace changed after restart') }
	println('Restart  | Both runs recovered. The old reader expired.')
	grant.configure = false
	if _ := fresh.entry(id) { return error('Withdrawn grant still active') }
	println('Access   | Revocation blocked the next read.')
}

fn main() {
	review() or { panic(err) }
}
