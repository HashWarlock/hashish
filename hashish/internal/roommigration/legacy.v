module roommigration

// Frozen value readers from apps/roam/src/migrate/legacy.ts, MIT.
// See docs/vroom/PI-LICENSE. Inputs and outputs never appear in reports.
import hashish.internal.model { field, str_field }
import json2

const readers = [
	'pi.sessions.agents.location',
	'pi.sessions.conversations.location',
	'pi.sessions.settings.location',
	'pi.terminals.terminals.location',
	'pi.sessions.defaults.defaults',
	'pi.things.kind-forms.ticks',
	'pi.radius.models-lists.entry',
	'pi.html-widgets.errors.errors',
	'pi.mcp.servers',
	'pi.radius.remote',
	'pi.radius.global-sign-in',
	'pi.radius.linked-provider',
	'pi.secrets.vault-custody',
	'pi.ssh.hosts',
	'pi.subagents.switches',
	'pi.control.switches',
	'pi.harness.switches',
	'pi.subagents.delivered',
	'pi.sessions.session',
	'pi.commands.keys',
]

fn object(value json2.Any) !map[string]json2.Any {
	if value !is map[string]json2.Any { return error(invalid) }
	return value.as_map().clone()
}

fn legacy(key string, value json2.Any, version int) !json2.Any {
	if version < 1 || key !in readers { return error(invalid) }
	if key.ends_with('.location') { return value }
	if key == 'pi.html-widgets.errors.errors' { return json2.Any([]json2.Any{}) }
	if key == 'pi.things.kind-forms.ticks' && value is json2.Null { return value }
	mut row := object(value)!
	match key {
		'pi.sessions.defaults.defaults' {
			location := row['location']!
			if location !is json2.Null {
				row['location'] = {
					'kind':     json2.Any('folder')
					'location': location
				}
			}
		}
		'pi.things.kind-forms.ticks' {
			if version == 1 {
				ticks := row['ticks']!
				if ticks !is []json2.Any { return error(invalid) }
				mut next := []json2.Any{}
				for tick in ticks.as_array() {
					mut entry := object(tick)!
					entry['here'] = false
					next << json2.Any(entry)
				}
				row['ticks'] = next
			}
			row['placeAtLeast'] = json2.null
		}
		'pi.radius.models-lists.entry' {
			checked := field(row, 'checkedAt')
			return json2.Any({
				'models':    row['models']!
				'checkedAt': if checked is json2.Null { json2.Any(0) } else { checked }
				'source':    row['source']!
			})
		}
		'pi.mcp.servers' {
			if version == 1 {
				token := field(row, 'secret')
				retired := field(row, 'retired')
				row = {
					'transport': row['transport']!
					'token':     if token is json2.Null { json2.Any('') } else { token }
					'retired':   if retired is json2.Null {
						json2.Any([]json2.Any{})
					} else {
						retired
					}
				}
			}
			if version <= 2 { row['source'] = '' }
			if version <= 4 { row['alias'] = '' }
			row['life'] = 'legacy'
		}
		'pi.radius.remote' {
			mut registration := row['registration']!
			if version == 1 && registration !is json2.Null {
				mut data := object(registration)!
				data['addresses'] = json2.null
				registration = data
			}
			return json2.Any({
				'on':           row['on']!
				'registration': registration
				'name':         json2.null
			})
		}
		'pi.radius.global-sign-in' {
			return json2.Any({
				'state':    row['state']!
				'consumed': json2.null
			})
		}
		'pi.radius.linked-provider' {
			place := object(row['place']!)!
			if str_field(place, 'kind') == 'made' {
				return json2.Any({
					'on':    row['on']!
					'place': json2.Any({
						'kind':  json2.Any('going')
						'thing': place['thing']!
					})
				})
			}
		}
		'pi.secrets.vault-custody' {
			return json2.Any({
				'primaryVault':    field(row, 'active')
				'activeMigration': json2.null
			})
		}
		'pi.ssh.hosts' { return legacy_host(row)! }
		'pi.subagents.switches' {
			return json2.Any({
				'enabled':  row['enabled']!
				'disabled': []json2.Any{}
			})
		}
		'pi.control.switches' { return json2.Any({
			'value': row['value']!
		}) }
		'pi.harness.switches' {
			list := row['value']!
			if list !is []json2.Any { return error(invalid) }
			mut names := []json2.Any{}
			for name in list.as_array() {
				if name !is string { return error(invalid) }
				names << if name.str() == 'ask_role' { json2.Any('ask_elevation') } else { name }
			}
			return json2.Any({
				'value': json2.Any(names)
			})
		}
		'pi.subagents.delivered' {
			main := json2.Any({
				'answer': row['delivered']!
				'stops':  if version == 2 { row['stops']! } else { json2.Any(0) }
			})
			return json2.Any({
				'senders': json2.Any({
					'main': main
				})
			})
		}
		'pi.sessions.session' { row['main'] = '1' }
		'pi.commands.keys' {
			for command, item in row {
				mut change := object(item)!
				if 'add' !in change { continue }
				add := change['add']!
				if add !is []json2.Any { return error(invalid) }
				mut kept := []json2.Any{}
				for entry in add.as_array() {
					if entry is string {
						kept << entry
					} else {
						before := object(entry)!
						mut after := {
							'key': before['key']!
						}
						if 'args' in before { after['args'] = before['args']! }
						kept << json2.Any(after)
					}
				}
				change['add'] = kept
				row[command] = change
			}
		}
		else { return error(invalid) }
	}
	return json2.Any(row)
}

fn legacy_host(row map[string]json2.Any) !json2.Any {
	before := object(row['address']!)!
	mut address := {
		'host': before['host']!
	}
	for name in ['port', 'user'] {
		if name in before { address[name] = before[name]! }
	}
	key := object(before['key']!)!
	mut login := {
		'kind': json2.Any('system')
	}
	if str_field(key, 'kind') == 'managed' {
		login = {
			'kind':      json2.Any('managed')
			'token':     row['token']!
			'publicKey': row['publicKey']!
		}
	} else if 'identityFile' in key {
		login['identityFile'] = key['identityFile']!
	}
	return json2.Any({
		'address':  json2.Any(address)
		'hostKeys': row['hostKeys']!
		'signIn':   json2.Any(login)
		'revision': row['revision']!
		'retired':  row['retired']!
	})
}
