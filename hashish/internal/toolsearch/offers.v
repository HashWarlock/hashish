module toolsearch

// Pi modelTools accepts either an explicit ordered list (even an empty
// one) or changes to the registry's ordinary non-deferred declarations.
pub struct Selection {
pub:
	explicit bool
	names    []string
	add      []string
	remove   []string
}

// Keep names of temporarily unavailable tools, but only resolve them
// through the current caller's authorized catalog on each turn.
pub fn (s Selection) load(names []string) Selection {
	mut list := if s.explicit { s.names.clone() } else { s.add.clone() }
	mut present := map[string]bool{}
	for name in list { present[name] = true }
	mut loaded := map[string]bool{}
	for name in names {
		loaded[name] = true
		if name !in present {
			list << name
			present[name] = true
		}
	}
	if s.explicit { return Selection{ explicit: true, names: list } }
	return Selection{ add: list, remove: s.remove.filter(it !in loaded) }
}

pub fn (s Selection) offered(catalog []Tool) []Tool {
	mut offered := []Tool{}
	mut indices := map[string]int{}
	mut excluded := map[string]bool{}
	if !s.explicit {
		for name in s.remove { excluded[name] = true }
	}
	for i, tool in catalog {
		if tool.name in excluded { continue }
		if !s.explicit && !tool.deferred {
			offered << tool
		} else {
			indices[tool.name] = i
		}
	}
	order := if s.explicit { s.names } else { s.add }
	for name in order {
		index := indices[name] or { continue }
		offered << catalog[index]
		indices.delete(name)
	}
	return offered
}

pub fn (s Selection) remaining(catalog []Tool) []Tool {
	mut active := map[string]bool{}
	for tool in s.offered(catalog) { active[tool.name] = true }
	return catalog.filter(it.deferred && it.name !in active)
}
