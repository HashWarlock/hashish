module auth

import json2

struct TextComparison {
	revision string
	cases    []TextCase
}

struct TextCase {
	name    string
	actions []TextAction
}

struct TextAction {
	op       string
	argument string
	text     string
	notes    []string
	expected TextExpectation
}

struct TextExpectation {
	key    string
	value  string
	detail string
	retry  string
}

fn (action TextAction) run() !TextExpectation {
	t := action.text
	match action.op {
		'questionOf', 'optionOf', 'noteOf' {
			key := word_key(action.op.all_before('Of'), t)
			return TextExpectation{ key: key, value: if key == '' { t } else { '' } }
		}
		'placeholderOf' {
			return TextExpectation{ value: question_placeholder(t, action.argument) }
		}
		'pastedOf' {
			return TextExpectation{
				value: if provider_code(action.notes) {
					'code'
				} else {
					'address'
				}
			}
		}
		'publicText' { return TextExpectation{ value: provider_public_text(t) } }
		'failureOf', 'piAiFailure' {
			result := provider_failure(t, action.argument == 'code', action.op == 'piAiFailure')
			return TextExpectation{ key: result.key, detail: result.detail, retry: result.retry }
		}
		else { return error('unexpected text operation') }
	}
}

fn test_provider_text_matches_all_pinned_operations() ! {
	replay := json2.decode[TextComparison]($embed_file('@VMODROOT/hashish/internal/auth/testdata/pi-provider-text.json').to_string(),
		strict: true
	)!
	assert replay.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && provider_words.revision == replay.revision
	assert replay.cases.len == 257
	mut count := 0
	for row in replay.cases {
		assert row.actions.len > 0
		for action in row.actions {
			got := action.run()!
			assert got == action.expected, row.name
			assert !got.detail.contains('tok-SECRET') && !got.value.contains('tok-SECRET')
			count++
		}
	}
	assert count == 394
	println('Matched 394 V operations from 257 Pi provider text callbacks.')
}

fn test_only_reviewed_labels_leave_the_server() {
	for text in ['Device flow failed: privatecredential',
		'Invalid xAI OAuth response field: privatecredential',
		'Meta did not issue an API key. Complete setup at https://service.test/?token=privatecredential',
		'Invalid Radius OAuth config from https://privatecredential.example.test',
		'OpenAI OAuth grant did not include privatecredential',
		'Radius OAuth token request failed: {"refresh_token":"privatecredential"}',
		'Something failed. status=401; body=privatecredential', 'Error (HTTP 502) privatecredential',
		'Token exchange request failed. https://service.test/?token=privatecredential',
		'privatecredential'.repeat(5000)] {
		safe := failure_label(provider_failure(text, false, true), 'Acme')
		assert !safe.contains('privatecredential') && !safe.contains('refresh_token')
		assert safe.len > 0
	}
	assert provider_notice('note', code_note, 'Acme') == ''
	assert provider_notice('option', 'Sign in with device code (when signing in from another device)', 'Acme') == 'Use a code on another device'
	assert provider_notice('question', 'Paste the code Anthropic shows after you sign in:', 'Acme').contains('Acme')
	assert provider_status('code=503') == ''
	assert provider_status('mystatus=503') == ''
	assert provider_status('status=503a') == ''
	assert provider_status('status=503 bad') == 'HTTP 503'
}
