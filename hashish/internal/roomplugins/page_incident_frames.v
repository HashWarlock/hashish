module roomplugins

// Pi Roam src/page-errors.ts and src/page-errors-store.ts. Only the
// fixture host supplies source positions. Browser data never names a
// plugin, a person or a role. Do not fetch URLs from a stack.
import encoding.utf8
import hashish.internal.model { encode, sha }
import json2
import net.urllib

pub struct PageLocation {
pub:
	plugin   string
	digest   string
	source   string
	line     i64
	column   i64
	name     string
	declared string
}

pub type PageLookup = fn (url string, line i64, column i64, name string) ?PageLocation

pub struct PageSymbols {
pub:
	scripts map[string]string
	resolve ?PageLookup
}

struct IncidentFrame {
	function string
	url      string
	line     i64
	column   i64
}

struct IncidentFault {
	kind       string
	message    string
	frames     []IncidentFrame
	components []IncidentFrame
	count      i64
}

struct IncidentCount {
	raw   string
	count i64
}

pub struct IncidentBatch {
	page    string
	errors  []IncidentFault
	counts  []IncidentCount
	dropped i64
}

struct LocatedFault {
	key       string
	raw       string
	plugin    string
	label     string
	kind      string
	message   string
	place     string
	component string
	stack     []string
	count     i64
}

pub struct LocatedBatch {
	page    string
	errors  []LocatedFault
	counts  []IncidentCount
	dropped i64
}

fn incident_text(row json2.Any, key string, limit int) !string {
	if source_value(row, key) !is string { return error(report_denied) }
	value := source_text(row, key)
	if value.len > limit * 3 || !utf8.validate_str(value)
		|| prompt_units(value) > limit {
		return error(report_denied)
	}
	return value
}

fn incident_number(row json2.Any, key string, minimum i64) !i64 {
	value := source_value(row, key)
	if !source_uint(value) || value.i64() < minimum { return error(report_denied) }
	return value.i64()
}

fn incident_array(row json2.Any, key string, limit int) ![]json2.Any {
	value := source_value(row, key)
	if value !is []json2.Any || value.as_array().len > limit { return error(report_denied) }
	return value.as_array()
}

fn incident_frame(frame json2.Any) !IncidentFrame {
	if frame !is map[string]json2.Any || frame.as_map().len != 4 { return error(report_denied) }
	name := incident_text(frame, 'fn', 256)!
	url := incident_text(frame, 'url', 2048)!
	line := incident_number(frame, 'line', 0)!
	column := incident_number(frame, 'column', 0)!
	return IncidentFrame{name, url, line, column}
}

fn incident_kind(row json2.Any) !string {
	kind := source_kind(row)
	if kind !in ['render', 'uncaught', 'rejection', 'reported'] { return error(report_denied) }
	return kind
}

fn (f IncidentFrame) raw() string {
	return '${f.url}:${f.line}:${f.column}'
}

// Only retain a digest of the raw alias, never URL queries in store keys.
fn incident_key(plugin string, kind string, message string, place string) string {
	return sha(encode(json2.Any([json2.Any(plugin), json2.Any(kind), json2.Any(message),
		json2.Any(place)])))
}

pub fn read_incidents(input json2.Any) !IncidentBatch {
	if input !is map[string]json2.Any || input.as_map().len != 4 { return error(report_denied) }
	page := incident_text(input, 'page', 64)!
	if page.len == 0 { return error(report_denied) }
	dropped := incident_number(input, 'dropped', 0)!
	mut faults := []IncidentFault{}
	mut counts := []IncidentCount{}
	for row in incident_array(input, 'errors', 20)! {
		if row !is map[string]json2.Any || row.as_map().len != 5 { return error(report_denied) }
		mut frames := []IncidentFrame{}
		for f in incident_array(row, 'frames', 20)! { frames << incident_frame(f)! }
		mut components := []IncidentFrame{}
		for f in incident_array(row, 'components', 10)! { components << incident_frame(f)! }
		faults << IncidentFault{incident_kind(row)!, incident_text(row, 'message', 2000)!, frames, components, incident_number(row, 'count', 1)!}
	}
	for row in incident_array(input, 'counts', 100)! {
		if row !is map[string]json2.Any || row.as_map().len != 4 || 'frame' !in row.as_map() {
			return error(report_denied)
		}
		frame := source_value(row, 'frame')
		raw := if frame is json2.Null { '' } else { incident_frame(frame)!.raw() }
		counts << IncidentCount{incident_key('', incident_kind(row)!, incident_text(row, 'message', 2000)!, raw), incident_number(row, 'count', 1)!}
	}
	return IncidentBatch{page, faults, counts, dropped}
}

fn (f IncidentFrame) identifier() string {
	mut i := f.function.len
	for i > 0 {
		c := f.function[i - 1]
		if !c.is_alnum() && c != 36 && c != 95 { break }
		i--
	}
	return f.function[i..]
}

fn (s PageSymbols) position(f IncidentFrame) ?PageLocation {
	lookup := s.resolve or { return none }
	p := lookup(f.url, f.line, f.column, f.identifier()) or { return none }
	if p.plugin !in s.scripts || s.scripts[p.plugin] != p.digest || !failure_label(p.plugin)
		|| !model.valid_digest(p.digest) || p.source.len !in 1 .. 2049 || p.name.len > 512
		|| p.declared.len > 256 || p.line < 0 || p.column < 0 || p.line > 9007199254740991
		|| p.column > 9007199254740991 {
		return none
	}
	return p
}

fn incident_path(url string) string {
	// Strip even a malformed URL's query and fragment from the owner view.
	clean := url.all_before('?').all_before('#')
	if parsed := urllib.parse(clean) {
		if parsed.host != '' {
			path := parsed.escaped_path()
			return if path == '' { '/' } else { path }
		}
	}
	if clean.contains('://') || clean.starts_with('//') { return '<unknown>' }
	return clean
}

fn (fault IncidentFault) locate(symbols PageSymbols) LocatedFault {
	mut plugin := ''
	mut place := ''
	mut label := 'the page'
	mut component := ''
	mut stack := []string{}
	for f in fault.frames {
		raw := if f.function == '' { '<anonymous>' } else { f.function }
		if p := symbols.position(f) {
			at := '${p.source}:${p.line}:${p.column}'
			if plugin == '' {
				plugin = p.plugin
				place = at
				label = if p.declared != '' { p.declared } else { plugin }
			}
			name := if f.identifier() != '' && p.name != '' { p.name } else { raw }
			stack << 'at ${name} (${p.plugin}/${at})'
		} else {
			stack << 'at ${raw} (${incident_path(f.url)}:${f.line}:${f.column})'
		}
	}
	if plugin != '' {
		for frame in fault.components {
			if p := symbols.position(frame) {
				if p.plugin == plugin {
					component = p.name
					break
				}
			}
		}
	}
	first := if fault.frames.len == 0 { '' } else { fault.frames[0].raw() }
	raw := incident_key('', fault.kind, fault.message, first)
	key := if plugin == '' { raw } else { incident_key(plugin, fault.kind, fault.message, place) }
	return LocatedFault{key, raw, plugin, label, fault.kind, fault.message, place, component, stack, fault.count}
}

pub fn (batch IncidentBatch) locate(symbols PageSymbols) LocatedBatch {
	return LocatedBatch{batch.page, batch.errors.map(it.locate(symbols)), batch.counts, batch.dropped}
}

// In addition to the raw input, check text introduced by source maps.
pub fn (batch LocatedBatch) public_mapping(allowed fn (string) bool) bool {
	for f in batch.errors {
		if !allowed(f.label) || !allowed(f.plugin) || !allowed(f.place) || !allowed(f.component)
			|| f.stack.any(!allowed(it)) {
			return false
		}
	}
	return true
}
