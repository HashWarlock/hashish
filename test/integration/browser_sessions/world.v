module main

import context
import hashish.testing
import json2

struct PageSnapshot {
	revision string
	attributes [][]string
}

struct PageFrames {
	revision string
	frames []testing.SentFrame
}

fn run_world() ! {
	frames := json2.decode[PageFrames]($embed_file('@VMODROOT/hashish/testing/testdata/pi-page-frames.json').to_string())!
	assert frames.frames.len == 85
	pin := json2.decode[PageSnapshot]($embed_file('@VMODROOT/hashish/testing/testdata/pi-page-world.json').to_string())!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pin.attributes.len == 3 && pin.revision == frames.revision
	things := testing.Plugin{
		name: 'pi.things'
		things: fn (_ testing.Runtime) !testing.ThingService {
			return testing.ThingService{
				close: fn () ! {}
				invoke: fn (q testing.ThingRequest, _ context.Context) !string {
					return match q.method {
						'pi' { '"pi"' }
						'machineOwner' { '{"person":"owner"}' }
						'makeWorkspace' { '"team"' }
						'createPerson' { '"anna"' }
						'setRole' { 'null' }
						'createInvite' { '{"link":"local.invite"}' }
						'redeemInvite' { '{"kind":"made","person":"visitor"}' }
						else { return error('Unexpected store call') }
					}
				}
			}
		}
	}
	// Exercise each identity on both viewports. Screen size grants no role.
	for role in ['editor', 'guest'] {
		for mobile in [false, true] {
			exercise_world(things, frames, pin, role, mobile)!
		}
	}
}

fn exercise_world(things testing.Plugin, frames PageFrames, pin PageSnapshot, role string, mobile bool) ! {
	c := testing.new_case_waits('component')
	defer { c.end(false) }
	w := testing.page_world(c, testing.WorldOptions{
		server: testing.Options{ plugins: [things] }
		role: role
		viewport: if mobile { testing.Viewport{390, 844, true, true} } else { testing.Viewport{} }
	}, fn [role] (client testing.LocalClient, req testing.BrowserRequest) !testing.BrowserReply {
		if req.action != 'close' {
			expected := if role == 'guest' { 'visitor' } else { 'anna' }
			assert client.principal()!.id == expected
		}
		return dispatch(req)!
	}, context.background())!
	defer { w.close() or {} }
	page := w.page.browser
	attr := 'data-probe-value'
	page.record_attribute(attr)!
	w.record_frames()!
	w.probe('settings', {})!
	w.shows('#title')!
	page.ready('#frames')!
	assert w.sent_frames()! == frames.frames[..9]
	assert w.holds()! == frames.frames[2..9]
	assert page.text('#title')! == 'Settings'
	assert w.gone('#missing')!
	assert page.attribute_values(attr)!.sorted() == pin.attributes[0]
	page.click('#append')!
	assert page.text('#pointer')! == if mobile { 'touch' } else { 'mouse' }
	assert page.attribute_values(attr)!.sorted() == pin.attributes[1]
	w.probe('list', { 'w': 'child', 'q': 'R&D + 10% / 東京~', 'empty': '' })!
	assert page.text('#title')! == 'R&D + 10% / 東京~'
	assert page.attribute_values(attr)! == pin.attributes[2]
	assert w.holds()!.len == 0
	w.page.client.close()
	if _ := w.holds() { panic('Frames after revocation') }
	if _ := page.attribute_values(attr) { panic('Observation after revocation') }
	if _ := w.probe('settings', {}) { panic('Navigation after revocation') }
	w.close()!
	assert c.diagnostics().clean()
}
