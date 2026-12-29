module testing

// Match Pi's test-server builtInRoot and omittedNames. Exclusions refer
// to top-level plugin directories, and omitted values are manifest names.
// The original reviewed inventory supplies the reference checkout.
pub struct BuiltinSelection {
pub:
	folders []string
	omitted []string
}

fn (l FacetLoader) select_builtins(inputs []FacetInput, leave []string) !BuiltinSelection {
	if l.state.layout != .builtins || leave.len > 64 { return error(unavailable) }
	mut known := map[string]bool{}
	mut names := map[string]bool{}
	mut folders := []string{}
	for input in inputs {
		top := input.folder.all_before('/')
		known[top] = true
		if top !in leave && input.folder !in folders { folders << input.folder }
	}
	if leave.any(it !in known) { return error(unavailable) }
	for input in l.baseline.facets {
		top := input.folder.all_before('/')
		if top in leave || top !in known { names[input.name] = true }
	}
	return BuiltinSelection{folders, names.keys().sorted()}
}

// A preview does not compile, mount or approve a plugin.
pub fn (l FacetLoader) builtins(leave []string) !BuiltinSelection {
	return l.select_builtins(l.state.inspect()!, leave)!
}

// Re-discover for every new test server. The same input snapshot must
// still be present after the last callback. A missing build prevents
// starting the server. Excluded folders do not require an implementation.
pub fn (l FacetLoader) test_server(options Options) !Host {
	if options.built_in.len != 0 { return error(unavailable) }
	mut s := l.state
	inputs := s.inspect()!
	selection := l.select_builtins(inputs, options.leave_out)!
	mut chosen := []Plugin{}
	for folder in selection.folders {
		if !inputs.any(it.folder == folder && it.enabled && it.kind in ['server', 'worker']) {
			continue
		}
		chosen << s.combine_folder(inputs, folder)!
	}
	if inputs != s.inspect()! { return error(unavailable) }
	return test_server(Options{ ...options, built_in: chosen, leave_out: []string{} })!
}
