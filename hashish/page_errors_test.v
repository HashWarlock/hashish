module hashish

fn test_page_errors_and_tool_names_for_an_authorized_view() ! {
	mut names := vroom_control_tool_names()
	assert names.len == 13 && names[2] == 'pi__control__plugins__errors'
	names[2] = 'changed'
	assert vroom_control_tool_names()[2] == 'pi__control__plugins__errors'
	assert vroom_page_error_lines([], 0) == ['No page errors.']
	if _ := vroom_applied_errors_line([]) {
		assert false
	}
	issues := [VroomAppliedErrors{ plugin: 'reviews', errors: 3 }]
	assert vroom_applied_errors_line(issues) or { return error('missing summary') } == 'page errors: reviews 3 (pi__control__plugins__errors)'
	lines := vroom_page_error_lines([
		VroomPageErrorRow{
			plugin:  'reviews'
			kind:    'render'
			message: 'Unavailable\nprivate detail'
			last:    86399000
			pages:   1
			count:   3
			actor:   'anna'
			owner:   true
		},
	], 0)
	assert lines == ['reviews: (render) Unavailable, ×3 in 1 page (anna, owner), last 23:59:59Z']
}
