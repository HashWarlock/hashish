# Source conventions checked before running V. This catches accidental
# boundary changes. The compiler and integration tests check the actual calls.
function fail(reason) {
    print FILENAME ":" FNR ": " reason > "/dev/stderr"
    failed = 1
}

FNR == 1 {
    native = FILENAME ~ /^hashish\/internal\/(sqlite|nativefs|dpapi)\/[^/]+\.c\.v$/
    proof = FILENAME ~ /^hashish\/internal\/contracts\//
    if (proof && FILENAME !~ /^hashish\/internal\/contracts\/[^/]+\.v$/)
        fail("Place each contract file directly in hashish/internal/contracts")
    if (!native && FILENAME ~ /\.c\.v$/)
        fail("Native files belong in internal/sqlite, internal/nativefs or internal/dpapi")
}

/^[[:space:]]*\/\// { next }

!native && (/^[[:space:]]*#/ || /(^|[^[:alnum:]_])C[[:space:]]*\./ || /(^|[^[:alnum:]_])unsafe[[:space:]]*([{]|$)/) {
    fail("Move native calls, directives and unsafe code to a native adapter")
}

proof {
    if (/^[[:space:]]*import[[:space:](]/ || /\$(if|for|match)[[:space:]()]|\$embed_file/)
        fail("Keep contracts independent of imports and compile-time selection")
    if ($1 == "pub" && $2 == "fn") {
        name = $3
        sub(/\(.*/, "", name)
        exported[name] = FILENAME ":" FNR
    }
    next
}

{
    while (match($0, /(^|[^[:alnum:]_])contracts\.[[:alnum:]_]+\(/)) {
        call = substr($0, RSTART, RLENGTH - 1)
        $0 = substr($0, RSTART + RLENGTH)
        sub(/^.*\./, "", call)
        called[call] = 1
    }
}

END {
    for (name in exported)
        if (!(name in called)) {
            print exported[name] ": no production call to contracts." name > "/dev/stderr"
            failed = 1
        }
    exit failed
}
