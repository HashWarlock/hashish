module roomplugins

// Pi plugins/docs and plugins/harness/tool-switches-worker.ts (MIT,
// docs/vroom/PI-LICENSE). The trusted host supplies only authorized rows.
// A worker supplies an ID, never a filesystem path or a permission.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2

pub const docs_family = 'pi.docs.tools'
const docs_prefix = 'pi__docs__tools__'
pub const docs_list = docs_prefix + 'list'
pub const docs_read = docs_prefix + 'read'

fn docs_switch_for(name string) string {
	return match name {
		docs_list { 'list' }
		docs_read { 'read' }
		docs_prefix + 'config', docs_prefix + 'make', docs_prefix + 'switch' { 'manage' }
		else { '' }
	}
}

pub fn (o ToolOffer) docs_switch(name string, on bool) !ToolSettings {
	if o.family.scope.kind != docs_family || !o.manage || name !in o.family.switches() {
		return error(tool_denied)
	}
	o.check(docs_prefix + 'switch')!
	return o.family.change(ToolChange{op:3,action:'switch',expected:o.epoch,name:name,on:on,origin:o})!
}

fn (o ToolOffer) docs_target(target ToolFamily) bool {
	f := o.family
	return f.scope.kind == docs_family && target.scope.kind == docs_family &&
		f.scope.agent && target.scope.agent && f.scope.principal == target.scope.principal &&
		f.scope.product == target.scope.product && f.scope.room == target.scope.room && f.root == target.root
}

pub fn (o ToolOffer) docs_override(target ToolFamily, disabled []string) !ToolSettings {
	if !o.docs_target(target) || target.key == o.family.key { return error(tool_denied) }
	o.check(docs_prefix + 'make')!
	row := target.snapshot()!
	return target.change(ToolChange{op:2,action:'make',disabled:target.ordered(disabled,false)!,
		expected:row.epoch,origin:o})!
}

// Check the previous effective row under the destination's write lock.
// The offer can neither edit a sibling nor create a cross-room override.
fn (o ToolOffer) docs_write(target ToolFamily, op int, previous ToolRow, db ToolQuery) ! {
	name := docs_prefix + if op == 2 { 'make' } else { 'switch' }
	if op !in [2,3] || name !in o.names || (op == 3) != (target.key == o.family.key) {
		return error(tool_denied)
	}
	source := if op == 3 { previous } else { o.family.stored(db)! }
	allowed, _ := o.family.access(5,'invoke',name,true,false)!
	if !contracts.sub_switch_origin(o.docs_target(target),source.settings.present,o.epoch,
		source.epoch,allowed,'manage' !in source.settings.disabled) { return error(tool_denied) }
}

pub fn (o ToolOffer) docs_config() !ToolSettings {
	if o.family.scope.kind != docs_family || !o.manage { return error(tool_denied) }
	o.check(docs_prefix + 'config')!
	o.family.require(1,'read','',true)!
	return o.checked(docs_prefix + 'config',false)!
}

pub struct GuideAccess {
pub:
	live bool
	work bool
	revision i64
}

// Returned by the trusted registry. Callbacks receive the product and
// room through the bound ToolScope, including at result delivery.
pub struct GuideSource {
pub:
	access fn (ToolScope) GuideAccess @[required]
	list fn (ToolScope,string,GuideLive) !GuideIndex @[required]
	find fn (ToolScope,string,GuideLive) !GuideFile @[required]
	read fn (ToolScope,GuideFile,GuideLive) !GuideContent @[required]
}

pub struct GuideIndex {
pub:
	base []GuideFile
	plugins []GuidePlugin
	root map[string]string
}

pub struct GuidePlugin {
pub:
	plugin string
	title string
	description string
	state string
	folder string
	docs []GuideFile
}

pub struct GuideFile {
pub:
	doc string
	title string
	summary string
	bytes int
	whole bool = true
	path string
	unreadable string
}

pub struct GuideContent {
pub:
	text string
	headings []GuideHeading
}

pub struct GuideRequest {
pub:
	doc string
	section ?string
	part ?int
	outline bool
	page ?int
}

pub type GuideLive = fn () bool

fn docs_id(doc string) bool {
	if doc.len == 0 || doc.len > 1536 || !utf8.validate_str(doc) { return false }
	if !doc.contains(':') { return valid_plugin_name(doc) }
	owner := doc.all_before(':')
	topic := doc.all_after(':')
	return (owner == 'pi' || valid_plugin_name(owner)) && !topic.contains(':')
		&& storage.plugin_topic_name(topic)
}

fn (o ToolOffer) docs_begin(source GuideSource, name string, ctx GuideLive) !GuideAccess {
	scope := o.family.scope
	if scope.kind != docs_family || !scope.agent || !ctx() { return error(tool_denied) }
	o.check(name)!
	grant := source.access(scope)
	if !grant.live || grant.revision < 0 || !ctx() { return error(tool_denied) }
	return grant
}

fn (o ToolOffer) docs_end(source GuideSource, name string, entry GuideAccess, paths bool,
	outline bool, ctx GuideLive) ! {
	scope := o.family.scope
	now := source.access(scope)
	o.checked(name,false)!
	if !contracts.docs_release(scope.agent,now.live,now.revision == entry.revision,ctx(),
		entry.work && now.work,paths,outline) { return error(tool_denied) }
}

fn guide_reference(file GuideFile, paths bool) !json2.Any {
	if !docs_id(file.doc) || file.bytes < 0 || file.title.len > 65536 || file.summary.len > 8192 {
		return error(invalid_guide)
	}
	if file.unreadable != '' {
		if file.unreadable.len > 1024 { return error(invalid_guide) }
		return {'kind':json2.Any('unreadable'),'doc':file.doc,'why':file.unreadable}
	}
	mut row := {
		'kind': json2.Any('doc')
		'doc': file.doc
		'title': file.title
		'summary': file.summary
		'tokens': int((i64(file.bytes)*2+6)/7)
		'whole': file.whole
	}
	if paths && file.path != '' { row['path'] = file.path }
	return row
}

pub fn (o ToolOffer) list_docs(source GuideSource, prefix string, ctx GuideLive) !json2.Any {
	if prefix.len > 1536 || !utf8.validate_str(prefix) || prefix.runes().len > 384 { return error(tool_invalid) }
	grant := o.docs_begin(source,docs_list,ctx)!
	index := source.list(o.family.scope,prefix,ctx) or { return error(tool_denied) }
	if index.base.len > 4096 || index.plugins.len > 4096 { return error(invalid_guide) }
	mut base := []json2.Any{}
	mut plugins := []json2.Any{}
	mut seen := map[string]bool{}
	for file in index.base {
		if !ctx() || !file.doc.starts_with('pi:') || file.doc in seen { return error(invalid_guide) }
		seen[file.doc] = true
		base << guide_reference(file,grant.work)!
	}
	mut chosen := map[string]GuidePlugin{}
	for item in index.plugins {
		if !item.plugin.starts_with(prefix) { continue }
		if !valid_plugin_name(item.plugin) || item.plugin in chosen || item.docs.len > 16384 {
			return error(invalid_guide)
		}
		chosen[item.plugin] = item
	}
	for plugin in model.sorted_keys(chosen.keys()) {
		if !ctx() { return error(tool_denied) }
		item := chosen[plugin] or { return error(invalid_guide) }
		mut files := map[string]GuideFile{}
		for file in item.docs {
			if (file.doc != plugin && !file.doc.starts_with(plugin + ':')) || file.doc in files {
				return error(invalid_guide)
			}
			files[file.doc] = file
		}
		mut rows := []json2.Any{}
		for id in model.sorted_keys(files.keys()) {
			if !ctx() { return error(tool_denied) }
			rows << guide_reference(files[id] or { return error(invalid_guide) },grant.work)!
		}
		mut row := {
			'plugin':json2.Any(plugin)
			'title':item.title
			'description':item.description
			'state':item.state
			'docs':rows
		}
		if grant.work && item.folder != '' { row['folder'] = item.folder }
		plugins << json2.Any(row)
	}
	mut answer := {'base':json2.Any(base),'plugins':json2.Any(plugins)}
	if grant.work && index.root.len > 0 {
		mut paths := map[string]json2.Any{}
		for key in ['root','plugins','api','web','chord','chordDocs','durable','ai'] {
			if path := index.root[key] { paths[key] = path }
		}
		answer['root'] = paths
	}
	o.docs_end(source,docs_list,grant,grant.work,false,ctx)!
	return answer
}

fn (r GuideRequest) mode(whole bool) !int {
	if !docs_id(r.doc) { return error(tool_invalid) }
	if section := r.section {
		if section.len == 0 || section.len > 4000 || !utf8.validate_str(section)
			|| section.runes().len > 1000 { return error(tool_invalid) }
	}
	part := r.part or { 0 }
	page := r.page or { 0 }
	if (r.part != none && part < 1) || (r.page != none && page < 1) { return error(tool_invalid) }
	mode := contracts.docs_read_mode(r.outline,r.section != none,part,page,whole)
	if mode == 0 { return error(tool_invalid) }
	return mode
}

fn docs_near(id string) []string {
	mut candidates := [id.replace_once(':','.'),id.replace_once('.',':')]
	if id.contains('.') { candidates << id.all_before_last('.') + ':' + id.all_after_last('.') }
	mut result := []string{}
	for name in candidates {
		if name != id && name !in result && docs_id(name) { result << name }
	}
	return result
}

// The lookup is confined to the same authorized source and revision.
// No free-form path or provider error can reach the returned message.
fn (o ToolOffer) missing_doc(source GuideSource, id string, grant GuideAccess, ctx GuideLive) IError {
	mut suggestion := ''
	for other in docs_near(id) {
		o.docs_end(source,docs_read,grant,false,false,ctx) or { return error(tool_denied) }
		if found := source.find(o.family.scope,other,ctx) {
			if found.doc == other && found.unreadable == '' {
				suggestion = ' (did you mean "' + other + '"?)'
				break
			}
		}
	}
	o.docs_end(source,docs_read,grant,false,false,ctx) or { return error(tool_denied) }
	return error('No document "' + id + '"' + suggestion + '. Use ' + docs_list + ' to list the available documents.')
}

pub fn (o ToolOffer) read_doc(source GuideSource, request GuideRequest, ctx GuideLive) !json2.Any {
	grant := o.docs_begin(source,docs_read,ctx)!
	request.mode(true)!
	scope := o.family.scope
	file := source.find(scope,request.doc,ctx) or { return o.missing_doc(source,request.doc,grant,ctx) }
	if file.doc != request.doc || file.unreadable != '' || !ctx() { return error(invalid_guide) }
	mode := request.mode(file.whole)!
	o.docs_end(source,docs_read,grant,false,request.outline,ctx)!
	body := source.read(scope,file,ctx) or { return error(invalid_guide) }
	if !ctx() || body.text.len > 4194304 || !utf8.validate_str(body.text) { return error(invalid_guide) }
	title := if file.title != '' { file.title } else { guide_head(body.text, file.doc)!.title }
	if title.len > 65536 || !utf8.validate_str(title) { return error(invalid_guide) }
	mut row := map[string]json2.Any{}
	if mode == 2 {
		index := guide_index(body.text,body.headings,file.whole)!
		row = index.page(file.doc,title,request.page or { 1 })!
	} else {
		mut answer := body.text
		if section := request.section {
			index := guide_index(body.text,body.headings,file.whole)!
			key, text := index.section_named(section)!
			row['section'] = key
			answer = text
		}
		parts := guide_parts(answer)!
		part := request.part or { 0 }
		if part > parts.len { return error(tool_invalid) }
		row['kind'] = 'text'
		row['doc'] = file.doc
		row['title'] = title
		row['chars'] = prompt_units(answer)
		row['part'] = part
		row['parts'] = parts.len
		row['text'] = if part == 0 { answer } else { parts[part-1] }
		if grant.work && file.path != '' { row['path'] = file.path }
	}
	o.docs_end(source,docs_read,grant,'path' in row,mode == 2,ctx)!
	return row
}

// Budget the full JSON envelope using the largest page numbers. Include
// comma separators and count UTF-16 units, as the upstream worker does.
fn (g Guide) page(id string, title string, page int) !map[string]json2.Any {
	mut result := {
		'kind':json2.Any('outline')
		'doc':id
		'title':guide_cut(title,200,false)
		'page':1000000000
		'pages':1000000000
		'headings':[]json2.Any{}
	}
	envelope := prompt_units(model.encode(result))
	mut size := envelope
	mut pages := 1
	mut rows := []json2.Any{}
	for h in g.rows {
		item := {'key':json2.Any(h.key),'level':h.level,'title':h.title,'own':h.own,'span':h.span}
		added := prompt_units(model.encode(item)) + 1
		if contracts.docs_page_break(size,added,size == envelope) {
			size = envelope
			pages++
		}
		if added > 30000-size { return error(invalid_guide) }
		size += added
		if pages == page { rows << json2.Any(item) }
	}
	if page > pages { return error(tool_invalid) }
	result['headings'] = rows
	result['page'] = page
	result['pages'] = pages
	return result
}
