# Working on elm-connect

This is the working agreement for an agent, or a person, about to
change this repository. [CONTRIBUTING.md](CONTRIBUTING.md) is the
contributor's guide, and everything it says applies: the gate, branches
and pull requests, docs riding with the change, code comments, commit
messages. This file does not repeat it; it adds what is worth keeping in
working memory while you work. [ARCHITECTURE.md](ARCHITECTURE.md) maps
the code. To use the generator on someone else's project instead, read
[docs/guide.md](docs/guide.md).

## Layout

- `crates/`: the generator. `elm-connect-gen` is the library (IR,
  emitter, Elm printer, diagnostics); `protoc-gen-elm-connect` is the
  protoc plugin; `elm-connect` is the CLI, which compiles protos itself
  with protox and has `gen`, `check` and `guide` (which prints
  `docs/guide.md` from its copy in the crate).
- `src/`: the Elm runtime, `Proto.*` and `Rpc.*`. The package is this
  repository: `elm.json` is at the root.
- `tests/`: the runtime's Elm tests, unit and fuzz, and the Elm replay
  of the route fixtures and properties.
- `conformance/`: `cases/` is the golden corpus; `codec/` and `routes/`
  are the proto sources of the codec round trips and the route
  fixtures; `live/` is the live suite and the Connect conformance
  suite's wrapper; `harness/` compiles the corpus.
  [conformance/README.md](conformance/README.md) describes each.
- `examples/notes/`: an API, its Go server and a browser application on
  its generated client; the live suite runs against that server.
- `examples/eliza/`: a one-call page against ConnectRPC's public demo
  server, the program `docs/trying.md` walks through.
- `docs/`: the user guides, [design.md](docs/design.md) (the design
  contract), [decisions.md](docs/decisions.md) and
  [roadmap.md](docs/roadmap.md).

Run every tool through `mise exec --` (or with mise activated), so the
pinned versions run: an `elm` elsewhere on `PATH` may be another
release.

## The gate

`just check` is the bar for a pull request, and CI runs it on Linux
and macOS. In order:

- `fmt-check`: `cargo fmt --check` and `elm-format --validate`
  (`just fmt` fixes both).
- `clippy`: every crate and target, warnings as errors.
- `test`: `cargo test --workspace`, which includes the corpus, the
  route fixtures and properties, the codec round trips, the plugin's
  replay of the corpus, the lockstep test and the diagnostics catalogue.
- `elm-check`: the runtime built with `--docs` (every exposed value
  documented), its Elm tests, and the notes example's Elm tests.
- `elm-review`: elm-review over the runtime and its tests (`review/`):
  unused imports, bindings, parameters, patterns, constructors,
  dependencies and Internal-module exports. An export an Internal module
  keeps for a test counts as used; generated modules are not reviewed.
- `pay-for-use-check`: two probes in `conformance/pay-for-use/`
  compiled with `--optimize`: a generated call with no size limit and
  no retry policy must hold neither the limits' error texts nor the
  clock (`_Time_now`), nor, its fields having no inherited name, the
  test for such names or the `__proto__`-safe writer; and a JSON write
  of a message with a refusable field but no `Any` must hold none of
  the JSON writer's slow path
  (conformance/README.md, "Code a program does not use").
- `error-details-check`: the hand-written `Proto.ErrorDetails` compiled
  and tested beside the generator's `google/rpc/error_details.proto`
  under the default `codec=both`; on a failure, port the difference from the
  generated module by hand (conformance/README.md, "Error details").
- `snippets`: every tagged code block in the README, the guides and the
  example's walkthrough is an excerpt of the file it names.
- `release-check`: `HEAD` held to the release discipline: only an
  `Open` or `Reopen as` commit changes a version line, and a `Cut`
  commit changes the changelog alone (design §8.7). CI runs it over a
  pull request's every commit.
- `zizmor`: an audit of the workflows and the Dependabot config.
- `gitleaks`: a scan of the history for secrets.
- `deny`: `cargo deny` over the Rust dependencies.
- `package`: `cargo package`, which refuses uncommitted changes, so
  commit before running the gate.

`just live` is separate: it needs Go and the network, and CI runs it as
its own job. Run it before a pull request that touches
`examples/notes/`, `conformance/live/`, how the runtime sends a call or
reads an answer, or anything that changes generated code, since it
regenerates the example's Elm and fails on drift, and compiles the
runner against the conformance suite's Elm generated afresh.

## The corpus is the review surface

A generator change shows up as a diff in
`conformance/cases/*/expected`. `just bless` rewrites the corpus from
the current generator. Read the whole diff before committing it: it is what
users will get, and a reviewer reads it line by line. A new behaviour
gets a new case (`conformance/README.md` says how to add one).

Generated code is also committed in `examples/notes/elm/generated/`.
`just live-gen` regenerates it in place and then fails if it differs
from what is committed; stage what it wrote and run it again.
`examples/eliza/generated/` is what the command in
`examples/eliza/README.md` writes with the released CLI; `just eliza-gen`
regenerates it with the CLI built from the checkout. The Elm the tests
import (`tests/Generated/`), the live suite's (`conformance/live/suite/elm/`
and `js/`) and the protobuf testee's (`conformance/protobuf/generated/`)
are gitignored and written by the recipes that use them.

`just bless` and `just live-gen` delete and rewrite whole trees. Stage
files by name, after reading `git status`; never `git add -A` or `git
add .`.

## Doc strings and rationale

A doc string on an exposed module speaks to the user: what a value is,
how to get one, what it promises. The maintainer's reasons go in an
`Internal` module's docs, [docs/design.md](docs/design.md),
[docs/decisions.md](docs/decisions.md) or the commit message
(CONTRIBUTING.md, "Code comments"). The same holds for the doc comments
the generator writes into generated modules.

## Versioning

The runtime and the generator are one version in lockstep: the Cargo
workspace and `elm.json` carry the same number, and every generated
module names the release's `Proto.Version` value, so a mismatched pair
fails to compile ([design §8](docs/design.md);
`crates/elm-connect-gen/tests/lockstep.rs` holds them together). A
release's magnitude is the largest any surface needs.

For the runtime, Elm's own rules decide: a new constructor on an
exposed union, or a new field in an exposed record alias, is a major,
since users match on unions exhaustively and build records whole; a new
function or module is a minor. Design §8.3 lists which types are opaque
(they can grow) and which are frozen. For the generator, the options
and diagnostic codes are additive within a major, and the same protos
with the same options must keep giving the same modules, types and
values. [docs/roadmap.md](docs/roadmap.md) gives each planned feature
its verdict; check it before proposing something.

## History

Keep the branch linear: when `main` moves, `git rebase origin/main`
and `git push --force-with-lease`; never merge `main` into the branch.
Pull requests land on `main` as merge commits, which a ruleset
enforces. A pull request carries a release-notes fragment under
`changelog.d/` (one file named after the branch, bullets in
`CHANGELOG.md`'s form) when a user of the package or the binaries would
notice the change; repository-only changes carry none.

## What never goes in

- The names of private applications the author tests against. Say "an
  application".
- Personal data or secrets: names, email addresses, tokens.
- googleapis protos beyond the vendored ones: the three files the
  generator embeds (`crates/elm-connect-gen/googleapis/`) and the
  example's copies, which `just protos-refresh` maintains. The runtime
  package ships no generated `Google.*` modules (the roadmap has the
  entry).

## Where to start

- **A generator change**: the IR (`crates/elm-connect-gen/src/ir.rs`,
  `ir/`, `naming.rs`, `route.rs`), then the emitter (`emit.rs`,
  `emit/`), then a corpus case and `just bless`. A new diagnostic code
  needs an entry in [docs/diagnostics.md](docs/diagnostics.md);
  `crates/elm-connect-gen/tests/catalogue.rs` fails without it.
- **A runtime change**: `src/Rpc.elm`, `src/Rpc/`, `src/Proto/` and
  their tests under `tests/`. Keep the one-way import rule (no `Proto`
  module imports an `Rpc` one; design §3.1, rule 7). A change to how a
  call is sent or read also runs through `conformance/live/`
  (`src/Live/*.elm`, `run.mjs`, the Connect conformance wrapper
  `conformance.mjs`) and needs `just live`.
- **A docs change**: `docs/`, the README and
  `examples/notes/README.md`. A tagged code block is an excerpt that
  `just snippets` checks: change the file it names first, then copy the
  region.
