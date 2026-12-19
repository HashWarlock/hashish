#!/usr/bin/env bash
# Run from the repository root with the official V bootstrap archive on PATH.
set -euo pipefail

revision=$(sed -n 's/^v_revision = "\([0-9a-f]*\)"$/\1/p' mise.toml)
if [[ ! $revision =~ ^[0-9a-f]{40}$ ]]; then
    echo "Expected a full V commit in mise.toml" >&2
    exit 1
fi

target=.tools/v
if [[ ! -d "$target/.git" ]]; then
    git init -q "$target"
fi
if [[ $(git -C "$target" rev-parse --verify HEAD 2>/dev/null || true) != "$revision" ]]; then
    git -C "$target" fetch --depth=1 https://github.com/vlang/v.git "$revision"
    git -C "$target" -c core.autocrlf=false -c core.longpaths=true checkout -q --detach "$revision"
fi
git -C "$target" diff --quiet HEAD -- || {
    echo "Local edits in $target. Move the directory aside and rerun setup." >&2
    exit 1
}

if [[ ! -x "$target/v" || $(cat "$target/.built-revision" 2>/dev/null || true) != "$revision" ]]; then
    cc=gcc
    if [[ $(uname -s) == Darwin ]]; then cc=clang; fi
    # Ask V for its real path so symlinks and mise shims work too.
    bootstrap=$(v -cc "$cc" -e 'println(@VEXE)' | tr -d '\r')
    suffix=
    if [[ $bootstrap == *.exe ]]; then
        bootstrap=$(cygpath -u "$bootstrap")
        suffix=.exe
    fi
    cd "$target"
    cp "$bootstrap" "vboot$suffix"
    # Reuse the release's platform libraries, including the garbage collector.
    mkdir -p thirdparty/tcc
    cp -R "$(dirname "$bootstrap")/thirdparty/tcc/." thirdparty/tcc/
    ./vboot -cc "$cc" -gc none -no-parallel -o v cmd/v
    printf '%s\n' "$revision" > .built-revision
    cd ../..
fi
"$target/v" version
