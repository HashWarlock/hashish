module main

import hashish.testing
import time

// V calls this pair around each test, including a failed test body.
// Each suite owns its hooks. Workers receive the handle for their case.
const suite = testing.new_case_hooks()

fn before_each() {
	suite.before_each('Review', 15 * time.second) or { panic(err) }
}

fn after_each() {
	old := suite.current() or { panic(err) }
	pending := old.page_wait_at(at: @FILE_LINE) or { panic(err) }
	suite.after_each(fn () ! {}) or { panic(err) }
	assert pending.aborted()
	assert !old.active()
	if _ := suite.current() { assert false }
}

fn test_review_can_register_a_compiler_site() ! {
	c := suite.current()!
	wait := c.page_wait_at(at: @FILE_LINE)!
	assert !wait.aborted()
	assert c.active()
}

fn test_review_starts_clean_and_can_settle() ! {
	c := suite.current()!
	wait := c.page_wait_at(at: @FILE_LINE)!
	wait.settle()
	assert !wait.aborted()
	assert c.active()
}
