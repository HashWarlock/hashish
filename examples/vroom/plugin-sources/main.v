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
	panel := second.owner_panel()!
	defer { panel.close() }
	person := 'sha256:' + sha256.hexhash('owner-b')
	if _ := panel.hold('worker', person) { panic('The panel admitted a worker') }
	holder := panel.hold('person', person)!
	holder.watch('plugins', true)!
	snapshot := holder.poll()!
	assert snapshot.contains('team.review')
	blocked := holder.call('plugin-switch', '{"plugins":["team.base"],"on":false}')!
	assert blocked.contains('is needed by team.review')
	println('Access   | Worker denied. Review still needs Base.')
	saved := holder.call('switch', '{"plugins":["team.base","team.review"],"on":false}')!
	assert saved.contains('"kind":"owed"')
	holder.release()
	second.close()
	reopened := open_product(root, 'owner-a')!
	defer { reopened.close() }
	settings := reopened.status()!
	assert settings.contains('"team.base":false') && settings.contains('"team.review":false')
	println('Catalog  | Both switches saved. Runtime confirmation pending.')
	agent_id := 'sha256:' + sha256.hexhash('checkout-agent')
	worker := hashish.VroomControlWorker{
		product:   'checkout'
		session:   'demo'
		principal: agent_id
		lease:     1
		started:   100
	}
	// The broker approves only list for this session. No worker receives
	// an owner view, arbitrary file access or authority to publish.
	agent := hashish.open_vroom_agent_control(root, worker, hashish.VroomControlRuntime{
		catalog_only: true
		clock:        fn () i64 { return 1000 }
		authorize:    fn [agent_id] (c hashish.VroomControlCheck) hashish.VroomControlGrant {
			return hashish.VroomControlGrant{
				kind:       'worker'
				session:    'demo'
				principal:  agent_id
				lease:      1
				generation: 1
				approved:   c.tool == 'pi__control__plugins__list'
				enabled:    true
				work:       true
				primary:    true
			}
		}
		base:         fn (_ hashish.VroomControlInvocation) !string { return error('Offline') }
		review:       fn (_ string, _ string) !hashish.VroomSourceReview {
			return error('Read access only')
		}
	})!
	visible := agent.call('main', 'read', 'pi__control__plugins__list', '{}')!
	assert visible.status == 'ok' && visible.body.contains('team.review')
	if _ := agent.call('main', 'edit', 'pi__control__plugins__switch', '{"plugins":["team.base"],"on":true}') {
		panic('An unauthorized change was allowed')
	}
	assert reopened.status()! == settings
	println('Agent    | Listed the catalog. Switch denied. No change saved.')
}
