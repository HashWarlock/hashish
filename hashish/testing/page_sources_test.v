module testing

import hashish.internal.chord
import hashish.internal.model
import json2

struct PageFeedEvent {
	id    string
	value json2.Any
	ops   []json2.Any
}

struct PageFeedStep {
	input  json2.Any
	value  json2.Any
	events []PageFeedEvent
}

struct PageFeedCase {
	kind    string
	initial json2.Any
	steps   []PageFeedStep
}

struct PageFeedCases {
	revision string
	cases    []PageFeedCase
	windows  []FeedWindowCase
}

struct FeedWindowCase {
	first   int
	initial []json2.Any
	steps   []FeedWindowStep
}

struct FeedWindowStep {
	action string
	input  []json2.Any
	rows   []json2.Any
	more   bool
}

@[heap]
struct PageFeedLog {
mut:
	events []PageFeedEvent
	second ?PageSubscription
}

fn (mut log PageFeedLog) listen(source StandInSource, id string) !PageSubscription {
	sub := source.watch(fn [mut log, id] (event StandInChange) {
		log.events << PageFeedEvent{id, event.value, event.ops}
		if id == 'a' {
			if b := log.second { b.detach() }
		}
	})!
	log.events << PageFeedEvent{id, sub.initial, []json2.Any{}}
	return sub
}

fn test_page_sources_follow_the_pinned_observer_schedule() ! {
	data := json2.decode[PageFeedCases]($embed_file('@VMODROOT/hashish/testing/testdata/pi-page-sources.json').to_string(),
		strict: true
	)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.cases.len == 3
	for sample in data.cases {
		source := if sample.kind == 'rows' {
			stand_in_rows('products', ['id'], ['hidden', 'name'], sample.initial.as_array())!
		} else {
			stand_in_value(sample.initial)!
		}
		mut log := &PageFeedLog{}
		a := log.listen(source, 'a')!
		b := log.listen(source, 'b')!
		log.second = b
		assert sample.steps.len == 5
		for i, step in sample.steps {
			if i == 3 {
				a.detach()
				a.detach()
			}
			if i == 4 { log.listen(source, 'c')! }
			source.set(step.input)!
			assert model.encode(source.value()!) == model.encode(step.value)
			assert log.events.len == step.events.len
			for n, event in log.events {
				want := step.events[n]
				assert event.id == want.id
				assert model.encode(event.value) == model.encode(want.value)
				assert model.encode(json2.Any(event.ops)) == model.encode(json2.Any(want.ops))
			}
			log.events.clear()
		}
		source.close()!
		source.close()!
		b.detach()
		if _ := source.value() { assert false }
		if _ := source.set(sample.initial) { assert false }
		if _ := log.listen(source, 'late') { assert false }
	}
	println('Matched 15 Pi source updates, including subscriber order, detach, row moves and fresh snapshots.')
}

fn check_source_window(sample FeedWindowCase) ! {
	feed := stand_in_rows('products', ['id'], ['hidden', 'name'], sample.initial)!
	defer { feed.close() or {} }
	service := test_server(Options{})!
	defer { service.close() or {} }
	revoke := chan bool{cap: 1}
	obj := feed.object(fn [revoke] (actor Actor) i64 {
		if actor.id != 'reader' || revoke.len != 0 { return 0 }
		return 3
	})!
	site := service.loopback(ListenerOptions{objects: [obj]})!
	reader := site.client('person', 'reader')!
	defer { reader.close() }
	if _ := feed.list(reader, -1) { assert false }
	if _ := feed.list(reader, 65537) { assert false }
	mut view := feed.list(reader, sample.first)!
	assert sample.steps.len == 9
	for step in sample.steps {
		if step.action == 'set' { feed.set(json2.Any(step.input))! }
		current := if step.action == 'more' { view.more()! } else { view.current()! }
		assert current.more_after == step.more
		assert chord.same_json_value(json2.Any(current.rows), json2.Any(step.rows))!
	}
	view.close()!
	if _ := view.more() { assert false }
	mut reopened := feed.list(reader, sample.first)!
	revoke <- true
	if _ := reopened.more() { assert false }
	if _ := reopened.current() { assert false }
	if _ := feed.list(reader, 1) { assert false }
}

fn test_whole_and_paged_sources_match_live_pi_positions() ! {
	data := json2.decode[PageFeedCases]($embed_file('@VMODROOT/hashish/testing/testdata/pi-page-sources.json').to_string(),
		strict: true
	)!
	assert data.windows.map(it.first) == [0, 1, 2, 4]
	for sample in data.windows { check_source_window(sample)! }
	println('Matched 36 Pi list snapshots over Chord, including a deleted end row, empty rows and page growth.')
}

fn test_invalid_page_sources_preserve_the_last_good_snapshot() ! {
	row := model.parse_json('{"id":"one","name":"Edge"}')!
	if _ := stand_in_rows('bad.name', ['id'], [], [row]) { assert false }
	feed := stand_in_rows('products', ['id'], ['name'], [row])!
	defer { feed.close() or {} }
	mut log := &PageFeedLog{}
	sub := log.listen(feed, 'single')!
	if _ := feed.set(json2.Any([row, row])) { assert false }
	if _ := feed.set(json2.null) { assert false }
	if _ := feed.set(model.parse_json('[{"id":"one","name":true}]')!) { assert false }
	assert log.events.len == 1
	assert chord.same_json_value(feed.value()!, sub.initial)!
	feed.set(json2.Any([]json2.Any{}))!
	assert log.events.len == 2
	sub.detach()
	value := stand_in_value(json2.null)!
	defer { value.close() or {} }
	if _ := value.set(json2.Any('a'.repeat(1048577))) { assert false }
	assert value.value()! is json2.Null
	value.set(json2.Any('recovered'))!
	assert value.value()!.str() == 'recovered'
}

fn page_feed_hold(client LocalClient, obj TestObject) !ClientObject {
	return client.hold_following(obj.name, obj.version, obj.fingerprint,
		json2.Any(map[string]json2.Any{}), [0])!
}

fn test_signed_page_rows_recheck_the_original_grant() ! {
	rows := model.parse_json('[{"id":"2","name":"Edge"},{"id":"1","name":"API"}]')!.as_array()
	feed := stand_in_rows('products', ['id'], ['name'], rows)!
	defer { feed.close() or {} }
	server := test_server(Options{})!
	defer { server.close() or {} }
	changes := chan bool{cap: 2}
	obj := feed.object(fn [changes] (actor Actor) i64 {
		if actor.id != 'viewer' || changes.len == 1 { return 0 }
		return 1 + changes.len
	})!
	assert obj.name == 'rows-products'
	site := server.loopback(ListenerOptions{objects: [obj]})!
	reader := site.client('person', 'viewer')!
	other := site.client('person', 'outside')!
	worker := site.client('worker', 'viewer')!
	defer {
		reader.close()
		other.close()
		worker.close()
	}
	if _ := page_feed_hold(other, obj) { assert false }
	if _ := page_feed_hold(worker, obj) { assert false }
	if _ := reader.hold_following(obj.name, 1, obj.fingerprint,
		model.parse_json('{"id":"viewer"}')!, [0]) { assert false }
	held := page_feed_hold(reader, obj)!
	assert chord.same_json_value(held.updates()!.values[0]!, feed.value()!)!
	feed.set(json2.Any([rows[0]]))!
	assert chord.same_json_value(held.updates()!.values[0]!, feed.value()!)!
	changes <- true
	if _ := page_feed_hold(reader, obj) { assert false }
	feed.set(json2.Any([rows[1]]))!
	changes <- true
	if _ := held.updates() { assert false }
	fresh := page_feed_hold(reader, obj)!
	assert chord.same_json_value(fresh.updates()!.values[0]!, feed.value()!)!
	fresh.release()!
	if _ := fresh.updates() { assert false }
	final_hold := page_feed_hold(reader, obj)!
	feed.close()!
	if _ := final_hold.updates() { assert false }
	if _ := page_feed_hold(reader, obj) { assert false }
	println('Refused wrong actor, extra parameters, revoked grant, stale hold and closed feed. Fresh grant recovered.')
}
