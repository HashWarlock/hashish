# Each row names the internal modules a domain may depend on. Cross-domain
# coordination belongs in engine. Tests may compose modules for integration.
BEGIN {
    imports["api"]        = "auth catalog chord dashboard durable engine github mcpclient model pipelines pluginworker registryreader roomboard roombridge roomcoding roomcontext roomdebug roomenv roomfiles roomfs roomgit roomgitcomments roomgitpane roomimages roomlocale roommentions roommodels roomplugins roomports roomregistry roomrelay roomreviews roomsearch roomsecrets roomssh roomtelemetry roomterminal roomtranscript roomwarming storage telemetry"
    # Opt-in test fixtures cannot be imported by any production domain.
    imports["testing"]    = "chord contracts durable model nativefs nativeicu nativeprocess pluginworker roombackup roomenv roomimages roomlocale roomplugins roomregistry roomroles roomsecrets"
    imports["roomroles"]  = "contracts"
    imports["auth"]       = "contracts dpapi keystore model schema"
    imports["broker"]     = "catalog connectors contracts extensions guidance memory model references schema security"
    imports["canvas"]     = "chord contracts model roomtranscript"
    imports["discussion"] = "catalog contracts model schema security sqlite storage"
    imports["keystore"]   = "contracts"
    imports["knowledge"]  = "contracts model"
    imports["inventory"]  = "model security"
    imports["delivery"]   = "contracts guidance inventory model"
    imports["pipelines"]  = "contracts delivery inventory model sqlite storage"
    imports["layout"]     = "contracts model schema sqlite storage"
    imports["dashboard"]  = "contracts model schema storage"
    imports["productmap"] = "contracts knowledge model"
    imports["chord"]      = "contracts model sqlite storage"
    imports["durable"]    = "chord contracts model roomfs schema security sqlite storage telemetry toolsearch"
    imports["readmarks"]  = "contracts model roomfs sqlite storage"
    imports["roomtelemetry"] = "chord contracts model schema security telemetry"
    imports["roomservice"] = "contracts keystore model nativefs nativeprocess storage"
    imports["roomroster"] = "auth contracts model storage"
    imports["roombackup"] = "chord contracts durable model nativefs storage"
    imports["roomboard"]  = "contracts dashboard model roomfs schema sqlite storage"
    imports["roombridge"] = "chord contracts model roomfs schema"
    imports["roomssh"] = "contracts model nativeprocess roomfs"
    imports["roomports"] = "contracts model roomfs"
    imports["roomrelay"] = "chord contracts model roombridge roomfs schema"
    imports["roomterminal"] = "chord contracts durable model nativefs nativeprocess roomfs security sqlite storage"
    imports["roomtranscript"] = "contracts model"
    imports["roomwarming"] = "contracts"
    imports["roomreviews"] = "contracts durable model roomfs roomroles security sqlite storage"
    imports["roomregistry"] = "chord contracts model nativefs nativeicu roombridge roomfs"
    imports["roomcontext"] = "contracts durable model roomplugins roomsearch schema"
    imports["roomdebug"] = "contracts durable model roomplugins schema"
    imports["roomcoding"] = "chord contracts dashboard durable model roomenv roomfs roomregistry"
    imports["roomenv"]    = "contracts model nativefs nativeprocess roomfs"
    imports["roommentions"] = "contracts durable model roomfs roomimages security"
    imports["roomfiles"] = "contracts durable model nativefs nativeicu roomfs roomgit roomgitcomments roomgitpane roomimages roommentions security"
    imports["roommodels"] = "contracts durable model nativefs roomimages roomplugins roomsearch"
    imports["roomimages"] = "contracts model"
    imports["roomgit"]   = "contracts model nativefs nativeprocess"
    imports["roomgitcomments"] = "contracts durable model nativefs roomfs roomgit sqlite storage"
    imports["roomgitpane"] = "contracts roomgit"
    imports["roomfs"]     = "contracts"
    imports["roomcheckout"] = "contracts model roomfs schema storage"
    imports["roommigration"] = "chord contracts model nativefs sqlite storage"
    imports["roomlocale"] = "chord contracts model"
    imports["pluginorigin"] = "contracts"
    imports["registryreader"] = "contracts nativeprocess roomplugins"
    imports["roomplugins"] = "contracts model nativeicu pluginorigin roomfs roomregistry schema storage"
    imports["nativeicu"]  = "contracts"
    imports["toolsearch"] = "contracts model nativeicu"
    imports["roomsearch"] = "chord contracts durable model nativeicu roomfs schema sqlite storage"
    imports["roomsecrets"] = "contracts keystore model sqlite storage"
    imports["vroom"]      = "context contracts guidance model references security"
    imports["guidance"]   = "contracts model"
    imports["references"] = "model roomfs"
    imports["catalog"]    = "contracts github model schema storage"
    imports["connectors"] = "catalog contracts keystore model schema"
    imports["context"]    = "contracts model schema storage"
    imports["contracts"]  = ""
    imports["dpapi"]      = ""
    imports["engine"]     = "auth broker canvas catalog chord connectors context contracts dashboard discussion durable extensions guidance keystore layout mcp memory messaging model nativeprocess productmap readmarks references roombackup roomroster roomcheckout roomfs roomlocale roommigration roomplugins roomsearch roomservice routing schema security storage telemetry toolsearch vroom workflow"
    imports["extensions"] = "contracts model nativefs nativeprocess schema"
    imports["github"]     = "contracts keystore model"
    imports["mcp"]        = "contracts model schema"
    imports["pluginworker"] = "chord contracts extensions model nativeprocess pluginorigin roomfs"
    imports["mcpclient"]  = "contracts durable extensions keystore model nativeprocess roomfs"
    imports["memory"]     = "catalog contracts knowledge model schema storage"
    imports["messaging"]  = "contracts model schema"
    imports["model"]      = "contracts"
    imports["nativefs"]   = ""
    imports["nativeprocess"] = "contracts"
    imports["routing"]    = "broker contracts model schema security"
    imports["schema"]     = "contracts model"
    imports["security"]   = "catalog contracts model schema storage telemetry"
    imports["sqlite"]     = "contracts"
    imports["storage"]    = "contracts model nativefs sqlite"
    imports["telemetry"]  = "contracts model schema sqlite storage"
    imports["workflow"]   = "broker contracts model routing schema security"
}

FNR == 1 {
    if (FILENAME ~ /(^|\/)test_[^/]*\.v$/)
        fail("V reserves the test_ prefix. Use a production filename or the _test.v suffix.")
    domain = ""
    if (FILENAME == "hashish/api.v") {
        domain = "api"
    } else if (FILENAME ~ /^hashish\/testing\/[^/]+\.v$/) {
        domain = "testing"
    } else if (FILENAME ~ /^hashish\//) {
        depth = split(FILENAME, path, "/")
        domain = path[3]
        if (depth != 4 || path[2] != "internal" || !(domain in imports) || domain == "api" || domain == "testing")
            fail("Place production code in a registered hashish/internal domain")
    }
}

domain != "" && $1 == "module" && $2 != (domain == "api" ? "hashish" : domain) {
    fail("Module name does not match its domain")
}

$1 == "import" && $2 ~ /^hashish(\.|$)/ {
    dependency = $2
    sub(/^hashish\.internal\./, "", dependency)
    if (FILENAME ~ /^(sdk|examples)\//) {
        fail("Standalone workers cannot import the harness")
    } else if (domain == "") {
        if ($2 != "hashish" && $2 != "hashish.internal.contracts")
            fail("The CLI uses the public API and verified argument contracts")
    } else if (!index(" " imports[domain] " ", " " dependency " ")) {
        fail("Unexpected dependency from " domain " to " $2)
    }
}
# Source conventions checked before running V. This catches accidental
# boundary changes. The compiler and integration tests check the actual calls.
function fail(reason) {
    print FILENAME ":" FNR ": " reason > "/dev/stderr"
    failed = 1
}

FNR == 1 {
    native = FILENAME ~ /^hashish\/internal\/(sqlite|nativefs|nativeicu|nativeprocess|keystore|dpapi)\/[^/]+\.c\.v$/
    proof = FILENAME ~ /^hashish\/internal\/contracts\//
    if (proof && FILENAME !~ /^hashish\/internal\/contracts\/[^/]+\.v$/)
        fail("Place each contract file directly in hashish/internal/contracts")
    if (!native && FILENAME ~ /\.c\.v$/)
        fail("Native files belong in internal/sqlite, internal/nativefs, internal/nativeicu, internal/nativeprocess, internal/keystore or internal/dpapi")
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
