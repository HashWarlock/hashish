module testing

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import json2

struct IsolatedAction {
	accept fn (json2.Any) bool @[required]
	run    WorkerAction        @[required]
}

// test_plugin has no model or Durable turn. Hand the test the same
// immutable tool contract and runtime used when loading a live facet.
fn (mut s Instance) bind_isolated(plugin Plugin, facet WorkerFacet) ! {
	s.cleanups << facet.close
	if !contracts.fixture_worker_actions(plugin.tools.len, facet.actions.len,
		plugin.tools.all(it.name in facet.actions)) {
		return error(unavailable)
	}
	for tool in plugin.tools {
		if !model.plan_id(tool.name) || tool.name in s.isolated || s.isolated.len >= 32 {
			return error(unavailable)
		}
		action := facet.actions[tool.name] or { return error(unavailable) }
		s.isolated[tool.name] = IsolatedAction{tool.accept, action}
	}
	for key, value in facet.sections {
		if !label(key) || key in s.prompt || s.prompt.len >= 64 || value.len > 8192 {
			return error(unavailable)
		}
		s.prompt[key] = value
	}
}

pub fn (h Host) isolated_sections() !map[string]string {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	if s.plan.tier != 2 { return error(unavailable) }
	return s.prompt.clone()
}

pub fn (h Host) isolated_tool(name string, receipt string, args json2.Any) !json2.Any {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	if s.plan.tier != 2 || !label(receipt) { return error(unavailable) }
	action := s.isolated[name] or { return error(unavailable) }
	id := s.begin_worker_call()!
	defer { s.finish_worker_call(id) }
	data := model.encode(args)
	if data.len > 16384 || !action.accept(model.parse_json(data)!) || !s.live() {
		return error(unavailable)
	}
	answer := action.run(receipt, model.parse_json(data)!) or { return error(unavailable) }
	if !s.live() || !durable.valid_tool_answer(answer) { return error(unavailable) }
	return answer
}
