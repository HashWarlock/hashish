module pluginworker

// Roam's canonical source keys and allowSources decision, adapted for
// prebuilt V workers. See docs/vroom/PI-LICENSE. Nothing here resolves a
// URL or installs a package. The trusted operator supplies the provenance.
import hashish.internal.pluginorigin
import hashish.internal.model { digest }
import json2

pub struct OriginPolicy {
pub:
	source      string @[required]
	allow       ?[]string
	own_folders bool = true
}

// An origin-bound approval is distinct from a direct worker grant, even
// when both installations contain the very same bytes.
fn scoped_binding(source string, principal string, product string, room string, spec Spec) !string {
	key := binding(principal, product, room, spec)!
	return digest(json2.Any({
		'protocol': json2.Any('hashish.vroom.host.1')
		'origin':   source
		'worker':   key
	}))
}

pub fn host_binding(policy OriginPolicy, principal string, product string, room string, spec Spec) !string {
	if !policy.admits() { return error(unavailable) }
	return scoped_binding(policy.source, principal, product, room, spec)!
}

pub fn (policy OriginPolicy) admits() bool {
	return pluginorigin.admits(policy.source, policy.allow, policy.own_folders)
}
