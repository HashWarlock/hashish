module roomplugins

import hashish.internal.contracts
import hashish.internal.model

// A snapshot retains package and document fingerprints, never registry
// settings, scripts or lockfile contents. Group keys are layer-relative.
struct InstallSnapshot {
	catalog []Plugin
	sources map[string]string
	members map[string]InstallMember
	groups  map[string][]string
	locks   map[string]bool
	files   map[string]string
}

fn (h &InstallHost) discover() !InstallSnapshot {
	folders := read_folders(h.root, h.scope.layer, 'own') or { return error(install_refused) }
	if folders.len != h.scope.plugins.len { return error(install_refused) }
	candidates := folders.map(observe(it))
	verdicts := judge_folders(candidates, stacked(folders))
	mut reader := InstallReader{ root: h.root, layer: h.scope.layer }
	mut catalog := []Plugin{}
	mut sources := map[string]string{}
	mut members := map[string]InstallMember{}
	mut groups := map[string][]string{}
	mut dirs := map[string][]string{}
	for i, f in folders {
		v := local_verdict(f, verdicts[i])
		if v.kind != 'chosen' || v.claim !in h.scope.plugins || v.claim in members {
			return error(install_refused)
		}
		value := model.parse_json(f.manifest) or { return error(install_refused) }
		if !model.unique_json_keys(f.manifest, value) { return error(install_refused) }
		manifest := candidates[i].manifest
		catalog << Plugin{
			name:       v.claim
			requires:   manifest.requires
			default_on: manifest.default_on
			facets:     f.facets
			layer:      f.layer
		}
		sources[v.claim] = model.sha([f.name, f.manifest, f.maker, f.facets.join('/')].join('\x00'))
		member := reader.member(v.claim, f)!
		members[v.claim] = member
		// A folder without a package shares no install with other folders.
		top := if member.top == '' { '\x00' + v.claim } else { member.top }
		groups[top] << v.claim
		if member.top != '' {
			if top !in dirs { dirs[top] = [top] }
			if member.dir !in dirs[top] { dirs[top] << member.dir }
		}
	}
	mut locks := map[string]bool{}
	for top, names in dirs {
		locks[top] = reader.locked(top, names)!
	}
	mut files := map[string]string{}
	for path, doc in reader.docs { files[path] = doc.digest }
	return InstallSnapshot{catalog, sources, members, groups, locks, files}
}

// Missing is distinct from a version of "". First observations last
// until host restart, even across switches and changes to external lists.
fn (m InstallMember) observe_versions(mut loaded map[string]InstalledVersion) !bool {
	mut changed := false
	for dep in m.externals {
		key := m.dir + '\x00' + dep
		current := m.versions[dep] or { return error(install_refused) }
		first := loaded[key]
		if contracts.install_changed(true, key in loaded, first.present, current.present,
			first.value == current.value) {
			changed = true
		}
		if key !in loaded {
			if loaded.len >= 4096 { return error(install_refused) }
			loaded[key] = current
		}
	}
	return changed
}

fn (m InstallMember) build(facets []string) InstallBuild {
	mut versions := map[string]string{}
	mut missing := []string{}
	for name, v in m.versions {
		if v.present { versions[name] = v.value } else { missing << name }
	}
	missing.sort()
	return InstallBuild{m.name, facets.clone(), m.digest, versions, missing}
}

fn (s InstallSnapshot) stamp(names []string) string {
	mut parts := []string{}
	for name in names {
		m := s.members[name]
		parts << [name, m.dir, m.top, m.digest]
	}
	return model.sha(parts.join('\x00'))
}

fn (s InstallSnapshot) selection(scope InstallScope, switches map[string]bool, target string, on bool,
	same bool) ![]State {
	proposed := if target == '' { []string{} } else { [target] }
	// Required folders are explicit startup bases. Administrator pins
	// still cannot be satisfied by a local copy in the regular planner.
	plan := Plan{ base: scope.required.map(Base{ name: it }), switches: switches, plugins: proposed, on: on }
	selected := preview(s.catalog, plan)
	if target != '' {
		if !contracts.install_target(target in s.members, same, selected.problems.len == 0,
			selected.also.len) {
			return error('Review plugin changes before Apply')
		}
	} else if !same || selected.problems.len > 0 {
		return error(install_refused)
	}
	return selected.states
}
