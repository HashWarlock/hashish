module roomplugins

import hashish.internal.model
import json2
import os
import rand

// Test-only duplex worker. Discovery and the facet runner are local. V
// owns the panel, application order, journal, version and failure state.
fn deployment_mount_line(text string) !string {
	println('{"mount":' + text + '}')
	flush_stdout()
	raw := os.get_raw_line()
	if raw.len == 0 { return error(owner_unavailable) }
	return raw.trim_space()
}

fn deployment_test_view(panel OwnerPanel) !OwnerView {
	view := panel.hold('person', model.sha('owner'))!
	for name in ['plugins', 'problems', 'failing'] { view.watch(name, true)! }
	return view
}

fn deployment_message(h PluginDeployment, view OwnerView, mut events map[string]DeploymentNotice, data json2.Any) !string {
	op := source_text(data, 'op')
	session := source_text(data, 'session')
	match op {
		'inspect' { return h.inspect(model.encode(source_value(data, 'plan')))!.str() }
		'snapshot' {
			raw := source_body(h.snapshot()!)!
			patch := source_body(view.poll()!)!
			return model.encode({
				'raw':   raw
				'patch': patch
			})
		}
		'begin' { return h.begin(source_value(data, 'revision').int(), '', '')!.str() }
		'step' { h.step(source_value(data, 'ticket').int(), source_text(data, 'stage'))! }
		'page' { h.start_web()! }
		'start', 'stop' {
			notice := if op == 'start' {
				h.start_worker(session)!
			} else {
				h.stop_worker(session, source_value(data, 'incarnation').i64())!
			}
			key := notice.incarnation.str() + '-' + op
			events[key] = notice
			return model.encode({
				'incarnation': json2.Any(notice.incarnation)
				'key':         key
			})
		}
		'publish' {
			key := source_text(data, 'key')
			notice := events[key] or { return error(owner_invalid) }
			notice.publish()!
			events.delete(key)
		}
		'owner' {
			return view.call(source_text(data, 'method'), model.encode(source_value(data, 'args')))!
		}
		'command' {
			reply := source_body(view.call('apply', '{}')!)!
			last := source_value(source_body(h.snapshot()!)!, 'lastApply')
			if source_value(last, 'seq').int() != source_value(reply, 'seq').int() {
				return error(owner_invalid)
			}
			answer := apply_lines(last, 'restart', map[string]string{})!
			mut fields := last.as_map().clone()
			fields['lines'] = json2.Any(model.strings_any(answer.lines))
			return model.encode(fields)
		}
		else { return error(owner_invalid) }
	}
	return '{}'
}

fn test_deployment_bridge() ! {
	if os.getenv('HASHISH_DEPLOYMENT_TEST') != '1' {
		dir := os.join_path(os.temp_dir(), 'deployment-' + rand.uuid_v4())
		os.mkdir(dir, mode: 0o700)!
		defer { os.rmdir_all(dir) or {} }
		h := plugin_deployment(dir, 'product', model.sha('owner'), fn () i64 { return 1 }, fn (_ string) !string {
			return '{"failed":[]}'
		}, '{"plugins":[],"problems":[]}')!
		defer { h.close() }
		panel := h.owner_panel()!
		defer { panel.close() }
		view := deployment_test_view(panel)!
		assert view.call('apply', '{}')! == '{"seq":1}'
		assert source_value(source_value(source_body(view.poll()!)!, 'lastApply'), 'seq').int() == 1
		return
	}
	plan := os.get_raw_line().trim_space()
	h := plugin_deployment(os.getenv('HASHISH_DEPLOYMENT_ROOT'), 'product', model.sha('owner'), fn () i64 {
		return 1
	}, deployment_mount_line, plan)!
	defer { h.close() }
	mut panel := h.owner_panel()!
	defer { panel.close() }
	mut view := deployment_test_view(panel)!
	mut events := map[string]DeploymentNotice{}
	println('{"reply":true}')
	flush_stdout()
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		data := source_body(line)!
		if source_text(data, 'op') == 'reconnect' {
			panel.close()
			panel = h.owner_panel()!
			view = deployment_test_view(panel)!
			println('{"reply":true}')
			flush_stdout()
			continue
		}
		reply := deployment_message(h, view, mut events, data) or {
			println(model.encode({
				'problem': json2.Any(err.msg())
			}))
			flush_stdout()
			continue
		}
		println('{"reply":' + reply + '}')
		flush_stdout()
	}
}
