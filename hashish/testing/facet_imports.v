module testing

import hashish.internal.contracts

fn (options FacetOptions) snapshot() !FacetOptions {
	if options.dependencies.len > 64 || options.import_roots.len > 64 || options.generators.len > 64 { return error(unavailable) }
	mut generators := []FacetGenerator{}
	for recipe in options.generators {
		if recipe.sources.len > 64 { return error(unavailable) }
		generators << FacetGenerator{
			...recipe
			sources: recipe.sources.clone()
		}
	}
	return FacetOptions{
		generators: generators
		dependencies: options.dependencies.clone()
		import_roots: options.import_roots.clone()
	}
}

// Return relative names only. The digest on each facet binds approval to the reviewed names, source and asset bytes.
pub fn facet_dependencies(root string, path string, layout FacetLayout, options FacetOptions) ![]FacetDependency {
	found := scan_checkout(root, path, layout, options)!
	return found.dependencies.map(FacetDependency(it))
}

// Compare a fresh inventory with the opening snapshot. Unlike changed_inputs,
// this reports folders, includes new and removed entries, and needs no build.
// Reading it neither grants permission nor clears a reported change.
pub fn (l FacetLoader) dirty_folders() ![]string {
	current := l.state.inspect()!
	mut original := map[string]FacetInput{}
	mut after := map[string]FacetInput{}
	mut keys := map[string]string{}
	for item in l.baseline.facets {
		key := item.folder + '/' + item.kind
		original[key] = FacetInput(item)
		keys[key] = item.folder
	}
	for item in current {
		key := item.folder + '/' + item.kind
		after[key] = item
		keys[key] = item.folder
	}
	mut dirty := map[string]bool{}
	for key, folder in keys {
		if contracts.fixture_facet_dirty(key in original, key in after, original[key] == after[key],
			after[key].unresolved) {
			dirty[folder] = true
		}
	}
	return dirty.keys().sorted()
}
