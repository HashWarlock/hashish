module hashish

import os

fn test_review_comments_shell_settings_and_guide_access_from_v() ! {
	doc := '# Guide\nShort.\n## Review\nUse the old side.'
	at := doc.index('##') or { return error('Missing heading') }
	index := vroom_guide_index(doc,[VroomGuideHeading{key:'h1',level:1,title:'Guide'},
		VroomGuideHeading{key:'h2',level:2,title:'Review',at:at}],false)!
	assert index.section('Guide')! == '# Guide\nShort.\n'
	assert vroom_guide_head(doc,'demo')!.title == 'Guide'
	assert vroom_guide_parts(index.section('h2')!)! == ['## Review\nUse the old side.']
	patch := VroomGitPatch{text:'@@ -1 +1 @@\n-old\n+new\n'}
	parsed := patch.review()!
	threads := vroom_review_threads(parsed,[VroomReviewComment{id:'c',side:'old',end_line:7,quote:['old']}])!
	assert threads[0].row == 1
	assert vroom_shell_plan('/bin/bash','/demo',{'LANG':'C','OTHER':'excluded'})!.picked == {'LANG':'C'}
	assert vroom_shell_sources('+/demo/.zshrc:1> <sourcetrace>')! == ['/demo/.zshrc']
	assert vroom_shell_values(['THEME'],VroomShellSnapshot{user_known:true,system_known:true,
		allowed:['THEME'],user:'    Theme    REG_SZ    gold'})! == {'THEME':'gold'}
}

fn test_public_startup_recovery_distinguishes_denial_from_absence() ! {
	first := VroomLoginAttempt{completed: true, records: {'LANG': 'old'}}
	retry := VroomLoginAttempt{completed: true, marker: true, records: {'LANG': 'de\n'}}
	result := vroom_login_read('/bin/bash', '/demo', {}, ['LANG'], first, retry)!
	assert result.attempt == 2 && result.values == {'LANG': 'de'}
	system := VroomRegistryRead{completed: true, text: '    LANG    REG_SZ    en'}
	denied := VroomRegistryRead{completed: true, code: 1}
	assert vroom_registry_read(['LANG'], denied, system, {}, ['LANG']) == none
	missing := VroomRegistryRead{...denied, missing: true}
	assert vroom_registry_read(['LANG'], missing, system, {}, ['LANG'])! == {'LANG': 'en'}
}

struct ReadSettingsGrant {
mut:
	work bool = true
	generation i64 = 1
}

fn test_live_settings_follow_the_current_room_lease() ! {
	mut rights := &ReadSettingsGrant{}
	machine := select_vroom_machine(VroomMachineSelection{
		principal: 'sha256:' + 'a'.repeat(64)
		product: 'inventory'
		room: '00000000-0000-0000-0000-000000000001'
		machine: 'this-device'
		root: os.real_path(os.getwd())
	}, fn [rights] (req VroomMachineRequest) VroomMachineGrant {
		return VroomMachineGrant{
			member: req.principal == 'sha256:' + 'a'.repeat(64) && req.product == 'inventory'
				&& req.room == '00000000-0000-0000-0000-000000000001'
			live: true
			machine: req.machine == 'this-device'
			work: rights.work
			approved: req.action == 'select' || (req.action == 'settings' && !req.shell
				&& req.target == 'example.reader' && req.args == ['ROOM_THEME'])
			generation: rights.generation
			expires_ms: 4102444800000
		}
	})!
	assert machine.settings_stamp('sample') == none
	blocked := machine.run_program(VroomEnvironmentCommand{program: 'absent'}, VroomProgramOptions{
		cancelled: fn () bool { return true }
		texts: VroomProgramTexts{stopped: 'Cancelled.'}
	})
	assert blocked.reason == 'stopped' && blocked.message == 'Cancelled.' && blocked.stdout.len == 0
	mut owner := machine.settings()
	defer { owner.close() }
	assert owner.register('example.reader', ['PRIVATE']) == none
	assert owner.register('example.other', ['ROOM_THEME']) == none
	_, _ := owner.register('example.reader', ['ROOM_THEME'])!
	req := owner.request()
	out := owner.complete(req.token, {'ROOM_THEME': 'gold'})!
	assert owner.resolve(out[0])!.text == 'gold'
	owner.changed(req.watch)
	inflight := owner.request()
	rights.work = false
	assert owner.resolve(out[0]) == none
	assert owner.complete(inflight.token, {'ROOM_THEME': 'late'})!.len == 0
	assert owner.request().watch == 0
	rights.work = true
	assert owner.request().token == 0
	_, _ := owner.register('example.reader', ['ROOM_THEME'])!
	again := owner.request()
	rights.generation++
	assert owner.complete(again.token, {'ROOM_THEME': 'old generation'})!.len == 0
	assert owner.request().watch == 0
	mut events := vroom_registry_signals(0)!
	assert events.output('rea') == 0 && events.output('dy\n') == 1
	assert !events.timeout(60000)
	events.stop()
	assert !events.finish()
}
