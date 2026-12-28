module main

import hashish
import json2

fn count(locale string, args []json2.Any) !string {
	if args.len != 1 || args[0] !is int { return error('Expected a check count') }
	return hashish.vroom_number(locale, args[0].f64())!
}

fn main() {
	// The host owns these example registrations. In production check the
	// current room grant and registered manifest on each authorization.
	viewer := 'sha256:' + 'a'.repeat(64)
	room := '3b385249-9a25-411b-bd4d-2bfa341756bc'
	app := 'sha256:' + '1'.repeat(64)
	brand := 'sha256:' + '2'.repeat(64)
	host := hashish.new_vroom_surfaces(viewer, 'billing', room, fn [viewer, room, app, brand] (user string, product string, id string, plugin string, build string) bool {
		return user == viewer && product == 'billing' && id == room
			&& ((plugin == '' && build == '') || (plugin == 'app' && build == app) || (plugin == 'brand' && build == brand))
	})!
	defer { host.close() }
	mut base := hashish.VroomSurfacePack{ plugin: 'app', build: app }
	base.catalog('billing', 'en', false, false, {}, {
		'checks': fn (locale string, args []json2.Any) !string {
			return count(locale, args)! + ' checks'
		}
	})!
	base.catalog('billing', 'de', false, false, {}, {
		'checks': fn (locale string, args []json2.Any) !string {
			return count(locale, args)! + ' Tests'
		}
	})!
	mut overlay := hashish.VroomSurfacePack{ plugin: 'brand', build: brand }
	overlay.theme('gold', 'Gold', 'dark', {
		'accent': '#d6a726'
	}, {}, {})!
	overlay.catalog('billing', 'de', true, true, {}, {
		'checks': fn (locale string, args []json2.Any) !string {
			return 'Tests ' + count(locale, args)!
		}
	})!
	host.reload([base])!
	client := host.mount(hashish.VroomSurfaceSettings{ locale: 'en' }, {
		'namespace': json2.Any('billing')
		'key':       'checks'
		'params':    [json2.Any(1234)]
	}, fn (frame hashish.VroomSurfaceFrame) ! {
		println('Billing  |  ' + frame.text)
	})!
	client.choose(hashish.VroomSurfaceSettings{ locale: 'de', dark: 'gold' })!
	held := client.hold()!
	host.reload([base, overlay])!
	if _ := held.read() { panic('Stale reference') }
	assert client.hold()!.read()!.theme == 'gold'
	host.reload([base])!
	assert client.hold()!.read()!.theme == 'chord.dark'
	client.unmount()
}
