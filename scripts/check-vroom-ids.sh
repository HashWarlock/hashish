#!/usr/bin/env bash
# Compile an intentionally ill-typed consumer. Refuse unrelated diagnostics.
set -euo pipefail
cd "$(dirname "$0")/.."
compiler=${V:-.tools/v/v}
if [[ ! -x $compiler ]]; then compiler=v; fi
temp=$(mktemp -d "${TMPDIR:-/tmp}/hashish-ids.XXXXXXXX")
trap 'rm -rf -- "$temp"' EXIT
cat >"$temp/mixed.v" <<'EOF'
module main
import hashish.testing

struct Meter {}
struct Note {}
fn use_session(_ testing.SessionId) {}
fn use_meter(_ testing.TypedThing[Meter]) {}

fn main() {
	ids := testing.test_ids()
	use_session(ids.group('g'))
	use_session('session')
	use_meter(ids.thing_as[Note]('note'))
}
EOF
if "$compiler" -path '@vlib|@vmodules|.' -check "$temp/mixed.v" >"$temp/check" 2>&1; then
	echo "V accepted incompatible fixture IDs" >&2
	exit 1
fi
cat "$temp/check"
test "$(grep -c 'error:' "$temp/check")" = 3
grep -Eq 'mixed.v:11:.*error:.*GroupId.*SessionId' "$temp/check"
grep -Eq 'mixed.v:12:.*error:.*string.*SessionId' "$temp/check"
grep -Eq 'mixed.v:13:.*error:.*Note.*Meter' "$temp/check"
echo 'V rejected the wrong group, raw string and wrong typed thing.'
