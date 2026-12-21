module catalog

import hashish.internal.contracts
import hashish.internal.model { Graph, digest, field, pretty, str_field }
import hashish.internal.schema { evaluate }
import hashish.internal.storage { Index, local, read_index, read_object, replace_file, replace_text, write_index, write_new }
import json2
import os
import rand
import time

pub const database = '.hashstack/memory.sqlite'

pub struct Catalog {
	// Fingerprint the original file before updating derived fields or pins.
	before string
pub:
	root      string
	standards map[string]json2.Any
pub mut:
	product map[string]json2.Any
}

pub fn load_catalog(root string) !Catalog {
	p := read_object(local(root, 'product.json')!)!
	return Catalog{
		root:      root
		product:   p
		standards: read_object(local(root, 'standards.json')!)!
		before:    digest(p)
	}
}

pub fn (mut c Catalog) prepare() !(Graph, bool, bool) {
	graph := build_graph(c.root, mut c.product, c.standards)!
	mut meta := field(c.product, 'meta').as_map()
	meta['digest'] = graph.digest
	c.product['meta'] = meta
	quality := field(c.product, 'quality').as_map()
	changed, complete := contracts.catalog_status(str_field(meta, 'lastGenerated') != '',
		c.before == digest(c.product), field(quality, 'missingMustFields').as_array().len)
	return graph, changed, complete
}

pub fn check(root string) !json2.Any {
	mut c := load_catalog(root)!
	graph, changed, complete := c.prepare()!
	mut result := field(c.product, 'quality').as_map()
	result['ok'] = complete
	result['needsSync'] = changed
	result['digest'] = graph.digest
	return result
}

fn (mut c Catalog) save() !map[string]json2.Any {
	graph, changed, _ := c.prepare()!
	path := local(c.root, database)!
	os.mkdir_all(os.dir(path), mode: 0o700)!
	ignore := local(c.root, '.hashstack/.gitignore')!
	if !os.exists(ignore) { write_new(ignore, '*\n')! }
	// A failed rebuild leaves the prior snapshot available to existing readers.
	temp := path + '.' + rand.uuid_v4()
	defer {
		if os.exists(temp) { os.rm(temp) or {} }
	}
	write_index(temp, graph)!
	replace_file(temp, path)!
	mut meta := field(c.product, 'meta').as_map()
	if changed {
		meta['lastGenerated'] = time.utc().format_ss_milli().replace(' ', 'T') + 'Z'
		c.product['meta'] = meta
		replace_text(local(c.root, 'product.json')!, pretty(c.product))!
	}
	mut result := field(c.product, 'quality').as_map()
	result['id'] = field(meta, 'id')
	result['digest'] = graph.digest
	result['nodes'] = graph.nodes.len
	result['edges'] = graph.edges.len
	return result
}

pub fn sync(root string) !json2.Any {
	mut c := load_catalog(root)!
	return c.save()!
}

pub fn pin(root string) !json2.Any {
	mut c := load_catalog(root)!
	evaluate(c.product, c.standards)!
	pins := mise_pins(os.read_file(local(root, 'mise.toml')!)!)!
	mut technology := []json2.Any{}
	for item in field(c.product, 'technology').as_array() {
		tech := item.as_map()
		name := str_field(tech, 'name')
		file := str_field(tech, 'pinFile')
		if file == 'mise.toml' || (name == 'Node.js' && file == '.node-version') {
			if !pins.any(str_field(it.as_map(), 'name') == name) {
				return error('Missing tool in mise.toml: ${name}. Review its technology entry before removing it.')
			}
		} else {
			technology << item
		}
	}
	for t in pins { technology << t }
	c.product['technology'] = technology
	mut result := c.save()!
	result['pins'] = pins
	return result
}

pub fn open_graph(root string) !Index {
	path := local(root, database)!
	if !os.is_file(path) {
		return error('Missing memory index. Run hashish sync.')
	}
	mut c := load_catalog(root)!
	graph, changed, _ := c.prepare()!
	db := read_index(path)!
	if !contracts.snapshot_readable(changed, db.digest.len, graph.digest == db.digest) {
		db.close()
		return error('Catalog and memory index differ. Run hashish sync.')
	}
	return db
}
