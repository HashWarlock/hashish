module hashish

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
