module engine

import hashish.internal.canvas
import hashish.internal.model { digest }
import hashish.internal.roomservice
import hashish.internal.storage
import json2
import os

// Reuse the worker allowlist for the browser service, with the launcher's
// portfolio and optional browser capabilities. No provider credentials,
// arbitrary environment variables or publish authority are inherited.
fn service_plan(session MapSession) roomservice.Plan {
	first := session.sources[0]
	mut env := supervisor_env(first, '')
	env.delete('HASHISH_ROOM_BINDING')
	for name in ['HASHISH_MAP_PORTFOLIO', 'HASHISH_VROOM_WORKERS', 'HASHISH_VROOM_LINKS', 'HOMEDRIVE',
		'HOMEPATH', device_policy_env, switch_file_env] {
		value := os.getenv(name)
		if value != '' { env[name] = value }
	}
	mut identity := []json2.Any{}
	for source in session.sources {
		identity << json2.Any([json2.Any(os.real_path(source.root)), json2.Any(source.product),
			json2.Any(source.host.path), json2.Any(source.host.actor), json2.Any(source.host.approval),
			json2.Any(source.host.user)])
	}
	for key in ['HASHSTACK_ISSUER', 'HASHSTACK_CLIENT_ID', 'HASHSTACK_OAUTH_ORIGINS',
		'HASHISH_VROOM_WORKERS', 'HASHISH_VROOM_LINKS', 'HASHISH_MAP_PORTFOLIO',
		'HASHISH_EXTENSIONS_DIR', device_policy_env, switch_file_env] {
		identity << json2.Any(env[key] or { '' })
	}
	mut args := ['vroom', 'server', '--root=' + first.root]
	if first.host.path != '' { args << '--policy=' + first.host.path }
	return roomservice.Plan{ binding: digest(identity)[7..], args: args, env: env }
}

fn service_command(root string, path string, action string) !json2.Any {
	if action in ['status', 'stop'] {
		return roomservice.manage(root, action, roomservice.Plan{})!
	}
	if action == 'server' {
		mut host := roomservice.acquire(root)!
		defer { host.close() }
		$if !windows {
			os.signal_ignore(.pipe)
		}
		session := map_session(root, harness_host(path), os.getenv('HASHISH_MAP_PORTFOLIO'))!
		binding := service_plan(session).binding
		plugins := configured_plugins()!
		base := storage.startup_image()
		workers := worker_inbox()
		reload := fn [plugins, root, path, binding, base, workers] (ticket roomservice.Ticket) !roomservice.Applied {
			applied := plugins.reload(root, path, binding, base, ticket)!
			if inbox := workers {
				// Check the ticket again on the owner after serializing with
				// outstanding view operations, before releasing the receipt.
				ack := chan bool{cap: 1}
				inbox <- ViewMessage{rollout: ViewRollout{ticket, applied, ack}}
				_ := <-ack
			}
			return applied
		}
		launch_map(session.configured(plugins.settings), canvas.Lifecycle{
			ready: fn [mut host, binding] (port int, key string) ! {
				host.ready(binding, port, key)!
			}
			poll:  fn [mut host, reload] () !bool { return host.poll_changes(reload)! }
		}, workers)!
		return json2.Any(json2.null)
	}
	session := map_session(root, harness_host(path), os.getenv('HASHISH_MAP_PORTFOLIO'))!
	if action != 'apply' {
		plugins := configured_plugins()!
		if action == 'config' { return session.configuration(plugins.settings)! }
	}
	return roomservice.manage(root, action, service_plan(session))!
}
