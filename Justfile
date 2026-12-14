# Recipes for working on elm-connect. `just` lists them.

# Elm sources elm-format owns: the runtime package, its tests, the elm-review
# configuration, the live runner, the browser example with its tests, and the Eliza example. The conformance corpus is checked by its own test (`cargo test
# --test conformance`), which runs `elm-format --validate` over the expected
# output.
elm_dirs := "src tests review/src conformance/error-details/tests conformance/live/src conformance/pay-for-use/src conformance/protobuf/src examples/notes/elm/src examples/notes/elm/tests examples/eliza/src"

# Cargo's build directory, which the live suite's binaries share
# (target/live). CARGO_TARGET_DIR moves it, as it does for cargo; never
# point several worktrees at one directory (CONTRIBUTING.md says why).
target := absolute_path(env("CARGO_TARGET_DIR", "target"))

[private]
default:
    @just --list

# The gate: everything CI runs, in order.
check: fmt-check clippy test elm-check elm-review json-only-check pay-for-use-check error-details-check snippets changelog-check release-check zizmor gitleaks deny license package

# Format Rust and Elm sources in place.
fmt:
    cargo fmt --all
    elm-format --yes {{elm_dirs}}

# Fail if any Rust or Elm source is not formatted.
fmt-check:
    cargo fmt --all --check
    elm-format --validate {{elm_dirs}}

# `elm publish` needs a file named LICENSE; it is a copy of LICENSE-MIT,
# and the two must not drift.
license:
    cmp LICENSE LICENSE-MIT

# Each release-notes fragment under changelog.d/ is bullets in the
# CHANGELOG's form (a `- ` line, its continuation lines, blank lines) with
# a trailing newline, so the fold can concatenate them as they are.
changelog-check:
    #!/usr/bin/env bash
    set -euo pipefail
    status=0
    for f in changelog.d/*.md; do
        [ "$f" = changelog.d/README.md ] && continue
        if ! grep -q '^- ' "$f" || [ -n "$(tail -c 1 "$f")" ] || grep -qvE '^(- |  |$)' "$f"; then
            echo "changelog.d: $f is not bullets in the CHANGELOG's form" >&2
            status=1
        fi
    done
    exit $status

# Fold the fragments under changelog.d/ into a `## <version> — <date>`
# section of CHANGELOG.md below Unreleased, and remove them. The section is
# then edited into the release's notes (design section 8.7).
changelog-fold version:
    #!/usr/bin/env bash
    set -euo pipefail
    fragments=$(ls changelog.d/*.md | grep -v '/README\.md$' || true)
    if [ -z "$fragments" ]; then
        echo "changelog.d: nothing to fold" >&2
        exit 1
    fi
    just changelog-check
    section=$(mktemp)
    { printf '## %s — %s\n\n' '{{version}}' "$(date +%F)"; cat $fragments; } > "$section"
    awk -v section="$section" '
        function emit() { while ((getline line < section) > 0) print line; done = 1 }
        /^## / && unreleased && !done { emit(); print "" }
        /^## Unreleased/ { unreleased = 1 }
        { print }
        END { if (unreleased && !done) { print ""; emit() } }
    ' CHANGELOG.md > CHANGELOG.md.new
    mv CHANGELOG.md.new CHANGELOG.md
    git rm -q -f $fragments
    echo "CHANGELOG.md: folded $(echo $fragments | wc -w | tr -d ' ') fragment(s) into {{version}}"

# Open a release cycle (design section 8.7): set the version in the Cargo
# workspace, Cargo.lock and elm.json to the next release's, and for a minor
# or major add its Proto.Version value (design section 8.2). Commits
# nothing: it prints the regeneration steps, after which the maintainer
# commits everything as `Open <version>` (`Reopen as <version>` when the
# cycle's version was set already and has not been released).
release-open version:
    scripts/release-open.sh '{{version}}'

# Cut a release (design section 8.7): fold the fragments into the
# version's section of CHANGELOG.md. Commits nothing: the maintainer edits
# the section into the release's notes and commits it as `Cut <version>`.
release-cut version:
    #!/usr/bin/env bash
    set -euo pipefail
    current=$(sed -n '/^\[workspace\.package\]/,/^\[/s/^version = "\(.*\)"$/\1/p' Cargo.toml)
    if [ "$current" != '{{version}}' ]; then
        echo "release-cut: the workspace's version is $current; the Open commit sets the version a Cut releases" >&2
        exit 1
    fi
    just changelog-fold '{{version}}'
    echo "Edit CHANGELOG.md's '## {{version}}' section into the release's notes, for a reader"
    echo "deciding whether to upgrade (design section 8.7), then commit CHANGELOG.md and"
    echo "changelog.d/ alone as: Cut {{version}}"

# Hold a range of commits to the release discipline (scripts/release-check.sh):
# only Open and Reopen commits change the version lines, and a Cut commit
# changes the changelog alone. `just release-check main..HEAD` checks a
# branch; with no range, HEAD alone, as the gate does.
release-check range="":
    scripts/release-check.sh {{range}}

# Lint every crate and target; warnings are errors.
clippy:
    cargo clippy --workspace --all-targets -- -D warnings

# Run the Rust tests.
test:
    cargo test --workspace

# Elm's first build in a fresh elm-stuff writes d.dat twice: once from a
# background thread after resolving dependencies and again when the build
# finishes. On a slow disk the two collide ("d.dat: withBinaryFile: resource
# busy (file is locked)"). A bare `elm make` first resolves and writes the
# dependencies (in a package it also builds the exposed modules); its exit
# status is ignored because a real problem resurfaces in the build that
# follows. The conformance test does the same for the harness.
#
# Compile the runtime package with its documentation checked (`--docs`
# rejects an exposed value without docs, as publishing would), and run its
# tests. Then run the browser example's tests, which test the README
# excerpts that are more than a call (src/Snippets) against the example's
# generated modules, and compile the Eliza example (docs/trying.md). The
# conformance harness is compiled by `cargo test`. The modules the tests
# import from tests/Generated are generated first (tests-gen).
elm-check: tests-gen
    -@elm make --output=/dev/null >/dev/null 2>&1
    elm make --docs=elm-stuff/docs.json
    elm-test-rs
    cd examples/notes/elm && elm-test-rs
    -@cd examples/eliza && elm make >/dev/null 2>&1
    cd examples/eliza && elm make src/Main.elm --output=/dev/null

# Review the runtime package and its tests with elm-review (review/): imports,
# bindings, parameters, patterns, constructors and Internal-module exports
# nothing uses, and unused dependencies. The tests import tests/Generated,
# so it is written first (tests-gen); the review does not report on it. The
# first run downloads the review configuration's packages into ~/.elm.
elm-review: tests-gen
    elm-review

# Write the Elm the tests import under tests/Generated (gitignored): the
# codec round trips' (the modules generated from conformance/codec under
# each option set, the samples and the codec table), the depth cycles' (the
# depth_cycles cases under a module prefix), and the routes' (routes.proto's
# modules and the routes_typed_shapes case under a module prefix, and the
# route fixtures and properties as Elm data). Their tests write them on
# every run, so `test` does too; elm-check depends on this so it works on a
# fresh clone.
tests-gen:
    cargo test -p elm-connect-gen --test codec --test depth --test routes

# Hold Proto.ErrorDetails, written by hand in generated code's form, to
# what the generator gives for google/rpc/error_details.proto
# (conformance/README.md, "Error details"): generate the vendored proto
# with the plugin built from this checkout into the build directory's
# error-details; copy the modules into the scratch
# conformance/error-details/generated (gitignored); and run that
# application's tests, which compile the hand and generated modules together
# and compare their shapes and codecs.
error-details-check:
    #!/usr/bin/env bash
    set -euo pipefail
    cargo build -p protoc-gen-elm-connect
    out="{{target}}/error-details"
    rm -rf "$out" conformance/error-details/generated
    mkdir -p "$out/bin"
    cp "{{target}}/debug/protoc-gen-elm-connect" "$out/bin/"
    (cd examples/notes && PATH="$out/bin:$PATH" buf generate -o "$out" --template '{"version":"v2","inputs":[{"directory":".","paths":["third_party/googleapis/google/rpc/error_details.proto"]}],"plugins":[{"local":"protoc-gen-elm-connect","out":"generated"}]}')
    cp -R "$out/generated" conformance/error-details/generated
    cd conformance/error-details && elm-test-rs

# Check that every tagged code block of the README, the guides in docs/ and
# the notes example's walkthrough is an excerpt of the file it names
# (examples/check-snippets.sh). The excerpts compile with the example, which
# `example-notes-build` builds; those in its tests run in `elm-check`.
# Compile a JSON-only client naming every protocol modifier
# (conformance/json-only) with --optimize, and fail if the output holds any of
# elm/bytes' kernel: a client that never speaks protobuf binary carries none
# of its code. The bare `elm make` resolves dependencies first, as in
# elm-check.
json-only-check:
    #!/usr/bin/env bash
    set -euo pipefail
    cd conformance/json-only
    elm make >/dev/null 2>&1 || true
    elm make src/Main.elm --optimize --output=elm-stuff/main.js >/dev/null
    if grep -q '_Bytes_' elm-stuff/main.js; then
        echo "json-only-check: a JSON-only client links elm/bytes' kernel:" >&2
        grep -o '_Bytes_[A-Za-z0-9_]*' elm-stuff/main.js | sort -u >&2
        exit 1
    fi
    echo "json-only-check: no elm/bytes kernel in a JSON-only client"

# Compile the probes in conformance/pay-for-use with --optimize and fail if
# one links code a feature it does not use installs: a generated call over a
# protocol with no size limit, from a client with no retry policy, must hold
# neither the limits' error texts nor the clock the retry loop reads
# (`_Time_now`, which brings elm/time's kernel), and, its messages having no
# field named after a property every JavaScript object inherits, neither the
# test for those names nor the `__proto__`-safe object writer; a message with
# a field a JSON write can refuse and no `Any`, written as JSON, must hold none
# of the JSON writer's slow path, which only an `Any` reaches; a generated
# call whose messages hold no `Any`, from a client given no registry, must
# hold none of the conversion of an `Any` from proto3 JSON, which only
# `withRegistry` installs (to read a `google.rpc.Status` body's details); and
# the Connect call, its protocol not given `withForeignErrors`, must hold none
# of the reading of another protocol's error form (the `google.rpc.Status`
# body, the `grpc-status` headers and their percent decoder). The bare `elm make`
# resolves dependencies first, as in elm-check.
pay-for-use-check:
    #!/usr/bin/env bash
    set -euo pipefail
    cd conformance/pay-for-use
    elm make >/dev/null 2>&1 || true
    status=0
    found() {
        if grep -qE "$2" "elm-stuff/$1.js"; then
            echo "pay-for-use-check: $1 links $3:" >&2
            grep -oE "$2" "elm-stuff/$1.js" | sort -u >&2
            status=1
        fi
    }
    elm make src/Plain.elm --optimize --output=elm-stuff/Plain.js >/dev/null
    found Plain 'is larger than configured [a-zA-Z]+' "the size limits' error texts"
    found Plain '_Time_now' "the retry loop's clock"
    found Plain 'Proto\$Json\$Decode\$(isInherited|spelledAmongOwnKeys)\b' "the test for inherited key names"
    found Plain 'Proto\$Json\$Encode\$(objectOf|objectOfKeys)\b' "the __proto__-safe object writer"
    found Plain 'Proto\$Internal\$Percent\$percentDecode\b|Rpc\$Internal\$Status\$(statusBody|grpcHeaders|everyForm)\b' "another protocol's error forms"
    elm make src/Checked.elm --optimize --output=elm-stuff/Checked.js >/dev/null
    found Checked 'Proto\$Json\$Encode\$(slow[A-Za-z]+|repeatedSlow)' "the JSON writer's slow path"
    elm make src/NoAny.elm --optimize --output=elm-stuff/NoAny.js >/dev/null
    found NoAny 'Proto\$Json\$Decode\$any\b|Proto\$Internal\$Registry\$toBytes\b' "the conversion of an Any from proto3 JSON"
    [ $status = 0 ] && echo "pay-for-use-check: no limit texts, clock, inherited-name test, JSON slow path, Any conversion or foreign error forms where unused"
    exit $status

snippets:
    examples/check-snippets.sh README.md docs/install.md docs/migrating.md docs/quickstart.md docs/generator.md docs/calling.md docs/descriptors.md docs/transcoding.md docs/envoy.md docs/compared.md docs/trying.md examples/notes/README.md examples/eliza/README.md

# Audit the GitHub Actions workflows and the Dependabot configuration for
# template injection, unpinned or vulnerable actions, leaked credentials,
# missing update cooldowns and the like. The audits that consult GitHub
# run only when GH_TOKEN is set (CI runs this recipe once more with it);
# without one zizmor runs offline and says so.
zizmor:
    zizmor .

# Scan the history reachable from HEAD for committed secrets. CI fetches
# the full history so the scan covers every commit a pull request would
# land; locally it covers whatever the clone has.
gitleaks:
    gitleaks git --redact --log-opts=HEAD .

# Check the Rust dependencies against deny.toml: security advisories (from
# the RustSec database, which it fetches), licenses, duplicate and wildcard
# versions, and sources. Any failure, an advisory included, fails the gate.
deny:
    cargo deny check

# Package the three crates as `cargo publish` would, and build each package
# alone, so a file a crate needs but does not ship fails here rather than
# at publish. The integration tests are not shipped (each crate's
# Cargo.toml says why), so the packages are built, not tested. Cargo
# refuses a crate with uncommitted changes: commit, then run the gate.
package:
    cargo package --workspace --locked

# Compile the runtime package and the conformance corpus with another Elm
# compiler, such as 0.19.0, 0.19.1 or 0.19.2, which CI checks (design section 8).
compile-with elm:
    conformance/compile-with.sh {{elm}}

# Run the runtime package's and the notes example's Elm tests with another
# Elm compiler, as CI does with 0.19.1 and 0.19.2 (design section 8).
test-with elm:
    conformance/test-with.sh {{elm}}

# Rewrite the conformance corpus's expected output (modules or diagnostics.txt,
# and warnings.txt) to what the generator produces now. Review the diff before
# committing it.
bless:
    ELM_CONNECT_BLESS=1 cargo test -p elm-connect-gen --test conformance -- --exact golden diagnostics

# The live suite (design section 7, conformance/README.md): the runtime,
# compiled into conformance/live's headless program and run from Node,
# against the example server over Connect and over transcoding, then the
# route fixtures against its routes.v1 echo service under Vanguard; then the
# transcoding cases and the route fixtures again under grpc-gateway, which
# the server mounts at /gateway; then under Envoy (live-envoy); then the
# Connect conformance suite; then the binary codec's legs (live-proto); then
# gRPC-Web's (live-grpcweb). Not part of `check`: it needs Go, and the
# network for Go's modules, npm's packages, Envoy and connectconformance
# (buf generates from vendored protos); CI runs it as its own job. It builds
# the browser example too, so the README's excerpts of it compile.
live: live-gen live-build example-notes-build && live-envoy live-conformance live-proto live-grpcweb
    node conformance/live/run.mjs --serve {{target}}/live/bin/notes-server conformance/live/cases/notes.json
    node conformance/live/run.mjs --serve {{target}}/live/bin/notes-server conformance/live/cases/transcode.json
    node conformance/live/routes.mjs --serve {{target}}/live/bin/notes-server --known conformance/live/known-divergent-vanguard.json
    node conformance/live/run.mjs --serve {{target}}/live/bin/notes-server --prefix /gateway --protocol transcode conformance/live/cases/notes.json conformance/live/cases/transcode.json
    node conformance/live/routes.mjs --serve {{target}}/live/bin/notes-server --prefix /gateway --known conformance/live/known-divergent-gateway.json

# Envoy, the live suite's third transcoder: the release func-e runs (one
# line in conformance/live/envoy/envoy-version, which CI's cache is keyed
# on) and the loopback ports `live-envoy` uses, the example server's and
# Envoy's. Move a port here when another program holds it.
envoy_version := trim(read("conformance/live/envoy/envoy-version"))
envoy_origin_port := "18080"
envoy_port := "18081"
envoy_headers_port := "18082"
envoy_grpcweb_port := "18083"
envoy_admin_port := "18090"

# The live suite under Envoy's gRPC-JSON transcoder (docs/envoy.md): build
# the example's descriptor set with buf, start the example server and Envoy
# (conformance/live/envoy/envoy.yaml, with the ports above), and run the
# transcoding cases and the route fixtures against the listener that turns
# errors into a google.rpc.Status body, cases/envoy.json against the one
# that leaves them in grpc-status headers, and cases/grpcweb.json against
# the one that serves gRPC-Web with Envoy's gRPC-Web filter. Both stop
# however the runs end.
live-envoy: live-build envoy-install
    #!/usr/bin/env bash
    set -euo pipefail
    live="{{target}}/live"
    (cd examples/notes && buf build --as-file-descriptor-set -o "$live/notes.binpb")
    sed -e 's/port_value: 18080/port_value: {{envoy_origin_port}}/' \
        -e 's/port_value: 18081/port_value: {{envoy_port}}/' \
        -e 's/port_value: 18082/port_value: {{envoy_headers_port}}/' \
        -e 's/port_value: 18083/port_value: {{envoy_grpcweb_port}}/' \
        -e 's/port_value: 18090/port_value: {{envoy_admin_port}}/' \
        -e "s|proto_descriptor: target/live/notes.binpb|proto_descriptor: $live/notes.binpb|" \
        conformance/live/envoy/envoy.yaml > "$live/envoy.yaml"
    "$live/bin/notes-server" -addr 127.0.0.1:{{envoy_origin_port}} > "$live/envoy-origin.log" 2>&1 &
    server=$!
    ENVOY_VERSION={{envoy_version}} func-e run -c "$live/envoy.yaml" --log-level warn > "$live/envoy.log" 2>&1 &
    envoy=$!
    stop() {
        status=$?
        kill "$envoy" "$server" 2> /dev/null || true
        wait 2> /dev/null || true
        if [ "$status" -ne 0 ]; then tail -n 50 "$live/envoy-origin.log" "$live/envoy.log"; fi
    }
    trap stop EXIT
    # /healthz passes through Envoy to the server, so an answer on each
    # listener means both are up.
    for port in {{envoy_port}} {{envoy_headers_port}} {{envoy_grpcweb_port}}; do
        for attempt in $(seq 150); do
            curl -fs --max-time 2 -o /dev/null "http://127.0.0.1:$port/healthz" && break
            kill -0 "$server" 2> /dev/null || { echo "the example server exited"; exit 1; }
            kill -0 "$envoy" 2> /dev/null || { echo "Envoy exited"; exit 1; }
            [ "$attempt" -lt 150 ] || { echo "Envoy is not answering on $port"; exit 1; }
            sleep 0.2
        done
    done
    node conformance/live/run.mjs --server http://127.0.0.1:{{envoy_port}} --origin http://127.0.0.1:{{envoy_origin_port}} --protocol transcode conformance/live/cases/notes.json conformance/live/cases/transcode.json
    node conformance/live/routes.mjs --server http://127.0.0.1:{{envoy_port}} --known conformance/live/known-divergent-envoy.json
    node conformance/live/run.mjs --server http://127.0.0.1:{{envoy_headers_port}} conformance/live/cases/envoy.json
    node conformance/live/run.mjs --server http://127.0.0.1:{{envoy_grpcweb_port}} --origin http://127.0.0.1:{{envoy_origin_port}} conformance/live/cases/grpcweb.json

# Install the pinned Envoy with func-e unless it is installed. func-e checks
# the archive against the SHA-256 that Tetrate's index lists, but hashes
# only the bytes its unpacker has read when the tar stream ends, which is
# sometimes all of the archive and sometimes not (the last 20 bytes of
# 1.40.0's), so a right archive fails the check now and then, and the binary
# it unpacked is left in place, unchecked. So when func-e's install fails,
# remove what it left, and fetch, check against the same index's digest and
# unpack the archive here.
[private]
envoy-install:
    #!/usr/bin/env bash
    set -euo pipefail
    export ENVOY_VERSION={{envoy_version}}
    func-e run --version > /dev/null 2>&1 && exit 0
    dir="${FUNC_E_DATA_HOME:-$HOME/.local/share/func-e}/envoy-versions/$ENVOY_VERSION"
    rm -rf "$dir"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL -o "$tmp/versions.json" "${ENVOY_VERSIONS_URL:-https://archive.tetratelabs.io/envoy/envoy-versions.json}"
    platform="${FUNC_E_PLATFORM:-$(go env GOOS)/$(go env GOARCH)}"
    url="$(node -e 'const v = require(process.argv[1]); console.log(v.versions[process.argv[2]].tarballs[process.argv[3]])' "$tmp/versions.json" "$ENVOY_VERSION" "$platform")"
    sum="$(node -e 'console.log(require(process.argv[1]).sha256sums[process.argv[2]])' "$tmp/versions.json" "${url##*/}")"
    echo "func-e could not install Envoy $ENVOY_VERSION; fetching $url"
    curl -fsSL -o "$tmp/envoy.tar.xz" "$url"
    echo "$sum  $tmp/envoy.tar.xz" | shasum -a 256 -c -
    mkdir -p "$dir"
    tar -xJf "$tmp/envoy.tar.xz" -C "$dir" --strip-components 1
    func-e run --version > /dev/null

# Regenerate the example's Elm client (buf.gen.yaml), Go stubs
# (buf.gen.server.yaml) and grpc-gateway's proxies (two templates;
# buf.gen.gateway.yaml says why) with buf, and fail if they differ from
# what is committed (or staged). The plugins are built into
# the build directory's live/bin: protoc-gen-go, protoc-gen-connect-go, protoc-gen-go-grpc and
# protoc-gen-grpc-gateway at the versions the server's go.mod pins,
# protoc-gen-elm-connect from this workspace.
#
# Then generate the Elm again under `buf generate --include-imports`, into
# the build directory's live/include-imports, and fail unless it is the committed set,
# file for file. This proves the plugin, asked for every import, generates
# no `Google.Api` module from the googleapis files that only carry
# `google.api.http`, and none for `google/protobuf`.
live-gen:
    mkdir -p {{target}}/live/bin
    cd examples/notes/server && go build -o {{target}}/live/bin/ google.golang.org/protobuf/cmd/protoc-gen-go connectrpc.com/connect/v2/cmd/protoc-gen-connect-go google.golang.org/grpc/cmd/protoc-gen-go-grpc github.com/grpc-ecosystem/grpc-gateway/v2/protoc-gen-grpc-gateway
    cargo build -p protoc-gen-elm-connect
    cp {{target}}/debug/protoc-gen-elm-connect {{target}}/live/bin/
    cd examples/notes && PATH="{{target}}/live/bin:$PATH" buf generate
    cd examples/notes && PATH="{{target}}/live/bin:$PATH" buf generate --template buf.gen.server.yaml
    cd examples/notes && PATH="{{target}}/live/bin:$PATH" buf generate --template buf.gen.gateway.yaml
    cd examples/notes && PATH="{{target}}/live/bin:$PATH" buf generate --template buf.gen.gateway-apart.yaml
    git diff --exit-code -- examples/notes/server/gen examples/notes/elm/generated
    @test -z "$(git ls-files --others --exclude-standard -- examples/notes/server/gen examples/notes/elm/generated)" || (echo "generated files not committed:"; git ls-files --others --exclude-standard -- examples/notes/server/gen examples/notes/elm/generated; exit 1)
    rm -rf {{target}}/live/include-imports
    cd examples/notes && PATH="{{target}}/live/bin:$PATH" buf generate --include-imports --template buf.gen.include-imports.yaml -o {{target}}/live/include-imports
    diff -r {{target}}/live/include-imports/elm/generated examples/notes/elm/generated

# Build the example server and the live runner's Elm program, which
# imports the conformance suite's generated Elm (live-conformance-gen). The
# bare `elm make` resolves dependencies first, as in elm-check.
live-build: live-conformance-gen
    cd examples/notes/server && go vet ./... && go build -o {{target}}/live/bin/notes-server .
    -@cd conformance/live && elm make >/dev/null 2>&1
    cd conformance/live && elm make src/Live.elm --output=build/elm.js

# The Connect conformance suite (design section 7, conformance/README.md):
# connectconformance, fetched at its pinned release, starts its reference
# server and runs its unary JSON test cases through conformance.mjs, once
# with each call sent through the runtime's pure halves and once with
# Rpc.sendTraced. Each run must pass but for its known-failing cases.
# connectconformance reads only the first --known-failing flag, so the second
# run's list is the two files joined.
live-conformance: live-conformance-gen live-build
    #!/usr/bin/env bash
    set -euo pipefail
    cd conformance/live
    runner="$(./fetch-conformance.sh)"
    "$runner" --mode client --conf conformance.yaml --known-failing @known-failing.txt -- node conformance.mjs --send halves
    cat known-failing.txt known-failing-send.txt > build/known-failing-send.txt
    "$runner" --mode client --conf conformance.yaml --known-failing @build/known-failing-send.txt -- node conformance.mjs --send sendTraced

# The binary codec over Connect (conformance/README.md): the example server
# called over application/proto (cases/proto.json), and the Connect
# conformance suite with the binary codec (conformance-proto.yaml), through
# the pure halves and with Rpc.sendTraced. Transcoding speaks JSON alone, so
# its legs above cover it.
live-proto: live-conformance-gen live-build
    #!/usr/bin/env bash
    set -euo pipefail
    node conformance/live/run.mjs --serve "{{target}}/live/bin/notes-server" conformance/live/cases/proto.json
    cd conformance/live
    runner="$(./fetch-conformance.sh)"
    "$runner" --mode client --conf conformance-proto.yaml --known-failing @known-failing-proto.txt -- node conformance.mjs --send halves
    cat known-failing-proto.txt known-failing-send.txt > build/known-failing-proto-send.txt
    "$runner" --mode client --conf conformance-proto.yaml --known-failing @build/known-failing-proto-send.txt -- node conformance.mjs --send sendTraced

# gRPC-Web (conformance/README.md): the example server, which connect-go
# serves gRPC-Web from, called over Rpc.Protocol.grpcWeb (cases/grpcweb.json);
# then the Connect conformance suite's gRPC-Web client cases
# (conformance-grpcweb.yaml), through the pure halves and with
# Rpc.sendTraced. live-envoy runs the same cases under Envoy's gRPC-Web
# filter.
live-grpcweb: live-conformance-gen live-build
    #!/usr/bin/env bash
    set -euo pipefail
    node conformance/live/run.mjs --serve "{{target}}/live/bin/notes-server" conformance/live/cases/grpcweb.json
    cd conformance/live
    runner="$(./fetch-conformance.sh)"
    cat known-failing-grpcweb.txt known-failing-grpcweb-halves.txt > build/known-failing-grpcweb-halves.txt
    "$runner" --mode client --conf conformance-grpcweb.yaml --known-failing @build/known-failing-grpcweb-halves.txt -- node conformance.mjs --send halves
    cat known-failing-grpcweb.txt known-failing-send.txt > build/known-failing-grpcweb-send.txt
    "$runner" --mode client --conf conformance-grpcweb.yaml --known-failing @build/known-failing-grpcweb-send.txt -- node conformance.mjs --send sendTraced

# Install the live runner's npm packages as package-lock.json pins them, and
# generate the conformance suite's Elm and JavaScript with buf from its
# vendored protos (conformance/live/suite/proto) into suite/elm and suite/js,
# which are gitignored and rewritten on every run. protoc-gen-elm-connect is
# built as in live-gen.
live-conformance-gen:
    cd conformance/live && npm ci --ignore-scripts --no-audit --no-fund
    mkdir -p {{target}}/live/bin
    cargo build -p protoc-gen-elm-connect
    cp {{target}}/debug/protoc-gen-elm-connect {{target}}/live/bin/
    rm -rf conformance/live/suite/elm conformance/live/suite/js
    cd conformance/live/suite && PATH="{{target}}/live/bin:$PWD/../node_modules/.bin:$PATH" buf generate

# The protobuf conformance suite (conformance/README.md): protobuf's
# conformance_test_runner, fetched at its pinned release, drives the testee
# in conformance/protobuf, the runtime and the Elm generated from
# test_messages_proto3.proto, over the suite's proto3 cases
# in protobuf binary and JSON; JSPB and text cases are answered skipped.
# Before the run, the CLI built from this checkout generates that Elm into
# conformance/protobuf/generated (gitignored) twice, both under
# unknown_fields=keep and unknown_enums=keep, once with the default
# unknown_json_fields and once under unknown_json_fields=reject, so the testee can answer a
# request's category with the reading it asks for, and the committed proto must
# be the runner's copy. The run must pass but for failure_list.txt, and a
# listed case that passes fails it too. Not part of
# `check` or `live`: it needs the network for the runner, and CI runs it only
# when asked (protobuf-conformance.yml).
protobuf-conformance:
    #!/usr/bin/env bash
    set -euo pipefail
    cargo build -p elm-connect
    cd conformance/protobuf
    rm -rf generated
    {{target}}/debug/elm-connect gen -I proto google/protobuf/test_messages_proto3.proto --unknown-fields keep --unknown-enums keep --module-prefix Ignore --out generated/ignore
    {{target}}/debug/elm-connect gen -I proto google/protobuf/test_messages_proto3.proto --unknown-fields keep --unknown-enums keep --unknown-json-fields reject --module-prefix Reject --out generated/reject
    runner="$(./fetch-runner.sh)"
    diff "$runner/include/google/protobuf/test_messages_proto3.proto" proto/google/protobuf/test_messages_proto3.proto
    elm make > /dev/null 2>&1 || true
    elm make src/Testee.elm --optimize --output=build/testee.js
    mkdir -p build/run
    "$runner/bin/conformance_test_runner" --enforce_recommended --maximum_edition PROTO3 \
        --failure_list failure_list.txt --output_dir build/run ./testee.sh

# The Buf Schema Registry modules the vendored protos come from, at the
# commits they were exported from; protos-refresh re-exports them.
googleapis_module := "buf.build/googleapis/googleapis:c17df5b2beca46928cc87d5656bd5343" # gitleaks:allow (a BSR commit)
conformance_module := "buf.build/connectrpc/conformance:e6d2b1a1ebb247d28a8be5e1a763b0f0" # gitleaks:allow (a BSR commit)

# Re-export the vendored protos from the Buf Schema Registry at the commits
# above, with their license files: the googleapis files the notes example
# imports into examples/notes/third_party/googleapis, and the Connect
# conformance suite's into conformance/live/suite/proto. Each directory's
# README.md stays; update its commit and date by hand when a pin moves,
# then run `just live` to regenerate against them.
protos-refresh:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    buf export {{googleapis_module}} --all -o "$tmp/googleapis" \
        --path google/api/annotations.proto \
        --path google/api/http.proto \
        --path google/rpc/error_details.proto
    buf export {{conformance_module}} --all -o "$tmp/conformance"
    dest=examples/notes/third_party/googleapis
    rm -rf "$dest/google" "$dest/LICENSE"
    cp -R "$tmp/googleapis/google" "$tmp/googleapis/LICENSE" "$dest/"
    dest=conformance/live/suite/proto
    rm -rf "$dest/connectrpc" "$dest/LICENSE"
    cp -R "$tmp/conformance/connectrpc" "$tmp/conformance/LICENSE" "$dest/"

# Build the notes example: the server, and the browser application into
# Regenerate the Eliza example's Elm (docs/trying.md) with the CLI built from
# this checkout, the command its README gives a reader with the released
# binary. The generated modules are committed; run this after a generator
# change and commit what changed.
eliza-gen:
    cargo build -p elm-connect
    cd examples/eliza && {{target}}/debug/elm-connect gen -I proto connectrpc/eliza/v1/eliza.proto --streaming-methods skip --out generated

# examples/notes/elm/dist (index.html and elm.js, optimized), and compile the
# README's excerpts in src/Snippets with it. The bare `elm make` resolves
# dependencies first, as in elm-check.
example-notes-build:
    mkdir -p {{target}}/live/bin
    cd examples/notes/server && go build -o {{target}}/live/bin/notes-server .
    -@cd examples/notes/elm && elm make >/dev/null 2>&1
    cd examples/notes/elm && elm make --optimize src/Main.elm --output=dist/elm.js
    cd examples/notes/elm && elm make src/Snippets/*.elm --output=/dev/null
    cp examples/notes/elm/index.html examples/notes/elm/dist/

# Build the notes example and serve it: the page and the API on one origin,
# http://127.0.0.1:8080 unless `addr` says otherwise. Ctrl-C stops it.
example-notes addr="127.0.0.1:8080": example-notes-build
    {{target}}/live/bin/notes-server -addr {{addr}} -static examples/notes/elm/dist

# Remove build output (the cargo build directory and the Elm builds).
clean:
    cargo clean
    rm -rf conformance/harness/elm-stuff conformance/harness/generated elm-stuff tests/Generated
    rm -rf conformance/error-details/elm-stuff conformance/error-details/generated conformance/json-only/elm-stuff
    rm -rf conformance/live/elm-stuff conformance/live/build conformance/live/node_modules conformance/live/suite/elm conformance/live/suite/js
    rm -rf conformance/protobuf/elm-stuff conformance/protobuf/build conformance/protobuf/generated
    rm -rf examples/notes/elm/elm-stuff examples/notes/elm/dist
