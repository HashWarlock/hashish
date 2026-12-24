#!/usr/bin/env bash
set -euo pipefail

# Check every platform's source, including adapters excluded on this host.
sources=()
while IFS= read -r -d '' source; do
    sources+=("$source")
done < <(find hashish cmd sdk examples/extensions -name '*.v' ! -name '*_test.v' -print0)
LC_ALL=C awk -f scripts/check-boundaries.awk "${sources[@]}"

# Select files explicitly. V rejects a platform-specific input which would
# otherwise be silently omitted from a directory on a different OS.
shopt -s dotglob
# V can check a function without generating a single obligation. Require a
# proved postcondition for each checked function, in addition to V's strict
# exit status for skips, counterexamples, unknowns and solver failures.
verify_module() {
    .tools/v/v verify "$@" | awk '
    { print }
    /: proved postcondition of / {
        split($0, fields, "`")
        if (!(fields[2] in proved)) {
            proved[fields[2]] = 1
            covered++
        }
    }
    /^[0-9]+ proved, 0 disproved, 0 unknown; [0-9]+ functions checked; 0 skipped;/ {
        checked = $7
    }
    END {
        if (!checked || checked != covered) {
            print "Expected a proved postcondition for every contract function." > "/dev/stderr"
            exit 1
        }
    }
'
}

verify_module hashish/internal/contracts/*.v
verify_module examples/extensions/new-domain/routing/routing.v

# This V revision accepts ensures in the verifier and rejects it in the
# WebAssembly backend. Enable just the marked postconditions on the same
# function bodies that build-vroom-canvas.v compiles.
review_dir=$(mktemp -d)
trap 'rm -f "$review_dir/reviews.v" "$review_dir/choices.v" && rmdir "$review_dir"' EXIT
sed 's|^// verify ||' cmd/vroom_canvas/reviews.v > "$review_dir/reviews.v"
verify_module "$review_dir/reviews.v"
sed 's|^// verify ||' cmd/vroom_session/choices.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
sed 's|^// verify ||' cmd/vroom_mentions/choices.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
