module engine

import hashish.internal.contracts
import hashish.internal.roomplugins
import hashish.internal.roomservice
import hashish.internal.storage
import json2
import os

const device_policy_env = 'HASHISH_VROOM_DEVICE_POLICY'
const switch_file_env = 'HASHISH_VROOM_CONFIG'

struct PluginSession {
	device   roomplugins.Device
	settings roomplugins.Settings
}

fn configured_plugins() !PluginSession {
	device := roomplugins.device_policy(os.getenv(device_policy_env))!
	policy := device.switches(os.getenv(switch_file_env))!
	return PluginSession{device, roomplugins.settings(policy)}
}

// Every product uses the same device policy. Each source still resolves
// its own OAuth subject, private SQLite preferences and approved skills.
fn (session MapSession) configured(settings roomplugins.Settings) MapSession {
	mut sources := []MapSource{}
	for source in session.sources {
		sources << MapSource{...source, host: Host{...source.host, settings: settings}}
	}
	return MapSession{sources}
}

fn (session MapSession) configuration(settings roomplugins.Settings) !json2.Any {
	inventory := session.handle({
		'tool':    json2.Any('plugins.read')
		'product': session.sources[0].product
		'args':    map[string]json2.Any{}
	})!
	return settings.snapshot().describe(inventory)!
}

// A proposed device change is only compared with startup. A bad user
// file leaves all active switches in force. Reauthorize the entire
// portfolio and recheck the command ticket before committing a swap.
fn (p PluginSession) reload(root string, path string, binding string, base storage.StartupImage,
	ticket roomservice.Ticket) !roomservice.Applied {
	fresh := map_session(root, harness_host(path), os.getenv('HASHISH_MAP_PORTFOLIO'))!
	if service_plan(fresh).binding != binding { return error('Vroom session changed') }
	mut valid := false
	mut required, mut deny := false, false
	if next := roomplugins.device_policy(os.getenv(device_policy_env)) {
		valid = true
		required, deny = p.device.changes(next)
	}
	pending := roomservice.Applied{
		policy:   contracts.policy_pending(valid, required, deny)
		required: required
		deny:     deny
		base:     base.changed()
	}
	next := p.device.switches(os.getenv(switch_file_env)) or { return pending }
	return roomservice.Applied{
		...pending
		compared: true
		reloaded: p.settings.replace(next, ticket.current())
		rejected: next.rejected()
	}
}
