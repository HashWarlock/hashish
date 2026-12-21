module hashish

import hashish.internal.contracts
import time

fn test_http_status_and_curl_envelope() ! {
	for code in 100 .. 600 {
		assert contracts.http_status(code.str()) == code
		assert contracts.http_success(code) == (code / 100 == 2)
	}
	for bad in ['', '2', '20', '20A', '2a0', '2\x000', '２００', '099', '600', '0200', '+200',
		'200 ', '200\r'] {
		assert contracts.http_status(bad) == 0
	}
	for good in [200, 400] {
		result := oauth_decode_response(0, 0, '{}\n\n${good}')!
		assert result.code == good
	}
	for status in ['401', '403'] {
		if _ := oauth_decode_response(0, 0, 'secret\n${status}') {
			assert false
		} else {
			assert err.msg() == oauth_sign_in
		}
	}
	for bad in ['200', '{}200', '{}\n200\n', '{}\n201', '{}\n302', '{}\n429', '{}\n500', '{}\n2a0'] {
		if _ := oauth_decode_response(0, 0, bad) {
			assert false, bad
		} else {
			assert err.msg() == oauth_network
		}
	}
	if _ := oauth_decode_response(1, 0, '{}\n200') {
		assert false
	}
	if _ := oauth_decode_response(0, 0, '[]\n200') {
		assert false
	} else {
		assert err.msg() == oauth_invalid
	}
}

fn test_oauth_transport_size_and_deadline_boundaries() ! {
	frame := ' '.repeat(oauth_body_limit - 2) + '{}\n200'
	result := oauth_decode_response(0, oauth_transfer_timeout, frame)!
	assert result.code == 200
	if _ := oauth_decode_response(0, oauth_transfer_timeout + time.nanosecond, frame) {
		assert false
	}
	if _ := oauth_decode_response(0, 0, ' ' + frame) {
		assert false
	}
}

fn test_oauth_exact_authority_and_profile() ! {
	origin := 'https://id.example'
	max_url := origin + '/' + 'a'.repeat(2048 - origin.len - 1)
	assert oauth_checked_origin(max_url, [origin])! == origin
	if _ := oauth_checked_origin(max_url + 'a', [origin]) {
		assert false
	}
	if _ := oauth_checked_origin(origin, []string{}) {
		assert false
	}
	assert contracts.oauth_profile(200, 255, true, true, true)
	assert !contracts.oauth_profile(200, 255, true, true, false)
	assert !contracts.oauth_profile(200, 256, true, false, false)
	assert !contracts.oauth_profile(200, 1, false, false, false)
	assert !contracts.oauth_profile(400, 1, true, false, false)
}

fn test_oauth_poll_deadlines_and_invalid_grants() {
	assert contracts.oauth_poll_in_time(1794, 5, 1800)
	assert !contracts.oauth_poll_in_time(1795, 5, 1800)
	assert !contracts.oauth_poll_in_time(1800, 0, 1800)
	assert !contracts.oauth_poll_in_time(0, max_int, 1800)
	assert !contracts.oauth_poll_in_time(max_i64, 1, 1800)
	for code in [200, 400, 401] {
		action, delay := contracts.oauth_token_step(code, true, 'bad_request', 'bearer', 5)
		assert action == contracts.oauth_failed && delay == 0
	}
	denied, _ := contracts.oauth_token_step(400, true, 'access_denied', '', 5)
	assert denied == contracts.oauth_denied
	expired, _ := contracts.oauth_token_step(400, true, 'expired_token', '', 5)
	assert expired == contracts.oauth_expired
	retry, wait := contracts.oauth_token_step(400, true, 'slow_down', '', 1799)
	assert retry == contracts.oauth_retry && wait == 1804
	assert !contracts.oauth_poll_in_time(0, wait, 1800)
}
