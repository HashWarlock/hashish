module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2

fn deployment_failures(failed []FailedPlugin) []json2.Any {
	mut rows := []json2.Any{}
	for issue in failed {
		rows << json2.Any({
			'plugin': json2.Any(issue.plugin)
			'lines':  model.strings_any(issue.lines)
		})
	}
	return rows
}

fn deployment_hosts(view FailureView) []json2.Any {
	mut hosts := []json2.Any{}
	for row in view.hosts {
		mut name := {
			'kind': json2.Any(row.host.kind)
		}
		if row.host.kind == 'session' { name['session'] = json2.Any(row.host.session) }
		hosts << json2.Any({
			'host':   json2.Any(name)
			'failed': deployment_failures(row.failed)
		})
	}
	return hosts
}

fn (s &DeploymentState) dirty() []string {
	mut dirty := []string{}
	mut names := s.saved.items.keys()
	for k in s.sent.items.keys() { if k !in s.saved.items { names << k } }
	for k in names {
		saved := s.saved.items[k]
		prior := s.sent.items[k]
		if contracts.deployment_dirty(k in s.saved.items, k in s.sent.items, saved.digest == prior.digest, s.retry[k]) {
			dirty << k
		}
	}
	dirty.sort()
	return dirty
}

fn (s &DeploymentState) snapshot() !string {
	view := s.faults.snapshot()
	mut plugins := []json2.Any{}
	for _, item in s.saved.items { plugins << item.row }
	mut last := json2.Any(json2.null)
	if s.last != 'null' { last = source_body(s.last)! }
	mut applied := map[string]json2.Any{}
	applied['server'] = json2.Any(s.server.rows())
	applied['web'] = json2.Any(s.web.rows())
	for _, host in s.workers { applied['session:' + host.session] = json2.Any(host.rows()) }
	raw := model.encode({
		'revision':   json2.Any(s.revision)
		'lastApply':  last
		'supervised': false
		'deployment': json2.Any({
			'term':     json2.Any(s.journal.term)
			'stage':    s.stage
			'failures': view.revision
		})
		'discovery':  json2.Any({
			'plugins':  json2.Any(plugins)
			'problems': s.saved.problems
		})
		'applied':    json2.Any({
			'kinds': json2.Any(applied)
		})
		'failures':   deployment_hosts(view)
		'marks':      json2.Any({
			'dirty':   json2.Any(model.strings_any(s.dirty()))
			'install': []json2.Any{}
			'restart': []json2.Any{}
			'base':    []json2.Any{}
		})
	})
	if raw.len > 1048576 || !s.granted() { return error(owner_unavailable) }
	return raw
}

fn (host DeploymentHost) rows() []json2.Any {
	mut rows := []json2.Any{}
	for plugin, item in host.running {
		rows << json2.Any({
			'plugin': json2.Any(plugin)
			'root':   item.root
			'dir':    item.dir
		})
	}
	return rows
}
