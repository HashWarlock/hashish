#!/usr/bin/env bash
set -euo pipefail

# V can check a function without generating a single obligation. Require a
# proved postcondition for each checked function, in addition to V's strict
# exit status for skips, counterexamples, unknowns and solver failures.
.tools/v/v verify hashish/internal/contracts | awk '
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
