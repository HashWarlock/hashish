module main

import crypto.sha256
import hashish
import json2
import os
import rand

const base = '{"name":"team.base","version":"1.0.0","title":"Base","description":"Shared controls"}'
const consumer = '{"name":"team.review","version":"1.0.0","title":"Review","description":"Review a checkout","requires":["team.base"]}'

fn open_product(root string, user string) !hashish.VroomSourceHost {
	// The approval comes from trusted constants. Neither the caller nor
	// a file being checked can choose its own approved digest.
	return hashish.open_vroom_source_host(root, 'checkout', 'sha256:' + sha256.hexhash(user), 100,
		fn () i64 { return 1 }, fn () i64 { return 1000 },
		fn [root] (request string, target string) !hashish.VroomSourceReview {
			for name, approved in {
				'base':   base
				'review': consumer
			} {
				if request == 'dir:' + os.join_path(root, name) {
					return hashish.VroomSourceReview{ folder: name, digest: 'sha256:' + sha256.hexhash(approved) }
				}
			}
			return error('Source is not approved')
		})!
}

fn preview(host hashish.VroomSourceHost) !string {
	text := host.call('plugin-look-up', '{"source":"./review"}')!
	data := json2.decode[map[string]json2.Any](text)!
	return data['ticket']!.str()
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-product-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	for name, text in {
		'base':   base
		'review': consumer
	} {
		os.mkdir(os.join_path(root, name))!
		os.write_file(os.join_path(root, name, 'plugin.json'), text)!
	}
	owner := open_product(root, 'owner-a')!
	defer { owner.close() }
	owner.call('plugin-install', '{"kind":"source","source":"./base","turnOn":[]}')!
	stale := preview(owner)!
	owner.call('switch', '{"plugins":["team.base"],"on":false}')!
	denied := owner.call('install', '{"ticket":"${stale}","turnOn":[]}')!
	assert denied.contains('"kind":"refused"')
	println('Checkout | A dependency was switched off after preview. Installation refused.')
	fresh := preview(owner)!
	ok := owner.call('install', '{"ticket":"${fresh}","turnOn":["team.base"]}')!
	assert ok.contains('"kind":"installed"') && ok.contains('"kind":"delivered"')
	println('Install  | Review and its dependency were enabled together.')
	owner.close()
	second := open_product(root, 'owner-b')!
	defer { second.close() }
	list := second.status()!
	assert list.contains('"team.base":true') && list.contains('"team.review":true')
	println('Restart  | A second owner sees both plugins.')
}
