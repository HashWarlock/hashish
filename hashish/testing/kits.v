module testing

import hashish.internal.contracts

// The public result contains stable case identifiers only. Do not
// propagate paths, credentials, arguments or arbitrary adapter errors.
pub struct CaseReport {
pub:
	passed  []string
	skipped []string
	failed  []string
}

pub struct CaseFailure {
	Error
pub:
	name   string
	report CaseReport
}

pub fn (e CaseFailure) msg() string {
	return e.name + ' failed [' + e.report.failed.join(', ') + ']'
}

enum Verdict {
	failed
	passed
	skipped
}

fn verdict(ok bool) Verdict {
	return if ok { .passed } else { .failed }
}

fn no_cleanup() ! {}

fn run_cases[T](name string, cases []string, setup fn () !T, run fn (T, string) !Verdict) !CaseReport {
	mut passed := []string{}
	mut skipped := []string{}
	mut failed := []string{}
	for id in cases {
		under := setup() or {
			failed << id
			continue
		}
		status := run(under, id) or { Verdict.failed }
		mut clean := true
		under.cleanup() or { clean = false }
		match contracts.kit_result(status == .passed, status == .skipped, id == 'revision', clean) {
			1 { passed << id }
			2 { skipped << id }
			else { failed << id }
		}
	}
	report := CaseReport{passed, skipped, failed}
	if failed.len > 0 {
		return CaseFailure{ name: name, report: report }
	}
	return report
}

// Adapters classify backend rejections at the interface boundary.
// An unrelated error with the same text must not satisfy a negative case.
pub enum RefusalKind {
	unknown
	key_missing
	needs_model
	stale
	not_offered
	invalid_request
}

pub struct Refusal {
	Error
pub:
	kind RefusalKind
}

pub fn (r Refusal) msg() string {
	return match r.kind {
		.key_missing { 'pi.secrets.key-missing' }
		.needs_model { 'pi.providers.needs-model' }
		.stale { 'pi.providers.stale' }
		.not_offered { 'pi.providers.not-offered' }
		.invalid_request { 'Invalid provider request' }
		.unknown { 'Unknown test refusal' }
	}
}
