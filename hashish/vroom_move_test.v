module hashish

import time

struct TrialMove {
mut:
	sent []string
}

fn test_public_move_dialog() ! {
	r := open_vroom_registry('sha256:' + 'e'.repeat(64), 'fulfillment',
		'00000000-0000-0000-0000-000000000002', .page_apps, fn (_ VroomRegistryCheck) VroomRegistryGrant {
			return VroomRegistryGrant{true, true, true, 1, time.now().unix_milli() + 60000}
		})!
	defer { r.close() or {} }
	host := r.page_host(fn (t VroomPageTarget) VroomPageRead {
		if t.workspace != 'orders' { return VroomPageRead{} }
		return VroomPageRead{
			state:   'ready'
			version: 1
			rows:    [VroomPageRow{ workspace: 'pi' }, VroomPageRow{ workspace: 'orders' }]
			views:   VroomPageViews{ own: [VroomPageView{ id: 'test.view', nests: true }] }
		}
	})!
	defer { host.close() or {} }
	t := VroomPageTarget{ kind: 'workspace', workspace: 'orders' }
	links := host.links(host.tab(t, '', [])!)!
	cmd := VroomPageLinks(links).target_commands('https://test.example', fn (_ VroomPageSubject) VroomPageCommandGrant {
		return VroomPageCommandGrant{ visible: true, share: true, generation: 1, expires_ms: time.now().unix_milli() + 60000 }
	})!
	page := cmd.workspace(VroomPageListOptions{}, fn (_ VroomPageSubject) !VroomPageWorkspaceRead {
		return VroomPageWorkspaceRead{ present: true, name: 'Orders', parent: 'pi', parent_move: true }
	})!
	mut log := &TrialMove{}
	option := VroomPageMoveOption{
		kinds: ['lab.place']
		offer: fn [mut log] (_ VroomPageMoveRequest, _ VroomPageSheetSignal) !VroomPageMoveOffer {
			return VroomPageMoveOffer{
				key:        'publish'
				label:      'Update catalog'
				by_default: true
				run:        fn [mut log] (q VroomPageMoveRequest, _ VroomPageSheetSignal) ! {
					log.sent << 'update ' + q.to
				}
			}
		}
	}
	dialog := page.move_dialog(false, VroomPageMoveDriver{
		kind:    'lab.place'
		level:   fn (_ VroomPageMoveRequest, id string) !VroomPageMoveLevel {
			if id == 'pi' {
				return VroomPageMoveLevel{
					id:       id
					kind:     'lab.place'
					name:     'Root'
					move:     true
					children: [VroomPageMoveChild{ id: 'operations', name: 'Operations', kind: 'lab.place', present: true }]
				}
			}
			return VroomPageMoveLevel{ id: id, parent: 'pi', kind: 'lab.place', name: 'Operations', move: true }
		}
		read:    fn (_ VroomPageMoveRequest, _ VroomPageSheetSignal) !VroomPageMoveRead {
			return VroomPageMoveRead{ state: 'ready', impact: VroomPageMoveImpact{ people: ['Sam'] } }
		}
		write:   fn [mut log] (q VroomPageMoveRequest, signal VroomPageSheetSignal) ! {
			assert q.subject.target.workspace == 'orders' && q.from == 'pi' && !signal.aborted()
			log.sent << 'move ' + q.to
		}
		options: [option]
	})!
	assert !dialog.view()!.confirm
	dialog.enter('operations')!
	dialog.choose('operations')!
	view := dialog.view()!
	assert view.confirm && view.impact.people == ['Sam'] && view.options[0].checked
	assert dialog.confirm()!.step == 'moved'
	assert log.sent == ['move operations', 'update operations']
	println('PASS public V Move dialog, permission-bound source, impact, selected option and ordered completion')
}
