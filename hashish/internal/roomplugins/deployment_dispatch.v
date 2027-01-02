module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2

fn deployment_reply(raw string, requested map[string]bool) ![]FailedPlugin {
	data := source_body(raw)!
	if data.as_map().len != 1 || source_value(data, 'failed') !is []json2.Any {
		return error(owner_invalid)
	}
	mut issues := []FailedPlugin{}
	mut seen := map[string]bool{}
	for item in source_list(data, 'failed') {
		plugin := source_text(item, 'plugin')
		lines := source_list(item, 'lines')
		if item !is map[string]json2.Any || item.as_map().len != 2 || plugin !in requested || plugin in seen || lines.any(it !is string) {
			return error(owner_invalid)
		}
		seen[plugin] = true
		issues << FailedPlugin{plugin, lines.map(it.str())}
	}
	check_failures(issues)!
	return issues
}

// Compute each host's delta against what it actually accepted. In
// particular, rolling back to its current bytes clears a failed edit
// without invoking that host again. Other workers may still need a retry.
fn (s &DeploymentState) dispatch(mut host DeploymentHost, plan DeploymentPlan, only string) !bool {
	mut targets := map[string]DeploymentArtifact{}
	for plugin, folder in plan.items {
		if facet := folder.facets[host.kind] { targets[plugin] = facet }
	}
	mut names := targets.keys()
	for plugin in host.running.keys() { if plugin !in targets { names << plugin } }
	names.sort()
	mut put := []json2.Any{}
	mut remove := []string{}
	mut requested := map[string]bool{}
	for plugin in names {
		item := targets[plugin]
		match contracts.deployment_change(only == '' || only == plugin, plugin in host.running, plugin in targets, host.running[plugin] == item) {
			1 {
				put << json2.Any({
					'plugin':         json2.Any(plugin)
					'digest':         item.digest
					'name':           item.claim
					'manifestDigest': item.manifest
					'root':           item.root
					'dir':            item.dir
				})
				requested[plugin] = true
			}
			2 { remove << plugin }
			else {}
		}
	}
	mut failures := []FailedPlugin{}
	if only != '' { failures << host.failed.filter(it.plugin != only) }
	touched := put.len + remove.len > 0
	if touched {
		s.current()!
		input := model.encode({
			'term':        json2.Any(s.journal.term)
			'seq':         s.journal.seq
			'grant':       s.grant
			'kind':        host.kind
			'session':     host.session
			'incarnation': host.incarnation
			'load':        put
			'remove':      model.strings_any(remove)
		})
		raw := s.mount(input) or { return error(owner_unavailable) }
		s.current()!
		failures << deployment_reply(raw, requested)!
		check_failures(failures)!
	}
	for plugin in names {
		if only != '' && plugin != only { continue }
		status := contracts.deployment_result(plugin in host.running, plugin in targets, plugin in requested, failures.any(it.plugin == plugin))
		if status == 2 { host.running[plugin] = targets[plugin] }
		if status == 0 { host.running.delete(plugin) }
	}
	host.failed = failures
	return touched
}

fn (mut s DeploymentState) boot_server() ! {
	mut server := DeploymentHost{ kind: 'server' }
	s.dispatch(mut server, s.sent, '')!
	s.faults.server_reported(server.failed)!
	s.server = server
}

fn (mut s DeploymentState) boot_web() ! {
	mut web := DeploymentHost{ kind: 'web' }
	s.dispatch(mut web, s.sent, '')!
	s.faults.web_started(web.running.keys(), web.failed)!
	s.web = web
}

fn (mut s DeploymentState) stage_host(mut host DeploymentHost, mut rows []json2.Any) ! {
	before := host.running.clone()
	touched := s.dispatch(mut host, s.next, s.select_only)!
	name := if host.kind == 'worker' { host.session } else { host.kind }
	match host.kind {
		'server' { s.faults.server_reported(host.failed)! }
		'web' {
			if s.faults.started {
				mut added := []string{}
				mut changed := []string{}
				mut removed := []string{}
				for k, v in host.running {
					if k !in before {
						added << k
					} else if before[k] != v {
						changed << k
					}
				}
				for k in before.keys() { if k !in host.running { removed << k } }
				s.faults.web_reported(host.failed, PublishedScripts{added, changed, removed})!
			} else {
				s.faults.web_started(host.running.keys(), host.failed)!
			}
		}
		else {
			if s.notified[host.session] == host.incarnation {
				s.faults.worker(host.session, 'reloaded', host.incarnation, host.failed)!
			}
		}
	}
	for issue in host.failed { s.retry[issue.plugin] = true }
	if touched {
		rows << json2.Any({
			'kind':   json2.Any('reloaded')
			'host':   name
			'failed': deployment_failures(host.failed)
		})
	}
}

fn (mut s DeploymentState) deliver_stage(stage string) ![]json2.Any {
	mut rows := []json2.Any{}
	match stage {
		'server' {
			if s.select_only == '' { s.retry.clear() } else { s.retry.delete(s.select_only) }
			mut server := s.server
			s.stage_host(mut server, mut rows)!
			s.server = server
		}
		'workers' {
			s.worker_plan = s.next
			for id in s.workers.keys() {
				mut worker := s.workers[id] or { return error(owner_invalid) }
				s.stage_host(mut worker, mut rows)!
				s.workers[id] = worker
			}
		}
		'web' {
			mut web := s.web
			s.stage_host(mut web, mut rows)!
			s.web = web
		}
		else { return error(owner_invalid) }
	}
	return rows
}
