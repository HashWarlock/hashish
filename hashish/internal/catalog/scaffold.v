module catalog

import hashish.internal.github { github_seed }
import hashish.internal.model { field, pretty, str_field, strings_any }
import hashish.internal.schema { evaluate }
import hashish.internal.storage { FileChanges, docs_path, local, object_from, read_object }
import json2
import os

fn slug(text string) string {
	mut out := []u8{}
	for c in text.to_lower() {
		if (c >= `a` && c <= `z`) || c.is_digit() {
			out << c
		} else if out.len > 0 && out.last() != `-` {
			out << `-`
		}
	}
	return out.bytestr().trim_right('-')
}

fn merge_seed(base map[string]json2.Any, patch map[string]json2.Any) !map[string]json2.Any {
	mut result := base.clone()
	for k, value in patch {
		existing := base[k] or { return error('Unknown seed field: ' + k) }
		if existing is map[string]json2.Any && value is map[string]json2.Any {
			result[k] = merge_seed(existing.as_map(), value.as_map())!
		} else {
			result[k] = value
		}
	}
	return result
}

fn (mut c Catalog) select_stack(stack string) !map[string]string {
	id := str_field(field(c.product, 'meta').as_map(), 'id')
	files, pins, exposed := starter(id, stack)!
	c.product['stack'] = stack
	mut tools := field(c.product, 'technology').as_array().clone()
	for t in pins { tools << t }
	c.product['technology'] = tools
	mut apis := field(c.product, 'apis').as_map()
	mut exposes := field(apis, 'exposes').as_array().clone()
	for item in exposed { exposes << item }
	apis['exposes'] = exposes
	c.product['apis'] = apis
	return files
}

fn ignore_file(stack string) string {
	extra := if stack == 'v-cli' { '/bin/' } else { 'node_modules/' }
	return '.hashstack/\n${extra}\nmise.local.toml\n'
}

// GitHub metadata supplies initial values. A local seed can override those,
// and explicit options have the final say. Never execute a product manifest.
pub fn init_catalog(root string, options map[string]string) !json2.Any {
	mut product := object_from($embed_file('@VMODROOT/defaults/product.json').to_string(), 'defaults/product.json')!
	if repo := options['github'] {
		product = merge_seed(product, github_seed(repo)!)!
	}
	if path := options['seed'] {
		product = merge_seed(product, read_object(path)!)!
	}
	standards := if path := options['standards'] {
		read_object(path)!
	} else {
		object_from($embed_file('@VMODROOT/defaults/standards.json').to_string(), 'defaults/standards.json')!
	}
	if field(product, 'identity') !is map[string]json2.Any || field(product, 'meta') !is map[string]json2.Any {
		return error('product.json identity and meta must be objects')
	}
	mut identity := field(product, 'identity').as_map()
	if name := options['name'] {
		identity['name'] = name
	} else if field(identity, 'name') == json2.Any('') {
		identity['name'] = os.file_name(os.abs_path(root))
	}
	product['identity'] = identity
	mut meta := field(product, 'meta').as_map()
	if id := options['id'] {
		meta['id'] = id
	} else if field(meta, 'id') == json2.Any('') {
		meta['id'] = slug(str_field(identity, 'name'))
	}
	meta['digest'] = ''
	meta['lastGenerated'] = ''
	product['meta'] = meta
	if traits := options['traits'] {
		product['traits'] = strings_any(traits.split(',').map(it.trim_space()))
	}
	if stack := options['stack'] { product['stack'] = stack }
	evaluate(product, standards)!
	stack := str_field(product, 'stack')
	mut c := Catalog{ root: root, product: product, standards: standards }
	mut files := c.select_stack(stack)!
	docs := field(product, 'documents').as_map()
	mut paths := field(docs, 'other').as_array().map(it.str())
	for key in ['sad', 'tad', 'networkDiagram'] { paths << str_field(docs, key) }
	for path, body in templates(c.product) {
		if (path in paths || path.starts_with('docs/templates/')) && !os.exists(local(root, path)!) {
			files[path] = body
		}
	}
	dir := docs_path(root, str_field(field(product, 'decisions').as_map(), 'location'))!
	if !os.exists(local(root, '.gitignore')!) { files['.gitignore'] = ignore_file(stack) }
	files['product.json'] = pretty(c.product)
	files['standards.json'] = pretty(standards)
	mut changes := FileChanges{}
	mut committed := false
	defer { if !committed { changes.rollback() } }
	changes.create(root, files)!
	os.mkdir_all(dir)!
	result := c.save()!
	committed = true
	return result
}

pub fn bootstrap(root string, stack string) !json2.Any {
	mut c := load_catalog(root)!
	if str_field(c.product, 'stack') != 'catalog' || stack !in ['node-cli', 'node-http', 'v-cli'] {
		return error('Bootstrap needs a catalog-only product and a node-cli, node-http or v-cli stack')
	}
	c.prepare()!
	mut before := templates(c.product)
	before['.gitignore'] = ignore_file('catalog')
	files := c.select_stack(stack)!
	mut after := templates(c.product)
	after['.gitignore'] = ignore_file(stack)
	mut changes := FileChanges{}
	mut committed := false
	defer { if !committed { changes.rollback() } }
	changes.create(root, files)!
	for file in ['docs/TAD.md', 'docs/network.mmd', '.gitignore'] {
		changes.refresh(local(root, file)!, before[file], after[file])!
	}
	result := c.save()!
	committed = true
	return result
}

pub fn decision(root string, kind string, title string) !json2.Any {
	key := slug(title)
	if kind !in ['ADR', 'DDR'] || key == '' { return error('Expected ADR or DDR and a title') }
	mut c := load_catalog(root)!
	c.prepare()!
	location := str_field(field(c.product, 'decisions').as_map(), 'location')
	mut next := 1
	for file in decisions(root, location)! {
		num := file[4..].split('-')[0].int()
		if num >= next { next = num + 1 }
	}
	path := '${location}/${kind}-${next:04}-${key}.md'
	template := os.read_file(local(root, 'docs/templates/${kind}.md')!)!
	mut changes := FileChanges{}
	mut committed := false
	defer { if !committed { changes.rollback() } }
	changes.create(root, {
		path: template.replace('{{title}}', title)
	})!
	mut result := c.save()!
	committed = true
	result['path'] = path
	return result
}
