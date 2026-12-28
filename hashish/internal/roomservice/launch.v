module roomservice

// Local service control follows the start, status, stop and restart
// decisions in apps/roam/src/bin.ts (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.nativeprocess
import json2
import time

pub struct Plan {
pub:
	binding string
	args    []string
	env     map[string]string
}

fn (d Directory) retire(report Report, serialized bool) ! {
	if !contracts.service_stop(report.state, d.read('intent')! == report.instance, serialized) {
		return error(unsafe_state)
	}
	d.set('intent', 'stopped')!
	t := time.new_stopwatch()
	for d.busy(false)! {
		if !contracts.service_wait(t.elapsed().milliseconds(), 10000, false) {
			return error('Vroom is still shutting down. No replacement was started.')
		}
		time.sleep(25 * time.millisecond)
	}
}

fn (d Directory) reveal(report Report, plan Plan, instance string) !json2.Any {
	match_generation := report.instance == instance && d.read('intent')! == instance
	matched := report.binding == plan.binding
	if !matched || !match_generation || report.state != 1 {
		return error('The Vroom service does not match the approved session. Check status and restart explicitly.')
	}
	key := keystore.load_service(d.scope, instance)!
	if !contracts.service_reveal(report.state, valid_id(plan.binding), matched,
		d.busy(false)! && d.read('intent')! == instance, valid_id(key)) {
		return error(unavailable)
	}
	mut result := report.result()
	result['url'] = 'http://127.0.0.1:${report.port}/#' + key
	return result
}

// The command lock spans the full read, stop, wait and launch transaction.
// A failed start withdraws its intent so a delayed child exits as well.
pub fn manage(root string, action string, plan Plan) !json2.Any {
	d := directory(root)!
	guard := d.exclusive()!
	defer { guard.release() }
	report := d.probe('')!
	if action == 'status' { return report.result() }
	if action == 'apply' { return d.apply(report, plan, guard.held)! }
	step := contracts.service_plan(action, report.state, valid_id(plan.binding), report.binding == plan.binding)
	if step == 0 {
		if report.state == 2 { return error(unresponsive) }
		if report.state == 1 {
			return error('Different Vroom session. Use restart to change the approved session.')
		}
		return error(unsafe_state)
	}
	if step == 1 { return d.reveal(report, plan, report.instance)! }
	mut retired := false
	if step == 3 || step == 4 {
		d.retire(report, guard.held)!
		retired = true
	}
	if step == 3 || step == 5 { return Report{}.result() }
	if !contracts.service_spawn(step, !d.busy(false)!, retired) { return error(unsafe_state) }
	instance := fresh_id()!
	d.set('intent', instance)!
	mut ready := false
	defer {
		if !ready {
			d.set('intent', 'cancelled') or { eprintln('Could not cancel Vroom service startup.') }
		}
	}
	mut env := plan.env.clone()
	env['HASHISH_SERVICE_INSTANCE'] = instance
	env['HASHISH_SERVICE_BINDING'] = plan.binding
	nativeprocess.start_service(plan.args, env) or { return error(unavailable) }
	started := d.probe(instance)!
	result := d.reveal(started, plan, instance)!
	ready = true
	return result
}
