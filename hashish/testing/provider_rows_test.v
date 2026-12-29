module testing

import hashish.internal.chord
import hashish.internal.model
import json2

struct ModelChange {
	kind  string
	input []ModelRow
	value []ModelRow
	ops   []json2.Any
}

struct ModelSteps {
	revision string
	trace    []ModelChange
}

fn model_steps() ![]ModelChange {
	ref := json2.decode[ModelSteps]($embed_file('@VMODROOT/hashish/testing/testdata/pi-model-rows.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.trace.len == 14
	return ref.trace
}

fn check_model_order(rows json2.Any, expected []ModelRow) ! {
	assert rows is []json2.Any
	actual := json2.decode[[]ModelRow](model.encode(rows), strict: true)!
	assert actual == expected
}

fn test_ordered_model_calls_against_pi() ! {
	order := provider_order()
	mut shown := json2.Any(json2.null)
	mut recovering := false
	for change in model_steps()! {
		if change.kind == 'initial' {
			shown = ordered_models(change.input)!
			check_model_order(shown, change.value)!
			recovering = false
			continue
		}
		failed := change.kind == 'failed'
		input := if failed { json2.Any(json2.null) } else { ordered_models(change.input)! }
		send, ops := order.advance_rows(shown, input, failed, false, recovering)!
		assert send == (change.kind != 'quiet')
		assert model.encode(json2.Any(ops)) == model.encode(json2.Any(change.ops))
		if send && !failed {
			if recovering { assert ops.len == 1 && ops[0].as_array()[0].str() == 'r' }
			shown = chord.apply_delta(shown, ops)!
			check_model_order(shown, change.value)!
		}
		if failed { shown = json2.null }
		recovering = failed
	}
	println('Matched all 14 Pi model observations including recovery with unchanged rows.')
}

fn model_site(host Host, feed ProviderRows, revoked chan bool, closed chan bool) !Loopback {
	deployment := ProviderDeployment{
		address: ProviderAddress{'billing', 'account'}
		models:  feed
		grant:   fn [revoked] (actor Actor) ProviderGrant {
			if actor.id != 'review' || revoked.len > 0 { return ProviderGrant{} }
			return ProviderGrant{revision: 'first', read: true, use_key: true}
		}
		open:    fn [closed] (_ Actor) !ProviderHandle {
			return ProviderHandle{
				observe: fn (_ Observation) !ProviderState { return ProviderState{status: 'signedIn'} }
				release: fn [closed] () ! { closed <- true }
			}
		}
	}
	return host.loopback(ListenerOptions{objects: [deployment.object()!]})!
}

fn test_model_watch_recovers_across_authenticated_subscriptions() ! {
	steps := model_steps()!
	feed := provider_rows(steps[0].input)!
	defer { feed.close() or {} }
	server := test_server(Options{})!
	defer { server.close() or {} }
	revoked := chan bool{cap: 1}
	closed := chan bool{cap: 16}
	site := model_site(server, feed, revoked, closed)!
	address := ProviderAddress{'billing','account'}
	reader := site.client('person','review')!
	worker := site.client('worker','review')!
	outsider := site.client('person','outsider')!
	defer {
		reader.close()
		worker.close()
		outsider.close()
	}
	if _ := outsider.follow_models(address) { assert false }
	if _ := reader.follow_models(ProviderAddress{'elsewhere','account'}) { assert false }
	watch := reader.follow_models(address)!
	assert watch.current()!.rows == steps[0].value
	if _ := feed.publish([steps[0].input[0], steps[0].input[0]]) { assert false }
	assert watch.current()!.rows == steps[0].value
	feed.fail()!
	assert watch.current()! == ModelCatalogView{failed:true}
	during := worker.follow_models(address)!
	assert during.current()! == ModelCatalogView{failed:true}
	feed.publish(steps[0].input)!
	assert watch.current()! == ModelCatalogView{rows:steps[0].value}
	assert during.current()! == watch.current()!
	during.stop()!
	if _ := during.current() { assert false }
	for step in steps[4..] {
		if step.kind == 'failed' {
			feed.fail()!
			assert watch.current()! == ModelCatalogView{failed:true}
		} else {
			feed.publish(step.input)!
			view := watch.current()!
			assert !view.failed
			check_model_order(ordered_models(step.input)!,view.rows)!
		}
	}
	assert watch.current()! == ModelCatalogView{}
	watch.stop()!
	if _ := watch.current() { assert false }
	assert closed.len == 2
	// A subscriber arriving later must see the latest value, even when
	// the source had no subscribers during the failure and the update.
	feed.fail()!
	feed.publish(steps[5].input)!
	reader.close()
	reconnected := site.client('person','review')!
	defer { reconnected.close() }
	fresh := reconnected.follow_models(address)!
	assert fresh.current()! == ModelCatalogView{rows:steps[5].value}
	revoked <- true
	feed.publish(steps[2].input)!
	if _ := fresh.current() { assert false }
	if _ := worker.follow_models(address) { assert false }
	assert closed.len == 3
	println('Reader and worker recovered, three references released, outsider and revoked reader denied.')
}
