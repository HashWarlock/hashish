module hashish

import os
import rand

fn test_setup_owner_session_and_home_through_public_api() ! {
	root := os.join_path(os.temp_dir(), 'vroom-tour-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	items := [VroomHomeItem{id: 't',kind: 'pi.sessions.defaults',admitted:true,defaults:true}]
	assert vroom_home(items)!.cells == ['t','']
	route := vroom_tour_route(['coding','agent'])!
	rows := vroom_tour_steps(route.step,VroomTourFacts{provider:.present, model:.present, session:.missing})!
	assert rows[9].blocked_by == 'session'
	id := 'sha256:' + 'c'.repeat(64)
	host := VroomTourHost{
		authorize: fn [id] (_ string) VroomTourGrant {
			return VroomTourGrant{principal:id,owner:true,approved:true}
		}
		status: fn (_ string) !string { return 'live' }
		create: fn (key string) !string { return key[7..] }
	}
	assert !vroom_owner_tour(root,id,host,'read','')!.begun
	vroom_owner_tour(root,id,host,'reach','session')!
	session := vroom_owner_tour(root,id,host,'open','')!
	assert session.step == 'session' && session.workspace.len == 64
	assert vroom_owner_tour(root,id,host,'open','')! == session
}
