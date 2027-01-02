module testing

fn step_process(p BrowserProcess, event string, generation int, page int, ms i64) !BrowserInstruction {
	return p.observe(BrowserObservation{event:event, generation:generation, page:page, ms:ms})!
}

fn test_process_ownership_and_crash_recovery() ! {
	p := browser_process(true)
	other := p
	assert step_process(p, 'acquire', 0, 0, 0)! == BrowserInstruction{'launch',1,1}
	if _ := step_process(other, 'acquire', 1, 0, 1) { assert false }
	assert step_process(p, 'ready', 1, 0, 1)!.action == 'keep'
	assert step_process(p, 'acquire', 1, 0, 1)! == BrowserInstruction{'reuse',1,2}
	assert step_process(other, 'release', 1, 2, 2)!.action == 'keep'
	if _ := step_process(p, 'release', 1, 2, 2) { assert false }
	if _ := step_process(p, 'profile', 1, 0, 2) { assert false }
	assert step_process(p, 'exit', 1, 0, 3)!.action == 'cleanup'
	if _ := step_process(p, 'acquire', 1, 0, 3) { assert false }
	if _ := step_process(p, 'removed', 1, 0, 3) { assert false }
	if _ := p.observe(BrowserObservation{'profile',1,0,9000,false,false}) { assert false }
	assert p.observe(BrowserObservation{'profile',1,0,5002,true,true})!.action == 'wait'
	assert p.observe(BrowserObservation{'profile',1,0,5003,true,true})!.action == 'remove'
	assert step_process(p, 'retry', 1, 0, 5004)!.action == 'wait'
	if _ := p.observe(BrowserObservation{'profile',1,0,5005,false,false}) { assert false }
	assert p.observe(BrowserObservation{'profile',1,0,5006,true,false})!.action == 'remove'
	assert step_process(p, 'removed', 1, 0, 5007)!.action == 'done'
	assert step_process(p, 'acquire', 1, 0, 5008)! == BrowserInstruction{'launch',2,3}
	for event in ['ready','exit','removed','failed','finish','acquire','tick'] {
		if _ := step_process(other, event, 1, 0, 5009) { assert false }
	}
	assert step_process(p, 'ready', 2, 0, 5010)!.action == 'keep'
	if _ := step_process(other, 'release', 2, 1, 5010) { assert false }
	if _ := step_process(p, 'release', 2, 3, 5008) { assert false }
	assert step_process(p, 'release', 2, 3, 5010)!.action == 'keep'
	assert step_process(p, 'finish', 2, 0, 5010)!.action == 'close'
	if _ := step_process(p, 'acquire', 2, 0, 5011) { assert false }
}

fn test_browser_process_lifetime_and_escalation() ! {
	for runner in [false,true] {
		for event in ['finish', 'failed', 'release'] {
			p := browser_process(runner)
			if _ := step_process(p, 'tick', 0, 0, 0) { assert false }
			if _ := step_process(p, 'exit', 0, 0, 0) { assert false }
			step_process(p, 'acquire', 0, 0, 0)!
			if event == 'release' {
				step_process(p, 'ready', 1, 0, 2)!
				res := step_process(p, 'release', 1, 1, 3)!
				if runner {
					assert res.action == 'keep'
					assert step_process(p, 'finish', 1, 0, 3)!.action == 'close'
				} else {
					assert res.action == 'close'
				}
				assert step_process(p, 'tick', 1, 0, 5002)!.action == 'wait'
				assert step_process(p, 'tick', 1, 0, 5003)!.action == 'term'
			} else {
				assert step_process(p, event, 1, 0, 5003)!.action == 'term'
				if _ := step_process(p, 'ready', 1, 0, 5004) { assert false }
			}
			assert step_process(p, 'tick', 1, 0, 10002)!.action == 'wait'
			assert step_process(p, 'tick', 1, 0, 10003)!.action == 'kill'
			assert step_process(p, 'tick', 1, 0, 30000)!.action == 'wait'
			assert step_process(p, 'exit', 1, 0, 30000)!.action == 'cleanup'
			assert p.observe(BrowserObservation{'profile',1,0,30001,true,false})!.action == 'remove'
			assert step_process(p, 'removed', 1, 0, 30002)!.action == 'done'
			if event == 'finish' || runner && event == 'release' {
				if _ := step_process(p, 'acquire', 1, 0, 30010) { assert false }
			} else {
				assert step_process(p, 'acquire', 1, 0, 30010)!.action == 'launch'
			}
		}
	}
}
