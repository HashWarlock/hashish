module roomplugins

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage

// The trusted test host supplies a deterministic V transformation. It
// receives the original entry and only the other files it names. The
// returned text replaces the entry only in the private build directory.
pub struct NativeGenerator {
pub:
	folder   string
	kind     string
	sources  []string
	generate fn (string, map[string]string) !string @[required]
}

struct GeneratedEntry {
	entry   string
	recipe  NativeGenerator
	body    string
	binding string
}

fn generator_plans(path string, dirs map[string]string, generators []NativeGenerator) !map[string]NativeGenerator {
	mut plans := map[string]NativeGenerator{}
	mut spellings := map[string]string{}
	for recipe in generators {
		key := recipe.folder + '/' + recipe.kind
		if !contracts.fixture_recipe(recipe.folder in dirs, recipe.kind in folder_kinds,
			key in plans, plans.len, recipe.sources.len) {
			return error(folder_input_error)
		}
		mut seen := map[string]bool{}
		for file in recipe.sources {
			if file.len !in 1 .. 1025 { return error(folder_input_error) }
			name := file.to_lower_ascii()
			pieces := file.split('/')
			safe := pieces.len in 2 .. 55 && pieces.all(folder_segment(it))
			reserved := intersects(name, path.to_lower_ascii()) || intersects(name, 'sdk')
				|| name.split('/').any(it in ['.git', 'node_modules'])
			alias := name in spellings && spellings[name] != file
			if !contracts.fixture_recipe_source(safe, reserved, name in seen, alias) {
				return error(folder_input_error)
			}
			seen[name] = true
			spellings[name] = file
		}
		plans[key] = NativeGenerator{ ...recipe, sources: recipe.sources.sorted() }
	}
	return plans
}

// The separator cannot be a checkout component. The key counts against
// the ordinary input budget but is never interpreted as a disk path.
fn (output GeneratedEntry) virtual_path() string {
	return output.entry + '#generated'
}

fn (mut files ModuleFiles) render(mut reader FolderReader, entry string, recipe NativeGenerator) !GeneratedEntry {
	mut data := map[string]string{}
	mut bindings := ['generated=' + entry]
	for file in recipe.sources {
		reader.entries(file.all_before_last('/'))!
		stamp := files.capture(reader, file)!
		data[file] = files.bodies[file] or { return error(folder_input_error) }
		bindings << file + '=' + stamp
	}
	template := files.bodies[entry] or { return error(folder_input_error) }
	body := recipe.generate(template, data) or { return error(folder_input_error) }
	valid := body.len <= 65536 && !body.contains('\x00') && utf8.validate_str(body)
	left := contracts.fixture_render_budget(files.stamps.len, files.budget, body.len, valid)
	if left < 0 { return error(folder_input_error) }
	stamp := model.sha(body)
	bindings << 'output=' + stamp
	output := GeneratedEntry{entry, recipe, body, model.sha(bindings.join('\n'))}
	files.stamps[output.virtual_path()] = stamp
	files.budget = left
	if files.imports.roots.len > 0 {
		files.references[output.virtual_path()] = source_imports(body)!
	}
	return output
}

fn (checkout NativeCheckout) unchanged(root string, file string) bool {
	body := storage.read_local_bounded(root, file, 65536) or { return false }
	return body.len <= 65536 && model.sha(body) == checkout.stamps[file]
}

fn (checkout NativeCheckout) sources_match(root string, output GeneratedEntry) bool {
	for file in output.recipe.sources {
		if !checkout.unchanged(root, file) { return false }
	}
	return true
}

fn (output GeneratedEntry) matches(replay map[string]string) bool {
	mut data := map[string]string{}
	for name in output.recipe.sources {
		data[name] = replay[name] or { return false }
	}
	template := replay[output.entry] or { return false }
	body := output.recipe.generate(template, data) or { return false }
	return body == output.body
}
