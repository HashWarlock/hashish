module hashish

import json2
import time

fn test_public_product_page_host() ! {
	r := open_vroom_registry('sha256:' + 'e'.repeat(64), 'fulfillment',
		'00000000-0000-0000-0000-000000000002', .page_apps, fn (_ VroomRegistryCheck) VroomRegistryGrant {
			return VroomRegistryGrant{true, true, true, 1, time.now().unix_milli() + 60000}
		})!
	defer { r.close() or {} }
	handle := r.register(VroomRegistryOwner{ plugin: 'delivery' }, [
		VroomRegistryItem{ key: 'delivery.orders', reference: 'orders' },
	])!
	host := r.page_host(fn (t VroomPageTarget) VroomPageRead {
		if t.workspace != 'fulfillment' { return VroomPageRead{} }
		return VroomPageRead{
			state:   'ready'
			version: 22
			rows:    [VroomPageRow{ workspace: 'fulfillment', app: 'delivery.orders' }]
			views:   VroomPageViews{ own: [VroomPageView{ id: 'delivery.overview', nests: true }] }
		}
	})!
	first := host.page('/at/w/fulfillment', '', false)!
	address := host.correction(first, '/at/w/fulfillment?modal=delivery.add')!
	assert address == '/w/fulfillment?app=delivery.orders&modal=delivery.add'
	link := vroom_page_link(address)
	assert link.page == link.route.address()!
	frame := host.page(address, '', false)!
	assert frame.scope == 'app delivery.orders' && !frame.display.focused
	assert host.step(frame, ['orders', 'new'], true)! == '/w/fulfillment/-/orders/new?app=delivery.orders'
	value := host.render(VroomPageFrame(frame), fn (view VroomPageFrame, e VroomRegistryEntry) !json2.Any {
		return json2.Any(e.item.reference + ' ' + view.target.workspace)
	})!
	assert value.str() == 'orders fulfillment'
	links := host.links(frame)!
	commands := VroomPageLinks(links).target_commands('https://orders.test', fn (s VroomPageSubject) VroomPageCommandGrant {
		assert s.target.workspace == 'fulfillment' && s.product == 'fulfillment'
		return VroomPageCommandGrant{
			visible:      true
			share:        true
			generation:   1
			expires_ms:   time.now().unix_milli() + 60000
			public_state: 'ready'
			public_base:  'https://public.test/store'
		}
	})!
	assert commands.menu()!.invite && commands.share(true)!.history == ['traverse', 'push']
	commands.copy(fn (address string) ! {
		assert address == 'https://public.test/store/at/w/fulfillment?from=delivery.orders'
	})!
	commands.invite('admin', fn (invite VroomPageInvite) !string {
		assert !invite.unlimited && invite.expires_ms == 86400000
		return '/_pi-roam/invite#demo'
	}, fn (address string) ! {
		assert address.starts_with('https://orders.test/_pi-roam/invite#')
	})!
	list := commands.invitations('', fn (_ VroomPageSubject, id string) !VroomPageInviteSnapshot {
		return VroomPageInviteSnapshot{
			revision: 7
			now:      10
			loaded:   id == 'a'
			rows:     [VroomPageInviteRow{ id: 'a', role: 'editor', expires: 20 }]
		}
	})!
	assert list.list()!.open.len == 1
	question := VroomPageRevokeQuestion(list.ask('a')!)
	question.confirm(true, fn (q VroomPageRevoke) ! {
		assert q.revision == 7 && !q.remove_people
	})!
	group := VroomPageGroupSheet(commands.group_sheet()!)
	outcome := group.make('Analysts', '', fn (_ VroomPageSubject, name string) !string {
		assert name == 'Analysts'
		return 'analysts'
	}, fn (_ VroomPageSubject, id string, role string) ! {
		assert id == 'analysts' && role == 'participant'
	})!
	assert outcome.kind == 'open' && outcome.move.kind == 'replace'
	println('PASS public target commands, copy, timed invitation, revoke confirmation and group creation')
	sheets := commands.sheets(fn (_ VroomPageSubject) VroomPageSettingsAccess {
		return VroomPageSettingsAccess{ here: true, admitted: true, own_title: true, rename: true }
	})!
	row := sheets.show(VroomPageSheetOptions{ kind: 'row', name: 'Orders' })!
	row.rename()!
	row.type_name('   Returns    ')!
	status := row.blur(fn (change VroomPageSheetChange, signal VroomPageSheetSignal) ! {
		assert !signal.aborted() && change.action == 'rename' && change.name == 'Returns'
	})!
	assert status.step == 'saved'
	small := sheets.show(VroomPageSheetOptions{ kind: 'confirm', phone: true })!
	assert small.view()!.form == 'drawer' && !row.active()
	result := small.confirm(fn [small] (_ VroomPageSheetChange, signal VroomPageSheetSignal) ! {
		assert small.dismiss('escape')!.step == 'ignored'
		assert small.dismiss('back')!.step == 'aborted'
		assert signal.aborted()
	})!
	assert result.step == 'dropped' && row.active()
	assert row.dismiss('escape')!.step == 'closed'
	println('PASS public sheet stack, rename, pending Escape and Back')
	place_cmd := VroomPageLinks(links).target_commands('https://orders.test', fn (_ VroomPageSubject) VroomPageCommandGrant {
		return VroomPageCommandGrant{ visible: true, share: true, generation: 1, expires_ms: time.now().unix_milli() + 60000 }
	})!
	place := place_cmd.workspace(VroomPageListOptions{}, fn (_ VroomPageSubject) !VroomPageWorkspaceRead {
		return VroomPageWorkspaceRead{ present: true, name: 'Fulfillment', rename: true, views: ['delivery.status'] }
	})!
	menu := place.view()!
	assert !menu.menu.delete && menu.menu.edit && 'app delivery.orders' in menu.choices
	change := place.apply(VroomPageWorkspaceEdit{ action: 'opener', value: 'app delivery.orders' },
		fn (event VroomPageWorkspaceChange, signal VroomPageSheetSignal) ! {
			assert !signal.aborted() && event.subject.target.workspace == 'fulfillment'
			assert event.edit.value == 'app delivery.orders'
		})!
	assert change.step == 'saved'
	assert !sheets.return_focus(true, false, false)
	println('PASS public workspace menu, protected root, app choice and replaced command scope')
	item := VroomPageTarget{ kind: 'thing', workspace: 'fulfillment', id: 'order-42' }
	detail := VroomPageDestination{ kind: 'piece', piece: ['summary'] }
	assert links.href(item, detail)! == '/at/w/fulfillment/t/order-42/-/summary?app=delivery.orders'
	assert links.hrefs([item], detail)! == [links.href(item, detail)!]
	binding := VroomBridgeBinding{
		principal: 'sha256:' + 'e'.repeat(64)
		product:   'fulfillment'
		room:      '00000000-0000-0000-0000-000000000002'
		origin:    'https://shell.test'
		authorize: fn (_ string, _ string, _ string, _ string) i64 {
			return time.now().unix_milli() + 60000
		}
	}
	bridge := new_vroom_page_bridge(binding)!
	bridge.arrive('system')!
	hello := '{"channel":"pi-host","message":{"version":1,"kind":"hello","sequence":1,"capabilities":["route"],"values":{"linkBase":"https://shell.test/products/fulfillment","insets":{"top":0,"bottom":0,"left":0,"right":0},"regions":[],"titlebarArea":{"x":0,"y":0,"width":0,"height":0}}}}'
	assert bridge.receive(binding.origin, true, hello)!.answered
	bridge.frame(true)!
	bridge.frame(true)!
	framed := host.framed_links(frame, bridge)!
	assert framed.href(item, detail)! == 'https://shell.test/products/fulfillment' + links.href(item, detail)!
	bridge.hide()!
	if _ := framed.href(item, detail) {
		assert false
	}
	bridge.restore()!
	bridge.stop()!
	signal := new_vroom_signal_page(binding)!
	assert signal.arrive('system')!.contains('hello')
	signal.stop()!
	here := links.move(item, detail, VroomPageOptions{})!
	assert here.kind == 'push' && here.path == '/w/fulfillment/t/order-42/-/summary?app=delivery.orders'
	pane := links.move(item, detail, VroomPageOptions{ provider: true, replace: true })!
	assert pane.kind == 'open' && pane.target == item && pane.destination == detail
	click := links.follow('https://orders.test', address, 'https://orders.test/w/fulfillment', VroomPageClick{})!
	assert click.kind == 'push' && click.path == '/w/fulfillment'
	handle.remove()!
	if _ := links.move(item, detail, VroomPageOptions{}) {
		assert false
	}
	if _ := host.step(frame, [], false) {
		assert false
	}
	fallback := host.page(address, '', false)!
	assert fallback.display.replacement == '/w/fulfillment?view=delivery.overview'
	target := VroomPageTarget{ kind: 'workspace', workspace: 'fulfillment' }
	tab := host.tab(target, '', ['summary'])!
	assert tab.display.id == 'delivery.overview' && tab.embedded
	assert tab.display.piece == ['summary']
	host.close()!
	if _ := host.page(address, '', false) {
		assert false
	}
	println('PASS public V page host, app dispatch, frame links, pane, modal, withdrawal, view fallback, tab and closure')
}

fn test_public_catalog_paint() ! {
	r := open_vroom_registry('sha256:' + 'e'.repeat(64), 'fulfillment',
		'00000000-0000-0000-0000-000000000002', .page_apps, fn (_ VroomRegistryCheck) VroomRegistryGrant {
			return VroomRegistryGrant{true, true, true, 1, time.now().unix_milli() + 60000}
		})!
	defer { r.close() or {} }
	r.register(VroomRegistryOwner{ plugin: 'delivery' }, [VroomRegistryItem{ key: 'delivery.orders', reference: 'catalog' }])!
	host := r.page_host(fn (t VroomPageTarget) VroomPageRead {
		if t.workspace != 'orders' { return VroomPageRead{} }
		return VroomPageRead{
			state:   'ready'
			version: 1
			rows:    [VroomPageRow{ workspace: 'pi', app: 'delivery.orders' },
				VroomPageRow{ workspace: 'orders' }]
		}
	})!
	defer { host.close() or {} }
	at := '/w/pi/orders/-/bad?app=delivery.orders'
	frame := host.page(at, '', false)!
	painter := VroomPagePainter{
		revision: 1
		location: fn [at] () !VroomPageLocation {
			return VroomPageLocation{ slot: 1, address: at, current: true }
		}
		parse:    fn (_ VroomPageFrame, p []string) !VroomPagePiece {
			if p.len > 0 && p[0] != 'plans' { return VroomPagePiece{} }
			return VroomPagePiece{ valid: true, value: 'plans', canonical: ['plans'] }
		}
		render:   fn (props VroomPageProps, entry VroomRegistryEntry) !json2.Any {
			assert props.drawing == 'delivery.orders' && props.root == 'pi' && props.focus.workspace == 'orders'
			return json2.Any(entry.item.reference + '/' + props.value)
		}
	}
	first := host.paint(VroomPageFrame(frame), painter)!
	assert first.redraw && first.output == json2.Any('catalog/plans')
	assert first.replacement == '/w/pi/orders/-/plans?app=delivery.orders'
	next := host.paint(VroomPageFrame(frame), painter)!
	assert first.mount == next.mount && !next.redraw && next.replacement == ''
	println('PASS public V product renderer, typed route fallback, retained component and one history correction')
}
