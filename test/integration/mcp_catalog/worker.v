module main

import hashish
import json2

// The host grants only Billing's lookup in a catalog whose two servers
// have the same alias. Exercise the public API on both real HTTP peers.
fn worker_script(catalog hashish.VroomMcpCatalog, root string, principal string, revision string,
	lookup string) ! {
	host := hashish.VroomCodeHost{
		principal: principal
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		authorize: fn [lookup] (kind string, name string) bool {
			return (kind in ['session', 'model'] && name == 'codemode')
				|| (kind == 'script' && name in [lookup, 'pi.codemode.api', 'pi__things__workspace__things'])
		}
	}
	ns := lookup.all_before_last('__')
	code := 'return { api: await api("' + ns + '"), rows: (await tools.pi__things__workspace__things({})).map((row) => [row.name, row.toolsIn ?? null]), result: await tools.' +
		lookup + '({id:7}) };'
	mut original := ''
	for mode in ['create', 'write'] {
		s := hashish.open_vroom_mcp_code(root, 'script', mode, 'demo', host, catalog, revision)!
		defer { s.close() }
		s.submit('review', 'codemode', {'code': json2.Any(code)})!
		answer := s.run()!.as_map()
		check(answer['status']!.str() == 'completed' && answer['journaled']!.int() == 3)!
		text := hashish.compact(answer['result']!)
		if mode == 'create' {
			original = text
		} else {
			check(original == text)!
		}
		s.close()
	}
	println(original)
}
