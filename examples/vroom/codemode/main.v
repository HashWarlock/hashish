module main

// A private Vroom uses two server-installed tools. The model can request
// a review script but cannot approve the release or call publish directly.
import hashish
import json2
import os
import rand

const source = 'const report = await tools.scan({ service: "Billing" });
return await tools.publish({ report: report });'

fn example(root string) ! {
	host := hashish.VroomCodeHost{
		principal: 'sha256:' + '1'.repeat(64)
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		authorize: fn (kind string, name string) bool {
			return (kind in ['session', 'model'] && name == 'codemode')
				|| (kind == 'script' && name in ['scan', 'publish'])
				|| (kind == 'answer' && name == 'publish')
		}
	}
	tools := [
		hashish.VroomCodeTool{
			name:        'scan'
			version:     1
			script:      true
			replay_safe: true
			accept:      fn (a json2.Any) bool {
				return a.as_map().len == 1 && (a.as_map()['service'] or { return false }).str() == 'Billing'
			}
			execute:     fn (_ string, _ json2.Any) !json2.Any { return json2.Any('Passed') }
		},
		hashish.VroomCodeTool{
			name:    'publish'
			version: 1
			script:  true
			gated:   true
			accept:  fn (a json2.Any) bool {
				return a.as_map().len == 1 && (a.as_map()['report'] or { return false }).str() == 'Passed'
			}
			execute: fn (_ string, _ json2.Any) !json2.Any { return json2.Any('Approved') }
		},
	]
	s := hashish.open_vroom_code(root, 'decision', 'create', 'example', host, tools)!
	defer { s.close() }
	if _ := s.submit('release', 'publish', {
		'report': json2.Any('Passed')
	}) {
		return error('Direct call was accepted')
	}
	println('Billing  |  Direct call blocked')
	s.submit('release', 'codemode', {
		'code': json2.Any(source)
	})!
	waiting := s.run()!.as_map()
	if waiting['status']!.str() != 'waiting' { return error('Expected review') }
	println('Billing  |  Waiting for review')
	s.close()

	// In production the owner signs in before the host accepts this answer.
	resumed := hashish.open_vroom_code(root, 'decision', 'write', 'example', host, tools)!
	defer { resumed.close() }
	key := resumed.status()!.as_map()['key']!.str()
	resumed.answer('release', key, true)!
	println('Billing  |  ' + resumed.run()!.as_map()['result']!.str())
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-code-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	example(root) or { panic(err) }
}
