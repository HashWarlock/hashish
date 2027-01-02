module main

import crypto.sha256
import encoding.base64
import json2
import os
import rand

// The numbered V vocabulary is also the browser's tokenizer dictionary.
// Reject gaps so a command cannot silently change meaning in the adapter.
fn vocabulary(source string, prefix string) !string {
	lines := os.read_lines('cmd/vroom_canvas/' + source + '.v')!
	mut words := ['']
	for line in lines {
		if !line.starts_with(prefix) { continue }
		name, id := line[prefix.len..].split_once(' = ') or { return error('Invalid command declaration') }
		if name == '' || !name.bytes().all(it >= `a` && it <= `z`) || id != words.len.str() {
			return error('Unexpected Vroom command index')
		}
		words << match name {
			'slash' { '/' }
			'question' { '?' }
			'whats' { "what's" }
			'systemgrove' { 'system-grove' }
			else { name }
		}
	}
	if words.len <= 1 || words.len > 256 { return error('Invalid command count') }
	return json2.encode(words)
}

// Generate independent browser modules. Offline dashboards only need
// the pane engine, while signed-in rooms also load session and file suggestions.
fn main() {
	if os.args.len == 3 && os.args[1] == '--cloudflare' {
		build_worker(os.args[2]) or { panic(err) }
		return
	}
	if os.args.len != 2 || os.args[1] !in ['--write', '--check'] {
		eprintln('Use --write, --check or --cloudflare OUTPUT_DIRECTORY.')
		exit(2)
	}
	panes := browser_module('cmd/vroom_canvas', 65536, false)
	words := vocabulary('commands', 'const cmd_') or { panic(err) }
	keys := vocabulary('keys', 'const key_') or { panic(err) }
	mobile_words := vocabulary('mobile', 'const mobile_') or { panic(err) }
	emit('tabs.js', browser_module('cmd/vroom_tabs', 8192, false))
	emit('tiling.js', panes.replace('@WORDS@', words).replace('@KEYS@', keys)
		.replace('@MOBILE_WORDS@', mobile_words))
	levels := os.read_file('hashish/internal/model/identifiers.v') or { panic(err) }
	words_json := levels.all_after('pub const thinking_levels = ').all_before('\n').trim_space().replace("'", '"')
	if !words_json.starts_with('[') || !words_json.ends_with(']') { panic('Missing thinking levels') }
	// Keep the original budget for choices and rank. Allow one more KiB
	// for the complete session with the two shared retry functions.
	browser_module('cmd/vroom_session', 9216, false)
	emit('session.js', browser_module('cmd/vroom_session', 10240, true).replace('@LEVELS@', words_json))
	emit('mentions.js', browser_module('cmd/vroom_mentions', 20480, false))
	emit('files.js', browser_module('cmd/vroom_files', 4608, false))
	emit('prompt.js', browser_module('cmd/vroom_prompt', 8192, false))
	emit('facets.js', browser_module('cmd/vroom_facets', 2560, false))
	emit('slots.js', browser_module('cmd/vroom_slots', 4608, false))
	emit('viewport.js', browser_module('cmd/vroom_viewport', 6144, false) + '\n'
		+ browser_module('cmd/vroom_entries', 5120, false))
	emit('apps.js', browser_module('cmd/vroom_apps', 8192, false))
	emit('sheets.js', browser_module('cmd/vroom_sheets', 6144, false))
	emit('reader.js', browser_module('cmd/vroom_reader', 8192, false))
	emit('indexeddb.js', storage_module(browser_module('cmd/vroom_indexeddb', 10240, false)))
}

fn storage_module(template string) string {
	schema := os.read_file('cmd/vroom_indexeddb/schema.json') or { panic(err) }
	mut database := template
		.replace("'@SCHEMA@'", schema.replace('\r\n', '\n').trim_space())
	for part in ['primitives', 'documents', 'writes', 'scans', 'methods'] {
		code := os.read_file('cmd/vroom_indexeddb/' + part + '.js') or { panic(err) }
		database = database.replace('  // @' + part + '@', code.replace('\r\n', '\n').trim_space()
			.split('\n').map(if it == '' { '' } else { '  ' + it }).join('\n'))
	}
	return database
}

fn wasm_binary(dir string, limit int, with_retry bool) []u8 {
	tmp := os.join_path(os.temp_dir(), 'hashish-canvas-' + rand.uuid_v4() + '.wasm')
	defer { os.rm(tmp) or {} }
	// Share the native contract bodies with the browser. The Wasm backend
	// cannot parse requires or ensures. Erase just the specifications.
	worker := dir == 'cmd/vroom_cloudflare'
	indexed := dir == 'cmd/vroom_indexeddb' || worker
	reader := dir == 'cmd/vroom_reader'
	sheets := dir == 'cmd/vroom_sheets'
	files := dir == 'cmd/vroom_files'
	apps := dir == 'cmd/vroom_apps' || sheets || files
	source := if indexed || reader || apps || dir == 'cmd/vroom_session' { tmp + '.v' } else { dir }
	if source != dir {
		mut source_code := if indexed || apps { 'module main\n' } else {
			os.read_file(dir + '/choices.v') or { panic(err) }
		}
		mut contracts := if indexed {
			['indexeddb', 'memory', 'jsonl_history', 'jsonl_scan']
		} else if sheets {
			['page_sheets']
		} else if files {
			['file_panel']
		} else if apps {
			['page_order', 'page_links']
		} else if reader {
			['transcript_live', 'transcript_progress', 'model_choice']
		} else { ['thinking'] }
		if worker { contracts << ['pi_sqlite', 'worker_storage'] }
		if with_retry { contracts << 'retry_checkpoint' }
		for file in contracts {
			path := if file == 'indexeddb' {
				'cmd/vroom_indexeddb/indexeddb.v'
			} else if file == 'file_panel' {
				'cmd/vroom_files/file_panel.v'
			} else if file in ['worker_storage', 'transcript_progress', 'model_choice'] {
				dir + '/' + file + '.v'
			} else { 'hashish/internal/contracts/' + file + '.v' }
			contract := os.read_file(path) or { panic(err) }
			mut skipping := false
			for line in contract.replace('\r\n', '\n').all_after('\n').split('\n') {
				if line in ['\trequires', '\tensures'] { skipping = true }
				if line == '{' { skipping = false }
				if !skipping { source_code += '\n' + line }
			}
			if skipping { panic('Unterminated contract in ' + file) }
		}
		os.write_file(source, source_code) or { panic(err) }
	}
	defer {
		if source != dir { os.rm(source) or {} }
	}
	mut compiler := os.new_process(@VEXE)
	compiler.set_args(['-prod', '-b', 'wasm', '-o', tmp, source])
	compiler.run()
	compiler.wait()
	compiler.close()
	if compiler.code != 0 { exit(1) }
	bytes := os.read_bytes(tmp) or { panic(err) }
	if bytes.len > limit { panic('${dir} exceeds ${limit} bytes (${bytes.len})') }
	println('${dir} ${bytes.len} bytes')
	return bytes
}

fn browser_module(dir string, limit int, with_retry bool) string {
	bytes := wasm_binary(dir, limit, with_retry)
	template := os.read_file(dir + '/loader.js') or { panic(err) }
	return '// Generated by scripts/build-vroom-canvas.v from ${dir}.\n'
		+ '// WebAssembly SHA-256 ' + sha256.hexhash(bytes.bytestr()) + '\n'
		+ template.replace('\r\n', '\n').replace('@WASM@', base64.encode(bytes))
}

fn emit(name string, content string) {
	output := 'hashish/internal/canvas/' + name
	if os.args[1] == '--write' {
		os.write_file(output, content) or { panic(err) }
	} else {
		current := os.read_file(output) or { panic(err) }
		if current.replace('\r\n', '\n') != content {
			eprintln('Stale browser module. Run .tools/v/v run scripts/build-vroom-canvas.v --write')
			exit(1)
		}
	}
}

// The Worker consumes the same V gates and Durable operations. Its Wasm
// must be a separately linked module. workerd disables dynamic compilation.
struct WorkerStore {
	table   string
	fields  []string
	keys    []string
	insert  string
	indexes map[string][]string
}

struct StoreIndexes {
	indexes map[string][]string
}

struct StoreSchema {
	stores map[string]StoreIndexes
}

// Restrict identifiers to the pinned SQLite and IndexedDB layouts. Values
// supplied by callers never become part of a column or order expression.
fn worker_stores() !map[string]WorkerStore {
	schema := json2.decode[StoreSchema](os.read_file('cmd/vroom_indexeddb/schema.json')!)!
	columns := {
		'meta':               'singleton nextId nextSeq'
		'record_ids':         'id recordType'
		'conversations':      'id ownerConversationId ownerTaskId record'
		'entries':            'id conversationId head commitSeq record'
		'tasks':              'id conversationId kind status abortRequested background record'
		'submissions':        'id conversationId requestId status record'
		'documents':          'id kind family keyValue scopeKind ownerId createdAt retiredAt record'
		'document_revisions': 'documentId seq kind version content'
	}
	if schema.stores.len != columns.len { return error('Unexpected storage schema') }
	mut stores := map[string]WorkerStore{}
	for name, props in columns {
		store := schema.stores[name] or { return error('Missing store ${name}') }
		fields := props.split(' ')
		sql := fields.map(it.camel_to_snake())
		mut indexes := map[string][]string{}
		for index, path in store.indexes {
			keys := path.map(if it == 'headConversationId' { 'conversation_id' } else { it.camel_to_snake() })
			if keys.any(it !in sql) { return error('Invalid index ${index}') }
			indexes[index] = keys
		}
		stores[name] = WorkerStore{
			table: if name == 'meta' { 'durable_metadata' } else { name }
			fields: fields
			keys: if name == 'document_revisions' { sql[..2] } else { sql[..1] }
			insert: ' (' + sql.join(',') + ') VALUES (' + fields.map('?').join(',') + ')'
			indexes: indexes
		}
	}
	return stores
}

fn build_worker(dir string) ! {
	mut migrations := [][]string{}
	source := os.read_file('hashish/internal/durable/pi_sqlite.sql')!.replace('\r\n', '\n')
	for part in source.split('-- version ')[1..] {
		if part.all_before('\n') != migrations.len.str() { return error('Migration gap') }
		statements := part.all_after('\n').trim_space().trim_right(';').split(';\n')
		if statements.any(!it.contains('PiPrefix_')) { return error('Unprefixed migration') }
		migrations << statements
	}
	if migrations.len != 4 { return error('Unexpected schema version') }
	base := 'cmd/vroom_cloudflare'
	bytes := wasm_binary(base, 16384, false)
	template := os.read_file(base + '/loader.mjs')!.replace('\r\n', '\n')
	driver := os.read_file(base + '/driver.mjs')!.replace('\r\n', '\n')
	code := storage_module(template).replace('// @driver@', driver.trim_space())
		.replace("'@STORES@'", json2.encode(worker_stores()!))
		.replace("'@MIGRATIONS@'", json2.encode(migrations))
	os.mkdir_all(dir)!
	os.write_file_array(os.join_path(dir, 'storage.wasm'), bytes)!
	os.write_file(os.join_path(dir, 'storage.mjs'), code)!
	println('Built Worker module ${dir} (Wasm SHA-256 ${sha256.hexhash(bytes.bytestr())})')
}
