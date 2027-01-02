module roomplugins

import hashish.internal.model { field, str_field }
import json2

const docs_labels = ['List docs and summaries','Read docs and sections','Agents pick their own tools']

pub fn (f ToolFamily) docs_panel(read_only bool) !ModelPanel {
	if f.scope.kind != docs_family { return error(tool_denied) }
	return f.switch_panel(read_only)!
}

pub fn (f ToolFamily) docs_form(parent ?ToolFamily) !ModelPanel {
	if f.scope.kind != docs_family { return error(tool_denied) }
	return f.switch_form(parent,none)!
}

// Bind cached code results to both access and content. A trusted source
// advances revision whenever a change alters a response or its visibility.
pub fn (o ToolOffer) docs_bound(source GuideSource, name string, active GuideLive) !(ToolScope, string) {
	if name !in [docs_list,docs_read] { return error(tool_denied) }
	access := o.docs_begin(source,name,active)!
	return o.family.scope, model.sha([o.binding(),name,access.revision.str(),access.work.str()].join('\x00'))
}

fn docs_args(name string, raw json2.Any) !GuideRequest {
	if raw !is map[string]json2.Any { return error(tool_invalid) }
	args := raw.as_map()
	if name == docs_list {
		if args.len == 0 { return GuideRequest{} }
		prefix := str_field(args,'prefix')
		if args.len != 1 || prefix.len == 0 || prefix.len > 1536 || prefix.runes().len > 384 {
			return error(tool_invalid)
		}
		return GuideRequest{doc:prefix}
	}
	if name != docs_read || args.len > 5 ||
		args.keys().any(it !in ['doc','outline','section','part','page']) { return error(tool_invalid) }
	for key in ['part','page'] {
		if key !in args { continue }
		value := field(args,key)
		match value {
			i8, i16, i32, i64, int, u8, u16, u32, u64, f32, f64 {
				n := f64(value)
				if !(n >= 1 && n <= 2147483647) || n != f64(int(n)) { return error(tool_invalid) }
			}
			else { return error(tool_invalid) }
		}
	}
	if ('outline' in args && field(args,'outline') !is bool)
		|| ('section' in args && field(args,'section') !is string) { return error(tool_invalid) }
	r := GuideRequest{
		doc: str_field(args,'doc')
		section: if 'section' in args { str_field(args,'section') } else { none }
		page: if 'page' in args { field(args,'page').int() } else { none }
		part: if 'part' in args { field(args,'part').int() } else { none }
		outline: field(args,'outline') == json2.Any(true)
	}
	r.mode(true)!
	return r
}

pub fn docs_accept(name string, args json2.Any) bool {
	docs_args(name,args) or { return false }
	return true
}

pub fn (o ToolOffer) docs_call(source GuideSource, name string, binding string, args json2.Any, active GuideLive) !json2.Any {
	r := docs_args(name,args)!
	_, prior := o.docs_bound(source,name,active)!
	if prior != binding { return error(tool_denied) }
	value := if name == docs_list {
		o.list_docs(source,r.doc,active)!
	} else {
		o.read_doc(source,r,active)!
	}
	_, current := o.docs_bound(source,name,active)!
	if current != binding { return error(tool_denied) }
	return value
}
