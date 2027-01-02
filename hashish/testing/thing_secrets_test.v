module testing

fn secret_fixture() !Host {
	return test_server(Options{ plugins: [Plugin{ name: 'pi.things' }, Plugin{ name: secrets_owner },
		Plugin{ name: 'demo.app' }] })!
}

fn test_thing_secret_reservation_is_bound_to_the_same_make_and_store() ! {
	h := secret_fixture()!
	defer { h.close() or {} }
	jobs := h.thing_jobs()!
	store := jobs.records()!
	links := store.secret_associations()
	for phase in [RecordPhase.absent, .workspace, .archived] {
		store.set_phase('app', phase)!
		assert links.reserve('app', 'token')! == 'changed'
	}
	store.set_phase('app', .making)!
	assert links.reserve('app', 'token')! == 'reserved'
	assert links.pending()! == ['app', 'token']
	assert !links.bound('app', 'token')!
	store.set_phase('app', .absent)!
	store.set_phase('app', .making)!
	assert links.commit('app', 'token')! == 'changed'
	links.cancel('app', 'token')!
	assert links.reserve('app', 'other')! == 'reserved'
	jobs.reload_store()!
	assert links.commit('app', 'other')! == 'changed'
	links.cancel('app', 'other')!
	assert links.pending()!.len == 0
	store.set_phase('app', .live)!
	assert links.reserve('app', 'token')! == 'reserved'
	assert links.commit('app', 'token')! == 'committed'
	links.cancel('app', 'token')!
	assert links.bound('app', 'token')!
	assert !links.bound('other', 'token')!
	assert links.reserve('app', 'token')! == 'collision'
	assert store.owners('app')! == [secrets_owner]
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	if _ := links.bound('app', 'token') {
		assert false
	}
	current := next.thing_jobs()!.records()!.secret_associations()
	assert current.bound('app', 'token')!
	current.remove('other', 'token')!
	assert current.bound('app', 'token')!
	current.remove('app', 'token')!
	assert !current.bound('app', 'token')!
}

fn test_unapproved_secrets_plugin_cannot_construct_a_store() ! {
	h := test_server(Options{ plugins: [Plugin{ name: 'pi.things' }] })!
	defer { h.close() or {} }
	if _ := h.thing_secrets(fn (_ string, _ string) i64 { return 1 }) {
		assert false
	}
}
