module catalog

import hashish.internal.model { Edge, Graph, Node, digest, edge_value, field, node_value, parse_json, sha, sorted_keys, str_field, strings_any }
import hashish.internal.schema { catalog_blank, evaluate }
import hashish.internal.storage { docs_path, local }
import json2
import net.urllib
import os

// Only catalogued documents and decision records belong in the index.
fn decisions(root string, location string) ![]string {
	dir := docs_path(root, location)!
	if !os.exists(dir) {
		return []string{}
	}
	mut names := []string{}
	for name in os.ls(dir)! {
		lower := name.to_lower()
		if name.len > 7 && (lower.starts_with('adr-') || lower.starts_with('ddr-'))
			&& lower.ends_with('.md') && !name.contains_any('\r\n') {
			names << name
		}
	}
	return sorted_keys(names)
}

// HTTPS document links become shared record labels in the product map.
// Inspect decoded parameter names, including fragment routes and encoded
// separators. Keep ordinary query strings and section anchors intact.
fn document_link_credentials(file string) bool {
	decoded := urllib.query_unescape(file) or { return true }
	for part in decoded.split_any('?#&;') {
		name, _ := part.split_once('=') or { continue }
		key := name.to_lower_ascii().replace_each(['_', '', '-', '', ' ', ''])
		if key in ['authorization', 'proxyauthorization', 'cookie', 'setcookie', 'token',
			'accesstoken', 'refreshtoken', 'idtoken', 'authtoken', 'bearertoken', 'oauthtoken',
			'privatetoken', 'sessiontoken', 'xauthtoken', 'githubtoken', 'ghtoken',
			'devicecode', 'password', 'passwd', 'secret', 'hashstackmongodburi',
			'hashstackneo4jpassword', 'hashstackneo4juri',
			'clientsecret', 'apikey', 'xapikey', 'privatekey', 'secretaccesskey', 'sig',
			'signature', 'xamzsignature', 'xamzsecuritytoken', 'xgoogsignature'] {
			return true
		}
	}
	return false
}

fn read_document(root string, file string) !map[string]json2.Any {
	if file.starts_with('https://') {
		url := urllib.parse(file) or { return error('Invalid HTTPS document link') }
		credentials := url.user or { urllib.Userinfo{} }
		if credentials.username != '' || credentials.password != '' || document_link_credentials(file) {
			return error('Do not put credentials in document links')
		}
		if url.host == '' || file.contains('\\') {
			return error('Invalid HTTPS document link')
		}
		return {
			'url': json2.Any(file)
		}
	}
	path := docs_path(root, file)!
	info := os.lstat(path) or { return error('Missing document: ' + file) }
	if info.get_filetype() != .regular {
		return error('Missing document: ' + file)
	}
	extension := os.file_ext(file).to_lower()
	if extension in ['.png', '.pdf', '.jpg', '.jpeg', '.webp'] {
		return {
			'fileHash': json2.Any(sha(os.read_file(path)!))
		}
	}
	if extension !in ['.md', '.mmd', '.txt', '.json', '.yaml', '.yml', '.svg', '.puml', '.drawio'] {
		return error('Unsupported document format: ' + file)
	}
	content := os.read_file(path)!
	if catalog_blank(content) {
		return error('Empty document: ' + file)
	}
	if file.ends_with('.json') {
		parse_json(content) or { return error('Invalid JSON in ${file}: ${err}') }
	}
	return {
		'content': json2.Any(content)
	}
}

fn document_title(content string, fallback string) string {
	for line in content.split_into_lines() {
		if line.starts_with('# ') && line.len > 2 {
			return line[2..]
		}
	}
	return fallback
}

pub struct GraphBuilder {
pub:
	root    string
	main_id string
mut:
	edges    map[string]Edge
	warnings map[string]bool
pub mut:
	nodes map[string]Node
}

pub fn (mut b GraphBuilder) add(kind string, key string, title string, data json2.Any, source string) !string {
	id := kind + ':' + key
	if id in b.nodes {
		return error('Duplicate graph ID: ' + id)
	}
	mut node := Node{
		id:     id
		kind:   kind
		title:  title
		data:   data
		source: source
	}
	node.hash = digest(node_value(node))
	b.nodes[id] = node
	return id
}

pub fn (mut b GraphBuilder) link(from string, relation string, to string) {
	edge := Edge{ from: from, relation: relation, to: to }
	// Retain the original wire order for deduplication and deterministic sorting.
	b.edges[json2.encode(edge)] = edge
}

pub fn (mut b GraphBuilder) own(relation string, kind string, key string, title string, data json2.Any, source string) !string {
	id := b.add(kind, key, title, data, source)!
	b.link(b.main_id, relation, id)
	return id
}

fn (mut b GraphBuilder) document(file string) !string {
	id := 'document:' + file
	if id in b.nodes {
		return id
	}
	data := read_document(b.root, file)!
	content := str_field(data, 'content')
	if content.contains('<!-- hashstack:draft -->') {
		b.warnings['Review draft: ' + file] = true
	}
	return b.add('document', file, document_title(content, file), data, file)
}

fn validate_runtime(stack string, technology []json2.Any) ! {
	if stack == 'catalog' {
		return
	}
	for item in technology {
		tech := item.as_map()
		name := str_field(tech, 'name')
		file := str_field(tech, 'pinFile')
		if stack == 'v-cli' {
			if name == 'vlang' && file == 'mise.toml' {
				return
			}
		} else if name == 'Node.js' && file in ['mise.toml', '.node-version']
			&& str_field(tech, 'version').all_before('.').int() >= 24 {
			return
		}
	}
	if stack == 'v-cli' {
		return error('V starters require a vlang pin in mise.toml')
	}
	return error('Node starters require a Node.js 24+ pin in mise.toml')
}

fn (mut b GraphBuilder) technologies(technology []json2.Any) ! {
	mut pins := map[string]map[string]json2.Any{}
	for i, item in technology {
		tech := item.as_map()
		name := str_field(tech, 'name')
		file := str_field(tech, 'pinFile')
		pinned_version := str_field(tech, 'version')
		pin_hash := str_field(tech, 'pinHash')
		if file == 'mise.toml' {
			if pins.len == 0 {
				for pin in mise_pins(os.read_file(local(b.root, file)!)!)! {
					pins[str_field(pin.as_map(), 'name')] = pin.as_map()
				}
			}
			if name !in pins || str_field(pins[name], 'version') != pinned_version {
				return error('Version mismatch: ' + name + ' in mise.toml')
			}
			if str_field(pins[name], 'pinHash') != pin_hash {
				return error('Pin mismatch: mise.toml. Review changes and run hashish pin.')
			}
		} else if file != '' {
			bytes := os.read_file(local(b.root, file)!)!
			if sha(bytes) != pin_hash {
				return error('Pin mismatch: ' + file)
			}
			if file == '.node-version' && pinned_version != bytes.trim_space() {
				return error('Version mismatch: ' + file)
			}
		} else {
			b.warnings['No local pin file to verify for ' + name] = true
		}
		b.own('uses', 'technology', name, name, item, 'product.json#/technology/${i}')!
	}
}

fn (mut b GraphBuilder) catalog_nodes(product map[string]json2.Any, technology []json2.Any) ! {
	meta := field(product, 'meta').as_map()
	mut summary := map[string]json2.Any{}
	for key in ['id', 'sources', 'status'] {
		summary[key] = field(meta, key)
	}
	for key in ['identity', 'classification', 'hosting', 'stack', 'traits'] {
		summary[key] = field(product, key)
	}
	identity := field(product, 'identity').as_map()
	b.add('product', str_field(meta, 'id'), str_field(identity, 'name'), summary, 'product.json')!
	people := field(product, 'people').as_map()
	for role in ['productOwner', 'technicalOwner', 'supportTeam', 'approver'] {
		person := if role == 'approver' { field(product, role) } else { field(people, role) }
		name := str_field(person.as_map(), 'name')
		id := str_field(person.as_map(), 'id')
		if name != '' || id != '' {
			path := if role == 'approver' { role } else { 'people/' + role }
			b.own(role, 'person', role, if name == '' { id } else { name }, person, 'product.json#/' + path)!
		}
	}
	for i, component in field(product, 'components').as_array() {
		name := str_field(component.as_map(), 'name')
		b.own('contains', 'component', name, name, component, 'product.json#/components/${i}')!
		if field(component.as_map(), 'archived').bool() {
			b.warnings['Archived component: ' + name] = true
		}
	}
	if spaces := product['collaboration'] {
		b.collaboration(spaces.as_map())!
	}
	b.technologies(technology)!
	for i, data in field(product, 'dataObjects').as_array() {
		name := str_field(data.as_map(), 'name')
		b.own('models', 'data', name, name, data, 'product.json#/dataObjects/${i}')!
	}
}

// Catalog permalinks only. The schema excludes user information, queries
// and fragments. Check the parsed path as well, without fetching the URL.
fn valid_space_link(link string) bool {
	if !link.starts_with('https://') || link.contains_any('?#\\') { return false }
	url := urllib.parse(link) or { return false }
	if url.host == '' || url.host != link[8..].all_before('/') {
		return false
	}
	for part in url.hostname().split('.') {
		if part == '' || part.starts_with('-') || part.ends_with('-') { return false }
	}
	port := url.port()
	if port != '' && (port.len > 5 || port.int() < 1 || port.int() > 65535) { return false }
	return !url.path.contains_any('?#=\\') && url.path.bytes().all(it >= 32 && it != 127)
}

fn (mut b GraphBuilder) collaboration(spaces map[string]json2.Any) ! {
	for group, entries in spaces {
		kind := if group == 'chats' { 'chat' } else { 'designSpace' }
		for i, entry in entries.as_array() {
			item := entry.as_map()
			source := 'product.json#/collaboration/${group}/${i}'
			if !valid_space_link(str_field(item, 'url')) {
				return error('Expected an HTTPS permalink at ' + source + '/url')
			}
			name := str_field(item, 'name')
			provider := str_field(item, 'provider')
			if name.bytes().any(it < 32 || it == 127) || provider.bytes().any(it < 32 || it == 127) {
				return error('Invalid collaboration name or provider at ' + source)
			}
			b.own(group, kind, name, name, entry, source)!
		}
	}
}

fn (mut b GraphBuilder) standards_nodes(standards map[string]json2.Any, active []string, traits []json2.Any) ! {
	b.own('follows', 'philosophy', 'design', 'Design philosophy', field(standards, 'philosophy'), 'standards.json#/philosophy')!
	for key in active {
		rule := field(field(standards, 'rules').as_map(), key)
		b.own('applies', 'rule', key, str_field(rule.as_map(), 'statement'), rule, 'standards.json#/rules/' + key)!
	}
	for trait_key in traits {
		key := trait_key.str()
		trait := field(field(standards, 'traits').as_map(), key)
		node := b.own('hasTrait', 'trait', key, str_field(trait.as_map(), 'description'), trait, 'standards.json#/traits/' + key)!
		for rule in field(trait.as_map(), 'rules').as_array() {
			b.link(node, 'activates', 'rule:' + rule.str())
		}
	}
}

fn (mut b GraphBuilder) interfaces(product map[string]json2.Any) ! {
	mut names := map[string][]string{}
	for group in ['apis', 'mcps'] {
		for direction, list in field(product, group).as_map() {
			for i, item in list.as_array() {
				name := str_field(item.as_map(), 'name')
				key := direction + ':' + name
				node := b.own(direction, group[..3], key, name, item, 'product.json#/${group}/${direction}/${i}')!
				contract := str_field(item.as_map(), 'contract')
				if contract == '' {
					b.warnings['Missing contract: ' + node] = true
				} else {
					doc := b.document(contract)!
					b.link(node, 'contract', doc)
				}
				names[name] << node
			}
		}
	}
	for i, value in field(product, 'integrations').as_array() {
		item := value.as_map()
		direction := str_field(item, 'direction')
		target_id := str_field(item, 'targetId')
		target := str_field(item, 'target')
		via := str_field(item, 'via')
		key := '${direction}:${target_id}:${via}'
		source := 'product.json#/integrations/${i}'
		node := b.own(direction, 'integration', key, target, value, source)!
		external := 'external:' + target_id
		if external !in b.nodes {
			b.add('external', target_id, target, {
				'targetId': json2.Any(target_id)
			}, source)!
		} else if b.nodes[external].title != target {
			return error('Conflicting names for ' + external)
		}
		b.link(node, 'target', external)
		if names[via].len == 1 {
			b.link(node, 'via', names[via][0])
		} else if via in b.nodes && b.nodes[via].kind in ['api', 'mcp'] {
			b.link(node, 'via', via)
		} else {
			b.warnings['Unresolved or ambiguous integration via: ' + via] = true
		}
	}
}

fn (mut b GraphBuilder) documents(docs map[string]json2.Any) ! {
	for relation, file in docs {
		if relation != 'other' && file.str() != '' {
			node := b.document(file.str())!
			b.link(b.main_id, relation, node)
		}
	}
	for file in field(docs, 'other').as_array() {
		node := b.document(file.str())!
		b.link(b.main_id, 'documents', node)
	}
}

fn (mut b GraphBuilder) decision_nodes(location string) !json2.Any {
	records := decisions(b.root, location)!
	mut examples := []json2.Any{}
	for i, name in records {
		file := location + '/' + name
		if i < 3 {
			examples << json2.Any(file)
		}
		data := read_document(b.root, file)!
		title := document_title(str_field(data, 'content'), name)
		b.own('records', name[..3].to_lower(), name[4..name.len - 3], title, data, file)!
	}
	return json2.Any({
		'location': json2.Any(location)
		'count':    json2.Any(records.len)
		'examples': json2.Any(examples)
	})
}

// Resolve links only after all targets are known. Repeated references form one edge.
fn (mut b GraphBuilder) references() {
	for id, node in b.nodes {
		if node.kind !in ['document', 'adr', 'ddr'] {
			continue
		}
		content := str_field(node.data.as_map(), 'content')
		mut cursor := 0
		for {
			open := content.index_after('[[', cursor) or { break }
			start := open + 2
			cursor = start
			for cursor < content.len && content[cursor] != `]` && content[cursor] != `\n` {
				cursor++
			}
			if cursor == start || cursor + 1 >= content.len || content[cursor] != `]`
				|| content[cursor + 1] != `]` {
				continue
			}
			target := content[start..cursor]
			cursor += 2
			if target in b.nodes {
				b.link(id, 'references', target)
			} else {
				b.warnings['Unknown reference in ' + node.source + ': ' + target] = true
			}
		}
	}
}

pub fn (b GraphBuilder) snapshot(standards map[string]json2.Any, location string) Graph {
	mut graph := Graph{}
	for key in sorted_keys(b.nodes.keys()) {
		graph.nodes << b.nodes[key]
	}
	for key in sorted_keys(b.edges.keys()) {
		graph.edges << b.edges[key]
	}
	graph.digest = digest(json2.Any({
		'nodes':     json2.Any(graph.nodes.map(node_value(it)))
		'edges':     json2.Any(graph.edges.map(edge_value(it)))
		'standards': json2.Any(standards)
		'location':  json2.Any(location)
	}))
	return graph
}

// Recompute quality, links, hashes and decision counts from the source files.
fn build_graph(root string, mut product map[string]json2.Any, standards map[string]json2.Any) !Graph {
	active, missing := evaluate(product, standards)!
	technology := field(product, 'technology').as_array()
	validate_runtime(str_field(product, 'stack'), technology)!
	id := str_field(field(product, 'meta').as_map(), 'id')
	mut b := GraphBuilder{
		root:    root
		main_id: 'product:' + id
	}
	b.catalog_nodes(product, technology)!
	b.standards_nodes(standards, active, field(product, 'traits').as_array())!
	b.documents(field(product, 'documents').as_map())!
	b.interfaces(product)!
	location := str_field(field(product, 'decisions').as_map(), 'location')
	product['decisions'] = b.decision_nodes(location)!
	b.references()
	quality := json2.Any({
		'missingMustFields': json2.Any(strings_any(missing))
		'warnings':          json2.Any(strings_any(sorted_keys(b.warnings.keys())))
	})
	product['quality'] = quality
	b.own('quality', 'quality', id, 'Catalog quality', quality, 'product.json#/quality')!
	return b.snapshot(standards, location)
}
