module contracts

fn product_page_case_authorized() bool
	ensures
		result
{
	return product_page_person(true, true, 8, 8)
}

fn product_page_case_different_product() bool
	ensures
		result
{
	return !product_page_person(true, false, 8, 8)
}

fn product_page_case_revoked() bool
	ensures
		result
{
	return !product_page_person(true, true, 7, 0)
}

fn product_page_case_new_login() bool
	ensures
		result
{
	return !product_page_person(true, true, 8, 9)
}

fn product_page_case_no_login() bool
	ensures
		result
{
	return !product_page_person(false, true, 7, 7)
}

fn product_page_case_unissued() bool
	ensures
		result
{
	return !product_page_person(true, true, 0, 0)
}

fn product_page_case_same_scope() bool
	ensures
		result
{
	return product_page_access(true, true, true, true)
}

fn product_page_case_wrong_root() bool
	ensures
		result
{
	return !product_page_access(false, true, true, true)
}

fn product_page_case_wrong_user() bool
	ensures
		result
{
	return !product_page_access(true, false, true, true)
}

fn product_page_case_no_map() bool
	ensures
		result
{
	return !product_page_access(true, true, false, true)
}

fn product_page_case_no_vroom() bool
	ensures
		result
{
	return !product_page_access(true, true, true, false)
}

fn product_page_case_script() bool
	ensures
		result
{
	return product_page_script(true, true, 5) == 5
}

fn product_page_case_script_retired() bool
	ensures
		result
{
	return product_page_script(false, true, 5) == 0
}

fn product_page_case_script_denied() bool
	ensures
		result
{
	return product_page_script(true, false, 5) == 0
}

fn product_page_case_script_grant_lost() bool
	ensures
		result
{
	return product_page_script(true, true, 0) == 0
}

fn product_page_case_script_reissued() bool
	ensures
		result
{
	return product_page_script(true, true, 5) != product_page_script(true, true, 6)
}

fn product_page_case_first() bool
	ensures
		result
{
	return product_page_release(true, true, true, 0, 0, 0)
}

fn product_page_case_settled() bool
	ensures
		result
{
	return product_page_release(true, true, true, 0, 3, 3)
}

fn product_page_case_concurrent_apply() bool
	ensures
		result
{
	return !product_page_release(true, true, true, 2, 4, 4)
}

fn product_page_case_aba() bool
	ensures
		result
{
	return !product_page_release(true, true, true, 0, 3, 5)
}

fn product_page_case_stop() bool
	ensures
		result
{
	return !product_page_release(true, true, false, 0, 4, 4)
}

fn product_page_case_identity_lost() bool
	ensures
		result
{
	return !product_page_release(false, true, true, 0, 3, 3)
}

fn product_page_case_component_denied() bool
	ensures
		result
{
	return !product_page_release(true, false, true, 0, 3, 3)
}

fn product_page_case_idle_close() bool
	ensures
		result
{
	return product_page_dispose(false, false, false)
}

fn product_page_case_nested_close() bool
	ensures
		result
{
	return !product_page_dispose(false, true, false)
}

fn product_page_case_deferred_close() bool
	ensures
		result
{
	return product_page_dispose(true, true, true)
}

fn product_page_case_double_close() bool
	ensures
		result
{
	return !product_page_dispose(true, false, false)
}

fn product_page_case_active_frame() bool
	ensures
		result
{
	return !product_page_dispose(false, true, true)
}

fn product_page_case_summary() bool
	ensures
		result
{
	return product_page_context(true, true, true, true, true)
}

fn product_page_case_disabled() bool
	ensures
		result
{
	return !product_page_context(true, true, true, false, true)
}

fn product_page_case_no_context() bool
	ensures
		result
{
	return !product_page_context(true, false, true, true, true)
}

fn product_page_case_no_inventory() bool
	ensures
		result
{
	return !product_page_context(true, true, false, true, true)
}

fn product_page_case_unavailable() bool
	ensures
		result
{
	return !product_page_context(true, true, true, true, false)
}

fn product_page_case_total() bool
	ensures
		result
{
	return product_page_count(7, 4) == 11
}

fn product_page_case_maximum() bool
	ensures
		result
{
	return product_page_count(9007199254740990, 1) == 9007199254740991
}

fn product_page_case_overflow() bool
	ensures
		result
{
	return product_page_count(9007199254740991, 1) == -1
}

fn product_page_case_bad_count() bool
	ensures
		result
{
	return product_page_count(0, i64(2147483647) + 1) == -1
}

fn product_page_case_negative() bool
	ensures
		result
{
	return product_page_count(3, -1) == -1
}

fn product_page_case_last_line() bool
	ensures
		result
{
	return product_page_space(31, 65532, 4)
}

fn product_page_case_too_many() bool
	ensures
		result
{
	return !product_page_space(32, 0, 1)
}

fn product_page_case_too_big() bool
	ensures
		result
{
	return !product_page_space(2, 65536, 1)
}

fn product_page_case_bad_length() bool
	ensures
		result
{
	return !product_page_space(1, 100, -1)
}
