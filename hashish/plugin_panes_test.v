module hashish

import json2
import os
import rand

fn test_public_signed_plugin_panes() ! {
	root := os.join_path(os.temp_dir(), 'vroom-panes-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	digest := 'sha256:' + 'a'.repeat(64)
	inventory := json2.encode({
		'problems': json2.Any([]json2.Any{})
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('review')
			'root':     'local'
			'approved': true
			'base':     false
			'single':   false
			'manifest': '{"name":"team.review","title":"Review","version":"1","description":"Releases"}'
			'facets':   json2.Any({
				'web': json2.Any(digest)
			})
		})])
	})
	viewer := fn () i64 { return 1 }
	deployment := open_vroom_plugin_deployment(root, 'orders', 'sha256:' + 'b'.repeat(64),
		viewer, fn (_ string) !string { return '{"failed":[]}' }, inventory)!
	defer { deployment.close() }
	deployment.start_web()!
	page := mount_vroom_page(deployment, 'orders', 'sha256:' + 'c'.repeat(64), viewer, fn [digest] (id string, script string) i64 {
		if id == 'review' && script == digest { return 1 }
		return 0
	}, fn (_ string, _ string) !VroomPageComponent {
		return VroomPageComponent{
			view:  fn () !VroomPageContent {
				return VroomPageContent{'Orders', ['Awaiting review']}
			}
			close: fn () {}
		}
	})!
	defer { page.close() }
	plan := VroomPanelPlan{
		groups:  [VroomPanelGroup{ id: 'work', active: 'review', tabs: [VroomPanelSlot{ plugin: 'review', closable: true }] }]
		focused: 'review'
	}
	panes := VroomProductPanes(page.panes(plan, false)!)
	model := VroomPanelView(panes.view()!)
	assert model.bodies.len == 1 && model.bodies[0].lines == ['Awaiting review']
	event := VroomPanelEvent{ layout: model.layout, revision: model.revision, kind: 'close', pane: 'review', action: 'closeTab' }
	if _ := panes.act(event, {}, fn () bool { return false }) {
		assert false
	}
	decision := VroomPanelDecision(panes.act(event, {}, fn () bool { return true })!)
	assert decision.kind == 'close' && decision.closed == ['review']
	page.close()
	if _ := panes.view() {
		assert false
	}
	println('PASS public product deployment, pane projection, authorized close proposal and teardown')
}
