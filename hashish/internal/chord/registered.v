module chord

// Registered script format from Pi Chord surfaces/registered.ts (MIT,
// docs/vroom/PI-LICENSE). The trusted build supplies the approvals and
// source expressions independently. No request may edit either set.
import crypto.sha256
import encoding.base64
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { sha, valid_digest }
import json2

pub struct FacetPin {
pub:
	plugin string
	digest string
}

pub struct FacetScript {
pub:
	plugin string
	source string
}

pub struct RegisteredScripts {
	entries []json2.Any
	bodies  map[string]string
}

// A short namespaced identifier can be one path component verbatim.
fn facet_name(name string) bool {
	if name.len < 3 || name.len > 128 || !name.contains('.') { return false }
	for part in name.split('.') {
		if part == '' || part[0] < `a` || part[0] > `z`
			|| !part.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-` || it == `_`) {
			return false
		}
	}
	return true
}

pub fn registered_scripts(pins []FacetPin, scripts []FacetScript) !RegisteredScripts {
	if !contracts.facet_set(pins.len, scripts.len) { return error('Incomplete facet set') }
	mut expected := map[string]string{}
	for pin in pins {
		if !contracts.facet_pin(facet_name(pin.plugin), valid_digest(pin.digest), pin.plugin in expected) {
			return error('Invalid facet approval')
		}
		expected[pin.plugin] = pin.digest
	}
	mut entries := []json2.Any{}
	mut bodies := map[string]string{}
	mut used := map[string]bool{}
	for script in scripts {
		name := script.plugin
		source := script.source
		digest := expected[name] or { '' }
		bounded := source.len <= 1048576
		if !contracts.facet_source(name in expected, name in used, bounded && sha(source) == digest,
			bounded && utf8.validate_str(source) && !source.contains('\x00'), source.len) {
			return error('Unapproved facet script')
		}
		used[name] = true
		// Keep the closing call on a separate line after a source map comment.
		wrapped := 'chordFacet(' + json2.encode(name) + ',' + json2.encode(digest) + ',' + source + '\n);\n'
		url := '/facets/' + name + '/' + digest[7..] + '.js'
		bodies[url] = wrapped
		entries << json2.Any({
			'name':      json2.Any(name)
			'digest':    json2.Any(digest)
			'url':       json2.Any(url)
			'integrity': json2.Any('sha256-' + base64.encode(sha256.sum(wrapped.bytes())))
		})
	}
	return RegisteredScripts{entries, bodies}
}

// Return an immutable serialization. The loader receives public asset
// identities and integrity values, never source code from the product.
pub fn (scripts RegisteredScripts) manifest() string {
	return json2.encode(scripts.entries)
}

pub fn (scripts RegisteredScripts) fetch(host_ok bool, method string, url string) ?string {
	if !contracts.facet_route(host_ok, method == 'GET', url in scripts.bodies) { return none }
	return scripts.bodies[url] or { none }
}
