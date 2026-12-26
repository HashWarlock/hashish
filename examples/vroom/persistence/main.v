module main

import hashish
import os
import rand

const declarations = '[{"name":"release.check","version":1,"keyed":true,"persist":true,
	"schema":{"type":"object","properties":{"open":{"type":"integer","minimum":0}},
	"required":["open"],"additionalProperties":false},"initial":{"open":0}}]'

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-pi-docs-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	file := 'release.sqlite'
	initial := hashish.open_vroom_pi_documents(root, file, 'create', 'billing', declarations, 2)!
	defer { initial.close() }
	seq := initial.commit(0, '[{"name":"release.check","key":"api","id":0,"revision":0,"value":{"open":1}}]')!
	initial.close()
	next := hashish.open_vroom_pi_documents(root, file, 'write', 'billing', declarations, 2)!
	defer { next.close() }
	row := next.get('release.check', 'api')!.as_map()
	record := row['stored']!.as_map()
	id := record['id']!.i64()
	revision := record['revision']!.i64()
	count := row['value']!.as_map()['open']!.int()
	println('Billing API  |  revision ${revision}  |  ${count} open')
	next.commit(seq, '[{"name":"release.check","key":"api","id":${id},"revision":${revision},"value":{"open":0}}]')!
	next.close()
	reader := hashish.open_vroom_pi_documents(root, file, 'read', 'billing', declarations, 2)!
	defer { reader.close() }
	saved := reader.get('release.check', 'api')!.as_map()
	version := saved['stored']!.as_map()['revision']!.i64()
	remaining := saved['value']!.as_map()['open']!.int()
	println('Reopened  |  revision ${version}  |  ${remaining} open')
}
