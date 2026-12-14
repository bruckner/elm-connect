# Decisions

The questions elm-connect has settled, by topic, each with its date:
what was decided, what else was considered, why, and where the design
states the result. [design.md](design.md) says how the system works;
this page says why it works that way. What may come later is in
[roadmap.md](roadmap.md).

## The project

### The name

*2026-10-20; outreach pending, 2026-10-21.*

The package keeps the name `elm-connect`, with a line in the README's
Trademarks section saying that it is an independent project, not
affiliated with or endorsed by the Connect project, the CNCF or The
Linux Foundation, and that the name says which protocol the generated
clients speak. The alternatives were a name without "connect", or
asking to become an official Connect implementation. The maintainers
of Connect and The Linux Foundation are to be asked before 1.0, once
these docs are accurate, and the name is decided with their answer: a
rename after publishing is a different package on the index, so it is
cheapest now. Where: the README.

### No package split

*2026-10-20; revisited 2026-10-21. `Rpc.Transport` was replaced on
2026-10-27 by the opaque `Rpc.Protocol`, of which transcoding is one
value (Protocol and client, indexed by codec).*

One Elm package holds both the codecs and descriptors (`Proto.*`) and
the calls (`Rpc.*`). Considered: a codec package and a call package,
or a third package of prebuilt googleapis types. A split costs a second
repository and release train, makes public the internal modules `Rpc`
reads (`Proto.Internal.Binding`, `Proto.Internal.Any`), and gives
users two installs that must agree; it buys no bundle size, since Elm's
dead-code elimination already drops the `Rpc` side from a program that
only encodes and decodes. Splitting Connect from transcoding was
weighed too: the transcode-only code is about a tenth of the call
layer, and a split would first force `Rpc.Transport` open. What is kept
instead is a rule: no `Proto` module imports an `Rpc` one, and `Rpc`
reads no `Proto.Internal` module beyond the few design §3.1 lists
(since 2026-10-27 `Proto.Internal.Any`, `Codec`, `Method` and
`Percent`; since 2026-10-30 `Any`, `Method` and `Percent`, the codec
tags having moved to the public `Proto.Codec`), so a split stays
possible. It would be a major (modules leave the package) and is
revisited only for a transport whose runtime is mostly its own. Where:
design §3.1.

### The design as a specification

*2026-10-22.*

The design says what the system does, in the present tense; the
history and the alternatives are on this page. Until then its headings
and paragraphs carried status markers, *Decided* with the date a point
was settled or reshaped, and §5 and §6 were "Decided unless marked",
with nothing in them marked otherwise. The dates are kept in the
entries here. Where: the design's opening paragraph.

### The license, reviewed: dual on the crates, MIT on the Elm package

*2026-10-22.*

The dual MIT OR Apache-2.0 license was chosen at the outset as the Rust
convention. Reviewed against MIT alone, Apache 2.0 alone, BSD-3-Clause
(the Elm convention), MPL 2.0 and the copyleft family: kept. The dual
grant lets a GPLv2 project take MIT and a patent-conscious adopter take
Apache, and a single license would buy only one file fewer. The Elm
package is MIT, since `elm.json` takes one identifier and the index
cannot show an `OR`. `elm publish` also requires a file named `LICENSE`,
so that file holds the MIT text a second time, as a copy rather than a
symlink (archives and Windows checkouts treat symlinks unevenly), with
`just check` keeping the copy equal. Copyleft was ruled out for a
library that every application links; MPL's file-level copyleft would
serve nothing here. The README says generated code is the user's.
Where: the README's License section, `LICENSE`, the `license` recipe.
### Release notes from fragments

*2026-10-22.*

Until 0.1.0 every change appended a bullet to `CHANGELOG.md`'s
Unreleased list, and every merge put a conflict on every open pull
request: GitHub's merge ignores the union driver `.gitattributes`
named, so only a rebase cleared it. From 0.1.0 a change adds a file
under `changelog.d/` instead, and the release folds the files into the
version's section, which the maintainer edits: the fragments are raw
notes, and the section is written for a user. Release notes generated
from pull-request titles were the alternative; they cost nothing per
change but make the titles the notes, and the notes are read by people
deciding whether to upgrade. Where: `changelog.d/README.md`, the
`changelog-fold` recipe, CONTRIBUTING.

### Releases open and cut by commit

*2026-10-27.*

A release cycle has two named commits, and the version lines change in
no other. `Open <version>`, the first commit after a release, sets the
Cargo workspace's and `elm.json`'s version to the next release's and,
for a minor or major, adds its `Proto.Version` value and regenerates
what names it; `Reopen as <version>` does the same when a cycle opened
as a patch needs a minor. `Cut <version>` folds the changelog and holds
the edited notes, changes nothing else, and its merge is what the tag
names. So `main`'s version is always the next release's: Elm versions
cannot carry a pre-release suffix, and the sentinel must differ from
the last release's as soon as a change to the shape of generated code
lands mid-cycle, which before 1.0 a minor may make (§8.2 names the
current minor alone until 1.0, and every minor of the major from 1.0
on). Deriving the version from the tag at build time was the
alternative, and was rejected: `elm.json` needs a literal, and the
generator needs the number when it generates. A CI check on every pull
request's commits enforces the two names, so a contributor never
touches a version line, and the release workflow refuses a tag with no
`Cut` commit since the previous one. The 0.2 cycle's Open predates the
rule: it is the commit "Move to 0.2 and name its sentinel alone".
Where: design §8.7, `scripts/release-check.sh`, the `release-open`,
`release-cut` and `release-check` recipes, CONTRIBUTING.

## Generated types

### 64-bit integers and bytes as `String`

*2026-10-19.*

By default the 64-bit integer kinds are `String`, the exact decimal,
and `bytes` is `String`, the base64 text as received. `int64=int`,
`jstype` and `bytes=bytes` choose `Int` or `Bytes`, and `Proto.Int64`
and `Proto.Bytes` convert at the edge. Rejected: an opaque
`Proto.Int64.Int64`, as protoc-gen-elm has, because a value a program
mostly passes through or displays (an ID, a revision, a count) gains
nothing from a wrapper it must unwrap to show or compare; and `Bytes`
by default, because Elm's `==` does not look inside a `Bytes` value, so
records holding one compare equal when they differ. The cost accepted:
an `int64` field and a `string` field have the same Elm type. A
separate `elm-connect-bytes` package, depending on elm/bytes so the
runtime would not, was the earlier plan for `Bytes`; elm/http, which
the runtime requires, already depends on elm/bytes, so it was not
needed. Where: design §3.4.

### Record fields in declaration order

*2026-10-19.*

A message's record lists its fields in the order the `.proto` file
writes them, a oneof's field where its first member is declared, and
the defaults, descriptors, encoders and decoders follow that order. The
record's constructor is positional, so the order is API. Field-number
order was considered: it survives a cosmetic reordering of the file.
Rejected, since the record should read beside the proto in its
author's grouping, peer generators use file order, and a new field
changes the positional constructor under either order. Where: design
§3.2, §3.6, §3.9.

### `google.protobuf.Value` fields as `Maybe`

*2026-10-19; the type became `Proto.Value.Value` on 2026-11-22 (A union
for `google.protobuf.Value`, one depth budget).*

A singular `Value` field is `Maybe Json.Encode.Value`: a missing key is
`Nothing`, and any JSON under the key, `null` included, is `Just` it.
`null` is one of `Value`'s values, which protojson reads as set, so the
alternative, a bare `Json.Encode.Value` that read a missing key as
`null` and always wrote the field, made a client that never touched it
send `null` and the server see it set. Repeated, as a map value and as
a oneof member it stays a bare value. Where: design §3.5.

### A singular `Empty` field holds its presence

*2026-11-29.*

A singular or `optional` field of `google.protobuf.Empty` is
`Maybe ()`, as any other singular message field is: `Nothing` when
absent and left out of a write, `Just ()` written `{}` in proto3 JSON
and as the field with an empty payload in protobuf binary. It was
`()`, written always, and read as `()` whether the field was absent,
`null` or an object. That rule assumed nobody conveys meaning by
whether an `Empty` field is present. But presence is the only thing
such a field can carry, so the type has to hold it: a client must be
able to leave the field out, and a read followed by a write must not
add a field the peer never sent. A oneof member of `Empty` stays a
constructor without an argument: the case is already the presence,
and a `Maybe ()` inside it would be a second presence bit the wire
does not have. Repeated (`List ()`), as a map value (`Dict K ()`) and
as a method's request or response (`()`) nothing changes, since there
each value is present by being there. `google.protobuf.NullValue`, an
enum also held as `()`, is not affected. Where: design §3.5.

### A union for `google.protobuf.Value`, one depth budget

*2026-11-22. Supersedes, for its type, `google.protobuf.Value` fields as
`Maybe` (the `Maybe` stays) and completes A nesting depth limit on
reads.*

`Value`, `Struct` and `ListValue` are held as `Proto.Value.Value`, a
union of JSON's six kinds (`ValueNull`, `ValueBool`, `ValueNumber`,
`ValueString`, `ValueStruct`, `ValueList`), a `Struct` as `Dict String
Value` and a `ListValue` as `List Value`, converted at the read and the
write in both codecs. They were elm/json's `Json.Encode.Value`, whose
`==` walks only the left value's keys: `{"a":1}` equalled
`{"a":1,"b":2}`, and so did every generated message holding one, and
Elm's `==` cannot be overridden, so the representation is the equality.
The union is the peers' model too: protobuf-go, protobuf-es (for a
`Value`), Python, Java, C#, prost and Swift hold a `Value` as a oneof of
kinds; only the TypeScript generators put native JSON in a field. And
the conversion the union needs is where depth is counted, at no second
walk: the alternative that kept the JSON (a bounded walk over it, priced
at 110–150 ns per value) kept the broken `==` and paid for a walk the
union does while building. An opaque wrapper over canonical JSON text
would have given exact `==` at a parse per use. A number that is not
finite is kept, written `null` in JSON as `JSON.stringify` does; whether
a read refuses it is left open. (Since 2026-11-29 `toJson` gives
`Nothing` for it and the question is settled: A kind not set, a checked
`toJson`, a recursive `fromJson`.)

The JSON read tries the six kinds in a `oneOf` at each level, and each
read from outside a value (a field, member or element, `Proto.Json.Decode.value`,
`Proto.Json.struct` and the rest) runs those levels with
`Json.Decode.decodeValue` and, when they fail, fails afresh: a `Value`,
which fails only past the limit, with the limit's text at the field
holding it, and a `Struct` or `ListValue` given another kind with
elm/json's `Expecting an OBJECT` or `Expecting a LIST`, the kind looked
at only after the levels failed. The levels' own failure, which holds
every way each level above the refused one failed, is never returned.
Three forms were measured. Finding each value's kind first and then
reading it kept the path to the refused array or object in the error,
but read 8 to 19 % slower (five members 0.94 against 0.76 µs, 300 small
`Struct`s 279 against 231, `Proto.Value.fromJson` of a 1,111-value tree
145 against 117); a `oneOf` at every node returning its own failure gave
15 MB of text for a value refused at 101 levels. The error no longer says
where inside the value the limit was passed; that place is the deep part
itself.

One budget of 100 counts every level a read nests: a message entered
along a cycle, an `Any` read from JSON through the registry, and each
array and object of a `Value`, the same unit in JSON and binary (a
binary `Struct` or `ListValue` is one level, the `Value` holding it
none), as protobuf-es, protobuf-go and Python count them in one depth.
Separate limits would add along a path and multiply through `Any`: an
`Any` holding a 100-deep message holding an `Any` reached 10,000 levels.
A message on a cycle hands its depth to the `Struct`, `Value`,
`ListValue` and `Any` it holds, and the registry carries it into the
`Any`'s message. An `Any` read from binary holds bytes and nests
nothing; writing it as JSON counts the `Any`s and the messages around
them through the registry, as a read does, so what a binary read
accepts writes or fails. Telling a binary read its starting depth
instead would have taken a field in every binary decoder, which every
program pays for (31 bytes before minification in the priced spike).

*2026-11-23:* the write counted an `Any` held by a message on a cycle
one level lower than the read: the read starts that message at the
registry's depth or 1, whichever is more, and the write started at the
registry's depth, 0 for the application's registry, so a message 100
deep on its cycle holding an `Any`, refused by a JSON read, wrote as
JSON after a binary read. That allowance erred towards accepting, and
a write now counts from the read's start
(`Proto.Json.encodeNestedAnyWith`, and `registryDeeper` from 1), so it
refuses an `Any` exactly where the read does; it cannot refuse what a
read in the same format accepted, since a value read from JSON had
every `Any` counted the same way.

*2026-11-23, later:* a message on a cycle handed a message off its cycle
(or a oneof with no member on it) the registry as the outermost message
was given it, not at its own depth, so an `Any` reached through it was
counted from the registry's depth, and so was the message of the same
cycle inside that `Any`. Each such `Any` added one level where it should
have added the whole cycle's, and a JSON read accepted about 5,000
levels in one read where the budget promised 100: a read of about 500
such levels overflowed the stack in node 24, Chromium and Firefox (WebKit
read all 5,150), which `decodeString` reports
as invalid JSON and `decodeValue`, `Proto.Message.decodeJson` and a
transcoded call with a `response_body` threw. The write deepened its
registry along the cycle, so it counted the same `Any` from the
message's depth (one level low for the outermost message), and the two
refused at different places. Both now give such a value the registry at
the message's depth, through one new helper, `Proto.Json.nestedRegistry
depth types` (the decoder's depth, or 1 in an encoder, which knows the
depth only from the registry); `nestedAnyWith` and
`encodeNestedAnyWith` were kept, being the same for an `Any` held
directly. A `Value`, `Struct` or `ListValue` held by a message off the
cycle still counts from 1, as one inside an `Any` does: its decoder
takes no registry to carry the depth, and what it adds is bounded at 100
levels, so a read takes at most 200. Giving it the depth would take a
depth-taking decoder for every such message reached from a cycle, a
change to the plumbing left for later. (Inside an `Any`, see
`Proto.Message.initNested`, one budget through an `Any`, 2026-12-07.)

*2026-11-24:* that change is made, as one rule that is a property of each
message alone: every message that nests counts, from the outermost. A
message nests when, through its fields, map values and oneof members at
any depth, it reaches a message on a cycle, a `Value`, `Struct` or
`ListValue`, or an `Any`. Two paths had started the count again: a
message on a cycle read a message of another cycle from 1, so each
recursive type chained in a schema had 100 levels of its own (three
chained and a `Struct` read about 300; node overflowed at 264 and
`decodeValue` threw), and a message on no cycle took no depth, so what it
held started again. Now every codec that takes the depth reads each
message it holds that nests one level deeper, and a message that nests
gets codecs at a depth, its plain codecs being them at 1. A message that
does not nest holds nothing a read could count and generates what it did.
Inside an `Any` read from JSON, a message that nests and holds no `Any`
still counted from 1, its typed value being built from its plain
decoder; since 2026-12-07 it counts on from the `Any`
(`Proto.Message.initNested`, one budget through an `Any`).

Ancestors count because the alternative needed two things not worth
keeping. Counting only from the first message on a cycle down (carriers
between a cycle and what nests counting, the messages above the first
cycle not) made whether a message counts depend on what holds it, so one
package's generated code changed with the packages built beside it; and
it gave depth 0 the meaning "nothing above counts", which took three
runtime helpers (`Proto.Json.carrier`, `Proto.Binary.carrier`,
`Proto.Json.carrierRegistry`) and a `memo` that built depth 0 on demand.
Whether a message nests depends only on the messages it reaches, which
are its own package's and its imports', so a package generates the same
modules whatever holds them (`crates/elm-connect-gen/tests/depth.rs` generates `cycles.v1` alone
and beside a package holding its messages). The helpers are gone; what
remains of the depth plumbing is what cycles already used, and
`Proto.Json.deeper`, below. `Proto.Json.nestedRegistry`, which the note
above added and no release carried, is gone too: every value it served
now nests and counts directly.

The price: a schema with no recursion now pays where a message holds a
`Struct`, `Value`, `ListValue` or `Any`, since that message and every
message holding it nests. Measured against the base (node 24.21.0, Elm
0.19.3, `elm make --optimize`, terser 5.36.0, `gzip -9 -n`; times one
build per process, 8 rounds, an A/A control within 1.1 % on every read
and 1.8 % on start-up):

| program | minified | gzip | reads | start-up |
|---|---|---|---|---|
| the notes example (4 of its 8 messages nest) | 125,704 → 126,339 | 39,426 → 39,641 (+215) | a `Note`, JSON and binary, and 20 in a `ListNotesResponse`: within 1 % | +2 % (quartile spread 4 %) |
| the minimal clients (one `GetNote`, connect / connectProto / grpcWeb) | +218 to +226 | +27 / +60 / +55 | | |
| 50 messages each holding a `Struct`, and one holding a list of them | 96,133 → 99,178 | 16,110 → 16,451 (+341) | one read at the top: within 2 %; 20 in a list: JSON +12 %, binary +1.5 % | +12 % (quartile spread 9 %) |
| a program whose messages do not nest; the JSON-only client | the same bytes and the same definitions | | | |

How the codecs of a message on no cycle are made was chosen by measuring
four ways on the last two programs. Memoising every message that nests,
as cycles are (a table of 100 decoders and 100 merges each), made the
50-message program start 23 times slower (195 µs to 4,489 µs, about 86 µs
a message) for depths a schema without recursion never reaches. Building
the decoder when the holder's is built kept start-up and reads within
the bound, but builds one decoder per path to the message, which a
lattice of messages each holding two others makes exponential at start.
Building it as the value is read (`Proto.Json.deeperWith`, as cycles that
take the registry already do) costs nothing at start and never more than
the input, at the 12 % above for a list read below a holder. So: a message
on a cycle is memoised (`memo`); one on no cycle has codecs that are
functions of the depth, read by a holder with `deeperWith` (JSON) and
`Proto.Binary.recursive` (binary, which builds a field's codec as it is
read already); and one on no cycle that takes the registry is built once
as its holder's decoder is, with the new `Proto.Json.deeper`, since that
holder is itself built as it is read, as such messages' plain decoders
always were (read lazily, a `ListNotesResponse` read cost 12 % more).
A table only as deep as the message can be reached was rejected: how deep
a message on no cycle is reached depends on what holds it, the dependence
this rule removes.

Every `BadJson` the runtime returns is scrubbed of JSON nested past 50
levels. elm/json keeps the JSON a decoder failed on, so an error from a
refused deep read, or from a field given a deep value of the wrong type,
held JSON as deep as the input, and printing it threw past about 2,000
(Firefox) to 12,000 (WebKit) levels. The walk runs only on a failure. A
smaller value cannot be attached where elm/json builds the failure.

No guard on entry points. Catching a throw inside elm/json's
`decodeString` would have covered more, but it rests on how two kernel
functions are written, not on the language, and with the union and the
budget it caught nothing more from the wire in four engines. What still
throws is the application's own: values it builds deeper than it reads,
its own decoders' errors, its own recursion (the calling guide's
"Nesting depth" lists them with their depths). The write side is
documented, not limited, as no peer limits it.

Costs, measured against the base (node 24.21.0, Elm 0.19.3, one build
per process; the A/A control agreed within 3.5 %): a program with no
cycle and none of these types, and one with a recursive message, link no
new code and compile to the same minified size and within 5 bytes
gzipped; one holding a `Struct` grows by about 0.68 KB gzipped, the notes
example by 0.66 KB, and a JSON-only client holding none by 0.28 KB, the
scrub. The note's JSON read and write are within 3 %; binary reads are
unchanged and binary writes 6 to 22 % cheaper. The JSON read of a
`Struct` is dearer, since it now builds Elm values: 0.33 to 0.76 µs for
five members, 1.08× for 1,000, 2.2× for a list of 300 small ones, 0.86 to
161 µs for a 1,111-value tree that was passed through unvisited. So is the JSON write of large values,
converted back: 1.29× for 1,000 members, 12.4 to 70 µs for the tree. Where: design §3.2, §3.5, §5.4, §5.5; the calling guide,
"Nesting depth"; docs/migrating.md.

### `Proto.Message.initNested`, one budget through an `Any`

*2026-12-07.*

A message that nests and holds no `google.protobuf.Any`, read from JSON
inside an `Any`, counted its levels from 1. Its typed value was built by
`Proto.Message.init` from its plain decoder, `decodeNestedTree 1`, so the
depth the registry carries, which a message built by `initWith` starts
from, never reached it: an `Any` at level 100 holding a deep `Tree`,
`Struct`, `Value` or `ListValue` read about 200 levels. Nothing overflowed,
each side being bounded at 100, but it was the one exception to one budget
of 100 in a JSON read (the note of 2026-11-23 above left it for later).

`Proto.Message.initNested` is a third constructor, additive: `init`'s
arguments, its JSON decoder taking the depth. Its stored decoder starts the
message at `Proto.Json.Decode.registryDepth` of the registry it is given,
the rule a generated `decodeTreeWith` starts from, and keeps the decoder at
depth 1, built once, for a read outside an `Any`. It holds no `Any`, so
`Proto.Any.pack` keeps writing its binary straight away. The generator
builds every message that nests and reaches no `Any` with it, and
`Proto.WellKnown.value`, `struct` and `listValue` use it with the `nested`
decoders, given one level less, since those take the depth of what holds
the value. A JSON read is now one budget through every `Any`: `m` messages
around an `Any`, the `Any` among them, leave `100 - m` levels inside it,
refused where a message that holds an `Any` is refused in its place.

Changing `init`'s JSON decoder to take the depth was the alternative: one
constructor fewer, but every typed value written by hand, and every
well-known one that does not nest, would change, a breaking change for a
depth only messages that nest use. With `initNested`, a typed value written
by hand with `init` compiles and reads as it did, counting from 1 inside an
`Any`.

What stays outside the budget is binary: an `Any` read from binary holds
its message's bytes, and writing it as JSON, or unpacking it, reads them
with the binary decoder from 1 (design §5.5), so such a write takes about
200 levels, as before.

Measured against the base (Elm 0.19.3, `elm make --optimize`, terser
5.36.0, `gzip -9 -n`; node 24.21.0, one build per process):

| program | minified | gzip | definitions |
|---|---|---|---|
| the JSON-only client, Eliza | the same bytes | the same | the same |
| the notes example (none of its messages moves; it links `Proto.WellKnown`'s three) | 133,285 → 133,503 | 41,466 → 41,524 (+58) | 1,258 → 1,256 |
| one recursive message registered, an `Any` of it read | 43,725 → 43,799 | 13,827 → 13,862 (+35) | 383 → 383 |
| `Proto.WellKnown.registry`, an `Any` read | 64,392 → 64,665 | 20,058 → 20,089 (+31) | 624 → 623 |
| `depth_cycles`' registry, 15 of whose messages move | 86,654 → 86,710 (+56) | 24,829 → 24,757 (−72) | 806 → 792 |

Each message that moves costs about 4 bytes minified and saves about 5
gzipped: its plain decoder (`decodeTree = decodeNestedTree 1`) is no
longer linked, and `initNested` builds that decoder in its place. Start-up
(the first evaluation in a fresh process, 15 each) was within the A/A
control's 1.5 % for both programs measured; reading a message holding an
`Any` of a five-member `Struct` or of a three-level recursive message, through
a registry, was within 2 % (A/A within 0.8 %). Where: design §3.2,
§5.5; the calling guide, "Nesting depth"; docs/generator.md;
docs/migrating.md.

### A kind not set, a checked `toJson`, a recursive `fromJson`

*2026-11-29.*

A `google.protobuf.Value` message whose `kind` oneof is not set is held
as a constructor of its own, `ValueKindNotSet`. It read as `ValueNull`, and
a binary write then gave it an explicit `null_value`, so a read and a
write changed the bytes; it now reads as itself wherever a `Value` sits
(the top, a `Struct` member, a `ListValue` element, a field) and is
written as the empty message. A proto3 JSON write refuses it
(`BadValue`, "a value's kind is not set"), as protobuf-go and
protobuf-es refuse a `Value` with none of its oneof fields set, and a
JSON read never gives it. It is public, so an application's exhaustive
`case` gains a branch; holding it as `ValueNull` was the alternative,
and it is the one that lost bytes. The name says what it is in the
type's own words, as a generated oneof names its own case `…NotSet`,
and like that case it is the type's first constructor.

`Proto.Value.toJson` gives a `Maybe`: `Nothing` for a value that is not
valid, which `Proto.Value.isValid` tells without writing (a number that
is NaN or infinite or a kind not set, at any depth). It wrote such a
number as `null`, as `JSON.stringify` does, so a value handed to a port
could come out other than it was; `Proto.Duration.toString` and
`Proto.Timestamp.toString` already gave a `Maybe` for a value that is not
valid. `Proto.Json.Encode.value`, `struct` and `listValue` are a `case`
on it, and their refusal names the first of the two causes it meets, in
key and element order; the reason is worked out only on that path, so a
write still walks the value twice, the check and the build (since
2026-12-07 one walk: One walk for `Proto.Value.toJson`). Whether a
read should refuse a number that is not finite, left open on 2026-11-22,
is settled: binary holds it as read, JSON text cannot hold one, and the
JSON write refuses it.

`Proto.Value.decoder` left the public API: conversions (`toJson`,
`fromJson`) live with the type, and the codecs generated code calls live
centrally, so `Proto.Json.Decode.value` is the decoder to name. With no
`Decoder` to give, `fromJson` is a plain recursive function that takes
each node apart with a shallow decoder (the scalars in one `oneOf`, then
an array's elements, then an object's members) and counts depth as it
goes. Measured in node against the table it replaced, it was faster on
six of eight shapes, at 0.63 to 0.92 of the table's time, and slower on
a flat array of 300 numbers, by 7 to 16 %. `Proto.Internal.ValueJson`,
the level builder the two tables shared, folded into
`Proto.Json.Decode`, whose table is now the only one. That table stays
for the central decoder: recursion for both reads slowed a flat `Struct`
by 11 to 14 % and a flat array by 16 %, and grew the notes example's
minified size. Where: design §3.5; docs/migrating.md. (Since 2026-12-05 one reader serves
both: One reader for `Value`, `Struct` and `ListValue`, a read per kind.)

### One reader for `Value`, `Struct` and `ListValue`, a read per kind

*2026-12-05.*

`Proto.Value` holds the one JSON reader of the three types, and
`Proto.Json.Decode`'s `value`, `struct`, `listValue` and their `nested`
forms call it; the table of 101 decoders by depth, built at program
start, is gone. The reader reads an array or object in one elm/json run
that takes each scalar member as its value and each other member as raw
JSON, and reads only those again, a level down; a scalar member costs
no second run, and a nested level costs one run where a failed scalar
probe and a run cost two. `Proto.Value` exposes a read per kind:
`fromJson`, `structFromJson` and `listFromJson`, each with a `…ToDepth`
form taking how many levels may nest. The central decoders call those
forms with the levels left below their depth, so a `Struct` read starts
at the object and a `ListValue` read at the array, and turn `Nothing`
into the failures they gave before (`Expecting an OBJECT`, `Expecting a
LIST`, the depth text), at every depth an `Int` can ask for: 744 cases
of the three decoders at depths −2 to 150, 100,000-level input among
them, read and fail as they did. The public forms clamp above 100 and
refuse below 0, so below depth 0 the decoders take a `Struct` or
`ListValue` apart themselves.

Four other arrangements were measured against the table (node 24, one
build per process, an A/A control first; noise bound 3 to 5 %; bytes
are against the table, beside this arrangement's):

- Two copies of the reader, one in each module: as fast, but two
  copies to keep in step, and the largest where both reads are linked,
  +933 B minified against +57.
- One generic reader in an internal module, built from the
  constructors: as fast on content, but every program that reads one
  way pays for the generic form (+455 / +54 B minified / gzip for a
  `Value` field read through generated code, against +358 / +30), and
  with thin public callers over it a refusal or a scalar cost 7 to
  10 ns more (1.12 to 1.22 of the direct reader).
- One depth-limited read, `fromJsonToDepth` alone, through which the
  decoders read a `Struct` or `ListValue` as a `Value` and unwrap it: a
  `Struct` then pays two failed probes before the object, 1.29 of the
  table for five members, 5 to 6 times for one refused as an array, and
  4 to 6 % on a generated message holding one.
- `Proto.Struct` and `Proto.ListValue` modules with aliases and their
  own reads: the same compiled reader and speed, but two more modules,
  137 more lines and two public names for each read.

This arrangement against the table, measured again on the change itself
(median of 18 timings per build, shapes outside the noise timed again
alone; below 1 is faster): `Proto.Json.Decode.value` 0.54 to 0.87 on every
shape with content, a 101-level refusal 0.55; `struct` 0.76 to 0.98, a
five-member one 0.94 and one refused as an array 0.86; `listValue` of
nested or object elements 0.81 to 0.89; a generated message holding a
five-member `Struct` 0.96. `fromJson` is 0.65 to 1.00 of the recursion
it replaces (0.67 on a 101-level refusal, 0.65 on 300 numbers), the
same within the noise on single-member nesting. A flat `ListValue`
read member by member is slower, 300 numbers 1.21 and five scalars
1.16, since each element goes through the member decoder into a
wrapper and a loop unwraps it; so a `ListValue` read first tries the
array as scalars alone, which brings both to 1.01 and 0.99 of the
table. That run fails at an element for an array holding a container,
which is then read member by member (300 small objects 0.82, 49 nested
arrays 0.87), and at the top for JSON that is not an array, which is
then refused (an object given as a `ListValue` 1.01 of the table, 1.08
of the read without the first run). Only the array entry tries it: on
the object entry the spike measured +6 % on a five-member `Struct` and
+15 ns on a refusal, and at every level, 1.45 to 1.67 on nested
shapes. The first run costs 82 / 42 B minified / gzip where the
`ListValue` read is linked (the notes example), nothing elsewhere.
Program start no longer builds the table (about 0.6 ms in the spike's
measurement). In bytes, a program reading a `Value` field grows by 392
/ 64 B minified / gzip, one that also calls `fromJson` shrinks by 185 /
121, the notes example grows by 1,114 / 191; a program that reads none
of these types (the JSON-only client, Eliza) links the same
definitions as before. Where: design §3.5; docs/migrating.md.

### `Struct` and `ListValue` named in `Proto.Value`

*2026-12-07.*

`Proto.Value` names the two container types, `type alias Struct = Dict
String Value` and `type alias ListValue = List Value`, on a par with
`Proto.FieldMask.FieldMask` (A field mask stays its paths). Generated
records, oneof constructors and calls say `Proto.Value.Struct` and
`Proto.Value.ListValue` (`extra : Maybe Proto.Value.Struct`), and so do
the runtime's signatures for the two types: `Proto.Value`'s
`structFromJson` and `listFromJson` and their `…ToDepth` forms,
`Proto.WellKnown.struct` and `listValue`, and the `struct` and
`listValue` codecs (and their `nested` forms) of `Proto.Binary`,
`Proto.Json.Encode` and `Proto.Json.Decode`. They were spelled out,
`Dict String Proto.Value.Value` and `List Proto.Value.Value`, which says
the shape and not the protobuf type. An alias is transparent, so code
that writes the spelled-out types still compiles and the compiled
output is the same; a generated module that named `Dict` only for a
`Struct` no longer imports it. The union's constructors stay spelled
out, `ValueStruct (Dict String Value)` and `ValueList (List Value)`, so
that the type's definition shows what a `Struct` and a `ListValue` are.
Modules of their own, `Proto.Struct` and `Proto.ListValue`, were
measured on 2026-12-05 and not taken (One reader for `Value`, `Struct`
and `ListValue`, a read per kind); the aliases need none. Where: design
§3.5; docs/generator.md.

### One walk for `Proto.Value.toJson`

*2026-12-07.*

`Proto.Value.toJson` checks and builds in one walk: each part gives its
JSON or `Nothing`, a list's elements are built by a loop that stops at
the first element with none, and a struct's members by a `Dict.foldr`
whose result turns to `Nothing` at the first member with none and builds
nothing more. It was two walks, `isValid` and then the build (A kind not
set, a checked `toJson`, a recursive `fromJson`). Its answers are the
same: the same `Maybe`, the same JSON and the same refusal reasons from
the codec, compared with the two walks on 4,242 generated values (749
of them invalid, among them each invalid kind at every leaf of six
templates) and on 300,000-member structs and lists, which still return.
`isValid` stays as it was. The list loop writes a number itself rather
than through `toJson`, which would wrap it in a `Just` for the loop to
unwrap; without that, 300 numbers took 1.05 of the two walks' time.

Measured in node (one build per process, an A/A control first, noise
bound 4 %; below 1 is faster): `toJson` 0.54 to 0.62 on structs (five
members, 300 scalars, 300 small objects, 49 levels), 0.90 on 300
numbers, the same on a lone scalar; the codec write of the same structs
0.46 to 0.60, and a generated message holding a `Struct` 0.58 (300
members) and 0.78 (five). A refusal costs what is built before it.
The fold visits keys from the last, so a struct whose first member in
key order is invalid builds the other 299 first: 2.0 to 2.2 of the two
walks' time (1.6 to 1.8 µs more), 1.44 through the codec (2.2 µs
more). Invalid last, or 49 levels down, it is 0.6 to 1.0. A deep value
takes less stack than before: more than 2,000 levels fit node's default
stack, against fewer than 1,000. In bytes, the notes example grows by
160 / 66 minified / gzip, a program converting a `Value` field changes
by +1 to −28 B gzip, and the JSON-only client and Eliza are the same
byte for byte.

Measured and not taken:

- The members by a loop over `Dict.toList` and a reverse: 0.59 to 0.77
  on structs, 1.05 on 300 numbers, and 1.9 and 2.9 on a struct invalid
  first and last.
- `Dict.foldl` and a reverse, which moves the refusal's cost from the
  first key to the last (3.1 on a struct invalid last) and gains less
  on nesting (0.66 and 0.71 on 49 levels and 300 small objects, against
  0.54 and 0.62).
- Every scalar kind written inline: in the list loop alone no faster
  than the number alone; in both loops a few hundredths faster on
  scalar members (0.55 to 0.60); 113 and 161 B gzip more in the notes
  example.
- The list's elements passed through `identity` rather than a lambda of
  their own: 1.10 on 300 numbers.

Where: design §3.5.

### Unrecognised enum values: an option, never the default

*2026-10-21.*

An enum constructor holding a number the client does not know,
`<Enum>Unrecognized Int`, will come as an option, and later as a
per-enum proto option too; it will never be the default. As the
default it would add a branch to every `case` on every enum, and adding
it after 1.0 would break every such `case`; behind an option the
default output stays as it is. Today an unknown number reads as the
zero value, and an unknown name fails or, under `enum_unknown=zero`,
reads as the zero value. Where: design §3.3; the roadmap. *2026-12-08:*
an unknown value is now dropped rather than read as the zero value
(Unknown enum values are dropped). *2026-12-09:* an unknown name is
dropped by default too, and fails under `json_unknown=reject` (One
switch for unknown JSON names: `json_unknown`). *2026-12-09:* the
option came as `enum_unknown=keep`, the number held in an opaque payload
(Unknown enum numbers kept by option, in an opaque payload).
*2026-12-11:* `enum_unknown` is now `unknown_enums`, and `json_unknown` is
`unknown_json_fields`
(Options about unknown data start with `unknown_`).

### Descriptors in a module per type

*2026-10-19.*

What the proto says about a message or enum, its descriptor and one
value per field, lives in a module of the type's own beside the
package's (`Notes.V1.Note` beside `Notes.V1`), and the package module
holds what a program sends and receives. Before, each descriptor was a
value of the package module (`descriptorNote`) with its fields written
inline. Why: a field's descriptor becomes a value a program can name
(`Notes.V1.Note.title`), which routes and UI code build on. The cost is
a module per type, measured: programs pay only for what they reach.
Nesting the modules (`Notes.V1.Outer.Inner`) was rejected, since a
parent referring to its nested type would be an import cycle.

Measured (Elm 0.19.2): the notes example's generated Elm went from 5
modules of 2,652 lines (92,896 bytes) to 39 modules of 4,099 lines
(128,572 bytes), and the Connect conformance suite's from 119,376 to
184,997 bytes. Most of the growth is per module (its header, imports
and `elmConnectVersion_`, about fifteen lines) and per value (a
two-line doc comment, and a field's own annotation and name). On a
synthetic package of 100 to 500 messages of eight fields, a cold `elm
make --optimize` takes the same time within run-to-run noise (the
superlinear growth is in the package module's types and codecs, which
do not move), peak memory is 1–12 % higher, and the optimized program,
with everything reachable through the registry, is 21–29 % larger
unminified, each field descriptor being a top-level value of its own.
Dead-code elimination works per top-level value, so a real program pays
for what it reaches: the notes example's optimized bundle went from 268
to 274 KB; a program reaching every call and the registry, minified and
gzipped, from 22.2 to 22.5 KB; a program that only encodes and decodes
is byte-identical; `elmConnectVersion_` is dropped from every bundle.
Where: design §3.1, §3.9.

### Doc comments in elm-format's form

*2026-10-20.*

Generated documentation carries each element's proto comment, and
elm-format re-renders a doc comment's Markdown. Generated code is held
to elm-format's form (`elm-format --validate` on the whole corpus), so
the generator ports the Markdown parser and printer elm-format 0.8.8
vendors and repeats them until the text stops changing, keeping text
elm-format would lose in a form it leaves alone. The alternatives were
to give up that guarantee for doc comments, so that formatting a
generated tree would rewrite it and `elm-connect check` would report
drift, or to run elm-format while generating, which the one-binary
install does not allow. Where: design §3.1.

### Package import cycles refused

*2026-10-10.*

Proto allows cycles between packages, and Elm forbids import cycles, so
a package-level cycle is `generate::import_cycle`, naming the files
involved. The alternative was to fold the strongly-connected packages
into one module; rejected for 1.0 because it changes module names
based on a property users cannot see in their protos. Where: design
§3.1, §3.8.

### Codecs named `encodeX` and `decodeX`

*2026-10-19.*

A package module's codecs for a type are `encodeNote` and
`decodeNote`, so a type's two codecs sit together in a search and the
ENCODERS and DECODERS sections each read as one prefix. elm/json's
spelling, `noteDecoder`, was considered and not taken. Where: design
§3.1.

### Packages generated whole

*2026-10-15.*

A requested package is generated from every compiled file that
declares it, so its module is the same whichever of its files were
asked for. Before, a package was built from its requested files alone,
and a field whose type was declared in an unrequested file of the same
package was silently dropped. Where: design §3.1.

### Defaults rather than getters

*2026-10-11.*

Every message has `defaultFoo`, every field at its proto3 default, so
callers write `{ defaultFoo | title = "x" }` and
`Maybe.withDefault defaultFoo.stars msg.stars`. Generated getters
(`getStars : Note -> Int`, unwrapping a `Maybe` to its proto default)
were the alternative; rejected, since the defaults give the same
without a function per field. Where: design §3.2.

### `map<bool, V>` as an association list

*2026-10-11.*

A map with `bool` keys is `List ( Bool, V )`, since `Bool` is not
`comparable`. A `bool` key was first a diagnostic, and `Dict String V`
keyed by `"true"`/`"false"` was considered; both hid the proto type.
Where: design §3.2.

### Decoders as strict as protojson

*2026-10-14; 2026-10-19.*

The decoders refuse what protobuf-go's protojson refuses, each fixed
from a laxer first build. A negative `uint64` decoded until 2026-10-14.
Until 2026-10-19: a 32-bit integer in a string went through
`String.toFloat`, which took `"+5"`, `"1.e3"` and `".5e1"`; a 64-bit
value of up to 20 digits passed, `"99999999999999999999"` included;
32-bit map keys were checked only against the span of the signed and
unsigned types together, and 64-bit keys not at all; an empty
message's decoder accepted any JSON; and `Proto.Duration`'s builders
made any span, which `toString` wrote and `fromString` refused. Where:
design §3.2, §3.4, §3.5. *2026-12-09:* an unknown enum name is dropped
by default and refused only under `json_unknown=reject`, which refuses
unknown keys too (One switch for unknown JSON names: `json_unknown`).
*2026-12-11:* `json_unknown` is now `unknown_json_fields`
(Options about unknown data start with `unknown_`).

### A 64-bit JSON number read at its exact value

*2026-11-20.*

A 64-bit integer written as a JSON number reads as the exact decimal
value of the double JavaScript's JSON parser made of it, as a runtime
with big integers (protobuf-es with `BigInt`) reads the same input, and
is then range-checked. Until then the decoder printed the number with
`String.fromInt`, JavaScript's shortest form, which past 2^53 can end in
zeros the value does not have: `9223372036854774784` read as
`"9223372036854775000"`, and `-9223372036854775808` as
`"-9223372036854776000"`, out of range. The printing, not the parser,
lost those digits, so the six protobuf conformance cases filed as a
design choice were a defect. What cannot be known stays so: a number no
double holds is rounded by the parser before any decoder runs, and is
read as the rounded value. Reading the response text instead of the
parsed value was not considered: the decoders see only the parsed
value. Where: design §3.4.

### Encoders leave defaults out

*2026-10-15.*

A message's encoder leaves out every field at its default, as
protobuf-go's `protojson`, and so connect-go, writes unless
`EmitUnpopulated` is set. Until then the encoders wrote every field,
defaults included and `Nothing` as `null`; proto3 JSON allows both, and
request bodies now hold only what the message holds. Where: design
§3.4.

### Accept on read what the wire admits, refuse on a JSON write

*2026-11-24. Since 2026-11-25 a `Duration` read from binary that is
not valid is refused (Well-known types: validity by source); since
2026-11-26 a `Timestamp` too. The encoder's type, named from a module
of its own, `Proto.Json.Encoder`, at first, is defined in `Proto.Json`
since 2026-11-27 (`Proto.Json` below `Proto.Any`), and in
`Proto.Json.Encode` since 2026-11-28, where `writeObject` and the
`write` helpers are `checkedObject` and the checked encoders (`Proto.Json`
split by direction).*

A read accepts whatever the wire admits; a JSON write refuses a value
proto3 JSON has no form for, as protobuf's own JSON writers do: a
`Timestamp` outside years 1 to 9999, a non-finite number in a `Value`,
`Struct` or `ListValue`, a `FieldMask` path that does not survive
lowerCamelCase. The encoders were total functions to `Value` and wrote
such a value wrongly and silently (a NaN as `null`). The binary codec
has a form for every value and writes them all.

The refusal is in the encoder's type: one opaque `Proto.Json.Encoder x`
per message, `encodeNote : Note -> Proto.Json.Encoder x`, where `x` is
what the write can refuse with: free for a message that holds nothing
refusable, `Proto.Error.Error` for one that holds an `Any`, a
`Timestamp`, `Duration`, `FieldMask`, `Struct`, `ListValue` or `Value`,
at any depth. `Proto.Json.encode` and `encodeWith` run an `Encoder
Proto.Error.Error` and give a `Result`; `encodeTotal : Encoder Never ->
Value` runs one that cannot refuse, with no `Result`, and the compiler
rejects it for one that can. A refusal is `Proto.Error.BadValue {
typeName, path, message }`, the path gathered only when a write fails and
the message a fixed text per check that says what is wrong without
quoting the value, so `Rpc.Error.badValue` can carry it where a path,
which can hold a map's keys, would leak the request's data. Why one
opaque encoder and not encoders giving a `Result`:

- New checks stay non-breaking. A check added later (a `Duration` that
  is not valid, added 2026-11-25) changes no
  signature where the type already says the write can refuse, and a
  message that gains a refusable field breaks only its `encodeTotal`
  call sites, where the new failure has to be handled.
- Correct by default: the common call, `encode`, checks, and the
  unchecked writers are gone from the public surface. `Proto.Value.toJson`,
  which skipped the check, checks too since 2026-11-29 and gives
  `Nothing` for a value with no JSON.
- The registry stays hidden: an `Any` needs one, but a message's encoder
  takes none; `encodeWith` gives it at the top, so a message that gains
  an `Any` does not change how its encoder is called.

Encoders giving a `Result` everywhere were rejected: every plain
message pays a tag per field and every caller a `case`, and a new
check is a new `Result` in a signature. So was a plain twin beside
every encoder (`jsonNote : Note -> Value` next to `encodeNote`), which
doubles the public names and makes a message lose its twin when it gains
a refusable field. A message that can refuse writes its fields in
declaration order as runs of plain and checked fields, so it writes the
text the plain encoder wrote.

Over a call the same check runs once, before any route is built, on
every call over JSON: a request with no JSON is not sent
(`Rpc.Error.badValue`, `InvalidArgument`; `Rpc.Error.badAny` for an
`Any`). Over binary the call is sent.

The costs, measured for this change against the commit before it (paired
builds, five layout variants each, four node windows, node 24.21.0, Elm
0.19.3; A/A noise 2 to 3 % at most):

- A message that cannot refuse pays one wrap at the top and one unwrap
  per nested message: a flat message of 8 scalars writes 10 to 11 %
  slower (about 30 ns of 0.29 µs; the compiled difference is the
  `Ready` allocation and the three-way `case` that unwraps it), three
  nested levels 2 to 3 %, 300 flat messages in a list between 2 and
  12 % (the base's own figure moved 9 % between task slots).
- A message holding a value that can refuse: a valid `Timestamp` 3 %
  faster alone and 5 % slower 300 in a list; a `Struct` 13 to 22 %
  slower (the finiteness walk); the note, which reaches an `Any`, 6 to
  8 % faster.
- Refusing is cheaper than writing: a flat message with one bad
  `Timestamp` is refused in 62 % of the time the base took to write it
  unchecked; the same bad `Timestamp` in the 300th of 300 messages costs
  what writing the 300 does (within 1 %).
- Preparing a call over a route without a body (a `GET`) encodes the
  request it did not encode before: 0.1 µs (+21 %) for a one-field
  request, 0.2 µs (+10 %) for four query fields. A Connect `POST` was
  already encoding: it prepares 15 % faster.
- In Chromium 148 (two windows of the same builds) the signs are the
  same but for the flat message, within 1 % there, and a recursive tree
  costs 12 to 13 % where node shows 7; Firefox and WebKit, whose timers
  are coarse outside an isolated page, agree within their noise.
- Bundles (`elm make --optimize`, terser, `gzip -9`): a program that
  writes no JSON is unchanged (the same definitions, gzip +2 B); one
  writing a message that cannot refuse grows by 183 B; a JSON-only client
  by 200 B, the encoder's runner and the request check's error paths,
  which every program sending over JSON links; the notes example by
  1.2 KB (the run writer).

A plain twin for messages on a cycle alone (`encodePlainNode`, which the
message's own recursion calls, so the wrap happens once at the top) was
built and measured, and left out: a 601-node tree of a recursive message
that reaches no `Any` writes 7 to 8 % slower with one encoder per
message, and the twin brought it back within 1 %; a 99-deep chain did
not move past the noise either way, and nothing else moved. It buys
back a few per cent on a form that is not performance-sensitive, at the
price of a second exposed encoder for every such message, which it
loses when it gains a refusable field: the twin problem this design
removes.

Depth stays as the nesting rule has it: nothing general is counted on
writes, a value the program built too deep is the program's (it
overflows the stack while written), and only the levels around an
`Any` written through the registry are counted, as a read counts them;
an `Any` written alone counts from the top, as a read of one does.
Until 2026-11-25 `Proto.Duration.fromParts` clamped, so a `Duration` was
never refused, though it was typed as refusable; it is refused now
when it is not valid, with no signature changed, and the two
out-of-range `Duration` conformance cases pass. Where: design §3.2,
§3.4, §3.5, §4, §5.5.

### Well-known types: validity by source

*2026-11-25; `Timestamp` joined on 2026-11-26 (below).*

The well-known types with an invariant are opaque runtime types whose
validity depends on where a value comes from and where it goes. Every
value the application builds is valid: the builders from Elm values
(`Proto.Duration.fromSeconds`, `fromMillis`) clamp to protobuf's range,
the exact builder (`fromSecondsAndNanos`) and the parser (`fromString`)
give a `Maybe`. A proto3 JSON read is as strict as protojson, as
before. A protobuf binary read keeps the fields as the wire carries
them, neither normalised nor clamped. A proto3 JSON write refuses a
value that is not valid (`Proto.Error.BadValue`), and a binary write
writes any value as held. The type is defined in an internal module
(`Proto.Internal.Duration`) whose constructor the binary reader uses,
and the public module aliases it, as `Proto.Any` does, so no public
function gives an invalid value. The settled design is design §3.5,
"Representation and validity"; `Duration` was its first type, and
`Timestamp` its second.

- **Where normalising happens.** In the application's builders, in
  arithmetic (none yet), in the lossy views (`toSeconds`, `toMillis`:
  normalise, clamp, convert), and in one explicit function,
  `normalize`, which carries the nanoseconds and fixes the sign but
  does not clamp, so a value past the range stays invalid and `isValid`
  says so. Nowhere else: not in a read.
- **Why the binary read keeps.** No peer normalises or clamps a binary
  `Duration`: to protobuf's own runtimes it is an ordinary message,
  whose two fields a binary read keeps as it finds them, and their JSON
  writers refuse what is not valid.
  Normalising or clamping on read would change a value the application
  only passes through, and clamped, the two out-of-range conformance
  cases wrote the limit where protobuf refuses. Kept, a value read and
  written back is the same bytes.
- **Seconds past the `Int` limit.** The seconds are an `int64`, and an
  Elm `Int` holds one exactly only within ±(2^53 − 1). A read of
  seconds past that used to fail (`IntOutOfRange`), so one field no
  peer meant, over 28,000 times protobuf's limit, failed the whole
  message. The internal record has a third field, `wideHigh`: 0 for
  every seconds an `Int` holds, and for seconds past that the upper 32
  bits the reader read, with `seconds` the lower 32. The reader keeps
  the two halves it already has, the write gives the same bytes, and
  `==` stays exact, since `wideHigh` is 0 exactly when an `Int` holds
  the seconds. One constructor still, so the compiled value stays the
  bare record, and only the internal module knows the encoding: the
  codec passes the pair it reads through `fromWireSeconds` and
  `wireSeconds`. Such a duration is never valid: the JSON write refuses
  it
  for its range, `toString` is `Nothing`, and the lossy views clamp it
  by its sign. `toSecondsAndNanos` gives the nearest `Int`, the one
  lossy reading. `normalize` gives it back as it is, and so too a
  duration whose seconds the carry would take past the limit: carrying
  exactly would need 64-bit arithmetic for a value that stays far from
  valid.
- **Why the JSON write refuses.** proto3 JSON has no form for a
  duration out of range, and protojson refuses one with nanoseconds out
  of form; writing the normal form instead would send a value the peer
  did not write, and the refusing encoder was built so that this check
  could arrive without changing a signature (Accept on read what the
  wire admits, refuse on a JSON write).
- **Why `toString` is a `Maybe`.** A value read from binary may have no
  text, and `toString` says so rather than print a text a JSON read
  refuses or a normal form the value is not; it is less handy for
  display, but honest. It is the one printer: the JSON encoder writes
  its `Just` and refuses on `Nothing`, and a generated route prints a
  path or query value with it, as application code would, and gives a
  value that is not valid what it gives an unset one; a request over
  JSON holding such a value is refused before its route is built.
- **`==` among read values.** Two durations read from binary that are
  the same span written differently are not `==`; `normalize` makes
  them `==`. Every value built or read from JSON is valid and normal,
  so `==` is exact among those.
- **Names.** `fromMilliseconds` and `toMilliseconds` became `fromMillis`
  and `toMillis`, as elm/time's `millisToPosix` and `posixToMillis`
  spell it; `fromParts` and `toParts` became `fromSecondsAndNanos` and
  `toSecondsAndNanos`, which say what the parts are. No plain readers
  `seconds` and `nanos`: `toSecondsAndNanos` gives the fields as held.
- **A vessel for the wire: no order, key, sign or arithmetic.** An
  order, a `comparable` key, a sign test and arithmetic must each say
  what a value that is not valid means: whether two writings of one
  span are equal or ordered, whether a result past the range clamps.
  Those are choices for an application's domain, and this type settles
  only how to hold what the wire carries, build a valid value and view
  one. An application orders or keys durations by the fields
  `toSecondsAndNanos` gives, after `normalize` if it wants two writings
  of one span to meet, or by a lossy view.
- **Qualified runtime names.** Generated code writes every runtime type
  qualified (`Proto.Duration.Duration`, as `Proto.Any.Any` and
  `Proto.Value.Value` already were) and imports no runtime module
  exposing a name. Before, it imported `Proto.Duration exposing
  (Duration)`, so a message named `Duration` in a module that held one
  was refused as `naming::reserved_name`; now no runtime type reserves a
  name in a generated module. The check stays for elm/core's names
  (`String`, `Maybe`, `Dict` beside a map field), which Elm code
  conventionally writes bare.
- **No generator option** for these types in 0.2.

What a program pays (`elm make --optimize`, terser, `gzip -9 -n`): one
that uses no `Duration` links the same definitions as before, at the
same minified size and within 4 bytes gzipped (a program that writes no
JSON, one writing a message that cannot refuse, a JSON-only client);
the notes example, which reads and writes durations, grows by 609 bytes
minified and 169 gzipped: the binary read that holds seconds past the
`Int` limit, and the JSON write's validity check with its three
reasons. Where: design §3.5, §3.7, §4, §5.5.

*2026-11-26:* `Timestamp` follows the same rules, as
`Proto.Timestamp.Timestamp` (`Proto.Internal.Timestamp` holds the
constructor), replacing `Time.Posix` (`Timestamp` as `Time.Posix`,
below):

- **Exact.** It holds seconds and nanoseconds, so a fraction of six or
  nine digits survives a read and a write, and the fourteen
  sub-millisecond cases of the protobuf conformance suite pass.
  `fromPosix` is exact (a `Time.Posix` is whole milliseconds) and
  clamps outside years 1 to 9999 to `0001-01-01T00:00:00Z` or
  `9999-12-31T23:59:59Z`, the limit's second with no nanoseconds, as
  `Duration`'s builders clamp; `toPosix` normalises, clamps and
  truncates toward the past, as before, so an instant never moves into
  the next millisecond.
- **Valid** means years 1 to 9999 and nanoseconds 0 to 999,999,999,
  also before 1970, so normalising carries the nanoseconds forward from
  the second rather than giving them the seconds' sign. The JSON write
  refuses `the time is outside years 1 to 9999` before `the nanoseconds
  are outside 0 to 999,999,999`, the order protojson checks them in.
- **`toString` is a `Maybe`**, as for `Duration`. The text, of 0, 3, 6
  or 9 fractional digits, does not sort chronologically (`…:45Z` sorts
  after `…:45.5Z`), so an application sorts and keys by the fields
  `toSecondsAndNanos` gives (a `Time.Posix` was not `comparable`
  either).
- **Seconds past the `Int` limit are held**, as `Duration` holds them:
  the internal record's `wideHigh` field, 0 for every seconds an `Int`
  holds, and otherwise the upper 32 bits as read. Such a timestamp is
  never valid, `toPosix` clamps it by its sign, and `normalize` gives
  it back as it is.
- **A vessel for the wire: no order, key or arithmetic**, as for
  `Duration`. An order, a key, `add` and `since` must each say what a
  timestamp that is not valid means, and whether a result outside the
  range clamps; those are an application's choices. `now` is `Time.now`
  through `fromPosix`.
- **No `timestamp=posix` option** in 0.2: an application converts at
  the edges with `toPosix` and `fromPosix`. It can be added later
  without changing the default.

What a program pays (`elm make --optimize`, terser, `gzip -9 -n`): one
that uses no `Timestamp` links the same definitions as before, within 4
bytes minified and 13 gzipped (a program that writes no JSON, one
writing a message that cannot refuse, a JSON-only client); the notes
example, which reads and writes timestamps, grows by 316 bytes minified
and shrinks by 12 gzipped, the nanosecond printer, the validity check
and the seconds held past the `Int` limit in place of the millisecond
printer. Timings were taken on an earlier form of the type, before its
seconds past the `Int` limit were held: paired builds against the
`Duration` landing (node and Chromium, A/A within 2.5 %) showed no
change in reading a note holding two timestamps, as JSON or binary,
singly or 100 at a time, nor in writing one as binary; writing one as
JSON, now with nine fractional digits where it wrote three, was within
2 % in node and 2 to 3 % slower in Chromium. Where: design §3.5, §4,
§5.5.

### A field mask stays its paths

*2026-11-29.*

A `google.protobuf.FieldMask` stays a plain `List String` of proto
field names, with no opaque type, validity test or checked builder.
`Proto.FieldMask` names it, `type alias FieldMask = List String`, so
that generated records and the runtime's signatures say what they hold
(`updateMask : Maybe Proto.FieldMask.FieldMask`), and holds its two
conversions, `toString : FieldMask -> Maybe String` and `fromString :
String -> Maybe FieldMask`; the proto3 JSON write and read go through
them. The rule is that the text
reads back as the same mask: a path written must not be empty or hold a
comma, and its lowerCamelCase form must read back as the path; a text
read must hold no `_` and no empty path. Before, the write checked only
the lowerCamelCase round trip and the read only the `_`, so `[ "a,b" ]`
was written as text that read back as two paths, `[ "" ]` as the empty
mask, and `"a,,b"` read as three paths.

Considered: protojson's rule in protobuf-go, which also requires each
path to be field names joined by dots (an ASCII letter or `_`, then
letters, digits or `_`). It refuses `*`, which AIP-134 requires an
update mask to support for full replacement and AIP-157 names for a
read mask, and the forms AIP-161 lets a service add: a wildcard inside
a path (`authors.*.given_name`) and a map key (`reviews.42`, a quoted
key). Those are conventions between an API and its callers, not part
of the type, and a client that refused them could not call a service
that takes them: protobuf-es writes them, and grpc-gateway passes a
mask in a query through unchecked. So the write refuses only what the
text cannot carry back, and a server that takes less says so itself.

Considered: an opaque `FieldMask` like `Duration` and `Timestamp`. It
was not taken:

- **Two kinds of unwritable mask, one of them a real value.** A path
  that is empty or holds a comma (`""`, `"a,b"`) cannot be told from
  other paths in the text. A path such as `address_line_1` names a real field, which
  APIs have, and protobuf binary carries it; only proto3 JSON cannot,
  since `addressLine1` reads back as `address_line1`. A `Timestamp`
  outside years 1 to 9999 is invalid on every wire, so a type can hold
  that property; whether a mask can be written depends on the value and
  the encoding together, which a type of the value alone cannot say.
- **No total builder.** `Duration` and `Timestamp` have builders that
  clamp to the nearest valid value. A string has no nearest valid path,
  so a checked constructor would give a `Maybe` at every literal path
  an application writes.
- **A type could not promise it anyway.** A mask read from protobuf
  binary is held as read, as every binary read holds its value, so a
  `FieldMask` type would hold masks with no JSON form all the same.
- **So `toString` answers the one question.** What an application
  needs to know is whether a mask can go out as JSON, and `toString`
  says so: `Just` the text, or `Nothing`. The JSON write is a `case` on
  it and refuses with a reason that tells the two kinds apart (`a path
  is empty or holds a comma`, `a path's JSON form does not read back as
  the same path`); a generated route prints a mask with it, as
  it prints a `Timestamp` or a `Duration`, and `Proto.Route.fieldMaskText`
  is gone.
- **Masks are combined as text.** `normalize`, `union` and `intersect`
  work on the paths alone, as protobuf-go's `fieldmaskpb` does, with no
  descriptor: a path covers itself and the paths under it, name by
  name. So `*` is a name like any other (`"authors.*"` does not cover
  `"authors.smith"`), which is right for an operation that does not
  know the message, and a quoted map key holding a dot is split at the
  dot, which changes a result only beside a path that ends inside the
  key. The paths kept are protobuf-go's (1.36.12, compared on 3,000
  random pairs of masks); their order is not always. Both sort name by
  name, this by `compare` on the names and protobuf-go by bytes with
  the characters below `.` last, so it puts `*` after the letters
  (`[ "title", "*" ]`) where this puts it before. A normal form is
  compared with another of the same library, so the simpler order
  stands. Checking a mask against a message's fields, and building one
  from them, need the message's descriptor and are not here.

What a program pays (`elm make --optimize`, terser, `gzip -9 -n`): one
that uses no `FieldMask` (a JSON-only client, the Eliza example) is the
same size, byte for byte, with the same definitions; the notes example,
which writes a mask in a query, grows by 201 bytes minified and 64
gzipped, the check and the reason that tells the two kinds apart. Where: design §3.5, §4.

### Decoder steps

*2026-10-10.*

A message's decoder reads each field with one step, which names the
field once, or twice (`fieldEither`, inside `message` now
`messageFieldEither`) when its JSON and proto names differ, and takes the value an absent field reads as. A list of names
(`field [ "title" ]`) was the alternative; it puts brackets on every
line to serve the minority case. Separate `optional` and `list` steps
would read a little shorter but double the step functions (each needs
a two-name form too) and hide the zero value the reader otherwise sees.
Where: design §3.4.

*2026-12-13:* the steps read a key as given; a field named like an
inherited property takes the step's `Own` form (Field names every
object inherits).

### Field names every object inherits

*2026-12-13.*

`Json.Decode.field` finds a key with JavaScript's `in`, which also finds
the twelve properties every object inherits from `Object.prototype`
(`constructor`, `toString`, `__proto__`, …). Every field step used to
test its names against them on every read and look such a name up among
the object's own keys, and every message object was written through a
test for a `__proto__` key. The generator knows each field's names, so
it now decides. The plain steps (`field`, `fieldEither`, `nullField`,
`nullFieldEither`, the four `member` forms) read a key as given, and
`object` and `checkedObject` set each key as given; a field either of
whose names is inherited calls the `Own` form of its step (`fieldOwn`
and its siblings), which looks the key up among the object's own keys,
and a message with a `__proto__` key (possible only through
`json_name`) is written with `objectWithProto` or
`checkedObjectWithProto`. A program whose messages have no such name
carries none of the test: the minimal generated client is 254 to 279 B
smaller gzipped, the notes example 200, Eliza 302 (Elm 0.19.3, terser,
gzip -9). A program with such a field links both forms, about 20 B more.
The plain object writer keeps main's single tail-recursive pass, only
without the key test: a `List.filterMap` version was shorter to write
and made writes of ordinary messages 21 to 44 % slower.

The plain names keep the ordinary case, as they do everywhere else in
the module, and hand-written code that calls them with one of the twelve
names reads the inherited property: that trap is written at each plain
step's doc and in the module's section for the `Own` forms, and writing
codecs by hand is at the author's own risk. The road not taken kept the
plain names safe and gave the lean forms a `Direct` suffix: no
behaviour changed for anyone, but every generated field would have
carried the suffix to serve the rare case, and the ordinary name would
have been the unusual one. A step taking a flag, or a list of names,
would put an argument on every generated line (Decoder steps). Map and
`Struct` keys are data, not field names: they keep the safe paths. The
runtime's list of names and the generator's are held together by a
test (`the_inherited_names_are_the_runtimes`). Where: design §3.4.

### Enum aliases as one constructor

*2026-10-11.*

Values of an `allow_alias` enum that share a number are one
constructor, named for the first declared, and the decoder accepts
every alias. A constructor per name was the first build; it made
`HIGH` and `URGENT` distinct in Elm when they are one value on the
wire and in every other protobuf runtime, and a number could decode to
only one of them. Where: design §3.3.

### `enum_unknown=zero`

*2026-10-14.*

The option reads an unknown enum name as the zero value, as an unknown
number already reads; `fail` stays the default. It came before the
`<Enum>Unrecognized Int` option because it needs no change to the
generated types. Where: design §3.3. *2026-12-08:* replaced by
`enum_unknown=drop` (Unknown enum values are dropped). *2026-12-09:*
`enum_unknown` is removed; an unknown name is dropped by default (One
switch for unknown JSON names: `json_unknown`).
*2026-12-11:* `enum_unknown` is now `unknown_enums`, and `json_unknown` is
`unknown_json_fields`
(Options about unknown data start with `unknown_`).

### Unknown enum values are dropped

*2026-12-08. Replaces `enum_unknown=zero`.*

An enum value the client does not know is read as if the field, list
element, map entry or oneof member holding it had not been sent: a
field without presence reads it as the zero value, as before; an
`optional` field reads as `Nothing`; a list skips the element and a map
the entry; a oneof member does not set the oneof (from binary the
member read before it stays, and in JSON it neither sets the oneof nor
counts as a second member). An enum decoded on its own still reads as
the zero value, having nothing to drop it from. It holds for an unknown
number, from binary or JSON, under either option value, and for an
unknown name under the option, now `enum_unknown=fail|drop`; `zero` is
gone, an invalid value like any other.

- **Drop, not zero.** protobuf-go 1.36.12 and protobuf-es 2.17.0, told
  to ignore unknown input (which connect-go and connect-es do by
  default), drop an unknown name exactly so: an `optional` field
  absent, the element or entry gone, no oneof member set. Protobuf's
  rule for a closed enum's unknown number is the same, the number set
  aside from the field. And a list or map read under zero gained a
  value nobody sent: `[A, <unknown>, B]` read as `[A, Zero, B]`, a map
  held an entry for a value the server never wrote, an `optional`
  field was `Just Zero`, a oneof was set to a member that was not
  sent. Where the zero value is what a reader sees anyway, a field
  without presence, nothing changes.
- **What it costs.** A program whose enums sit only in fields without
  presence generates and links what it did. An enum that a field of
  the build holds elsewhere gets one more decoder, `decodeMaybeStatus`
  (*2026-12-11:* every enum gets it; see Unknown enum numbers kept by
  option), its rows given to `Proto.Json.Decode.enumMaybe`
  (`enumMaybeRejecting` where an unknown name fails); the binary reads need nothing generated, since a number is
  declared when the value it reads as is written as that number again.
  Measured on the JSON-only client, the notes example and Eliza: the
  same sizes and definitions as before (gzip within a byte, fields
  re-lettered). A program decoding a message with an enum in every
  placement, both codecs: 1,646 B more minified, 429 B gzipped, 16 more
  definitions. Decoding the notes example's `Note` is within noise
  (4 %); 100 packed enums read faster than before (0.79 binary, 0.57
  JSON), a map of 100 the same from binary and 1.04 from JSON.
- **Not done yet.** `fail` stays the default; whether `drop` becomes it,
  and whether `fail` gives way to a strict JSON read, are open.
  *2026-12-09:* both settled: `drop` is the default and `fail` is
  `json_unknown=reject`, which refuses unknown keys too (One switch for
  unknown JSON names: `json_unknown`). A
  number dropped from binary is not kept in the unknown fields under
  `unknown_fields=keep`, so it is not written back, as protobuf keeps a
  closed enum's; it is lost under either `unknown_fields` value, as it
  was. The `<Enum>Unrecognized Int` option keeping the number in the
  value is still the roadmap's. *2026-12-09:* it came as
  `enum_unknown=keep` (Unknown enum numbers kept by option, in an opaque
  payload).

Where: design §3.3, §3.8; the roadmap.
*2026-12-11:* `enum_unknown` is now `unknown_enums`, and `json_unknown` is
`unknown_json_fields`
(Options about unknown data start with `unknown_`).

### One switch for unknown JSON names: `json_unknown`

*2026-12-09. Supersedes, for an unknown enum name, "Unknown enum
values are dropped", "Unrecognised enum values: an option, never the
default" and "Decoders as strict as protojson".*

A value read from proto3 JSON can name three things the client's schema
may lack: an object key, an enum value name and an `Any`'s type URL.
The generator option `json_unknown` (CLI `--json-unknown`) decides the
first two together:

| `json_unknown` | an object key the message has no field for | an enum name the enum does not declare |
|---|---|---|
| `ignore` (default) | skipped | dropped: read as if the field, element, entry or oneof member had not been sent |
| `reject` | the decode fails | the decode fails |

An unknown enum number is dropped under both, never refused. A type URL
stays the registry's to judge at run time (`Proto.Registry.lenient`).
`enum_unknown` is removed: its `fail` is `json_unknown=reject`, its
`drop` the default, and `enum_unknown=…` is an unknown option like any
other.

- **One switch.** protojson's `DiscardUnknown` and protobuf-es's
  `ignoreUnknownFields` are each one switch for both: told to ignore
  unknown input, protobuf-go 1.36.12 and protobuf-es 2.17.0 skip the key
  and drop the name (measured). Two options would allow
  `reject` beside a dropped name, which none of the peers surveyed
  offers, and a one-value `enum_unknown` would say nothing.
- **Lenient by default.** This reverses "strict is the default" for
  enum names: an unknown name failed by default before. connect-go and
  connect-es set their ignore-unknown flag by default under RPC, so a
  Connect client in Go or TypeScript drops the name; the generated
  decoders already skipped unknown keys by default; and a value a newer
  server adds reaches a JSON client as a name, so failing by default
  breaks old clients on exactly the change a schema is allowed to make.
  Numbers were already dropped, and every peer keeps or accepts numbers
  in both of its modes.
- **A generator option, not a run-time check.** Both were built, on
  `main` at `17324479`. The run-time check (a `Proto.Strict.decodeJson`
  over the package's descriptors) costs every program that uses it the
  descriptors of every message in its packages; the option costs
  generated code only for the messages a program decodes. Timed in one
  window against plain decoding (node 24, A/A within 1.3 %): one note
  +11 % under the option against +23 % checked, 300 notes +5 % against
  +14 %. Size, gzipped, on one package of N messages decoding one of
  them: +98 B at N = 20, 100 and 300 under the option, against +3.4,
  +8.2 and +18.0 KB checked; on the notes example +245 B against
  +2,428 B. Under `ignore` the generated code is what it was, and no
  bundle changes. What the check would still buy: a choice per call,
  and `Any` contents of any type the descriptors hold. It can be added
  later beside the option.
- **What stays lenient.** The Connect error body and
  `google.rpc.Status`, which the runtime reads; the runtime's own typed
  values (the well-known types, `Proto.ErrorDetails`), which no
  generation produces; and an `Any` whose packed type was generated
  without `reject`, since the registry's entry for the type reads its
  fields. Under `reject` an `Any` in a well-known type's `"value"` form
  takes no key but `"@type"` and `"value"`, and an error detail of a
  type generated under `reject` that holds an unknown key is an `Err`
  for that detail alone; the error and its other details arrive.
- **The number, kept.** An option holding the unknown number in the
  value, so that it is written back, is planned and will bring a choice
  back to unknown enum values; its name is not chosen. *2026-12-09:*
  `enum_unknown=drop|keep` (Unknown enum numbers kept by option, in an
  opaque payload); `json_unknown` still decides names under both.

Where: design §3.2, §3.3, §3.5, §3.8, §6; generator.md; the roadmap.
*2026-12-11:* `enum_unknown` is now `unknown_enums`, and `json_unknown` is
`unknown_json_fields`
(Options about unknown data start with `unknown_`).

### Unknown enum numbers kept by option, in an opaque payload

*2026-12-09.*

The generator option `enum_unknown` (CLI `--enum-unknown`) returns with
the values `drop` (the default) and `keep`. Under `keep` every generated
enum gains a last constructor, `StatusUnrecognized
(Proto.Enum.Unrecognized Status)`, holding the number of a value the
client does not know:

| | `drop` (default) | `keep` |
|---|---|---|
| an unknown number, from binary or as a JSON integer, in any placement | dropped | held: the field holds it, a list keeps it in place, a map keeps the entry, an `optional` field is `Just` it, a oneof is set to that member |
| an unknown name from JSON | as `json_unknown` says: dropped under `ignore`, fails under `reject` | the same |
| written to binary | — | the number |
| written to JSON | — | a bare JSON integer |
| written into a URL path or query | — | the number in decimal digits |

A JSON integer outside `int32` is no number an enum has, and reads as
under `drop`.

- **An option, never the default.** The reasons of 2026-10-21 hold
  (Unrecognised enum values: an option, never the default): as the
  default every `case` on every enum gains a branch, and adding the
  constructor later would break each of them. And a JSON client meets
  a value a newer server adds as a name, which nothing holds; the
  number helps a binary client, or one that reads a JSON integer and
  writes it back.
- **A constructor in the enum, not a wrapper at the field.** The
  survey's peers with closed sums put it in the enum: Swift's
  `UNRECOGNIZED(Int)`, ScalaPB's `Unrecognized(value)`, proto-lens's
  `Foo'Unrecognized`, protoc-gen-elm's `FooUnrecognized_ Int`. The Rust
  peers wrap the field instead (rust-protobuf's `EnumOrUnknown`,
  buffa's `EnumValue`, prost's open `OpenEnum` proposal), which keeps
  the enum a clean sum wherever it is used apart from a field. A
  wrapper costs every read and write of every field holding the enum,
  in a record, a list, a map and a oneof; the constructor costs only
  the `case` expressions, and the field types stay what they are.
- **Opaque, not an `Int`.** `StatusUnrecognized 1` beside
  `StatusActive` would give a declared number two spellings, which `==`
  tells apart (ScalaPB's #1155); proto-lens hides its payload's
  constructor for that reason, and prost's proposal makes its `Unknown`
  opaque. Only `Proto.Enum.orUnrecognized` makes one, wrapping only a
  number the enum's declared values do not hold, and 0, which proto3
  always declares, is never held; `Proto.Enum.number` reads it. An
  opaque payload can also grow later (a name, the enum's identity)
  without changing a generated type. The limit is honest: Elm cannot
  restrict a function to generated code, so a program that calls
  `orUnrecognized` with a mapping that gives nothing can wrap a
  declared number. It closes the door to accident, not to intent.
- **The phantom parameter.** `Unrecognized Status` is not
  `Unrecognized Priority`, so a payload taken out of one enum's
  constructor cannot be put into another's, where its number might be
  declared.
- **The maker.** Generated code builds each enum's conversion from a
  number as `Proto.Enum.orUnrecognized known StatusUnrecognized`, where
  `known` is a `case` giving `Just` each declared number's constructor
  (form A); the alternative was a direct `case` whose last branch calls
  a raw `Int -> Unrecognized a` (form B), which a program could call
  with a declared number as easily. Timed in one window (node 24, one
  build per process, two builds of each), decoding 100 packed enums from
  binary: form B 4 % faster with every number declared, 1 % with none,
  against an A/A deviation of up to 7 % in that window; from JSON, and
  the notes example's `Note`, the same within 2 %. With the plain
  binary builders form B was 8 % faster, but the generated reads use
  the dropping builders (below), and form A keeps the rule that a
  declared number is never wrapped in the runtime rather than in every
  generated `case`. Both read a number as an `int32`.
- **The JSON decoders know nothing of `enum_unknown`.** A JSON integer
  goes through the enum's generated number conversions, as a binary
  number does: the decoder of a field without presence gives what
  `decodeStatusBinary` gives (an integer outside `int32` reads as the
  zero value), and `decodeMaybeStatus` gives `Just` the value when it
  converts back to the same integer, `Nothing` otherwise. Under `drop`
  that holds the declared numbers; under `keep` every `int32`. So
  `Proto.Json.Decode` has four enum decoders, not eight, the rows carry
  no numbers, and `keep` adds no JSON decoder. The bare name is the
  lenient reading throughout, as for messages (`message`,
  `messageRejecting`): `enum` and `enumRejecting` for a field without
  presence, `enumMaybe` and `enumMaybeRejecting` for the other
  placements (on `main`, `enum` failed on an unknown name and took
  `( name, number, constructor )` rows).
- **Both decoders for every enum.** *2026-12-11:* every enum has
  `decodeStatus` and `decodeMaybeStatus`, not only one that some field
  of the build holds in an `optional`, repeated, map or oneof placement,
  so an enum's module depends on the enum alone and does not change when
  another package starts holding it in a list; an optimized program
  that does not call `decodeMaybeStatus` carries none of it. The name
  pairs it with `decodeStatus` but is also the JSON decoder of a type
  named `MaybeStatus`, so that pair is `naming::codec_collision`, whose
  help names a `rename` of one of the two, as for `Binary`; and every
  module with an enum names elm/core's `Maybe`, so a type named `Maybe`
  there is `naming::reserved_name`. The readers that leave a `Nothing`
  out are `filteredList`, `filteredDict`, `filteredBoolMap` and
  `filteredMembers`. `filteredMembers` stays apart from `members`:
  folded in through a `Member` that may decline, either the member's
  presence test and its read each decoded the value, so a oneof whose
  enum member is present read 12–13 % slower, or the test returned the
  decoder to read with, which added 37 B minified to every program with
  a oneof. Either way a oneof without an enum member read 4–6 % slower,
  against an A/A deviation of 1.8 % (node 24, one build per process,
  two builds each, six rounds).
- **Names are not held.** An unknown name carries no number; no peer
  keeps the string, and the two that wrote one back for a held number
  wrote strings no parser accepts. `keep` leaves names to
  `json_unknown`.
- **Lookups stay lookups.** `Proto.Enum.fromName` and `fromNumber` give
  `Nothing` for what the descriptor does not declare, under every
  option; the generated conversion, `decodeStatusBinary : Int ->
  Status`, is the total one, and no second generated function was
  added. `toNumber`, which derived a number from the value's name and
  so gave 0 for a held value, now gives the number the encoder writes.
- **Global now, per enum later.** Like every option it applies to the
  whole invocation. A per-enum or per-field choice, through targeted
  options or options in the proto, is the roadmap's.
- **What it costs.** A program generated under `drop` links none of
  it. Under `keep` the notes example is 222 B larger minified, 82 B
  gzipped, with 4 more definitions; a program decoding a message with
  an enum in every placement, both codecs, 243 B and 88 B, 5
  definitions. Timed against `drop`: the `Note` within noise; 100
  packed enums 5 % slower from binary, and from JSON 3 % as declared
  names and 11 % as declared numbers, where `decodeMaybeStatus` converts each
  number back to compare it. Reading numbers through the conversions
  made JSON enums under `drop` no slower: 100 numbers 2 % faster, 100
  unknown ones 9 %, and a message of eight enum fields 26 % faster
  than with numbered rows. A JSON program that reads an enum now links
  its two conversions: the program above, read and written as JSON
  alone, is 32 B larger minified and 47 B gzipped. The binary placements are read with the builders
  `drop` uses (`enumField`, `enumRepeated`, `enumMapEntry`), which drop
  nothing here since every number the conversion reads it writes back;
  with the plain builders the packed list was 33 % slower.

Peers and versions: the survey and probe of 2026-12-08 (swift-protobuf
1.42.1, ScalaPB 0.11.21, proto-lens master, protoc-gen-elm 4.0.4,
rust-protobuf 3.7.2, buffa `104716922c66`, prost 0.14.6 and its PR
#1079; protobuf-go 1.36.12 and protobuf-es 2.17.0, which hold an
unknown number in every placement and write it back as the number and
a JSON integer). Where: design §3.3, §3.8, §3.9, §6; generator.md;
transcoding.md; the roadmap. *2026-12-11:* the conversions this entry
names `encodeStatusBinary` and `decodeStatusBinary` are `numberOfStatus`
and `numberToStatus` (An enum's number conversions are `numberOf<Enum>` and `numberTo<Enum>`).
*2026-12-11:* `enum_unknown` is now `unknown_enums`, and `json_unknown` is
`unknown_json_fields`
(Options about unknown data start with `unknown_`).

*2026-12-12:* the option takes targets (Options take targets on the
command line), naming an enum or a package: each enum keeps or drops
its own unknown numbers, and so does every field, oneof member, path
segment and query parameter that holds it, so an application keeps
them only for the enums it reads with a `case` that can answer them.
With no target the output is what it was.

### Unknown fields kept in the record, by option

*2026-11-19.*

Under the generator option `unknown_fields=keep` (default `drop`) every
generated message record ends in `unknownFields_ :
Proto.Unknown.Fields`, the fields read from a protobuf binary whose
field numbers or types are unrecognized, so a message read and written
back keeps them, and `==` sees them. Proto3 JSON carries none: a JSON read
gives none and a JSON write leaves them out.

- **A field in the record, not a value beside the message.** A decode
  could have returned the fields beside the record, or the message could
  have been an opaque type holding both. A value beside the record
  stops matching it once the application edits a list of messages
  (which fields go with which element after a filter or a sort?), and
  a nested message would need a tree of them shaped like the record.
  An opaque message changes every generated type and every field
  access. A record field goes wherever the message goes.
- **An option, not the default.** Elm has no private or defaulted
  record field, so every record literal of a generated message must
  name the new one (`unknownFields_ = Proto.Unknown.empty`); a record
  built from the default by update needs nothing. The notes example
  changes five lines. As the default that would break every
  application's literals; as an option it is a minor, and with it off
  the generated modules and every program's bundle are what they were,
  byte for byte. That needs the keeping code in `Proto.Binary` to write
  no record: Elm's optimized output names record fields by their use
  across every module a program loads, and a version that added such
  uses renamed fields in three of six bundles. It is built on `merge`,
  `field`, `skip`, `present` and `scalar` instead.
- **`unknownFields_`, with its underscore.** The trailing underscore
  marks the field as the generator's own beside the message's fields,
  as in `elmConnectVersion_`. No proto field name or `rename` derives
  to a name ending in `_` except a reserved word's escape (`type_`),
  so nothing has to be reserved, and no schema's output changes when
  the option is off.
- **Structured data, not one base64 text.** The fields are a list of
  (number, value) pairs, a value by its wire type (`Varint` and
  `Fixed64` as two unsigned 32-bit halves, `Fixed32`, `Delimited` as
  base64), rather than the raw bytes as one base64 text. Both were
  built: the same size within 50 B gzipped and the same cost with no
  unknown fields, but the structured form decoded busy input far more
  cheaply (a note half of whose bytes were unknown: +23 % against
  +57 % over dropping them; the 300-note list +30 % against +71 %),
  while the text encoded such a note more cheaply (7.8 against
  10.4 µs). Reads are commoner than writes, and the structured form
  gives the fields as data (`toList`, `fromList`) with no parser of
  its own.
- **Sorted by field number, arrival order kept within one.** That is
  protobuf-go's `proto.Equal` order, and it makes `==` say what a user
  would expect: fields of different numbers that arrived in another
  order are equal; fields of one number in another order are not, as
  to a schema that knows the field that order is a repeated field's;
  an overlong varint equals its shortest form (protobuf-go compares
  the raw bytes, so there it does not); a length-delimited value
  compares as its bytes, since the wire does not say what it holds, so
  a nested unknown message with its fields reordered, or a packed run
  against the same numbers unpacked, is not equal. protobuf-es compares
  in arrival order across numbers too. A known field in a wire type its
  declaration does not take is kept as unknown, as protobuf-go keeps
  it.
- **Where it does not reach.** The messages the runtime holds as its
  own types (`Timestamp`, `Duration`, `FieldMask`, `Struct`,
  `ListValue`, `Value`, `Empty`, the wrappers, `Any`'s own fields), map
  entries (protobuf-go drops theirs too), `Proto.ErrorDetails` and the
  error bodies the protocols read skip them. An `Any` keeps its
  payload's bytes, so its message's unknown fields survive until it is
  unpacked, and the unpack keeps them when that message was generated
  with the option.
- **The least surface.** `Proto.Unknown` exposes `Fields`, `empty` for
  record literals, and `Value(..)`, `toList` and `fromList` for tests
  and for reading what a newer peer sent. An `isEmpty` was left out,
  since `== Proto.Unknown.empty` says the same; so were a lookup by
  number, adding or removing one field, and the raw bytes, which a user
  can build from `toList` if one is ever needed.

With it on (landing measurements, node, one build per process): a
binary decode with no unknown fields costs 1 to 2 % more than with it
off; with a tenth of the bytes unknown 5 % (a note, a 300-note list) to
13 % (protobuf's 120-field test message), with half 27 to 33 %, and
86 % on the 120-field message, past the record-literal cap, where each
field kept copies the whole record; the notes example
grows 722 B gzipped, a minimal Connect proto client 500 B and a
minimal `wire=json` client 20 B. Proto3 JSON decoding pays one
`Json.Decode.map` per message. The protobuf conformance testee is
generated with the option, and its two unknown-field cases pass. Where:
design §3.2 and §5.5; generator.md, Options; `Proto.Unknown`.

*2026-12-12:* the option takes targets (Options take targets on the
command line), naming a message or a package: each message keeps or
drops its own unknown fields, so a kept message may hold a dropped one
and the reverse, and an application can keep them only in the messages
it reads and writes back. With no target the output is what it was.

### `Timestamp` as `Time.Posix`

*2026-10-10; superseded on 2026-11-26 by `Proto.Timestamp.Timestamp`
(Well-known types: validity by source).*

The in-house generator this one grew out of mapped `Timestamp` to
`String` to avoid a dependency. With a runtime package required anyway,
the RFC 3339 parser lives there and `Time.Posix` is the right type.
Where: design §3.5.

*2026-11-26:* `Time.Posix` counts milliseconds, so a timestamp lost
every digit past the third, both ways, and fourteen protobuf
conformance cases were listed as a design choice. A `Timestamp` is now
the runtime's opaque `Proto.Timestamp.Timestamp`, exact to the
nanosecond, with `toPosix` and `fromPosix` at the edges. The RFC 3339
parser and printer stay in the runtime.

### Oneofs as a union with an unset constructor

*2026-10-10. The unset constructor was renamed from `…Unset` to
`…NotSet` on 2026-12-02 (next entry).*

A oneof is a custom type with a `NotSet` constructor, and its field is
typed as that type. The alternative was a custom type without `NotSet`,
the field typed `Maybe` of it: more idiomatic Elm, and it composes with
`Maybe.map`. The chosen shape puts every case in one `case`, as the
in-house generator does. The first decoder was `Json.Decode.oneOf` over
the members, ending in `Json.Decode.succeed` the unset constructor; it
let a malformed member read as unset and took the first of several
members, since it cannot see two at once, and gave way to
`Proto.Json.members`, which is strict as protojson is. Where: design
§3.6.

### The unset constructor is `…NotSet`

*2026-12-02.*

A oneof's unset constructor is the oneof's type name followed by
`NotSet` (`NoteKindNotSet`), where it was followed by `Unset`. Only
the name changed: the constructor is still the type's first and its
default, and the codecs are the same. "Not set" states the fact
plainly, and it is the name protobuf's own generated code gives the
case (`KIND_NOT_SET` in C++ and Java). A oneof member named `not_set`
now collides with the constructor (`naming::constructor_collision`),
and one named `unset` is an ordinary member. Where: design §3.6,
`naming::oneof_unset_constructor`.

### No option to leave the descriptors out

*2026-10-14.*

A `descriptors=off` setting that wrote the message trees empty and no
registry was built, measured and dropped. It saved generated bytes
only, and it made a tree with no fields mean either a message with
none or descriptors switched off. Measured (Elm 0.19.2, Apple M4): a
synthetic package of 300 messages of eight fields and ten enums, each
holding the one before it, gives a
package module of 25,434 lines (1.13 MB) with descriptors and 22,277
lines (0.66 MB) without. A cold `elm make` of a program using every
decoder takes the same time either way (5.2–6.6 s over three runs each,
the spread larger than the difference). The optimized program is
677 KB (46 KB gzipped) without descriptors, the same with them when the
registry is unused, since dead-code elimination drops the trees, and
1,655 KB (73 KB gzipped) when it uses the registry. So the trees are
always written, and the cost falls on applications that use them. That
measurement predates the descriptors' split from the typed values: the
registry then kept every type's codecs too. One knob fewer while the
shape settled; it can return, additively, if smaller modules turn out
to matter. Where: design §3.9.

### Descriptor trees built by functions

*2026-10-13; reshaped 2026-10-16; 2026-10-19; 2026-10-21.*

Descriptors were decided on 2026-10-13 as record aliases written as
literals. On 2026-10-16 the trees and the typed values became opaque,
built by positional functions (see "One module per opaque type, plain
names"): the record form wrote every property of every field, its
labels included, and against it the builders make the Connect
conformance suite's generated Elm 5.9 % smaller (126,211 to 118,711
bytes) and the notes example's 6.6 % (98,345 to 91,863), though
generated code refers to every module qualified in full. The same day
`Behavior` joined the field's tree, and the registry was built from the
descriptor values rather than the typed values: a registry of
`messageFoo.descriptor` kept every type's codecs and default in any
program that used it, which on a large API was most of the program.
`KindEnum` held the enum's full name until 2026-10-19, when it took the
enum's descriptor; `BehaviorUnknown` came on 2026-10-21 (below). Where:
design §3.9.

## Naming

### Naming refusals and rules

*Decision: the rules below, reviewed 2026-10-21; what the review changed
is in the next entry.*

The rules as implemented (`crates/elm-connect-gen/src/naming.rs`):

- A package becomes a module, each segment PascalCase
  (`foo_bar.v2beta1` → `FooBar.V2beta1`). A message or enum becomes a
  type, PascalCase per nesting level joined (`Outer.Inner` →
  `OuterInner`), its capitals kept.
- A field, oneof, method or oneof member's descriptor value drops each
  `_` and uppercases the next letter, then lowercases the leading
  capital run but for its last letter when a lowercase letter follows
  (`URLPath` → `urlPath`, `ID` → `id`); a run of two or more capitals
  followed by a lone `s` is a plural acronym, lowercased with its `s`
  (`IDs` → `ids`, `URLs` → `urls`). One of Elm's fourteen reserved
  words gains a trailing `_` (`type_`).
- An enum value's constructor is the enum's Elm name and the value
  with the enum's own `UPPER_SNAKE` prefix stripped (`STATUS_ACTIVE` →
  `StatusActive`). A oneof's type is the message's name and the
  oneof's, its constructors that and each member's, and `…NotSet`; a
  recursive message's wrapper is the name and `_` (`Node_`).
- A package module's values are a prefix and a type name (`encode`,
  `decode`, `default`, `message`, `enum`), `registry` and
  `elmConnectVersion_`; a service is a module of its package's, its
  methods' values named as fields are, each with `descriptor` and the
  name. `module_prefix` applies to every generated module and never to
  the runtime's; a `rename` is taken as written, checked against its
  role.

The refusals, each a diagnostic with `rename` (and for modules
`module_prefix`) as its escape unless said otherwise: a name with no
Elm form, one starting with a digit or only underscores
(`naming::invalid_field`, `invalid_method`, `invalid_type`,
`invalid_module`, `invalid_service`); a file with no package (no
escape); two names that meet after conversion
(`naming::field_collision`, `type_collision`,
`constructor_collision`, `value_collision`, `module_collision`, the
last also for module names that differ only in case, on every
operating system); a generated module named like the runtime's or a
dependency's (`naming::reserved_module`), and a type or constructor
named like one its module uses unqualified (`naming::reserved_name`). Two field names
that differ only in case or underscores (`aB` and `ab`) are refused
before generation by the CLI's and the plugin's descriptor reader,
(`input::field_name_conflict`, no escape). Where: design §3.7, §3.8.

### When the naming rules were settled

*2026-10-14 to 2026-10-21.*

The rename map, 2026-10-14. A field, method or oneof name starting
with capitals or underscores converted rather than refused,
2026-10-20; refusing a name that did not start with a lowercase letter
was the first build. A descriptor module named by its type's Elm name,
so one rule names both, confirmed 2026-10-19. On 2026-10-21: plural
acronyms (`IDs` → `ids`; before, `IDs` became `iDs` and `URLs`
`urLs`); a nested enum's whole path accepted as its prefix (before,
only its own name was stripped, and `NOTE_KIND_DRAFT` in
`Note.Kind` became `NoteKindNoteKindDraft`); Windows device names
refused; the refusals kept for 1.0; the front end's field-name
refusal, coded; the `naming::runtime_namespace` and
`naming::shadowing_module` warnings; and no trailing underscore in a
renamed value (before, `foo_` and `get_` were accepted, and a rename to
`elmConnectVersion_` was `naming::value_collision`). Where: design
§3.1, §3.3, §3.7.

### An enum's number conversions are `numberOf<Enum>` and `numberTo<Enum>`

*2026-12-11.*

Every enum's two functions between its values and their numbers are
`numberOfStatus : Status -> Int` and `numberToStatus : Int -> Status`,
where they were `encodeStatusBinary` and `decodeStatusBinary`. They are
conversions, not codecs: they read and write no bytes, and the JSON
decoders call them too (`Proto.Json.Decode.enum` reads a JSON integer
through `numberToStatus`, `enumMaybe` checks it back with
`numberOfStatus`), so a program that speaks JSON alone links them, and
under `enum_unknown=keep` `numberToStatus` is the total conversion a
program reaches for by hand. A `Binary` suffix named them for one
codec they are not limited to. `numberOf` and `numberTo` are two plain
prefixes followed by the type's name, as `encode`, `default` and
`queryOf` are; neither is another prefix's prefix, so they take no
exception to the naming rule and need no check of their own. A message
keeps `encodeNoteBinary`, `decodeNoteBinary` and `mergeNoteBinary`,
which are codecs. Since an enum has no `…Binary` name any more,
`naming::codec_collision` no longer reports a type `StatusBinary`
beside an enum `Status`, which now generates (`codec_name_bytes` case);
beside a message or oneof it is reported as before (`codec_name_clash`
case). The two sit in a section of their own before the encoders, `ENUM
NUMBERS`, where they were in the binary sections, and their doc strings
say what they convert rather than what protobuf binary does with the
number. Generated code changes in nothing else. Where: design
§3.3, §3.7, §3.9, §3.10; generator.md; diagnostics.md; migrating.md.
*2026-12-11:* `enum_unknown` is now `unknown_enums`
(Options about unknown data start with `unknown_`).

### Options about unknown data start with `unknown_`

*2026-12-11.*

Three generator options are renamed, with their CLI flags; their
values, defaults and behaviour are as they were:

| Was | Is |
|---|---|
| `enum_unknown` (`--enum-unknown`) | `unknown_enums` (`--unknown-enums`) |
| `json_unknown` (`--json-unknown`) | `unknown_json_fields` (`--unknown-json-fields`) |
| `streaming` (`--streaming`) | `streaming_methods` (`--streaming-methods`) |

"Unknown fields" is protobuf's standard term, which `unknown_fields`
already takes, so the other two options about data the schema does not
know start with `unknown_` too and read as one family beside it.
`unknown_json_fields` still decides both an object key that names no
field and an enum value name the enum does not declare.
`streaming_methods` reads as `unbound_methods` does: the kind of method
the option governs. No old name is kept as an alias: as with `wire=`
(The option is `codec=` again), an old name is an unknown option with
the standard diagnostic, so that one spelling is written. `streaming`
and `enum_unknown` were in 0.1.0; `json_unknown` was only on `main`.
Where: design §3.3, §3.8, §6; generator.md; migrating.md.

### Options take targets on the command line

*2026-12-11.*

An option can be given a value for one proto element beside its value
for everything: `key=<proto full name>:<value>`, repeatable, next to
the one `key=value` (`int64=int,int64=notes.v1.Note.revision:string`;
on the CLI the flag repeats, `--int64 int --int64
notes.v1.Note.revision:string`). The grammar is `rename`'s, the one
option that already named proto elements: a full name holds no `:` and
no `,`, so neither form is ambiguous, and a user who knows one knows
the other. A target covers what is inside its element, and the most
specific setting wins: a field's own target, then its message's and
each enclosing message's from the inside out, then its package's, then
the value for everything. Packages are distinct: `notes` and `notes.v1`
are separate `package` statements that only share a prefix of their
names, while a nested message is inside its parent's braces, so a
target `notes` covers what is declared in `notes` and nothing in
`notes.v1`. To cover the packages below a name, a target ends in a
wildcard, `notes.*`, which covers every package whose name is `notes.`
and one or more further parts, but not `notes`, and ranks below the
package's own target, a longer prefix above a shorter. It is explicit
so that its reach is visible where it is used; its form is
`google.api`'s selector, a wildcard only as the whole last part; and
its main use is imported third-party packages (`int64=int` with
`int64=google.*:string`). A proto
annotation that sets the same thing, `jstype` for `int64`, loses only
to a target naming that very field, and beats a message or package
target and the value for everything, as it beat the value for
everything before. Mixed shapes are allowed: one record may hold one
64-bit field as `Int` and another as `String`, and nothing warns, since
that is what a target is for. Three things are errors: a name matching
nothing generated (matched as a `rename` is, against the same files),
a target the option cannot apply to (a kind of element it does not
take, or a field whose generated code it does not change), and two
settings for one element. The command line comes first; annotations
in proto files for the other options (roadmap, "Options in the proto")
are a later question, as is which of a proto option and a target then
wins. `int64` takes targets now, at field, message and package level;
the others follow below. Where: design §3.4, §6; generator.md;
diagnostics.md.

*2026-12-11, later:* `bytes` takes targets too, at the same three
levels. It has no proto annotation, so nothing sits between a field's
own target and its message's; one record may hold one `bytes` field as
`String` and another as `Bytes`.

*2026-12-12:* `unknown_fields` takes targets, at message and package
level (and the wildcard). It is the first option that is a property of
a message rather than of a field, so an option now also declares the
element it is a property of, and the IR builder resolves each option
for each such element through one function; a target naming a member
of that element (a field, for `unknown_fields`) is refused with the
element that holds it as the target to give instead.

*2026-12-12:* `unknown_enums` takes targets, at enum and package level
(and the wildcard), as a property of an enum. It takes no message
target, not even for the enums nested in a message: keeping a number
gives the enum's type a constructor, which every field holding the
enum then has, so it cannot be a choice of the message that holds a
field, and a message target read as "the enums nested here" would be a
second meaning for the same name, against what a message target covers
for every other option. A nested enum is named by its own full name
(`notes.v1.Note.Kind`) or covered by its package, and a target naming a
message is refused with the enums it nests named in the help; one
naming a field, with the enum it holds.

*2026-12-12:* `streaming_methods` and `unbound_methods` take targets,
at method, service and package level (and the wildcard), as properties
of a method: a method is inside its service and a service inside its
package, so a method's chain is its own target, its service's, then
its package's on. Each method gets what its own setting says: one run
may skip some streaming methods and report others, and check some
services for rules and not others. A target naming a method the option
decides nothing for, a unary method for `streaming_methods` or one with
a rule for `unbound_methods`, is refused, as an `int64` target naming a
`string` field is, since it would change nothing; a service or package
target is a scope, accepted whatever it holds. The helps that name
these options show the setting for the one method first and the
setting for everything second, so the narrower escape is the one read
first.

*2026-12-12:* `codec` takes targets, at service and package level (and
the wildcard), as a property of a service, and nothing finer: a
service's module types every call it holds at its one codec. Each
service follows its own setting, so one package may hold a service
typed at JSON beside one typed at binary, and what a package module
holds only for routes, its query encoders, follows the services that
have routes. Every service has a codec, so a target is never refused
for changing nothing; one naming a method is refused with its service
as the target to give instead. Every option but `unknown_json_fields`,
`rename` and `module_prefix` now takes targets.

## The runtime's API

### Calls are data, with pure halves

*2026-10-13; 2026-10-27.*

A generated method, applied to a request, gives an `Rpc.Call`: the
method's codecs, its identity and a route for every HTTP binding (as
data until 2026-10-27, as generated functions since: Routes are
generated functions, below); a config, also data, says where and how; `Rpc` sends one with the other.
`Rpc.toRequest` and `Rpc.readStringResponse` are the pure halves, building the
HTTP request a call stands for and reading an answer without sending
anything. The first shape was a `Connect.Method` per method and a
`Transcode.Call` per binding, chosen by a `transports=` option, which
put route presence in the type and named additional bindings by
number: a method without a rule could not be passed to the transcoding
transport at all, so every helper an application wrote around calls
split in two, guarding against a server configuration the generator
cannot see; `unbound_methods=error` keeps that guard as an option. A
call carrying every binding has nothing to fuse,
`Rpc.Call.viaBinding n` picks a binding without a name for it, and a
method without a rule takes the implicit route. The same shape is
connect-es's in its second version. Where: design §2, §4, §5.2.

2026-11-24: `Rpc.toRequest` gives `Result Rpc.Error Rpc.Request`. It was
kept total on purpose, building a request whatever the call held (a bad
base URL, a header a request cannot carry, a path value its template
cannot match) and leaving the refusing to sending, so that any call
could be shown (A path value that cannot match is not sent, below).
Once a JSON write can refuse the request itself, a refused request has
nothing truthful to build: the total `Rpc.toRequest` carried `null` in the
message's place. And the pure-halves pattern sends what it is given
(`Rpc.toRequest`, a rewrite, `Rpc.taskFromRequest`; elm/http directly), so
what `Rpc.toRequest` gives must be what sending would send. It gives the
error of every refusal `send` and `task` make, not only the unbuildable
request, so that `Ok` means exactly that; rejected: an error for the
unbuildable request alone, which would leave an `Ok` request that
sending refuses. The cost: a refused request can no longer be inspected,
and a test of a path value its template cannot match reads the error,
not the URL (the runtime's own replay of the route fixtures reads the
request the internal plan builds, which still prints it).

### The pure halves named for elm/http

*2026-12-07.*

`Rpc.request` is renamed `Rpc.toRequest`, `Rpc.response`
`Rpc.readStringResponse` and `Rpc.responseBytes` `Rpc.readBytesResponse`;
their types, arguments and behaviour are unchanged, and no old name is
kept as an alias. `request` read like elm/http's `Http.request`, which
sends; this one only builds the request, and `toRequest` pairs with
`Rpc.taskFromRequest`. `request` gave a `Request`, but `response` did
not give a `Response` (that type is the answer as it arrived, kept in an
error); it gives the decoded message. And one reader was marked and the
other was not, the mark (`Bytes`) being the body type while the codecs
are called `Json` and `Binary`. Both readers are now named for the
elm/http function they plug into and the `Http.Response` they take:
`Http.expectStringResponse toMsg (Rpc.readStringResponse client call)`
and `Http.expectBytesResponse toMsg (Rpc.readBytesResponse client call)`.
The types `Rpc.Request` and `Rpc.Response`, `Rpc.taskFromRequest` and
`Rpc.Trace.request` keep their names. Where: design §5.2.

### A module per service

*2026-10-13; 2026-10-16; 2026-10-20.*

Each service is an Elm module of its own beside its package's. The
first shape built was one module per package holding, after the
codecs, a `Connect.Method` per method (`getNote`) and a `Transcode.Call`
per binding (`getNoteHttp`, `getNoteHttp2`, …), with a `transports=`
option choosing which were generated. It put method values in one
namespace with each other across services and with the codecs and
defaults, so a method `DefaultSettings` beside a message `Settings`
clashed and two services could not both have a `Get`; it also put
route presence in the type and named additional bindings by number.
The module per service, calls as data and `viaBinding` replaced all
three on 2026-10-13, and the `transports=` option went with the shape
it chose between. A call's and a descriptor's arguments one per line,
2026-10-16. A call's documentation showing its routes, 2026-10-20:
until then they were visible only as `Proto.Http` data in its
descriptor. Where: design §4, §6.

### Methods carry codecs only

*2026-10-13; 2026-10-15; 2026-10-16; 2026-10-27.*

A `Proto.Method.Method` holds its request's encoder and its response's
decoder, its service's and its own name, its idempotency and its
routes. The first shape, on 2026-10-13, put the
codecs themselves in a descriptor record of `Rpc`'s; the second gave
the method its types' typed records. Those hold each type's default
and descriptor tree, and Elm keeps a top-level value whole, so a call
through records cost about 16 KB gzipped, in an application's bundle,
over a client referencing only the codecs; from 2026-10-15 a method
carries the codecs alone. On 2026-10-16 the method's descriptor became
a top-level value of its own, `descriptorGetNote`, which the call
referred to, rather than being written inline; on 2026-10-27 the call
stopped referring to it (Routes are generated functions, below).
Where: design §4, §3.9.

### Idempotency, whole

*2026-10-16.*

A method's descriptor carries its `idempotency_level` whole,
`IdempotencyUnknown`, `IdempotencyNoSideEffects` or
`IdempotencyIdempotent`, and a retry policy retries either of the last
two. It was `idempotent : Bool`, true for `NO_SIDE_EFFECTS` alone, so an
`IDEMPOTENT` method (a typical `Delete` or `Put`) was never retried
under the idempotent-only gate; and the reader was
`Rpc.idempotent : Call -> Bool`, a misnomer once there were three
levels, now `Rpc.Call.idempotency`. Where: design §4, §5.1.

### Well-known types in a path variable

*2026-10-20.*

A path variable may name a `Timestamp`, `Duration`, `FieldMask` or
wrapper field, the well-known types whose JSON is one string or scalar,
as a query parameter may. Refusing every message there was the first
build, although `route::query_field` already accepted these. Where:
design §4.

### Config is data, with no interceptors

*2026-10-13; the record replaced 2026-10-27 by the client (Protocol and
client, indexed by codec), the rest kept.*

`Rpc.Config` is a record with no function in it, so it can be
compared, kept in a model, passed through `Html.Lazy`, printed, and
built per call with record syntax; Elm 0.19 throws at run time on `==`
over functions. Rejected: interceptors, a token provider and a logger
in the config. Each use maps onto something else: onto data (headers,
timeout, credentials, retry), onto update-time handling (logging from
the `Rpc.Trace`, refreshing a token in the application's shell before
it builds the config), or onto the pure halves (rewriting a request
between `Rpc.toRequest` and `Rpc.taskFromRequest`). If hooks are wanted
after all, an opaque `Rpc.Client` can be added beside `Rpc.task`
without breaking it. Where: design §5.1; the pattern in
[calling.md](calling.md).

### One module per opaque type, plain names

*2026-10-16. Since 2026-10-27 the opaque types of the calling side are
`Rpc.Protocol`, `Rpc.Client`, `Rpc.Retry`, `Rpc.Trace` and `Rpc.Body`;
`Rpc.Transport` and the config record are gone (Protocol and client,
indexed by codec).*

Every type generated code builds, and every type a config holds or the
runtime gives, is opaque: built by functions, read by accessors, in a
module of its own named for it (`Proto.Message`, `Rpc.Transport`,
`Rpc.Retry`, `Rpc.Trace`, `Rpc.Body`). A builder is named for what it
builds (`message`, `descriptor`), readers are plain nouns (`name`,
`fields`), and union constructors carry their union's name. Builders
take their arguments positionally. Before, the typed values and
descriptors were record aliases written as literals, and `Transport`
an exposed union: adding a field or a constructor to either would have
been a major, and generated code would have broken on the literal
rather than on the version check. Opaque, a type grows by a new
modifier and accessor, a minor. Where: design §3.1, §3.9, §5.1, §8.3.

### The runtime's module rules

*2026-10-16; rules 4 and 5 2026-10-17; rule 6 2026-10-19, restated
2026-11-28 (`Proto.Json` split by direction); rule 7 2026-10-21.*

The seven rules the runtime's modules follow: a module per proto
concept, builders named for what they build, union constructors
prefixed, `Internal` modules for what is shared but not promised, leaf
modules for shared records, JSON helpers named by role, and imports in
one direction. Before rule 6, the helpers `object`, `dict` and
`boolDict` shared their names with elm/json functions of another type
(`Json.Encode.object`, `Json.Encode.dict`). Rule 7 keeps a package
split possible (above, "No package split"). Where: design §3.1.

### `Rpc` and `Proto` as the top-level names

*2026-10-19.*

The runtime's modules are `Proto.*`, the data, and `Rpc` with `Rpc.*`,
the calling. They were `Connect.*` at first, a product prefix that tied
proto3 JSON to one of the two transports. The cost of short names is
that an application with a module of its own named `Rpc` or
`Proto.Json` cannot import the runtime's; it renames its module, and a
generated module that would take one is refused
(`naming::reserved_module`). An option to move the runtime's modules
under a prefix was deferred: it could only work where the runtime is
vendored rather than installed. Where: design §5.2.

### `Any` in the runtime

*2026-10-13; its payload made binary alone on 2026-11-07 (Binary is
the Any's canonical form); its JSON codecs are
`Proto.Json.Decode.any` and `Proto.Json.Encode.any` since
2026-11-28 (`Proto.Json` split by direction).*

`google.protobuf.Any` is the opaque `Proto.Any.Any`: it packs and
unpacks through the typed values, describes its type through a
registry, and holds a payload that arrived only as binary rather than
failing on it. Error details are `Any` values. Before, a field of
`Any` was a diagnostic, and error details were raw JSON. On 2026-10-19
its codecs moved from `Proto.Any.encodeJson` and `jsonDecoder` to
`Proto.Json.encodeAny` and `Proto.Json.any`, so that generated code
reaches every well-known type's codecs through `Proto.Json`. Where:
design §3.5, §5.4.

### Receive and send limits, with no default

*2026-10-20.*

`withReadMaxBytes` (on `Rpc.Transport` until 2026-10-27, on
`Rpc.Protocol` since) refuses a successful answer longer
than a limit before decoding it, and `withWriteMaxBytes` refuses to
send a request message longer than one; neither has a default, as in
connect-node. connect-go reads at most 4 MiB unless told otherwise, and
connect-web, the browser transport, has no such knob. They are protocol knobs, so they are on
the protocol, not on the client. The failures are two new

reasons, `ResponseTooLarge` and `RequestTooLarge`, added before 1.0
because `Rpc.Error.Reason` freezes then, and kept apart so a caller can
tell a request it must shrink from an answer it chose not to read. A
default limit, connect-go's 4 MiB, was the alternative; the browser has
downloaded the body before the limit applies, so a default would
surprise without saving bandwidth. The knob is kept though no browser
client has one: an Elm program also runs headless under Node, between
connect-web and connect-node, and server streaming will check each
message against the same limit. Where: design §1, §5.1, §5.4.

### A nesting depth limit on reads

*2026-11-20; completed 2026-11-22 by A union for
`google.protobuf.Value`, one depth budget, which counts a `Struct` or
`Value` read from JSON and an `Any` nested in an `Any`.*

A message on a cycle of references, and a binary `Struct`, `Value` or
`ListValue`, is read at most 100 levels deep, a level being each message
entered along a field or oneof member of the cycle; past it a binary read
fails with `TooDeep` and a JSON read with "Expecting messages nested at
most 100 deep". Without a limit, each level cost a few frames of
JavaScript stack, and deep input overflowed it: a binary read at about
560 levels in V8 (node, Chromium), 780 in SpiderMonkey and 5,100 in
JavaScriptCore, reported as `Unlocated`, the reason that stands for a
bug; `Json.Decode.decodeString` at about 515 in V8, as "This is not
valid JSON!"; and `Json.Decode.decodeValue`, which `Proto.Message.decodeJson`
and a binding's response field use, threw. A throw inside `update`
escapes elm/core's scheduler with its working flag left set, after which
the program runs no further command or subscription, in every engine.

The limit is 100, as protobuf-es, prost, buffa and protobuf's C++
runtime have it (protobuf-go allows 10,000, deeper than an Elm program's
stack); protobuf-es, protobuf-go and buffa let a caller change it, prost
does not. It is fixed: a setting carried at run time would be one more
argument on every message's reads, those that cannot recurse included,
and no program has asked for another number. Only messages on a cycle
count and pay: their binary merges and JSON decoders take the depth
(`mergeNestedNodeBytes`, `decodeNestedNode`), a field on the cycle
reading one level deeper, and every other message generates the code it
did before.
Making a decoder as each level is entered costs a JSON read about a
third more, so the runtime's `memo` makes the decoder for each depth
once and a read looks it up; the table stays inside the runtime, so
generated code holds one name per format for it. A message that holds an `Any` builds
its JSON decoders as they are entered, since they take the registry.
Writing is not limited: no peer limits it, a limit there would cost
every encoder, and only the application can build a value deeper than
what it read. A `Struct` or `Value` read from JSON and an `Any` nested in
an `Any` are not counted yet. Where: design §3.2, §5.4, §5.5; the
calling guide, "Nesting depth".

### The codec is a transport setting

*2026-10-25; superseded 2026-10-27 by Protocol and client, indexed by
codec, which made the codec a type and dropped `MissingCodec`.*

Connect's proto codec is chosen by `Rpc.Transport.withCodec`, as
connect-go and connect-es choose a codec on the client or transport, not
per call (`Rpc.Call.withCodec`, more surface for the same code) and not
by the generator option alone (`codec=binary|both` says which codecs
exist, so `both` can still send either). It is a flag in the transport's
options, so a config stays data and transports built alike are `==`; the
code that writes and reads binary is in closures that
`Proto.Method.withBinary` builds into a method, so a program without
binary codecs carries none of it. Such a program pays a few hundred
bytes gzipped for the setting itself, the dispatch, the bytes kind of
`Rpc.Body` and `Any`'s payload (design §5.3). A method without the
codec the transport sends is `NoAnswer (MissingCodec { method, codec
})`, reserved in `Rpc.Error.Reason` before 1.0 freezes it; falling back
to the other codec was rejected, since a call would then change what
the server sees without saying so. The answer of a call read by hand
is `Rpc.readBytesResponse` beside `Rpc.readStringResponse`, so that text answers stay
decoded by the browser and elm/bytes stays out of JSON-only programs.
Where: design §5.2, §5.3, §5.4.

### `Proto.Field.Behavior` keeps unknown numbers

*2026-10-21.*

`Proto.Field.Behavior`, which mirrors `google.api.FieldBehavior`,
gains `BehaviorUnknown Int`: a field annotated with a behaviour this
release does not name carries its number instead of losing it. Google
has added values to that enum three times (2020, 2021, 2023), and
`Behavior` is a frozen union, so without the constructor each addition
would wait for a major, the generator dropping it meanwhile. The
alternatives were to keep the union as it is, or to make `Behavior`
opaque with accessors, which was rejected as heavy. Where: design §3.9,
§8.3.

### `Rpc.Error.Source` reserves two constructors

*2026-10-21.*

`Source` says where an error's status was read from. It gains
`GrpcTrailers` and `ConnectEndStream`, which this release never
produces: server streaming reads statuses from gRPC trailers and from
Connect's end-of-stream message, and with the constructors already in
place it can produce them in a minor. The precedent is
`Proto.Field.CardinalityRequired`, shipped for proto2 before proto2 is
read. Where: design §5.4, §8.3.

### Retry waits by its own backoff

*2026-10-16.*

A retry policy does not read a 429 or 503's `Retry-After` header or a
`google.rpc.RetryInfo` detail. Honouring either is a new setting on
the opaque `Rpc.Retry`, so it can come in a minor. Where: design
§5.1 (the policy); the roadmap.

### Streaming's shape

*2026-10-21.*

A design pass on streaming was to come before 1.0, writing the
streaming section against the reshaped runtime and listing where it
would want a 1.0 surface to differ. The versioning assessment settled
it: server streaming is a minor, read through ports with a vanilla-JS
companion that an Elm package cannot ship, in a new `Rpc.Stream` module
beside today's; the one surface it wanted different was `Rpc.Error.Source`,
which now reserves its two constructors (above). Client and
bidirectional streaming are not feasible in browsers. Where: the
roadmap.

### A runtime package

*2026-10-10; settled 2026-10-11.*

Generated code is built against a runtime package rather than inlining
its helpers into every module. The type layer was built against one
from the first day, with the question of keeping it left open until
its contents existed; they settled it: a shared type (`Duration`) must
be one type across every generated module and the application, the
timestamp codecs and the `Int64` helpers are one copy rather than one
per module, and the transports belong there too. Where: design §5.

### The config frozen

*2026-10-13; frozen 2026-10-16; the record gone 2026-10-27 (Protocol
and client, indexed by codec): every knob is now a modifier of an
opaque type.*

`Rpc.Config` stays a record and never gains a field; a new knob goes
on the opaque `Transport`, `Retry` or `Call`, or on a later
`Rpc.Client`. Until 2026-10-16 `Transport` was the exposed union
`Connect { useGet, maxGetUrl } | Transcode` and `Retry` a record:
nearly every protocol on the roadmap would have changed the union, and
a cap or jitter would have added a field to the record, each a major.
Where: design §5.1, §8.3.

### Retry with a cap and jitter

*2026-10-16.*

A retry's wait doubles up to a cap, 30 s by default and never above
2^31 − 1 ms, and is drawn with full jitter. The policy was
`{ attempts, backoff, codes, idempotentOnly }` without cap or jitter
until then: a long policy overflowed `setTimeout` into a tight loop,
and clients retried a recovering server in lockstep. Where: design
§5.1.

### A deadline on top of per-attempt timeouts

*2026-10-24.*

A retry policy takes an overall deadline, `Rpc.Retry.withDeadline`,
none by default. The timeout was already per attempt, matching gRPC's
per-try timeout, so a policy of five attempts with a 10 s timeout could
take fifty seconds and its waits; the gap was the overall bound, which
gRPC gets from the call's deadline. The loop stops before a wait that
would reach the deadline, and also cuts each attempt's timeout to what
is left of it: stopping between attempts alone would let the last one
run its full timeout past the deadline, and clipping makes it a true
deadline. Where: design §5.1.

### The call's module, the body and argument order

*2026-10-13 to 2026-10-16.*

`Rpc.Call`'s modifiers and readers were in `Rpc` until 2026-10-16,
where `Rpc.descriptor` read as too generic beside the config, errors
and requests the module also handles; `Rpc.call` stays in `Rpc`. The
string readers were `service` and `method` until `method` named the
method record (2026-10-13); `idempotency` came on 2026-10-16. A
method's codecs were record fields from 2026-10-15 and opaque from
2026-10-16: the record form claimed its codec names left room for
binary codecs beside them, which Elm's rules for records never
allowed. `send` and `sendTraced` took the call first until 2026-10-16,
which needed parentheses around every call. A request's body was
`Maybe String` until 2026-10-16, when it became the opaque `Rpc.Body`,
so that bytes can come as another kind of body rather than a field.
Where: design §5.2.

### Cancelling reports nothing

*2026-10-13; 2026-10-15; 2026-10-16.*

`Rpc.cancel` is `Http.cancel` by tracker, and a cancelled call reports
nothing. It was that when decided on 2026-10-13; on 2026-10-15 it took
the call's `toMsg` and reported a synthetic `Canceled` error, so the
application would see every call end exactly once. Review found that
outcome wrong both ways: it was reported when nothing was in flight (a
cancel after the answer, or of a tracker never used), and beside a
retry policy, which drops the tracker, the call reported `Canceled`
and then its real result. On 2026-10-16 the runtime stopped guessing,
and `Canceled` left `Rpc.Error`. The exactly-once form is on the
roadmap. Where: design §5.2.

### The trace, opaque

*2026-10-13; 2026-10-15; 2026-10-16.*

A trace's `httpStatus` and `code` came on 2026-10-13, its `headers`
and `trailers` on 2026-10-15 (until then the Connect conformance
suite's tests of response metadata failed through `sendTraced`), and
on 2026-10-16 it became opaque, with `code : Maybe Code` and
`transport`. It was a record, so a new field would have been a major,
and its `code : Rpc.Code` repeated the result beside it. Where: design
§5.2.

### Bindings name fields by descriptor

*2026-10-13; 2026-10-15; 2026-10-19; 2026-10-20.*

A binding's path variables, query parameters, body field and response
body are field descriptors, and the runtime derives names, JSON paths,
default text and omission from them (2026-10-19). Before, the
generator computed those and wrote them as positional strings
(`Proto.Http.variable [ "name" ] [ … ] ""`, `Proto.Http.param
"page_size" [ "pageSize" ] (Just "0")`), and a body field or response
body as its JSON name. `viaBinding` gives a `Maybe` (2026-10-13): an
earlier build let it take any number and failed at send time for one
with no binding. A path variable with no value in the JSON is its
field's default text (2026-10-20): the runtime sent an empty segment
before, which Vanguard rejected (`/v1/typed/0/false/KIND_UNSPECIFIED/0/`,
`invalid parameter "inner.deep.b": unexpected end of JSON input`); that
a server reads every message on the way as set was accepted on
2026-10-15. Query parameters leave out zero values: the in-house
generator sent them, which was harmless but noisy. Where: design
§5.3, §7.

### `Rpc.Code` without `Ok`

*2026-10-13; reversed 2026-10-16.*

`Rpc.Code` is gRPC's sixteen error codes, and success has no code, as
in connect-go, connect-es and connect-kotlin. On 2026-10-13 two
modules were decided instead: `Rpc.ErrorCode` for the sixteen and
`Rpc.Code`, `Ok | Failed ErrorCode`, so that a `Trace` could report a
status whole (before that the two types shared one module, the helpers
for `Code` prefixed). That was reversed on 2026-10-16: `Code` existed
only for the trace, whose result already said whether the call
succeeded, it copied every helper to add one case, and its `Ok`
clashed with `Result.Ok` in every module. The trace's `Maybe Code` says
the same, and the sixteen codes took the name `Code`. Where: design
§5.4.

### Errors by what came back

*2026-10-13; 2026-10-15; 2026-10-16.*

Superseded in form by Rpc.Error read through views (2026-11-18).

`Rpc.Error` is `RpcStatus`, `HttpStatus`, `BadResponse` or `NoAnswer`.
Two error types were built first, one per transport, since the wire
forms differ; `source` keeps which one arrived without every caller
handling two types. On 2026-10-15 every error that had an answer came
to keep it, and the answer was first kept on one flat `Rpc` record
beside `source`, whose `HttpStatus Int` marked an inferred code, until
review found it bought nothing: Elm's record patterns bind field names
and never match field values, so the documented
`Rpc { source = HttpStatus 404, response }` did not parse. A
constructor per kind of error replaced it the same day, and
`Source`'s `Int`s went (`StatusBody`'s duplicated the raw body and
`HttpStatus`'s the `statusCode`). A `Status = { code, message, details
}` alias in the constructor was rejected, since `google.rpc.Status`
generated from googleapis is already a `Google.Rpc.Status` record with
`code : Int`. The codes and messages of errors with no stated status
came on 2026-10-15, and the bad URL's printing on 2026-10-16.

The shape until 2026-10-16 was `Status { code, message, details,
source } Response | Http Response | Transport Http.Error | Canceled`.
Review found three of the four names clashing: `Transport` with the
`Rpc.Transport` type and module, `Canceled` with `Rpc.Code.Canceled`
in every module exposing both, `Http` with the `Http` module.
`Transport Http.Error` put elm/http's type in the API, so an elm/http
major would have forced one here, and it let user code match
`Http.BadStatus`, which the runtime never produced. A 2xx whose body
did not decode was `Transport (Http.BadBody _)`, which dropped the
answer. So on 2026-10-16 the constructors came to say what came back,
`BadResponse` keeping the answer, `Reason` and `StatusError` were
frozen, `InvalidHeader` became a reason, `Canceled` went with the
synthetic cancel outcome, and the module became `Rpc.Error`, whose
`toString` was `Rpc.errorToString`. Where: design §5.4.

### A refused answer carries its code

*2026-11-01.*

Superseded in form by Rpc.Error read through views (2026-11-18).

`BadResponse` is `BadResponse Code String Response`, and
`Rpc.Error.code` of one is its code. The constructor still means that
the server answered with success and the runtime refused the body; the
code is the runtime's, never the server's. It is not an `RpcStatus`:
that constructor means the server stated a status, its `Source` says
where it was read, and a refusal was read from nowhere. Every refusal
is `Internal`, as before, except two shapes of a unary gRPC-Web answer:
status 0 with no message frame (in the body's trailers or
trailers-only) and status 0 with more than one. Those are
`Unimplemented`, which is what connect-es and connect-go give
("protocol error: missing/extra output message for unary method") and
what the Connect conformance suite's `gRPC-Web Unexpected Responses`
cases `trailers-in-body/unary/ok-but-no-response`,
`trailers-in-body/unary/multiple-responses` and
`trailers-only/unary/ok-but-no-response` require, with no alternative.
grpc-go gives `Internal` for the same fault, and neither protocol's
specification names a code; the suite's choice is followed because
the runtime speaks Connect's gRPC-Web. The suite allows `internal` for
the other refusals (no status, no trailers), which keep it. Where:
design §5.4, §7.

### A refused answer carries its problem

*2026-11-12.*

Superseded in form by Rpc.Error read through views (2026-11-18).

`BadResponse` is `BadResponse Code Problem Response`, with `Problem =
Body Proto.Error.Error | Envelope String`: `Body` when the answer's body
is not the response message, holding the proto layer's error as it
was, and `Envelope` when what carries the body is malformed (a content
type of the protocol's that the call does not read, gRPC-Web framing,
trailers or status), as text. Three occasions led here. A JSON response
holding an `Any` of a type the client's registry lacks reached the
caller as a sentence inside elm/json's error, where every other read
names it `UnregisteredType`. A `grpc-status-details-bin` trailer that is
not base64 is a fault of the answer's envelope, not of any body, yet it
read as the same kind of text as a body that did not decode. And the
interface audit (2026-11-12) found design §5.4's "the whole problem
stays in the error" true only as text. Two reads were flattening a
structured error to text: the JSON response read (`Json.Decode.Error`
through `errorToString`, a `response_body` field's error flattened a
second time inside the decoder) and the binary one (`Proto.Error.Binary`
through `Proto.Error.toString`); they now give `Body` with the error,
the JSON one naming a registry miss as the status-detail reader does.
Connect's two content-type refusals, under either codec, and every
gRPC-Web refusal are `Envelope`. The codes stay as they were (A refused
answer carries its code). `Problem` is frozen: a new kind of framing
fault is an `Envelope`'s text and a new kind of body failure is the
`Proto.Error.Error` a `Body` holds. Doing it now costs 0.1 users nothing
more: 0.2 already changes the constructor's arity, so their patterns
change once (operator). Where: design §5.3, §5.4, §8.3.

### A Connect body without a known code takes the status's code

*2026-11-12.*

A Connect error body whose `code` is a name the protocol does not
define, `"ok"` included, or is missing or `null` beside a string
`message`, is an `RpcStatus` with source `ConnectBody`, its code
`Rpc.Code.fromHttpStatus` of the answer's status and its message and
details the body's. Before, an unknown name read as `Unknown` and a
missing or null code made the answer an `HttpStatus` error whose
message was the status text, so the server's message was lost; no
decision recorded why, and the three Connect conformance cases
(`missing-code`, `null-code`, `unrecognized-code`) were listed as known
failing. The protocol says a client receiving a non-200 answer with no
explicit Connect error code should infer one from the HTTP status.
connect-go's `connectWireError` is lenient with an unrecognized or
invalid code: it leaves the code unset, keeps `message` and `details`,
and the unset code becomes the status's. connect-es starts from an error
whose code comes from the status and replaces it only with a string
code it knows, so a missing, null, unknown or `"ok"` code keeps the
status's, the message and details read. The suite holds a client to
the same. As on 2026-11-01 (A refused answer carries its code), the
runtime follows the suite where it speaks the suite's protocol
(operator). The missing or null case counts only beside a string
`message`, so `{}` and a REST server's arbitrary JSON stay `HttpStatus`;
an integer code is still a `google.rpc.Status` body's. Such answers move
from `HttpStatus` to `RpcStatus`, which now means the server answered in
the protocol's error shape, its code stated or inferred. Where: design
§5.4, §7.

### Each protocol reads its own error forms

*2026-12-14.*

A failed answer can state its status in three forms: a Connect error
body (`"code"` a name, details as binary), a `google.rpc.Status` body
(`"code"` a number, details as proto3 JSON) and gRPC's `grpc-status`
headers or trailers. Each protocol now reads the forms its own servers
send: Connect its error body; transcoding a `google.rpc.Status` body or
the `grpc-status` headers, since grpc-gateway and Vanguard send the one
and Envoy's transcoder the other by default; gRPC-Web its trailers and
headers, on a 200 or, as Envoy's gRPC-Web filter states its own errors,
on any other status, `grpc-status-details-bin` read either way. An
answer in another form states no status: its code is the HTTP status's
(`Rpc.Code.fromHttpStatus`), its `source` `Nothing`, the answer kept.
`Rpc.Protocol.withForeignErrors` installs the reading of every form,
the behaviour before this, for a server with something in front of it
that answers in another form; a `google.rpc.Status` body's details are
still read only through a registry (Modifiers install behaviour,
2026-12-14).

The Connect protocol's rule: a non-200 answer's body is either omitted
or a JSON `Error`, and "client implementations MUST use the
HTTP-to-Connect mapping to infer a Connect error code if `Bare-Message`
is missing or malformed" (connectrpc.com `protocol.md` at 1b0584d2); it
says nothing of the other two forms. The reference clients read
neither on a Connect answer: connect-go v2.2.0 decodes a non-200 JSON
body into its wire error, whose `code` is a string, so a numeric code
fails the decode and the error is the HTTP status's
(`connecthttp/protocol_connect.go`), and it never reads `grpc-status`
there; connect-es 2.3.0 keeps the HTTP status's code unless `code` is a
name it knows, and drops the body altogether when a detail lacks `type`
and `value`, as every `google.rpc.Status` detail does
(`protocol-connect/error-json.js`). Over gRPC-Web neither reads
`grpc-status` on a non-200 (connect-go's `grpcValidateResponse`;
connect-es reads only `grpc-message`), nor does grpc-web 2.1.1. The
runtime goes beyond them only where a gRPC-Web proxy states a status on
a non-200, which Envoy does for every answer of its own
(`grpc_web_filter.cc` at v1.40.2).

Why the default changed: the code reading another protocol's form cost
every program that never meets one. On a Connect client the
`google.rpc.Status` body reader and the `grpc-status` headers with
their percent decoder are 366 to 716 B gzipped (1.0 to 1.9 KB minified;
Elm 0.19.3, terser, gzip -9, on the minimal generated clients and
Eliza); gRPC-Web drops the Connect body reader and the status body's,
566 B; transcoding the Connect body reader, 498 B. A program that names
the modifier pays 171 to 189 B more than before, for the modifier, the
protocol's own reading beside every form, and the dispatch. And a
stated status read from an
intermediary's body was attributed to the server. The cost, said in
the modifier's documentation: behind such an intermediary the code is
the HTTP status's, and so is what a retry policy judges, a 429 stating
`resource_exhausted` becoming a retried `Unavailable`. Weighed: one
modifier per form (a user wanting the `google.rpc.Status` body without
the headers saves a few hundred bytes, for three names and a matrix in
the docs; one can be added later); reading functions on the error that
the application calls afterwards, which cost nothing until called but
come after the retry policy has judged the error; keeping every form,
whose cost the registry change halved but did not remove; and a marker
for a status left unread, whose detection costs nearly what reading the
status does. Where: design §5.4, §5.1.

### Rpc.Error read through views

*2026-11-18.*

`Rpc.Error.Error` is an opaque type read in three layers: the RPC
(`code`, `message`, `details`, `source`); the HTTP exchange underneath,
`cause : Error -> Cause`, total, with `Cause = BadCall | NetworkError |
Timeout | BadStatus Response | BadResponse Response`, elm/http's own
error with the answer kept, and `httpStatus`; and the codec under that,
`protoError : Error -> Maybe Proto.Error.Error`, the problem with a body
that did not decode or a request `Any` that could not be written. The
union an application matched (`RpcStatus`, `HttpStatus`, `BadResponse`,
`NoAnswer`, with `Reason`, `Problem` and `StatusError` under it) is gone.
The runtime builds every error with public builders (`fromStatus`,
`fromCode`, `fromResponse`, `timeout`, `networkError`, `badCall`,
`badAny`, `badResponse`, `badBody`, `withMessage`), so an
error a test builds and one the runtime gives are `==`.

The point is a re-orientation: an application reads the error in the
model it already has, an RPC API's codes or a REST API's HTTP statuses,
and the union stops being a taxonomy every user must learn first. An
application's port from elm/http, carried through each shape in turn,
was the evidence: under the union its status reads had become code
reads, misrouting an edge's bare 404, 429 and 400, and its catch-all on
`NoAnswer _` read a bad header, a path value and a request over its
limit as "the server is unreachable", silently and on each new reason.
With `cause`, the elm/http body of each function came back nearly
verbatim, `BadUrl` as `BadCall` and `BadBody` as `BadResponse`, and no
branch was unreachable.

A `BadResponse` is always a 2xx. A 200 that is not the protocol's
answer, which was an `HttpStatus` error, is a `BadResponse` whose code
stays `Unknown`, as the Connect protocol and its conformance suite want,
and is no longer retried; every builder that takes an answer gives the
error the runtime would give for it, so none breaks the rule. Messages
hold no value from the request or the answer: a body that did not
decode is `bad response body` and a request `Any` `bad Any`, the
problem itself in `protoError`, and a bad URL prints no URL, so the
code that scrubbed credentials and queries from one went. A `BadCall`
or a `BadResponse` is never retried, whatever the policy's codes: the
union's retry rule excluded only a bad URL, so a request over its write
limit (`ResourceExhausted`) was retried, though it never succeeds.

Tried and lost, each as a branch an application's port compiled
against:

- **A flat union** of thirteen constructors. The examples read worse:
  Elm has no or-patterns, so every reader either named all thirteen or
  wrote `_`, which put a future status-bearing kind under "could not be
  read". It also lost the stored code a future envelope fault would need.
- **An opaque error keeping the fine facts** (the URL, the header's name,
  the sizes, the `Proto.Error`) in an internal union nobody could read.
  Built and runtime errors were then unequal, the public `Cause` and
  `Source` had to be mirrored internally, and tests needed a helper to
  compare what they could read. The facts reached users only through
  `message`, so they cost all of that and bought nothing.
- **`response : Error -> Result Cause Response`**, with the server's
  failure as `Ok`. It held the invariant in its type and removed every
  unreachable branch, but `Ok` in an error reader read as success out of
  context, and `Err (BadResponse answer)` held an answer too, so "Ok is
  the one with an answer" was not the rule. `BadStatus` beside
  `BadResponse` in a total `cause` says the same with elm/http's names.
- **`cause : Error -> Maybe Cause`**, `Nothing` for the server's failure.
  Knowing the cause was `Nothing` did not give the answer, so every
  reader of the status wrote an unreachable `( Nothing, Nothing )` arm,
  twice in that application.

`protoError` keeps the problem whole, and elm/json's `Failure` already
holds the rejected value beside its text. The package's decoders used to
repeat the value in the text (`Expecting an integer, but got "x"`), so the
full text showed it twice and no reader could leave it out. Their texts
now say what was expected and never what was found, map keys included
(the map is in the failure's value), which makes every text value-free by
construction. An application that reports a body that did not decode
walks the `Json.Decode.Error` for path and text, a dozen lines that
calling.md gives; the package ships no value-free renderer, whose path
syntax, joining of `oneOf` and wording would be choices an application
may not share. A renderer that cut each text at a separator its decoders
agreed on was built and set aside for that reason.

The name `Cause` stays, documented as what happened underneath: HTTP is
what is under an RPC. "Did the request reach the server?" and "did the
error come from it?" are a table on `Cause` in its documentation, not
readers. `Cause` and `Source` are frozen. Where: design §5.4, §8.3.

### A path value that cannot match is not sent

*2026-10-24.*

A transcoded call whose path value its variable's template cannot
match, an empty value or `notes/a/b` for `{name=notes/*}`, fails with
`NoAnswer (InvalidPathValue { field, template })` and is not sent.
Until then it went out as `GET /v1/` or `/v1/notes/a/b`. Such a request
can never succeed: it meets no route, or another method's, and the
server's bare 404 reads as `Unimplemented`, which points at the server
and hides the application's bug. A local failure names the field and
the template instead. Considered: `BadUrl` with the URL that would have
been sent, which needs no new constructor but names neither the field
nor the template, and whose message would print a URL that looks
well-formed. A constructor of its own was added while `Reason` can
still grow (the package is before 1.0), and its code is
`InvalidArgument`, the code a server checking the value gives, so code
that handles the server's refusal handles this one too. The check lives
where sending checks headers: `Rpc.toRequest` stays pure and builds the
URL, and `Rpc.checkConfig` is unchanged, since the value is the call's,
not the config's. Where: design §5.1.

### Routes are generated functions

*2026-10-24; 2026-10-25; 2026-10-27; every binding typed 2026-11-12.*

A method's HTTP bindings are generated as functions of the typed
request, one per binding (`routeGetNote0 : GetNoteRequest ->
Proto.Route.Route`), which the method holds (`Proto.Method.withRoutes`);
the query fields come from one encoder per request message in its
package's module (`queryOfListNotesRequest`), shared by every binding
taking it. The binding data and its interpreter, which until then built
every transcoded request by encoding the whole message to JSON and
reading each field back by key, stay for methods written by hand
(`Proto.Method.withBindings`), and a program that names neither carries
neither. Until 2026-11-12 they also served a binding the generator
could not type (below). With the
routes on the method, the method no longer holds its descriptor: it
holds its service's and method's names and its idempotency
(`withIdempotency`, written only when the proto declares one), and the
descriptor, with the type names and the bindings as data, is a value a
program keeps only if it names it; `Rpc.Call.procedure` gives the
Connect path, and `Rpc.Call.descriptor` is gone.

Measured in two spikes against 0.1 (`elm make --optimize`, terser,
gzip -9): the first cut made transcoded requests 48 % faster (5.6 to
2.9 us each over `Rpc.toRequest`) and bundles 3.2 to 4.8 % smaller
gzipped, the saving all in the fixed cost (the interpreter,
`Proto.Http`, the field descriptors only the bindings reached), while
each method with a wide query grew by about 1.1 KB unminified. The
second shared one query encoder per message and dropped the type
names from what the call holds: every method then cost less than or
about what its data form had, and the bundles came to 3.4 % smaller
gzipped for the notes example (870 B), 4.1 % for the live runner and
5.2 % for the route fixtures, with a request at 3.0 us. Holding the
full descriptor on the method instead cost a Connect-only notes
program 769 B gzipped, 110 B a method, for type names and bindings
nothing in the runtime reads.

Considered and rejected: a route table beside the client, the bindings
as data keyed by method, which leaves the method a pure Connect
identity. Measured on the interface redesign's spike, it saves a
Connect-only program 905 B, but costs a transcoding one 1,112 B more,
makes each transcoded request 43 to 217 % slower through the
interpreter, loses `viaBinding`'s check that the method has the
binding, and makes an application list its services. Left as a
follow-up: a table of generated JSON-level functions, smaller and
faster than the interpreter, if an application full of rules that
never transcodes appears. The price accepted: a route bug is fixed by
regenerating, not by upgrading the runtime, and the generated service
modules carry a function per binding.

2026-11-12: every binding the route resolver accepts is typed. Four
legal shapes had fallen back to the interpreter: `bytes` held as
`Bytes` in a path or query, a path through a message on a recursion
cycle, a body field of `Empty` or `Value` or on a cycle, and a body
holding a `google.protobuf.Any`. Only the last needed a design: an
`Any` is written by the client's registry, which a route function did
not have. Such a method's routes are functions of the request and its
proto3 JSON (`Proto.Method.withJsonRoutes`, the internal route union
`Typed (req -> Route) | FromJson (req -> Value -> Route)`): the path
and query from the typed request, the body from the JSON the send
already encodes once with the registry and checks for an `Any` it
cannot write. A binding the resolver accepts that the emitter cannot
type is `internal::untyped_route`, a reported bug, and the corpus case
`routes_typed_shapes` holds every shape that once fell back. Measured
on the landing branch (`elm make --optimize` on 0.19.2, terser 5.36.0,
gzip -9): the notes example 39,505 to 38,207 B gzipped (−1,298 B,
−3.3 %), the live runner −1,301 B before this change added a route
fixture (−1,257 B with it), as the interpreter, `Proto.Http` and the
field descriptors only bindings reached left every generated program;
the formerly interpreted requests are built 10 to 12 % faster for an
`Any` body and 17 % for a bytes path on the spike's fixture; the notes
example's `updateNote` with an attachment measured the same before and
after (21.8 us), its time being the `Any`'s own.

Bytes in route text are URL-safe base64, padded, in paths and queries
alike, where the interpreter wrote proto3 JSON's standard alphabet.
Tried live against Vanguard, grpc-gateway v2.33 and Envoy 1.40: every
one reads either alphabet, padded or not, in a query, and the URL-safe
one in a path, but grpc-gateway's default mux answers 404 to standard
base64 in a path, splitting on the `%2F` its `/` becomes (the route
fixture with a bytes path variable records it, under `bytes=string`,
which sends the text a field holds). A `Value` body field set to
`null` is sent as `null`; the interpreter sent `{}`, an empty struct.

Measured and left as a follow-up: one route type over the registry,
`RouteOf (Registry -> req -> Result Error Route)`, where a generated
`Any` route encodes only its body field. It saves 35 to 47 B gzipped
more and builds an `Any`-body request 28 % faster (2.21 to 1.59 us),
but two questions want a design first: reading an answer would then
build the route, which encodes the body (encode on read), and an
unencodable call's `Rpc.toRequest` needs a route it cannot build.
`withBindings` and the interpreter stay for methods written by hand:
dropping them saves a generated program nothing, since dead-code
elimination already drops them, and would cost a major and the
hand-writer's only path for an `Any` body; whether `withBindings`
stays at all is left to the review of the public interface. Where:
design §4, §5.1, §5.3.

2026-11-19: the follow-up above was built as a spike and not adopted;
both route shapes stay (A binding's response field is the method's,
below).

2026-11-27: `withBindings` is no longer exposed; the interpreter stays
as the tests' oracle (`withBindings` unexposed, below).

2026-11-24: a typed route never ran the request's encoder, so once a
JSON write could refuse a value, a refusable value in a path, a query or
a typed `Value` body went out unchecked while the same value in a JSON
body was refused. A send over JSON now writes the request's JSON once,
before it builds any route, and refuses a request that has none; path
and query text use the JSON forms, so the one check covers every
binding, and a route with no body keeps printing them unchecked behind
it. A route whose body holds a value the write can refuse takes the JSON
the check wrote (`withJsonRoutes`), as an `Any` body did, since only that
write gives the body; a `Value` body joins them, read by
`Proto.Route.jsonValueField`, which keeps a `NullValue`'s `null` where
`jsonField` reads an unset message as `{}`. The JSON shape was not widened
to every route of a refusable request: a route with no body, or with a
body nothing in it can refuse, has its own writer. The cost is one JSON
encode per call over a typed route that did not need one, a `GET`
(Accept on read what the wire admits, refuse on a JSON write, above,
has the figures). Considered: JSON routes
for every refusable request (the first build of the encoder had them),
which makes a `GET` of a message holding a `Timestamp` take the JSON it
does not use and changes those methods' route types for nothing the
check does not already give.

### `withBindings` unexposed

*2026-11-27.*

`Proto.Method.withBindings`, which gave a method its routes from
`Proto.Http` bindings read over the request's proto3 JSON, is no longer
exposed. The function stays in the package, in
`Proto.Internal.Binding` beside the binding types, with the interpreter
it calls merged in from `Proto.Internal.Interpret`, so the package's
tests keep it as their oracle: `tests/RouteShapesTest.elm` holds every
generated route to it, and the transcode tests build methods with it.
`Proto.Http`, the descriptor's bindings and `Proto.Method.bindings` stay
as they were; a method written by hand gives route functions of its own
to `withRoutes` or `withJsonRoutes`. Why: generated code has not called
it since routes became generated functions (above); writing transcoded
methods by hand beside a code generator is not a need users have
shown; and with it exposed there were two implementations of
transcoding, the generator's route functions and the interpreter, that
had to be kept in step as a promise to users rather than as a test.
Readers for the binding data (taking a `Binding`, `Segment`, `Body` or
`Param` apart) are deferred: the sub-types are opaque, so readers can
be added in any minor once someone needs them.

This reverses the November interface audit (2026-11-12), which said to
leave `withBindings`: it saved a generated program nothing, it was
no longer the only path for an `Any` body, and dropping it would make
0.1 hand-writers rewrite their methods as route functions. They must
rewrite them anyway, since 0.2 changes every method builder
(docs/migrating.md), and `withBindings` never shipped: it is new in
0.2, so removing it now costs no released user anything, while removing
it after 0.2 would take another major. Where: design §3.1, §4, §5.2,
§5.3.

### A binding's response field is the method's

*2026-11-19.*

A binding's `response_body` field is data on the method, set per
binding by `Proto.Method.withResponseBody n "field"`, which generated
code writes after `withRoutes` or `withJsonRoutes` for each binding that
has one and `withBindings` reads from each binding's data;
`Proto.Route.Route` no longer holds it. Why: reading a transcoded
answer needs only the response field, but with the field in the route,
the plan built the request's route to find it. A typed route was built
eagerly for every plan, `Rpc.readStringResponse` included, encoding a `body: "*"`
request whole; a route from JSON was built over `null`, on read and on
every send. Measured against main (`elm make --optimize` on 0.19.3,
terser 5.36.0, gzip -9; Node 24, medians of 21 alternated rounds, three
repetitions): reading a transcoded answer 12 to 14 % faster for a GET,
17 to 19 % for a `body: "*"` POST and 24 to 25 % for a method whose
bodies hold an `Any`; building that method's request 18 to 20 % faster
(4 to 5 % when it holds an `Any`, whose conversion dominates); every
other request and Connect unchanged within noise; bundles 5 to 29 B
smaller gzipped. The cost is a major: `Route` loses a field and
`withResponseBody` arrives, and a method written by hand with route
functions and a response field needs the new call.

Considered and rejected: one route shape, `Registry -> req -> Result
Proto.Error.Error Route`, in place of the two (`withRoutes` of `req ->
Route`, `withJsonRoutes` of `req -> Json.Encode.Value -> Route`), which
the previous entry left as a follow-up. A spike built it whole
(generator, runtime, corpus, docs; `just check` and `just live`
passed). It needed this response-field modifier anyway, since reading
an answer would otherwise build the route and encode its body; an
internal stand-in registry mode, so that `Rpc.toRequest` could still show
a call whose route fails on an `Any` the registry cannot write; and a
`Result` and an `Ok` in every route function, `Any` or not. It built a
request whose method reaches an `Any` 25 to 28 % faster, but every
ordinary transcoded request 4 to 10 % slower, and bundles moved by −20
to +85 B gzipped. The paragraph that explains routes to a user came out
the same length, trading one special case (the second shape) for two
(the `Err` only an `Any` body gives, and the response field elsewhere).
So the two shapes are frozen, and only the response field moved.
Where: design §4, §5.2, §5.3.

### Protocol and client, indexed by codec

*2026-10-27; the codec tags moved to a public leaf, `Proto.Codec`, on
2026-10-30, because the package site showed `Proto.Method`'s signatures
naming `Proto.Internal.Codec.Json`, a module it does not document. The
`Rpc` aliases stay, the names an application writes. The generator
option written `codec=` below was `wire=` from 2026-11-12, default
`both` (Wire chosen by the client, not by import), and is `codec=`
again since 2026-11-27, its binary value `binary` (The option is
`codec=` again). Since 2026-11-27 the tag `Rpc.Proto` is `Rpc.Binary`
and `connectProto` is `connectBinary` (Binary is the word for the
binary format).*

The config record and `Rpc.Transport` are replaced by two opaque
types: `Rpc.Protocol codec` (`connect`, `connectProto`, `transcode`,
with `withConnectGet`, `withMaxGetUrl`, `withReadMaxBytes`,
`withWriteMaxBytes`), which holds its data and the top-level functions
that build its requests and read its answers, and `Rpc.Client codec`, a
protocol with a base URL, headers, timeout, credentials and retry.
Methods, calls, protocols and clients carry a phantom codec, `Rpc.Json`
or `Rpc.Proto`; generated calls are `Rpc.Call Rpc.Json`,
`Rpc.Call Rpc.Proto`, or free in it under `codec=both`. A client of one
codec sending a call generated without it is a compile error where it
is sent, so `MissingCodec` and `withCodec` go, and with them the run-time
dispatch every program paid for. The tags are defined in a leaf module,
`Proto.Internal.Codec`, since `Proto.Method` indexes by them and cannot
import `Rpc`; `Rpc` aliases them, so annotations and compiler errors
read `Rpc.Json`.

Measured on the interface spike against the stack it started from
(`elm make --optimize`, terser, gzip -9): 1.4 to 1.9 KB gzipped
smaller on every program, the send path equal or faster, transcoded
requests 25 to 44 % faster (a call's JSON is encoded only when a
builder sends it whole), and the reading of a tiny answer 0.05 us
slower. Considered and rejected: a client over the old config, which
keeps the dispatch and `MissingCodec`; generating every codec and
choosing by import, which at 300 messages makes `codec=both` take 2.3
times `codec=json` to compile (on the synthetic package whose types nest
in one chain; the depth, not the codecs, sets that time: "No
table-driven binary merge", 2026-10-30); a `dynamic` protocol chosen at run time,
which would bring back the error the types remove (an application that
switches codec at run time holds two clients). `Rpc.Client.problems`
stays: whether a client's problems can be ruled out by construction is
revisited before 1.0. *2026-11-13:* revisited, and removed rather than
built in (No client check: bad input fails the call). Where: design §2,
§5.1, §5.2, §5.3.

### No client check: bad input fails the call

*2026-11-13.*

`Rpc.Client.problems` is removed, and nothing takes its place:

- A base URL holding `?` or `#` makes every call fail unsent with
  `NoAnswer (BadUrl url)`, as it did, and a URL the browser refuses
  comes back from elm/http as `BadUrl`. The syntactic check does not
  grow.
- A header a request cannot carry fails the call unsent with
  `NoAnswer (BadHeader name)`, as it did.
- `Rpc.Protocol.withReadMaxBytes` and `withWriteMaxBytes` given a value
  below 1 mean no limit, as connect-go's 0 does, where before such a
  limit refused every body. The modifier then installs nothing, and
  removes a limit set earlier, so the protocol is `==` to one never
  limited and carries no check at run time.

The check covered three things, and each is already a value at send,
reaching the code that handles every other failure. A URL cannot be
validated without a request: the check could find a `?`, never a
wrong host or prefix, so it promised more than it gave. A limit below
1 was a trap the check existed to warn about; reading it as no limit
removes the trap. Ruling the three out by construction, which the
roadmap held for 1.0, was weighed and dropped for the same reasons: no
bad input sends a wrong request, and only a request shows whether a
base URL is right. Where: design §5.1, §5.2.

### Fillers, not optional halves

*2026-10-27; on 2026-11-07 which halves are real stopped being data on
the method: `Rpc.Call.viaBinding`, `requestJson` and `toJson`, and
`Proto.Method.encodeRequest` and `responseDecoder`, take a JSON call or
method, so the codec carries the fact once and `Proto.Method.hasJson`
and the method's flags went.*

A method holds both codec halves always: the half its builder was not
given is a leaf filler, `\_ -> Json.Encode.null` with a failing decoder,
or `\_ -> Bytes.Encode.unsignedInt8 0` with `\_ -> Nothing`, which no
protocol of the method's codec calls. The binary half holds the
request's encoder, not its bytes, so only a binary protocol's functions
run elm/bytes. Measured on the spike against `Maybe` halves with an
internal error for the pairing the phantom rules out: 153 to 194 B
gzipped smaller, and the two-way case on the wire kind costs 18 to 93 B
over a runtime with no bytes wire at all, against 195 to 250 B with the
`Maybe` branches. The filler encoder must be a constructor:
`Bytes.Encode.sequence []` measures widths and brings elm/bytes' kernel
(590 B gzipped on a minimal program). What is given up: an impossible
pairing, unreachable through the builders, would read as an ordinary
decode failure, not as the broken invariant. Which halves are real
was data on the method, read only by what reported on it, never by
sending, until the readers were typed at `Json` (above). Where: design
§4, §5.2, §5.3.

### Modifiers install behaviour

*2026-10-27.*

A modifier that changes how a request is built or an answer read
installs the function that does it: `withConnectGet` the GET builder,
`withReadMaxBytes` and `withWriteMaxBytes` the limit checks, and
`Rpc.Retry.on` the policy's math. A program that names none carries
none of their code: 137 to 202 B gzipped for the GET, 238 B for the
limits and 355 to 462 B for the retry math, out of a minimal program.
Two rules make it safe. Each installing modifier also writes a data
field that sorts before the function fields, so `==` on two clients
answers at the data before it could reach a function, on which Elm
throws; clients built alike hold the same top-level functions and are
`==` (checked over every protocol, in tests and in an `--optimize`
build). 2026-11-13: with one exception the interface audit's test
found. A registry built where the client is (`Proto.Registry.empty |>
register m`) holds fresh functions per `register`, so two clients built
alike that way throw on `==`, and so do two that differ only in retry
or timeout, since the compiled record compares `registry` before them.
A registry that is a top-level value, or a union of top-level values,
compares fine. Elm can hold the codecs of different message types in
one table only behind functions, so the promise is qualified in the
docs rather than the registry changed.

2026-11-19: the rule above relied on the compiler writing a record's
fields in alphabetical order, which Elm 0.19.0 to 0.19.2 do and 0.19.3
does not (it orders them by length first, so `wire` came before
`options` and `==` on two protocols differing in a modifier threw). The
order now comes from positions: a protocol is `Protocol data wire`, a
client `Client data protocol retry registry`, a policy was already
`Retry Policy Math`. The order of a constructor's arguments is part of
the language; that `==` compares them in that order and stops at the
first that differ is how elm/core's code works, far steadier than a
field order but not guaranteed, so the tests CI runs under the supported
compilers are the backstop. The registry is last, so the exception
narrows to two clients alike but for a registry built in place each;
differing in retry or timeout, they now compare unequal. Every program
grows about 115 B minified and changes by at most a few tens of bytes
gzipped, and each modifier's code still stays out of a program that
names none.

Each installed binary check measures with the wire's `width`,
so a JSON program naming a limit reaches no `Bytes.width`, which would
bring elm/bytes' kernel (989 B before this rule). `withConnectGet` is a
no-op off Connect, so it is one modifier for either wire; a JSON GET
program carries the binary builder it installs too, about 110 B.

2026-11-19, corrected: the width rule covered `Bytes.width` but not
`Bytes.Encode.encode`, which the binary write check and the binary GET
builder called themselves, so a JSON-only client naming
`withWriteMaxBytes` or `withConnectGet` carried elm/bytes' kernel from
the first commit of this design on (5c4439af); the figures above match
no JSON-only program at that commit, and were likely measured on one
that already held elm/bytes. Now everything binary a modifier installs
reaches elm/bytes through the wire (`encode`, `encodedWidth`, `width`,
which only a binary constructor names), and `just json-only-check`
fails when a JSON-only client naming every modifier links the kernel.
Measured on a minimal `wire=json` client (Elm 0.19.2, terser, gzip):
`withConnectGet` +277 B (was +1,054), `withWriteMaxBytes` +215 B (was
+987), both limits +267 B (was +1,044), `withReadMaxBytes` +211 B; a
binary program pays about 20 B gzipped for the two wire fields, and a
proto client's modifiers cost what they did.

2026-12-13: the limits' error texts went behind the modifiers too. The
read check builds its error itself and the write check gives the
message of the request it refuses, so the readers and the plan name no
wording. A program that sets no limit is 116 to 133 B smaller gzipped
(Elm 0.19.3, terser, gzip -9); one that sets a limit is 14 to 45 B
smaller too, the size no longer travelling as a record.

2026-12-13: the policy's math also holds the clock (`Time.now`, whose
kernel elm/time brings whole) and the bounding of an attempt's request
by what is left of a deadline, which the loop and the attempt reach only
through a policy. Policies built alike still hold the same math record,
so `==` holds as before. A program that builds no policy is 155 to
182 B smaller gzipped; one that does pays 80 to 124 B minified, 34 to
59 B gzipped, for the two fields and the dispatch.

2026-12-14: `Rpc.Client.withRegistry` installs the reader of a
`google.rpc.Status` body's details with the registry. Those details are
proto3 JSON, and converting one to the binary an `Any` holds needs the
registry's entry for its type, so a client given no registry could only
ever read each as `UnregisteredType` (or, malformed, its `BadJson`); yet
every program carried the converter, `Proto.Json.Decode.any` and the
registry's conversion, for that one use. A client now starts with a
reader that looks at a detail's `"@type"` alone and gives what the
empty registry gives, for every input (the test compares the two over
the malformed kinds too), and `withRegistry` installs the converting one.
Given the empty strict registry it installs nothing, since that table
reads as the client's own reader does, so such a client stays `==` to one
never given a registry; otherwise it sets `registered` in the client's
data, which `==` meets before the reader, the last part. Measured (Elm
0.19.3, terser, gzip -9) on the minimal generated clients, Eliza and a
transcoding client: a program that sets no registry and whose messages
hold no `Any` is 597 to 618 B smaller gzipped (about 2.1 KB minified); one
whose messages hold an `Any` keeps the conversion for its own use and
pays 24 to 28 B for the reader beside it; one that sets a registry pays
47 to 102 B (the notes example 226 B), 335 to 357 B minified, for both
readers and the test for the empty table.
`just pay-for-use-check` fails when a generated Connect client with
neither links the conversion. Weighed: leaving the details unread
(`[]`) without a registry, smaller still, but `details` and the docs
name `UnregisteredType` as the hint to register the type.

Where: design §5.1.

### `codec=proto`

*2026-10-27; on 2026-11-07 the option came to say only how the methods
are wired, every message having both codecs (Binary is the Any's
canonical form), and the builders became `init`, `initJson` and
`initProto`. On 2026-11-12 the option became `wire=`, default `both`,
and `codec=binary`'s diagnostic went with `codec=` (Wire chosen by the
client, not by import). On 2026-11-27 this entry was reversed in part:
the option is `codec=` again and its binary value `binary`, the tag
`Rpc.Binary` and the builder `initBinary` (Binary is the word for the
binary format; The option is `codec=` again).*

The generator's option value for the binary codecs alone is `proto`,
the name of the tag its calls carry (`Rpc.Call Rpc.Proto`) and of the
codec on Connect's wire (`application/proto`), where it was `binary`.
`binary` is refused with a diagnostic that says it is now `proto`,
rather than accepted as an alias, so that one spelling is written. The
builders are named alike, `Proto.Method.json`, `proto` and `both`, and
take the service's and the method's names first, so that a generated
call reads as its Connect path before its codecs. A route function binds
each path value to a local named for its field's JSON path (`name_`,
`noteName_`), where it bound `value0_`. The
registry's `binaryRegistry` and `Proto.Registry.withBinary` keep their
names for now. Where: design §3.10, §6.

### Wire chosen by the client, not by import

*2026-11-12; on 2026-11-27 the option became `codec=` again, its binary
value `binary` (The option is `codec=` again). The rest stands: one
call value per method, the client fixing its codec.*

A method keeps one generated call value, free in its codec under
`wire=both`, and the client it is given to fixes the wire: an
application never picks among call values for one method, so there is
one name to import, find and read. The generator option that says what
a method's calls are wired with is `wire=` (CLI `--wire`), where it was
`codec=`: since every message has both codecs (Binary is the Any's
canonical form), the option no longer says which codecs exist, only what
each method's `Call` is wired with. `codec=` never shipped in a release,
so it is an unknown option like any other, with no alias and no
migration, and the diagnostic for its old value `binary` went with it.
The runtime keeps the word: `Rpc.Call codec req res`, `Proto.Codec.Json`
and `Rpc.Json` name what they are, and codec is Connect's own word for
the JSON and binary axis; only the generator option moved.

`both` is the default, so that a new application never meets a call its
client will not send until it goes looking for the option: `json` and
`proto` are an opt-in for an application that speaks one codec, narrower
call types in exchange for leaving the other codec's code behind each
call out of its bundle. Measured on the notes example's `Main.elm`, a
JSON client (`elm make --optimize`, Elm 0.19.2; terser 5.36.0
`--compress --mangle`; gzip -9): 39,428 B gzipped under `wire=json`,
39,504 B under the default, 76 B more (125,467 B and 125,516 B
minified). The cost is small because a message's typed value is built
from both its codecs, so a JSON program that names typed values carries
most of the binary codecs already.

2026-11-13: that figure is the notes example's, the case where the
default costs least. A minimal JSON-only client, one generated call
over Connect JSON, is 7.2 KB gzipped (40 %) larger under the default
than under `wire=json`, and starts 1.3 ms later (parse and init to its
first `Cmd`), all of it the binary half on the call, as the 0.2
performance review measured. The default stays `both` for the reason
above, a call that goes to every client without an option to find
first, and `wire=json` is the documented opt-out (generator.md,
calling.md). Considered and declined: "primitives as an argument",
generated codecs taking the runtime's binary (or JSON) primitives as a
parameter, so that a JSON client would carry no binary runtime and the
reverse. It costs an extra argument on every codec call and churns
names that only generated code uses, for bytes `wire=json` already
gives back.

The road not taken was a calls module per wire beside each service's
module, `Notes.V1.NotesService.Json` and `.Proto`, chosen by import with
no free-codec call. Its spike, kept under the tag
`archive/gen-service-wire-modules`, measured a cold build within noise,
the notes example's JSON bundle 3 B gzipped larger, a `both` build
importing only `.Json` identical to `json`, and a consumer migration of
21 hand-written files (+257/−214), with the live runner's dispatch
tables duplicated per build. An earlier spike, with two call values per
method in one module, had left the JSON bundle byte-identical too. Both
cost the application a choice per method for no bytes, where one value
costs nothing to choose. Where: design §3.10, §4; calling.md, "Choosing
the codec".

### Binary is the word for the binary format

*2026-11-27.*

The protobuf binary format went by four words in public and generated
names: Binary (`Proto.Binary`, `Proto.Message.decodeBinary`,
`Proto.Error.BadBinary`), Bytes (the generated `encodeNoteBytes`,
`decodeNoteBytes`, `mergeNoteBytes`, `mergeNestedNoteBytes`), Proto (the
tag `Proto.Codec.Proto` and its alias `Rpc.Proto`,
`Proto.Method.initProto`, `Rpc.Protocol.connectProto`, the option value
`wire=proto`) and Wire (the option `wire=` itself, beside
`Proto.Error.InvalidWireType` and `Proto.Internal.Binary.Wire`). Binary
is now the word in every identifier: `Proto.Codec.Binary` and
`Rpc.Binary`, `initBinary`, `connectBinary`, `encodeNoteBinary` and the
rest, and `codec=binary`.

This reverses `codec=proto` (2026-10-27) in part. That entry took
`proto` because it was the name of the tag the calls carry
(`Rpc.Call Rpc.Proto`) and of the codec on Connect's wire
(`application/proto`). The first reason is circular once the tag is
renamed; the second is Connect's naming, which elm-connect keeps where
it speaks Connect but need not take into its own identifiers. Against
it: `Proto` is also the package's namespace, so `Proto.Codec.Proto`
and `Rpc.Error.protoError` (an error of the `Proto` layer) used one word
for two things, and a program over protobuf binary met four words for
one format. "proto" stays where it is Connect's literal name for the
codec: the content types (`application/proto`,
`application/connect+proto`, `application/grpc-web+proto`), the
`"proto"` that `Rpc.Protocol.codec` and `Rpc.Trace.codec` report and
the `"codec"` key of their `toJson` renderings, whose docs now say it is
Connect's name, and the Connect conformance suite's codec setting in the
live suite. "Bytes" is kept for an elm/bytes value (`Rpc.readBytesResponse`,
`Rpc.Body.bytes`, `Proto.Any.bytes`, `Proto.Bytes`, the scalar codecs
`bytes` and `bytesAsBytes`, the `bytes=` option, and the limits
`withReadMaxBytes` and `withWriteMaxBytes`, which count bytes). "Wire"
is kept for the byte level of the binary format
(`Proto.Internal.Binary.Wire`, `InvalidWireType`, the wire type), so the
runtime's internal union for the JSON-or-binary choice,
`Rpc.Internal.Protocol.Wire = Text TextWire | Binary BinaryWire`, is
`Functions = Text TextFunctions | Bytes BytesFunctions`, after the body
kinds `Rpc.Body` pairs publicly. "Codec" keeps its meaning, an encoder
paired with its decoder, with the type parameter `codec` saying which;
`Proto.Codec` and quickstart.md define it where a reader first meets it.

`Rpc.Protocol.connectBinary` is the one name open to revisiting, since
Connect itself calls this codec `proto`; it was taken so that no public
name uses Proto for the format. The generated suffix `Binary` keeps
`naming::codec_collision`, which now meets a type named `FooBinary`
beside `Foo`; `FooBytes` beside `Foo` meets nothing (`codec_name_bytes`
case). None of the old names shipped: 0.1.0 had no binary codecs, so
there is no alias, and migrating.md lists the names a pre-release build
of `main` used. Generated code changes in these names and the options
header alone. Entries dated before this one keep the names they were
written with. Where: design §3.7, §3.10, §5.1, §5.3; generator.md;
calling.md. *2026-12-11:* an enum's number conversions no longer take
the suffix, so `naming::codec_collision` meets a type `FooBinary` only
beside a message or oneof `Foo` (An enum's number conversions are `numberOf<Enum>` and `numberTo<Enum>`).

### The option is `codec=` again

*2026-11-27.*

The generator option `wire=both|json|proto` (Wire chosen by the client,
not by import) is `codec=both|json|binary`, CLI `--codec`. Its value is
the `codec` type parameter of the calls it generates,
`Rpc.Call codec req res`: `json` gives `Rpc.Call Rpc.Json`, `binary`
`Rpc.Call Rpc.Binary`, `both` a call free in it. So it takes the
parameter's word, and "wire" is left to the byte level of the binary
format (Binary is the word for the binary format). The 2026-11-12 entry
moved off `codec=` because, once every message had both codecs, the
name read as saying which codecs exist. That reading is answered where
the option is described rather than by another word: its doc comment,
the CLI's help, generator.md and design §3.10 say that it decides the
codec each method's calls are typed at, and so which clients send them,
and that every message has both codecs whatever it says. `wire=` never
shipped, so, as with `codec=` then, it is refused rather than aliased,
so that one spelling is written: `wire=` is an unknown option and
`codec=proto` an unknown value, each with the standard diagnostic.
Where: design §3.10, §6; generator.md; migrating.md.

### gRPC-Web as a protocol

*2026-10-28; `Protocol Proto` and `connectProto` below are
`Protocol Binary` and `connectBinary`, and the `Binary` wire is the
`Bytes` functions, since 2026-11-27 (Binary is the word for the binary
format).*

Unary gRPC-Web is `Rpc.Protocol.grpcWeb : Protocol Proto`, a protocol
of its own beside `connect`, `connectProto` and `transcode`, rather than
an option of Connect. It shares only the URL with Connect: it has no
GET, speaks protobuf binary alone, and carries its own timeout header
(`grpc-timeout`) and its own error channel (a trailers frame in the
body, or headers when there is no body). As an option of `connect`, a
JSON codec and `withConnectGet` would be meaningless combinations; as a
protocol, its type rules JSON out and the GET modifiers leave it as
they leave `transcode`. Text mode (`application/grpc-web-text`) is not
built: XHR sends and reads binary bodies.

Its builder, reader and timeout format are top-level functions only the
`grpcWeb` value installs in its `Binary` wire, and `Send.plan` keeps one
`case` on the wire kind, so a program that never names `grpcWeb`
carries none of it. The first prototype, on the 0.1 transport and
config, made them closures of the method's bytes path: every program
with binary codecs paid about 1.1 KB gzipped for gRPC-Web whether it
used it or not, and a JSON-only one 197 B for the dispatch. Hung off
the protocol value, the interface spike measured 0 gRPC-Web definitions
in programs that do not name it and +560 B gzipped on the notes example
over protobuf binary that does. Measured on the landed protocol against
its base (`elm make --optimize`, terser, gzip -9): Eliza and a notes
program over Connect, as JSON or as protobuf binary, are the same bytes
with it as without; naming it costs 689 B on the notes program and
1,476 B on Eliza's, 894 B of which is the `google.rpc.Status` details
decoder that the notes program already carries. Where: design §5.1,
§5.3 (gRPC-Web), §7.

### Internal runtime modules by protocol

*2026-10-29; `Rpc.Internal.Http` split by job, 2026-11-27;
`Proto.Internal.Binary.Wire`, 2026-11-27.*

The runtime's internal modules are one protocol, one module:
`Rpc.Internal.Connect`, `Rpc.Internal.Transcode` and
`Rpc.Internal.GrpcWeb` each hold every function `Rpc.Protocol`
installs for that protocol, builders and readers alike;
`Rpc.Internal.Status` reads a failure's status into an `Error`
whatever the protocol; `Rpc.Internal.Http` what every builder shares,
the read and write limits, and what elm/http accepts; and `Rpc.Internal.Plan`, which was
`Rpc.Internal.Send`, is the one place a method's codecs meet the
protocol's functions. The split was by phase, request builders in
`Rpc.Internal.Wire` and answer readers in `Answer`, until gRPC-Web
landed with its framing and reading in a module of its own and thin
installed wrappers back in the other two: the tree then ran on two
axes, and gRPC-Web had three homes. gRPC-Web's module set the shape,
and the other protocols follow it, so a protocol's code is in one place
and a new protocol adds a module rather than a section in two. The move
changes no definition: an unoptimized build of the examples is the same
text with the moved names renamed, and an `--optimize` build differs
only in which short names the compiler gives record fields, which
follows module names. A module named `Answer` held what every reader
shared until the same pass dissolved it, so that each internal module's
name says what it holds: the read limits and the checks applying them
joined the write limits in `Http`, Connect's content-type reading went
to `Connect`, and what remained, a failure's status read from any
protocol's error shapes, is `Rpc.Internal.Status`.

`Http` then held four jobs, and gRPC-Web imported `Connect` for two
helpers that were not Connect's. It is now three modules, by the same
rule that a name says what a module holds: `Rpc.Internal.Http` is the
elm/http adapter and the checks that say whether a request can be sent;
`Rpc.Internal.Limit` the read and write limits; and
`Rpc.Internal.Envelope` what the protocols share around a message,
which took the procedure URL and the content-type reading from
`Connect` and the header lookup from `Status`, and sits below both, so
a protocol's module imports another's only for what is that protocol's
(transcoding's implicit route is Connect's POST). The alternative,
leaving the shared helpers in `Connect`, keeps every protocol's module
depending on one protocol's. This move changes no definition either:
the examples' `--optimize` builds hold the same definitions under the
new module names. Where: design §5.2.

`Proto.Binary` held three things: the codecs generated code names, the
message loop, and the reading and writing of values as bytes, which
referred to nothing above it. That last part is
`Proto.Internal.Binary.Wire`, by the same rule and again without
changing a definition. Its name is the wire level of the binary format,
as Go's `protowire` is, and is qualified by `Binary` because `Wire`
alone then meant something else here: `Rpc.Internal.Protocol.Wire`
and the generator's `wire=` were the choice between JSON and binary, and
`Rpc.Internal.Wire` above was a third thing. Since 2026-11-27 those two
are `Rpc.Internal.Protocol.Functions` and `codec=`, so that "wire" in
a name means the byte level of the binary format alone (Binary is the
word for the binary format); the qualified name stays, the one the
module already has. Where: design §5.5.

### Descriptors apart from the registry

*2026-11-02.*

`Proto.Registry` held two things in one type: the descriptors by full
name, which serve reflection and resolve the message names a
descriptor only mentions, and the codecs an `Any` holding JSON alone is
written as binary with. The descriptors are now `Proto.Descriptors`,
type `Descriptors`, and each generated package's `registry` is
`descriptors`; `Proto.Registry` keeps the codecs alone, the table an
`Any` resolves through. Generated code already kept them in two values
(`registry` and `binaryRegistry`) so that a program using one keeps
nothing of the other; two types say so, and leave the codec table free
to change shape without touching reflection. The names follow the
split other runtimes make between a pool of descriptors and the types a
message resolves through: Go's `protoregistry.Files` and `Types`, C++'s
`DescriptorPool` and `TypeResolver`, protobuf-es's `FileRegistry` and
`Registry`. `descriptors` is all lowercase like `registry` was, so no
generated prefix and type name takes it, and `registry` stays free on
the same terms. Where: design §3.9.

### Binary is the Any's canonical form

*2026-11-07.*

An `Any` is a type URL and its message's protobuf binary, as in Go,
Java and protobuf-es: one type, `Proto.Any.Any`, with no codec phantom
and no `*Json` twins (`pack`, `packWith`, `is`, `typeUrl`, `typeName`,
`bytes`, `unpack`, `tryUnpack`, `toJson`, `describe`). Proto3 JSON is a
projection through a registry, strict both ways as protojson is: an
`"@type"` the registry lacks fails the read, naming the URL, and an
unregistered type fails the write, `UnregisteredType`. `Message a`
lost its phantom too: every message has both codecs (`Proto.Message.init`,
`initWith` for one whose JSON codecs take a registry), and every
package gets its binary codecs, typed values and `registry` whatever
`codec=` says, which now says only how the methods are wired. `Problem`
holds only the constructors that can happen, each saying what the user
does about it (`TypeMismatch`, `InvalidProto`, `UnregisteredType`, and
`UnwritableAny` for an `Any` nested in another, whose own problem the
outer entry cannot name, since `Proto.Message` cannot import
`Proto.Any`).

The alternative was the typed `Any codec` drafted first: an `Any Json` holding
proto3 JSON under `codec=json`, an `Any Proto` holding binary under
`proto` and `both`, with `packJson`, `unpackJson` and the rest. The
spikes measured both. A `codec=json` program that reaches no `Any`
compiles to the same bundle whichever design, binary codecs and typed
values being dead code (within 2 B gz on synthetic packages of 100 and
300 messages, compile time within 1.3×). The floor, a json-wired
`getNote` over Connect, is 626 B gz smaller in the base (15,857 B
against 16,483 B), since it never converts a detail's bytes to JSON.
The reading is strict as protojson's. The cost, accepted, falls on
programs that hold an `Any` and speak JSON: they carry the table they
convert through (about 14 KB gz on a 31-message package, about 50 B
gz a message, half of it binary machinery), and each operation on a
message holding an `Any` costs 43–58 µs instead of 1–3 µs, 15–39×
slower, the JSON-to-binary round trip through base64 and elm/bytes.
A lenient registry that holds an unknown type as JSON landed after it
(Lenient registries hold JSON-only payloads); a cache of the JSON beside
the binary was spiked and dropped (An Any has one shape, so `==` is
exact). The default stays strict (design §1.2's rule: correctness first,
the cheaper or laxer reading an opt-in). Where: design §3.5, §3.10,
§5.5.

### An Any has one shape, so `==` is exact

*2026-11-09.*

Under a strict registry an `Any` has one shape, the base64 text of its
binary, however it was read or packed, so `==` compares content exactly.
A cache of the JSON beside the binary was built and dropped: it made
writing a JSON-read `Any` back as JSON about 40× faster, but Elm's `==`
walks every field, so two shapes for one message broke `==` on the
`Any`, on every generated message that reaches one through any field and
on every application model holding one, and per-message equality
functions are not a library a user can trust by default. A lenient
registry's JSON-alone `Any` is the one exception, and an opt-in (below).

### Lenient registries hold JSON-only payloads

*2026-11-07.*

`Proto.Registry.lenient` marks a registry so that a proto3 JSON read of
an `Any` of a type it lacks holds the `Any` as its JSON alone instead of
failing. Such an `Any` is written back as JSON as it arrived, unpacks
with its message's JSON decoder, has no binary (`Proto.Any.bytes :
Any -> Maybe Bytes`, `Nothing` for it), and is written as protobuf
binary as its type URL alone. That write loses the message, and is the
accepted cost: a program that passes `Any`s along over JSON loses
nothing, and one that sends them over binary tests `bytes` first or
registers the type. The read keeps the loss to the JSON-alone state: a
registered type is read strictly first and is held as JSON alone only
when an `Any` inside it is unknown, and `pack` holds a message holding
a JSON-alone `Any` as JSON alone, so an `Any` whose `bytes` is `Just`
never has binary that dropped something, but for the one edge design
§3.10 names (a message holding an `Any` of each state).

It is opt-in because the strict reading is protojson's, and a type
the program never registered is more often a mistake than a choice; a
lenient registry makes the miss silent. Its documentation is the
place a program learns the trade: when it is safe (passing through,
reading a few types by their typed values), what it costs (the lossy
binary write), and that the failure it removes is `UnregisteredType`.
It is on the registry, not on the client, because the registry is
what every read takes, at any depth: a decoder given a lenient table
reads its nested `Any`s leniently whatever calls it, `Proto.Json`
codecs used without a client included, and a union carries the mark,
lenient when any side is, so a lenient piece cannot be dropped by
composing it with a strict one. A client knob would cover only the
client's reads. `Proto.Any.bytes` became a `Maybe`: the binary
canonical `Any` was not released with `bytes : Any -> Bytes`, so this
breaks no release, but adding the state after one would have been a
major. `==` compares two JSON-alone `Any`s by Elm's structural equality
on their JSON, which is not protobuf's equality (one written with its
defaults differs from one without), and never finds one equal to an
`Any` holding binary, since without a registry the two cannot be
compared: the documented exception to one shape, which a strict
registry never produces. Weighed: a lenient flag on the client
(misses `Proto.Json` reads), a `{"type", "value"}` fallback (a form
readers refuse), and leaving the state out (a transcoder's
`google.rpc` details then need `Proto.ErrorDetails.registry`, which
stays the strict way to read them). Measured: the state costs every
program bytes, the no-`Any` floor 98 B gz (15,343 → 15,441) and the
notes example over JSON 178–203; the notes
example over JSON given `Proto.Registry.lenient Proto.Registry.empty`
instead of its table is 30,409 B gz, against 33,897 with
`Notes.V1.registry` alone and 36,516 with its full table, since no
entry and none of their codecs are reached; and reading a 1 KB `Any`
through that lenient empty table took 3.4 µs, unpacking it 3.7, against
62–76 for the strict read. Where: design §3.10, §3.5, §5.4.

*2026-11-13:* a JSON-alone `Any` written as JSON now answers to the
registry it is written through: one with an entry for its type reads
the JSON as that message and writes it as held, and a strict one
without an entry refuses it as `UnregisteredType`; only a lenient
registry without an entry writes it unread, as every registry did
before. Writing it unread through a strict registry let JSON never
checked against its type, read leniently elsewhere, leave a program
that asked for strictness, and a type it had registered gained it no
check. Passing `Any`s along through one lenient registry, the case
above, is unchanged.

*2026-11-23:* the lenient read of an `Any` whose strict read failed is a
check: its binary is dropped and the `Any` is held as its JSON. Each
`Any` inside it was read strictly first and then leniently too, as any
lenient read does, so a chain of `Any`s whose innermost type the
registry lacks was read about depth²/2 times, some 5,000 level
conversions at the limit of 100. The check now reads under a third,
internal state of the registry, in which an `Any` is read leniently at
once: whether the read succeeds is all that is kept, and a strict read
that succeeds implies a lenient one that does, so the outcome is the
same and every `Any` is read at most twice. Checked: 1,692 inputs (random
`Any` trees six deep of registered, unregistered and ill-formed types,
and chains of 2 to 150 around each kind of innermost `Any`), each read
through six strict and lenient registries, gave byte-identical results,
what each `Any` holds and how it writes back included, before and after.
Measured (node, a 100-deep chain read through a lenient registry, A/A
within 1.2 %): with an unregistered innermost type and 3 KB of `bytes`
at each level (300 KB), 67.4 ms before and 12.9 after; with nothing
else in it, 13.7 ms and 0.83; a chain whose strict read succeeds, 0.97
of before; a strict read, 1.01 when it succeeds and 1.03 when it fails
at the innermost type (1.1 ms), the one cost the change adds. Simpler fixes weighed: reading
leniently first loses the binary of a registered chain; telling an
unregistered type from bad JSON by the strict error's text is not exact.

### The work of converting nested `Any`s

*2026-11-23.*

Converting an `Any` between binary and JSON through the registry is not
bounded in time, only in depth. Each level decodes the payload from
base64, reads the message, writes the other format and, for a nested
`Any`, encodes its payload to base64 again, so the work is the
payload's size times the number of `Any`s around it, accepted or
refused, in both directions. Measured in node 24.21.0, one build per
process: a payload of 6.8 MB as base64 (a message holding a 5.1 MB
string), read from binary and written as JSON, took 0.96 s one `Any`
deep, 1.6 s two deep, 3.6 s five, 6.9 s ten, 19 s thirty and 63 s 99
deep (accepted); a 6.8 MB string read from JSON and held as binary,
1.0 s one deep, 4.8 s five, 97 s 99 deep; a chain of 100,000 `Any`s
(6.8 MB) is refused at the 100th after 24 s. Most of a level is base64:
for the 6.8 MB payload, about 0.2 s to decode, 0.5 s to encode and
0.35 s to read the message.

Three remedies were weighed. A work budget, each level's payload size
charged against a budget for one top-level conversion and refused past
it, bounds the time but refuses legitimate input, a large payload a few
`Any`s deep, and needs a decision on which input accepted today to
refuse. Keeping each nested payload as a slice of the outer bytes for
the length of a conversion makes the work linear in the input whatever
the depth; it is the structural fix, but an `Any` holds its payload,
and a registry entry takes and gives it, as base64 text, so that `==`
compares payloads exactly and a JSON-only program links no elm/bytes,
and changing that is a change to how an `Any` holds its payload: a
candidate for a later minor release. A pre-scan that finds the nesting
before converting would speed only refusals, not the accepted 99-deep
conversion, and adds a pass. None was taken now; the cost and what to
do about it (keep large payloads out of nested `Any`s, prefer the proto
codec for them, `Rpc.Protocol.withReadMaxBytes`) are documented
instead. Where: descriptors.md, "What converting an Any costs"; the
calling guide, "Nesting depth".

### Normalized per-package registries

*2026-11-07.*

A generated package's `registry` holds the package's own messages,
nested ones included, built from their typed values (`Proto.Registry.empty
|> Proto.Registry.register messageNote |> …`), and nothing else: no
imported package's table, no well-known type, no error detail. An
application composes what it needs:
`Proto.Registry.unionAll [ Notes.V1.registry, Proto.WellKnown.registry,
Proto.ErrorDetails.registry ]`. A typed value's codecs are closed over
its fields' types and take the reading registry at read time, so an
entry needs nothing beside it and a nested `Any` converts through the
same table at any depth. The package is then a unit that needs no
maintenance when its imports change, the grain an application composes
and pays at (about 50 B gz a message registered), and a type the
application did not compose in is a loud miss rather than a table that
happens to hold it through some import. `Proto.Registry`'s surface is
`empty`, `register`, `union` and `unionAll`; the builder
from raw codecs (`withCodecs`) is internal, so an entry is always a
typed value's. The well-known types' registry and descriptors are
`Proto.WellKnown.registry` and `Proto.WellKnown.descriptors`, beside
their typed values, as each package's `registry` and `descriptors` sit
beside its own (and `Proto.ErrorDetails.registry` beside its): every
table lives with its types, and the only table `Proto.Registry` or
`Proto.Descriptors` gives is `empty`. There is no `registerAll`: a list
of `Message a` cannot hold different `a`s, so it would be `unionAll` by
another name.

The alternative was the first draft's transitive table, each package's holding
its imports' and the well-known types it holds: convenient, but it
grows with every import, a program pays for types it never packs, and a
missing type is found only when some package does not happen to import
it. The package's `descriptors` keeps the transitive form on purpose: a
message descriptor names the messages its fields hold rather than
containing them, so a `Descriptors` value is the environment those
names resolve in and must be closed under reference, and that closure
runs along the imports; a codec is closed over its fields' types, so a
registry needs no such closure. The same split as Java's file
descriptors carrying their dependencies against its `TypeRegistry`, or
Go's `protoregistry.Files` against `Types`. Where: design §3.10.

### One table, the client's

*2026-11-07.*

A method holds no registry. Its JSON codecs take the registry at use
time (`Registry -> req -> Result Problem Value`, `Registry -> Decoder
res`; a type that reaches no `Any` ignores it, under the wrapper the
generator writes), and the client passes its own, `Rpc.withRegistry`,
`Proto.Registry.empty` until set. So `Proto.Method.init` and
`initJson` take no registry, and `encodeRequest`, `responseDecoder`,
`Rpc.Call.requestJson` and `Rpc.Call.toJson` take one and give a
`Result`, never `null` for a request they cannot write. A JSON program
with `Any` fields configures a registry, as protojson and connect-es
require; over binary none is needed. The first draft gave each method a default
table, its package's, with the client's in its place when set: two
places to look, and a program calling any method of an `Any`-holding
package kept that package's table whatever its protocol. The send path
encodes the request once (`Rpc.Internal.Plan.toSend`) and checks that
its `Any`s can be written whenever the JSON is what is sent. Where:
design §4, §5.2.

2026-11-12: the modifier is `Rpc.Client.withRegistry`, with a reader
`Rpc.Client.registry`, no longer `Rpc.withRegistry` on the facade. It
was the one client modifier outside `Rpc.Client` and the one client
field without a reader, placed by prominence rather than meaning; it is
new in 0.2, so no alias stays on `Rpc` (operator).

### Error details as results

*2026-11-07.*

`StatusError.details : List (Result DetailProblem Any)`, in wire
order, with `DetailProblem = UnregisteredType String | InvalidDetail
(Maybe String) String`. `Any` is the type `google.rpc.Status` holds, so
a detail is one, and the read says what it could not do instead of
dropping a detail silently: a Connect body's and gRPC-Web's details are
binary and always read; a `google.rpc.Status` body's are proto3 JSON,
read through the client's registry, so one of a type it lacks is
`UnregisteredType` with its URL, which `Proto.ErrorDetails.registry`
fixes for `google.rpc`'s. A detail problem never fails the status read.
The reasons are strings, for a log line, which keeps `Error` comparable;
the trace names them. There is one pathway: `Proto.Any.tryUnpack` and
a typed value; `Rpc.Error.details`, `detailsJson` and the `Detail`
record are gone. Weighed: dropping unreadable details (the spike's base;
silent), two fields of details read and details not read (a second
pathway to keep in step), and an opaque detail type with readers (hides
the `Any` the wire holds). Where: design §5.4.
### Strings are read from their own slice

*2026-11-10.*

`Proto.Binary.string` reads a field's bytes with `Bytes.Decode.bytes`
and the string from that slice, failing the field when the slice does
not hold one. elm/bytes reads a string without checking its
characters and takes any byte that does not begin one as the first of
a four-byte character, so a string whose last character is cut short,
by a lead byte at its end or a stray continuation byte, was read past
the field's end. The decoder counts each field by its declared length,
so it went on out of place, and when the bytes past a message were
there to read, as they are behind an `Any`'s value or a gRPC-Web
frame, the decode could succeed with the wrong fields. Read from its
own slice, such a string reads past the slice, which fails. It costs 7
to 10 % on a small message of strings and 0 to 2 % elsewhere. It does
not validate UTF-8: a string whose bytes are not UTF-8 but end on a
whole character still reads, as before. Where: design §5.5.

### The binary decoder reads twice

*2026-11-10.*

`Proto.Binary.decode : Decoder a -> Bytes -> Result Proto.Error.Binary a`,
the report naming the message, the reason, the fields the failure is
in (message full name and field number, outermost first) and the offset
of the first byte that could not be read. Each decoder holds two
readers built by the same combinators: a fast one, the `Maybe` decoder
it replaces with each string read from its own slice, and a locating
one, run over the same input only when the fast one fails, which never
reads past the region it is in and builds the report as the failure
unwinds. The generated `merge` passes the message's full name, one
string per message, and nested decoders carry theirs.

Two routes were measured on a 433-byte envelope holding an `Any`, a
392-byte message of strings (`Plain`) and `TestAllTypesProto3`, medians
of 11, both orders. Carrying the failure through one reader (route 1)
cost `Plain` 17 to 22 %, 11 to 13 % with strings read from their slices,
and the others 2 to 6 %. Diagnosing on failure with a generic walker
(route 2) cost nothing on success but, knowing no types, could not see
inside any length-delimited field (86 of 251 failures unlocated); given
`Proto.Descriptors` it located all but five, at 19 KB minified and 5 KB
gzipped on the conformance testee, and the five were where it and the
real decoder read a string differently: a second decoder that must stay
in step and already did not. Two readers in the library keep route 1's
report and route 2's happy path: `Plain` 0 to 5 % (median 2 %) over the
`Maybe` decoder with slices, the others within 2 %, for 3.3 to 3.8 KB
minified and 0.9 to 1.0 KB gzipped over route 1 (6 to 8 KB and 2 KB over
the `Maybe` decoder), all of it the library's second set of readers;
generated code is the same. A failing input pays both passes, about
twice a successful decode when the fast reader reads to the end first.
The locating reader agreed with route 1 on all 263 inputs of the
spikes' corpus, which the package's tests keep with 96 UTF-8 cases.

The fast reader does not check a length against the bytes left before
reading that many. Tried: a cut input then fails at once (4.6 µs
against 52 µs for the envelope cut in half), but every field read pays
a closure for the bound, and `Plain` decoded 4 to 5 % slower in four
runs of both orders (8.2 to 8.6 µs), the others within 2 %. A failure is
rare and its cost bounded by one decode; the happy path is every
message's, so the check was left out. Weighed too: per-operation error
types for the binary report (it is the one way a binary read fails, so
`Binary` is the type `decode` gives, and `Proto.Error.Error` lifts it);
field names in the path (a per-message table in every bundle;
`Proto.Descriptors` has them). Where: design §5.4, §5.5.

2026-11-12: the reason for a 64-bit integer an `Int` cannot hold is
`IntOutOfRange`, not `OutOfRange`, which clashed with
`Rpc.Code.OutOfRange` in a module exposing both unions with `(..)`,
the case design §3.1 rule 3 exists to prevent (operator).

### Strings are checked as the schema says

*2026-11-10.*

`Proto.Binary.string` fails a `string` field whose bytes are not UTF-8,
reason `InvalidUtf8`, as proto3 requires, on top of reading each string
from its own slice (above) and as C++, Java and Go read
proto3; a map's string keys, `StringValue` and an `Any`'s type URL
follow, the well-known types being proto3. Each string is read from its
own slice first: elm/bytes takes a byte that does not begin a character
as the lead of four, so a string ending on one was read past its end,
and with the bytes past a message there to read (behind an `Any`'s
value, in a gRPC-Web frame) the decode could succeed with the wrong
fields. elm/bytes checks nothing else, so the bytes are checked after
decoding, only when they hold a byte past ASCII: it gives one UTF-16
code unit per ASCII byte and fewer units than bytes for any other, so a
string as long as its bytes is ASCII and needs no check. On ASCII the
check costs nothing measurable; a string holding a multi-byte character
costs 8.3 to 8.7 ns a byte, its check stopping at the first bad byte.
The checker agrees with Python's strict decoder on 96 cases (overlong
forms, surrogates, code points past U+10FFFF, stray, bad and cut
continuations), where reading from slices alone accepted 59 of the 69
invalid.

proto2, and editions with `utf8_validation = NONE`, read strings
unchecked. The generator accepts neither (`input::not_proto3`,
`input::editions`), so there is no unchecked codec: it arrives with
proto2 or editions support, emitted per field from the file's syntax or
features, which costs a program nothing where it is unused. A runtime
switch was measured and refused: 4 to 6 % on `Plain` even when off, and
1.9 KB minified in every program, since the checker could not be
eliminated, while it reached neither `Any` nor `Registry` decoding
without being threaded through them. An option to read every string of
a generation unchecked is deferred until someone asks (operator,
2026-11-10). Where: design §5.5.

### One error type for the proto layer

*2026-11-10.*

`Proto.Error.Error = BadBinary Binary | BadJson Json.Decode.Error |
TypeMismatch { expected, actual } | UnregisteredType String`, in a
leaf module that imports only elm/json. The proto layer had grown four
shapes one at a time: `Proto.Any.Problem` (four constructors serving
three operations, each with a branch it could not reach),
`Proto.Internal.Registry.Failure` (an erased twin of a nested write
failure, which is why `UnwritableAny` named the outer `Any` instead of
the one that failed), `Rpc.Error.DetailProblem` (a second
`UnregisteredType`, and a `member` check that rebuilt a reason after the
fact) and `Maybe` from every binary decoder. The erasure came from
`Proto.Message` sitting below `Proto.Any` and Elm exposing a custom
type's constructors only from its defining module; a leaf below
`Proto.Message` lets a message's codecs and the registry's entries carry
the type, so a nested failure reaches the caller as it was.

The middle ground between one union and a type per operation: an
operation that fails one way gives that way's record
(`Proto.Binary.decode` gives a `Binary`), and one that fails several
ways, or lifts another's failure, gives the union. Weighed: a type per
operation, as SwiftProtobuf's `BinaryDecodingError`, `JSONDecodingError`
and `AnyUnpackError` (each exact, but an operation that lifts another's
failure, a JSON write of a message holding an `Any` whose binary does
not decode, needs a sum of them anyway, and a caller logging any of them
wants one `toString`); one union for everything, `Binary` folded in
(every caller of `decode` would match constructors it cannot get); and
Java's single exception class (no structure to match on). The names
follow elm/http and `Rpc.Error`: `Bad*` for what came in wrong,
`UnregisteredType` rather than protobuf's "unknown", which means fields
a reader does not model. In `TypeMismatch`, `expected` is the type the
program asked for and `actual` the one the `Any` holds, both full names
(design §5.4). `BadJson` carries
elm/json's error alone, whose path locates a failure; a type name would
have to be plumbed from every caller, and a method holding its message
types would keep a JSON program's binary codecs alive.

A registry miss while reading JSON can leave a decoder only as
`Json.Decode.Error`, so it is found after the fact:
`Proto.Internal.Registry.unregistered` reads the leaf failure whose value is the
`Any`'s object and whose `"@type"` the registry lacks, rather than a
message convention; messages are for people. `Rpc.Error.BadResponse`
keeps its shape: a binary answer that is not the response is an answer
read but not understood, and its problem is now the report's text.
`Rpc.Error.Reason`'s `InvalidHeader` and `InvalidPathValue` became
`BadHeader` and `BadPathValue` in the same pass, the module's `Bad*`
form (operator, 2026-11-10), and `UnwritableRequest` became `BadAny`
(operator, 2026-11-11): each names the part of the request the runtime
could not use, and the `Proto.Error` inside says what was wrong with
it, so "unwritable" said less in more letters. Where: design §5.4.

Two readers stayed off the public surface when the type landed.
(2026-11-13: `Proto.Internal.Registry` is now the fourth internal module
§3.1's rule 7 lets `Rpc` read, for this one reader. The alternative the
audit asked for, reading a status detail through
`Proto.Message.decodeJson` with the well-known `Any` message, was built
and measured: it carries `Any`'s binary codecs into every JSON-only
program, +4.3 KB gzipped on the minimal client under `wire=json`, so the
rule grew by a name instead.)
`Proto.Internal.Registry.unregistered`, which reads a registry miss out of a
`Json.Decode.Error` by the leaf failure's `"@type"`, is internal: its
one consumer is the status-detail reader, an application reading proto3
JSON itself has the miss named in the error's message, and a JSON read
that gives a `Proto.Error` is the public answer if one is asked for
(exposing later is free; hiding later is a break). And a field is found
in a descriptor by two primitives on `Proto.Message`, `fieldNumbered`
and `fieldNamed`, rather than a `Descriptors.fieldName` that composed
one lookup for one purpose; a walker over a `Binary`'s path waits for a
caller to show the output it wants, and could not live in `Proto.Error`
anyway, which `Proto.Descriptors` imports through the decoder.

2026-11-12: the public JSON read exists, `Proto.Message.decodeJson :
Registry -> Message a -> Value -> Result Proto.Error.Error a`, a
registry miss named as `UnregisteredType`, with its binary twin
`decodeBinary : Message a -> Bytes -> Result Proto.Error.Binary a`,
which fails one way and so gives the report, by the rule above
(operator). The status-detail reader was to go through `decodeJson`
and drop its import of `Proto.Internal.Registry`, but its message would
be `Proto.WellKnown.any`, whose binary codecs put the binary reader into
every program that reads a failed answer: +4.3 KB gzipped on a minimal
Connect JSON client under `wire=json`, +278 B under the default. It
keeps the internal reader until a JSON-only way to name `Any`'s message
exists.

2026-12-05: the public JSON write exists too, `Proto.Message.encodeJson :
Registry -> Message a -> a -> Result Proto.Error.Error Value`, the
message's held encoder run with the registry, so it gives what
`Proto.Json.Encode.encodeWith` gives with the generated encoder (operator).
It was missing by oversight: the package's own callers of the held
encoder, `Proto.Any` and `Proto.Registry`, reach it inside the package,
so nothing needed it public, while code generic over `Message a` outside
it had no way to write the message.
Its binary twin, `Proto.Message.encodeBinary : Message a -> a -> Bytes`,
is the held binary encoder run: no registry and no `Result`. It writes an
`Any` held as JSON alone as its type URL alone, as every binary write
does: that loss is the cost of a lenient registry, accepted by the
program that chooses one, not something each binary write checks for
(operator).


### JSON fast paths

*2026-11-12.*

Six changes to the JSON codecs and the request path, none of which
changes what is accepted, refused or written, each measured before it
was taken. A performance review of 0.2 against 0.1 had found the cost
in a handful of passes the code made more often than it needed to;
each change below removes one, and each that leans on an engine
property detects it and falls back.

| change | gain (rows it touches) | gzipped bundle, notes / minimal JSON client / same `wire=json` | assumes, and falls back |
|---|---|---|---|
| A field with one spelling probed directly; a oneof's members read without retesting the shape | small answer −11 %, 1 KB answer −7 %, note decode −10 %, 300-note list −11 % | +88 / +81 / +95 B | nothing |
| Lone surrogates found with `JSON.stringify` in text of 32 code units or more | 1 KB answer −14 % | +20 / +55 / +49 B | ES2019's well-formed `JSON.stringify`, tested once at start; JSON holding `\ud`, short text and an older engine take the character walk |
| A message's JSON object built in one pass | note encode −30 %, 300-note list −51 %, Connect POST −30 %, transcoded `updateNote` −16 %, `Any` pack −7 % | +106 / +58 / +57 B | nothing |
| Percent-encoding from a table of escapes, well-formed text folded plainly | Connect GET −48 %, transcoded requests −6 to −12 % | +80 / +81 / +81 B | as the surrogate check, at any length; text it cannot prove takes the U+FFFD fold |
| base64 text checked in one walk | error with two typed details −15 %, a 1 KB `bytes` field −68 % | −12 / −1 / −1 B | nothing |
| One object check per message in generated decoders (`Proto.Json.message`) | small answer −17 %, 1 KB answer −7 %, note decode −7 %, 300-note list −20 %, `Any` in a message −11 %, a 1 KB `bytes` field −9 % | −49 / −65 / −65 B | nothing; the trusting steps are for use inside `message` only |
| together | small answer −26 to −28 %, 1 KB −19 to −21 %, note decode −8 to −12 %, list decode −27 to −29 %, note encode −31 %, list encode −52 %, POST −22 %, GET −48 %, details −15 %, `bytes` field −63 to −68 % | +233 / +209 / +216 B | |

Measured with the perf-0.2 harness: node 24, 21 rounds, the seven
builds alternated in one run, each window between two idle checks.
Moves under about 6 % on rows a change does not touch are noise in
this harness; a second run of the decode rows settled two of them. The
first change alone shows a Connect POST 9 % slower in every run, on a
path it does not touch; the third change's encoder removes it.

- The surrogate threshold was measured at 0, 8, 16, 32 and 64 units:
  below 32 the walk is cheaper than the native pass (with no threshold
  the decode rows were 2 to 6 % slower); 16 was within 2 %. The
  percent-encoder's fallback walk costs more than the pass, so it takes
  the pass at any length (32 units left a GET 9 % slower).
- The generated decoders wrap their steps in `Proto.Json.message` and
  read fields with `messageField`, `messageFieldEither`,
  `messageValueField` and `messageValueFieldEither`, additive names
  that generated code alone needs (the last two, and the self-checking
  `field` steps, were removed on 2026-11-27: Unused `Proto.Json` names
  removed); a step makes no check of its own, so
  outside `message` it can read something other than an object as a
  message. The alternative, dropping the array check from every found
  field without a regenerate, loosens what a decoder accepts (an array
  with extra properties handed through a port). A message of oneofs
  alone is not wrapped, since a oneof step checks for itself.
  `Proto.ErrorDetails` takes the generated form.
- The performance review's "+42 % JSON encode in the larger program"
  was a JIT warm-up artifact of the old `collect` path, not program
  size; the one-pass encoder does not depend on warm-up.

Where: design §3.4, §5.3 (Transcode).

### Unused `Proto.Json` names removed

*2026-11-27.*

`Proto.Json` stops exposing the names no generated code calls and the
emitter cannot write: the self-checking field steps `field`,
`fieldEither`, `valueField` and `valueFieldEither`; the unnested
`Value` steps `messageValueField` and `messageValueFieldEither` and
members `valueMember` and `valueMemberEither`; and `encodeBoolMap`,
which stays private under `boolMapField`. `Proto.Value.nestedDecoder`
goes too: it is the decoder `Proto.Json.nestedValue` is, and generated
code calls that. The self-checking steps predate `Proto.Json.message`,
which has made the object check once for every generated decoder since
JSON fast paths, and a message holding a `Value` always nests, so
the unnested `Value` forms are the nested ones at depth 0 and the
emitter's arms for them cannot be reached. Keeping them would leave
two ways to write each step, one of which nothing generates, tests or
documents as the way. A program never paid for them, since Elm drops
what it does not call; the cost is the API break, accepted before 0.2.
A hand-written decoder wraps its steps in `message` and reads its
fields with `messageField`, `messageFieldEither` and the `nested`
forms at depth 0. Where: design §3.1, §3.4, §3.5, §3.6.

### Specialised `Proto.Json` names collapsed

*2026-11-27. The names below are in `Proto.Json.Encode` and
`Proto.Json.Decode` since 2026-11-28, `totalOptionalField` and
`totalRepeatedField` as `totalOptional` and `totalRepeated`
(`Proto.Json` split by direction).*

Where a specialised `Proto.Json` name's body was already the general
form applied to fixed arguments, the name is gone and generated code
writes the general form.

- `emptyMember` and `emptyMemberEither` were `member` and `memberEither`
  of `Json.Decode.map (\() -> constructor) empty`. Generated code writes
  that decoder, built where the member list is built, as the helper
  built it: the optimised JavaScript is the same but for names.
- `totalDictField` and `totalBoolMapField` were `dictField` and
  `boolMapField` given `\item -> encodeTotal (write item)`. Generated
  code passes that closure, `\entry -> encodeTotal (encodeFoo entry)`,
  built once per write of the field as the helper built it. Passing
  `encodeTotal << encodeFoo` instead would build a partial application
  of two steps per write and an extra call per entry: writing a message holding three empty maps of messages took
  0.21 µs that way against 0.18 µs (+12 %, against an A/A bound of
  1.8 %), and +1 to +3 % with entries. `totalOptionalField` and
  `totalRepeatedField` stay: their bodies unwrap the encoder in place,
  so a singular or repeated field allocates no closure, which is why
  they were added (decisions: "Accept on read what the wire admits,
  refuse on a JSON write").
- `nestedMessageValueField` and `nestedMessageValueFieldEither` read a
  `Value` field at a depth they carried, building `nestedValue depth`
  inside. Every other step takes its decoder, depth and all
  (`messageField "s" Nothing (Json.Decode.map Just (nestedStruct
  depth))`), so the step is now `messageNullField` and
  `messageNullFieldEither`, a field for which `null` is a value, given
  a decoder: generated code writes `messageNullField "payload"
  (nestedValue depth)`.
- `nestedValueMember`, `nestedValueMemberEither`, `nullValueMember` and
  `nullValueMemberEither` were each a member for which `null` is set,
  with `Json.Decode.map constructor (nestedValue depth)` or
  `Json.Decode.map (\() -> constructor) nullValue` built inside. They
  are one pair, `nullMember` and `nullMemberEither`, given the decoder,
  which generated code writes where the member list is built, as the
  helpers built it.
- The entry decoder of a message that takes the registry started at
  `max 1 (registryDepth types)`, arithmetic in every such module. The
  runtime's `registryDepth` now gives that depth itself, the registry's
  or 1, whichever is more, which was the only use generated code made
  of it; no read is refused at another depth.

Measured against the base (Elm 0.19.3, `elm make --optimize`, terser
5.36.0, `gzip -9 -n`): a JSON-only client and Eliza link the same
definitions and are within 2 bytes gzipped; the one-call clients and
the notes example, which read a message that takes the registry, drop
one definition and are 5 to 11 bytes smaller gzipped. A program reading and writing the codec corpus's every shape
shrinks 234 bytes minified, 75 gzipped. Timed with one build per
process (node 24, 6 rounds of 3, A/A within 1.8 %), the singular
`Value` field's read, absent, `null` or holding JSON, by a decoder
built per read, is within 1 %, and so is the map write above; the
members' decoders are built when and as the helpers built them.

Two kinds of name stay. The one-name and `Either` pair of each step
stays: merging them would put a second string literal on most of the
hundreds of steps in generated code, and is a separate question
(decisions: "Decoder steps"). `totalOptionalField` and
`totalRepeatedField` stay for the closure they save, as above.

Where: design §3.4, §3.5, §3.6.

### `Proto.Json` below `Proto.Any`

*2026-11-27. The encoder's module is `Proto.Json.Encode` since
2026-11-28 (`Proto.Json` split by direction).*

`Proto.Json` imports neither `Proto.Any` nor anything above it, so
`Proto.Message` and `Proto.Method`, whose builders take a JSON encoder,
import `Proto.Json` and name `Proto.Json.Encoder`. It had imported
`Proto.Any` for two things, the `Any` type and the conversion
`Proto.Any.toJson` that `writeAny` calls; `Proto.Any` imports
`Proto.Message`, so `Proto.Message` could not import `Proto.Json`
without a cycle. The encoder was therefore split three ways: its type
and code in an internal `Proto.Internal.Writer`, an exposed module
`Proto.Json.Encoder` holding only an alias of the type, for the builders'
signatures to name, and `Proto.Json` aliasing that again. `Proto.Json`
now names `Any` through `Proto.Internal.Any`, as `Proto.Binary`
does, and the conversion lives in `Proto.Internal.Registry` beside the
registry's other conversions, called by both `Proto.Any.toJson` and
`writeAny`. `Proto.Json.Encoder` and `Proto.Internal.Writer` are gone;
`Encoder`, `Fields` and `Field` are opaque types of `Proto.Json`, with
the same names and signatures.

The cost is in the package docs: `anyWith`, `nestedAnyWith` and
`writeAny` show `Proto.Internal.Any.Any`, as `Proto.Binary.any` already
did, where they showed `Proto.Any.Any`; `Proto.Any`'s docs say the name
may show so. Keeping the public name would need `Proto.Json` to import
`Proto.Any`, which is what this undoes. `Proto.Message.init` and
`initWith` name `Proto.Binary.Decoder` now, as `Proto.Method` does,
where they named the internal decoder type. No program pays: built with
`elm make --optimize`, terser and `gzip -9 -n`, the JSON-only client,
Eliza, the notes example and four one-call clients link the same code,
renamed, less a forwarding definition or a few, and are the same size or
up to 32 bytes smaller gzipped. Where: design §3.1.

### `Proto.Json` split by direction

*2026-11-28.*

`Proto.Json` is two modules, `Proto.Json.Encode` and
`Proto.Json.Decode`, as elm/json splits `Json.Encode` and
`Json.Decode`, and no module `Proto.Json` remains. A decoder and its
encoder share a noun, as elm/json's do (`Proto.Json.Decode.timestamp`,
`Proto.Json.Encode.timestamp`), where the encoder was `write` or
`encode` and the noun. Names may match elm/json's (`object`, `dict`,
`float`), since every reference is qualified; rule 6 had forbidden
that, which bent names (`objectOfFields`, `writeObject`) and gave the
encoders three families whose suffix misled: the `Field` suffix sat on
the helpers that do not give the type called `Field`. Now an encoder
works at one of three levels: a value encoder gives a
`Json.Encode.Value`, or an `Encoder Proto.Error.Error` when it can
refuse; a field encoder gives a `Maybe Json.Encode.Value`, or a `Field
x` when it can refuse; a message encoder always gives an `Encoder x`,
as every generated `encodeNote`, `object` and `checkedObject` do. Where
a name exists in both forms, the one that accepts or gives something
that can refuse is prefixed `checked` (`checkedObject`,
`checkedRepeated`, `checkedDict`, `checkedBoolMap`, `checkedFields`); a
name in one form alone has no prefix (`optional`, `member`,
`timestamp`, `any`), and a field encoder that unwraps a total message
encoder begins with `total`. The modifier sits on the checked side, not
on a `plain` prefix, because the plain form is the default: most
generated fields use it, and 0.1's `objectOfFields`, `repeatedField`,
`dictField` and `boolMapField` become the bare nouns. `object` gives an
`Encoder x`, not a `Json.Encode.Value`: every generated use of it was
`succeed (object …)`, and the runtime called it nowhere else, so the
message-level builder gives the message-level type, as `checkedObject`
does. The decoders keep their
names but three: `float` is `double` and `float32` is `float`, as
`Proto.Binary` names them, and `deeperWith` is `deeperLazy`: it builds
its decoder as the value is read and takes no registry. Names that had
been bent away from elm/json's are plain too: the field steps
`messageField`, `messageFieldEither`, `messageNullField` and
`messageNullFieldEither` are `field`, `fieldEither`, `nullField` and
`nullFieldEither`, and `anyWith` and `nestedAnyWith` are `any` and
`nestedAny`, taking the registry as before. `field` has the type of
0.1's `Proto.Json.field`, which checked for itself that the JSON is an
object, where `field` relies on `message` to; the migration guide says
so beside the name. Both modules write elm/json's types qualified,
`Json.Encode.Value` and `Json.Decode.Decoder`, since a bare `Value`
reads as `Proto.Value.Value` beside it.

The split costs one exposed module: the writer and the module that held
only the encoder's type alias had already folded into `Proto.Json`
(`Proto.Json` below `Proto.Any`), so the count of exposed JSON modules
stays at two. The two directions share one helper, the list of
well-known types whose `Any` JSON holds their form under `"value"`,
which moved to `Proto.Internal.Any` beside `nameOf`, the one function
it calls; no new internal module. `Proto.Message` and `Proto.Method`
import `Proto.Json.Encode` alone. Generated code writes
`Proto.Json.Encode.x` and `Proto.Json.Decode.x` in full; the emitter
names each module in one constant, so an import alias can be added in
one place if it is wanted later.

Two other shapes were considered. A split by audience, an application's
module with the runners and a generated code's module with the
helpers, was rejected because the names an application calls
(`encode`, `encodeTotal`, `succeed`, `Encoder`) are also the ones
generated code calls most. A three-way split, encode, decode and a
residual `Proto.Json` for what both use, was rejected because the
residual would have needed a shared internal module of its own for one
helper. No program pays for the split: Elm links only what a program
calls, and the programs measured link the same definitions, renamed.
Where: design §3.1.

### Conversions with the type, codecs centrally

*2026-11-29.*

A conversion an application calls on one type's values lives in that
type's module: `toString` and `fromString`, `toJson` and `fromJson`
(`Proto.Duration`, `Proto.Timestamp`, `Proto.FieldMask`, `Proto.Value`,
`Proto.Any`). The
codecs generated code calls live centrally, by format: `Proto.Json.Encode`,
`Proto.Json.Decode` and `Proto.Binary`, where every type's codec sits
beside every other's. A conversion may be a thin wrapper over the central
codec, as `Proto.Any`'s two are: `toJson` runs `Proto.Json.Encode.any`, and
`fromJson` runs `Proto.Json.Decode.any` and reports its failure as a
`Proto.Error.Error`, as `Proto.Message.decodeJson` does, so an application
need not reach into the modules written for generated code. The two are
inverses: `toJson` gives the `Any`'s own JSON, with its `"@type"`, and not
the packed message's alone, which it gave before `fromJson` stood beside
it. Where the type's module calls the
central codec, the central module names the type through an internal
module, so the two import no cycle (`Proto.Json` below `Proto.Any`). A
program that does not call the wrapper links nothing of it. Where: design
§3.5.

### Binary codecs, faster within elm/bytes

*2026-11-13; 2026-11-19; 2026-11-20.*

Three changes to `Proto.Binary`, `Proto.Any` and the generated merge
steps, none of which changes what is written, read or refused, and
none a generated or public name. Binary had stayed 4 to 5 times behind
connect-es on encode, 9 to 10 times on decode and 10 to 13 times on
`Any`; a profile found most of the decode in record updates
(`_Utils_update`: a fifth of a 300-note list, two thirds of a wide
message) and part of the encode in building decoders.

| change | gain (rows it touches) | gzipped bundle, notes / minimal `connectProto` client / same `wire=proto` / minimal JSON client |
|---|---|---|
| An embedded codec finds its message's name only when asked, not by building the decoder at every use | wide message encode −49 %, 32-deep tree encode −35 % and decode −9 %, 300-note list decode −8 %, binary POST −6 % | +4 / +8 / +1 / +11 B |
| `pack` of a message built by `Proto.Message.init` goes straight to binary, without the JSON probe for an `Any` held as JSON alone | pack of a 16-field message −8 % | +1 / +0 / −6 / +1 B |
| Record literals in generated merge steps, records of up to 64 fields | list decode −34 %, 16-field message −31 %, note −27 %, deep tree −27 %, maps −19 %, 1 KB proto answer −20 %, unpack −18 to −24 %, `Any` to JSON −16 % | +320 / +106 / +128 / +111 B |

Measured with the perf-0.2 harness, unchanged but for the spike's
binary rows (a 120-field `TestAllTypesProto3` with 22 fields set, a
16-field message, a 32-deep tree, 600 map entries, 1,000 packed
`int32`s and doubles): node 24, medians of 21, builds alternated in
one run, each window between two idle checks. Moves under about 5 % on
rows a change does not touch are noise. The figures come from a run
that took six changes on an earlier base, in this order: the first
two above, the varint writes, the record literals, so the literals'
row was measured with the varint writes beneath it. On that
base `pack`'s probe was a lossless write then a strict one; the path an
`init`-built message now skips is the same one-write probe either way.
The bench's dump of every binary fixture hashed the same at every
build.

- **Who pays.** The "minimal JSON client" column is a client that
  speaks JSON alone and is generated under the default `wire=both`, so
  its calls hold the binary codecs it never runs: it pays for these
  changes without gaining from them, as it pays for the whole binary
  half until it sets `wire=json`. The same client generated under
  `wire=json` holds no `Proto.Binary` function and is the same size to
  the byte, minified, before and after every change in this entry
  (55,968 B; 19,128 and 19,123 B gzipped, the difference being Elm's
  shortened field names shifting by a letter). So the cost falls on
  programs that hold binary codecs, by speaking binary or by reaching
  an `Any`, which are the ones the changes speed up.
- **The record-literal cap.** Literals win on any record, but a
  literal names every field, so a message's merge source grows with
  the square of its fields. Swept at 16, 32, 64 and no cap:

  | cap | 16-field decode | 32-field | 64-field | 120-field (22 set) | testee bundle, gz / min | bench bundle, gz | generated source lines, testee / codec corpus / 32+64-field module |
  |---|---:|---:|---:|---:|---:|---:|---:|
  | 16 | 5.9 µs | 43.1 µs | 154.7 µs | 122.9 µs | 30,155 / 106,126 B | 44,529 B | 2,380 / 4,725 / 1,086 |
  | 32 | 5.8 µs | 8.6 µs | 158.1 µs | 120.7 µs | 30,155 / 106,126 B | 44,952 B | 2,380 / 5,177 / 2,302 |
  | 64 | 5.8 µs | 8.9 µs | 21.1 µs | 122.0 µs | 30,155 / 106,126 B | 45,751 B | 2,380 / 5,177 / 6,782 |
  | none | 5.8 µs | 8.8 µs | 21.4 µs | 18.9 µs | 32,946 / 260,305 B | 48,629 B | 24,886 / 5,177 / 6,782 |

  The notes package has no message over 16 fields and is the same at
  every cap. The cap is 64: a 64-field message decodes 7 times faster
  for about 0.8 KB gzipped and 27 KB minified, where lifting the cap
  makes the 120-field message 6.4 times faster for 2.8 KB gzipped and
  154 KB minified, the time won per byte four to seven times worse, and
  every program holding such a message parses the code. A cold compile
  of the testee took 0.05 to 0.15 s longer uncapped, within the spread.
  The cap is the generator's `RECORD_LITERAL_MAX`.
- **`pack` and `init`.** Generated code builds every message that
  reaches an `Any`, through any field, map value or oneof member, with
  `Proto.Message.initWith`, and every other with `init`, whose JSON
  encoder cannot fail, so for an `init`-built message the probe always
  answered binary; the runtime records the constructor and skips it.
  A message built by hand with `init` is taken at its word that it
  holds no `Any` (`init`'s documentation says so), as its JSON encoder,
  which takes no registry, already implied. An `initWith`-built
  message keeps the probe: a strict write, then a lenient one when the
  strict one is refused.
- **Measured, not taken here.** Three more changes were measured in
  the same run; a later change that takes one moves its row into the
  table above:

  | candidate | gain (rows it touches) | gzipped bundle, notes / minimal `connectProto` client / same `wire=proto` / minimal JSON client |
  |---|---|---|
  | Varints written as u16 and u32 words | 1,000 packed `int32`s encode −56 %, 16-field message −30 %, note −17 %, list −13 %, binary POST −15 %, pack −17 %; 1,000 packed doubles encode +19 %, slower | +79 / +87 / +73 / +83 B |
  | A field's fast reader builds the message loop's next step | decodes −2 to −5 % | +19 / +19 / +22 / +15 B |
  | Varints read by a fixed chain; one-byte paths for keys, `int32`, enums and `bool` | 16-field message decode −18 %, packed `int32`s decode −18 %, note −13 %, list −12 %, 1 KB proto answer −10 %, deep tree −9 %, maps −8 % | +198 / +169 / +185 / +160 B |

  The packed doubles' encode writes one varint; it is slower because
  elm/bytes' encoder meets more kinds of write.
- **Held: whole packed runs.** Reading a packed run of a fixed-width
  kind four values a step and a 32-bit varint kind as words parsed by a
  plain function made 1,000 packed `int32`s decode 64 % faster and
  1,000 doubles 47 %, and nothing else, for 468 B gzipped on the
  minimal `connectProto` client (431 B on its `wire=proto` form); the
  bytes buy only packed-heavy schemas, so it waits for 1.0.
- **Refuted: a width-carrying encoder.** Encoding to a (width,
  encoder) pair so a nested message's length is known without encoding
  it first made maps 12 % and deep nesting 6 % faster, and every other
  encode slower: the 300-note list 10 %, the wide message 32 %, a
  16-field message 13 %, packed runs 25 to 29 %, for 143 B gzipped. It
  also changed public names: generated `encodeXBytes` to return
  `Proto.Binary.Encoder`, and the signatures of `Proto.Binary`'s write
  helpers, `Proto.Message.init` and `initWith`, and `Proto.Method.init`
  and `initProto`. A cheaper form, writing a field or packed run as one
  encoder when its codec's width is known, was worse still.
- **The locating reader.** `Proto.Internal.Binary.run` runs the fast
  reader and the locating reader over the same input only when the
  fast one fails, and every binary entry point goes through it
  (`Proto.Binary.decode`, an `Any`'s unpack and `toJson`, a method's
  binary half); fast readers reach only fast readers. So no locating
  code runs on success. Two costs remain on that path, unmeasured: the
  locating closures are still allocated (each field's `located`, each
  nested merge's partial application), and the locating readers ship
  in every binary program, about 2 KB gzipped.
- **Where the time goes.** Decode is elm/bytes' combinators
  (`andThen`, `A2`, `map`, its loop), varints read a byte at a time,
  and the string slices; encode is
  `_Bytes_encode`, an `ArrayBuffer` per nested message, and its
  sequence writer, with varints written a byte at a time. elm/bytes
  exposes no position and no width, so a nested message is encoded
  before it is copied in after its length.

2026-11-19: a decoder that reads fields in field-number order and
builds the record once, at the end, was built two ways and measured
against the record literals and the record updates: stages in number
order with the update loop for whatever they leave, and stages that
are entered again until the input is read. Inputs came from three
encoders, protobuf-go 1.36.12, prost 0.14.4 and protobuf-es 2.17.0,
each of which both forms read in one pass, plus reversed, shuffled and
interleaved orders. The stages decode 2.5 to 4 times faster than the
record updates from 32 fields up, and the wide `TestAllTypesProto3`
4.5 to 5 times faster than the literals, which leave it in the update
form. But they are slower than the literals at every size up to 64
fields, in number order 1.09 to 1.27 times at 5 fields, 1.44 to 1.77
at 16, up to 2.23 at 32 with 3 of the 32 set and 2.58 at 64 with 3
set; slower than the record updates themselves at 5 to 8 fields, up to
1.2 times; and under reversed input up to 1.79 times slower than the
updates at 16 fields. The cost is the walk: a closure call and an
`andThen` per field, every stage visited even when its field is
absent, the record's builder applied once per field. So they were not
taken. The re-entrant form's code grows linearly (about 66 B minified,
15 B gzipped per field) over a fixed runtime of about 2.1 KB minified,
0.64 KB gzipped. The known answer, if messages wider than the cap come
to matter, is a hybrid: the literals up to the cap, generating the
same code as now, and the re-entrant stages above it, which decodes
`TestAllTypesProto3` in 0.20 to 0.22 of the literal build's time (0.45
to 0.81 with 3 fields set) for that runtime plus about 16 KB minified
per such decoder, paid only by programs holding a message over the
cap. Measured on an Apple M4, node 24.21.0 and Elm 0.19.3, each build
in its own node process (in one process, every build loaded after the
first decoded 16 to 17 % slower), six rounds of three timings, with a
noise bound of 3 %.

2026-11-20: a third form was built and measured, grouped state. Above
a threshold of fields, the decoder holds its state as a record of
group records of about √N fields each; a step writes its field's group
and the record of groups, about 2√N slots where a whole-record literal
writes N; and the message's record is built once at the end. It is
generated code alone, with no change to `Proto.Binary`, so a program
with no message over the threshold compiles to the same bundle.
Thresholds of 16, 32 and 64 fields were measured against the literals
to 64 fields with record updates above. Lowering the threshold does
not pay: from 17 to 64 fields a grouped decoder is smaller minified
than the literal's but larger gzipped (at 64 fields, 3,339 against
2,820 B). Above 64 fields it decodes in 0.06 to 0.25 of the record
updates' time, in any field order: the 142-field `TestAllTypesProto3`
in 0.25 with every field set and 0.13 with 3 set, where a whole-record
literal with no cap takes 0.77 and 0.19 and is no faster than the
updates on reversed input, and the in-order stages take 0.21 to 0.23
with every field set in number order but 0.51 with 3 set, and 0.66 to
0.84 when those 3 arrive out of order. A 142-field grouped decoder is
40.7 KB minified and 5.5 KB gzipped, against 14.4 and 2.9 KB for the
record updates, 158.7 and 5.0 KB for the uncapped literal, and about
16 and 4.3 KB plus their runtime for the in-order stages. Its cost is
code that grows as N^1.5, and compile time: a package of 300 messages,
45 of them over 64 fields, builds in 3.4 to 3.5 s against 2.3 s (7.3 s
with the uncapped literal), about 25 ms for each wide message, while a
program with one 142-field message builds in the same time. It was not
taken: messages over 64 fields are rare, and nothing yet forces the
choice. It replaces the hybrid as the known answer if they come to
matter, since it needs no runtime, adds no name to `Proto.Binary` and
does not depend on field order. The 64-field cap on the literal
stands: by 142 fields a whole-record literal for each field read costs
about what a record update does. Measured as above, with a noise bound
of 5 to 6 %.

Where: design §3.10 (Lenient registries), §5.5; decisions: No
table-driven binary merge.

## Input and versioning


### No table-driven binary merge

*2026-10-30.*

A generated binary decoder, `merge*Bytes`, is a `case` arm per field,
each a helper call and a record-update lambda: 3.0 to 3.3 KB of source
per message and 64 % of a `codec=proto` package module, and the roadmap
carried a table of fields read by one runtime loop as the place where
compile time could be won. Measured (Elm 0.19.2, Apple M4, cold
`elm make --optimize`, medians of three runs): the table form compiles
5 to 7 % faster at 300 messages, within the spread between runs,
decodes 4 % slower, and is 8 % more JavaScript (5.7 % gzipped); of its
60 % smaller source, 81 to 90 % is elm-format's line breaks, which one
arm per line gets without a table; and an entry written point-free
does not compile for a message that holds itself. What the runs found
instead: the synthetic package every compile-time figure here came from
gives each message a field of the message before it, so its 300 types
nest in one chain, and the compile time follows that depth, about with
its square, not the message count, the module's size or the codecs'
shape. The same 300 messages of `codec=both` build in 8.8 s as one
chain, 1.8 s in chains of 100, 0.95 s in chains of 10 and 0.85 s with
that field of one type throughout; 600 shallow messages of `codec=json`
build in 0.8 s and 1.5 GB where the chain took 25 s and 4.4 GB; with
types ten deep, `codec=both` is 1.4 times `codec=json`, and the whole
merge section about 0.1 s of it. Splitting one package module into
three, at equal depth, saves 16 to 18 %. So the merge keeps its shape
and the entry leaves the roadmap. A scale test states its type depth
from now on, with one deep chain as the worst case; a schema that nests
very deeply would be looked at in how generated code expresses nested
record types, not in the codecs. Where: design §3.10, §5.5.

2026-11-13: a merge step no longer ends in a record-update lambda for
a message of up to 64 fields: it writes the record out whole, every
other field copied, which decodes five to seven times faster on a
32- or 64-field message (Binary codecs, faster within elm/bytes).

### Editions and proto2 refused in 1.0

*2026-10-16.*

A proto2 file is `input::not_proto3`, and a file that declares an
edition is `input::editions`, from either binary, before anything is
generated, even where its features would reduce to proto3. protox,
under the CLI, does not parse editions, and the plugin does not claim
editions support, so protoc says the same. Accepting them later turns
an error into output, a minor; the descriptors reserve
`CardinalityRequired` for it. Where: design §1.3.

### One version, in lockstep, and a strict sentinel

*2026-10-16.*

The Elm package and the three crates carry one version number and are
released together under one tag. Every generated module names the
release that generated it (`elmConnectVersion_ = Proto.Version.v0_1`),
and the runtime exposes that value for every minor of its major, so a
runtime older than the generated code fails to compile at a line that
says why. Independent version numbers were the alternative; they would
need a compatibility table and a CI matrix to keep it true. A looser
sentinel, naming the oldest runtime the code could run against, as
protobuf-go's generated code does, is recorded; the strict one means
the gate compiles exactly the pair that ships. The looser variant would
name the oldest release whose runtime has everything the generated
code uses; it would change only the generator (which value it names)
and add a CI job compiling the corpus against that older runtime.
Where: design §8.1, §8.2.

### elm/json 1.1.4 at least

*2026-10-16.*

The runtime requires elm/json 1.1.4, which lists an object's keys
without calling the object's own `hasOwnProperty`, so a JSON key of
that name no longer breaks the decode of a map, a `Struct` or an `Any`
holding it. The alternative was to document the gap under older
versions; raising the floor closes it at the source. Where: design
§3.4.

### The CLI's `--include-imports`

*2026-10-15; narrowed 2026-10-16.*

The CLI's `--include-imports`, named after buf's, also generates the
imported files that declare a message or enum the requested packages
refer to, transitively, and off by default it generates what protoc
and buf generate from the same files. As first built it added every
imported file that declared anything and generated each imported
package whole; from 2026-10-16 it adds only the files declaring what is
referred to, each package from those files alone. Before, an import
used only for its options, such as
`google/api/client.proto`, `field_behavior.proto` or the googleapis
files the CLI embeds, brought a `Google.Api` module of some thirty
unused types, `HttpRule` among them, into every API that imported one.
Where: design §6.

### A failing run reports its warnings too

*2026-12-12.*

A run that fails reports the warnings it found as well as its errors,
at every stage that can fail: building the IR, the method checks after
it, and emitting. Before, a failing run returned its errors alone and
dropped its warnings, which came back only with generated files; the
cause was the shape of the result, not a limit of the generator, which
finds both in one pass. Warnings and errors are independent findings: a
warning says the same beside an error as beside a successful run, and
only errors fail a run or decide its exit code. The library returns a
failure's two lists apart (`Failure::errors`, `Failure::warnings`), so a
caller that counts errors cannot count a warning. A warning an error of
the same run causes is left out, as noise beside that error: a module
inside a package module reported as `naming::reserved_module`, or the
derived name a refused rename of a package or service leaves in place,
gets no `naming::runtime_namespace` or `naming::shadowing_module`, since
fixing the error moves it. A warning the same protos and options give on
a successful run is still reported, beside unrelated errors too. Both
binaries print the warnings first and the errors last, each in the
order found, so the last thing on a terminal is what failed; the CLI's
pointer to the diagnostics catalogue stays the final line. A run's
problems print as one report: one lead line for the whole run, counting
both kinds (`elm-connect has 1 error and 2 warnings for the input
protos`), in the same form whether the run has errors, warnings or
both, then the `warnings:` and `errors:` sections under those plain
sub-heads, errors last. Two leads, one opening the warnings and another
the errors, read as two reports. The plugin sends a failed run's whole
report as its error, so protoc and buf show one report as the CLI does.
Where: design §6.

## Verification

### Live verification

*2026-10-15.*

Until then the corpus and the route fixtures proved what is generated
and what request a call becomes, and the HTTP path (`Rpc.task`, `send`,
`sendTraced`, retries, timeouts, `withCredentials`, trackers, the error
reader and the transcoding request builder) was compile-checked and
unit-tested only. Five workstreams, in order, closed that, all built on
2026-10-15: a runner over one example API and one Go server, the
Connect conformance suite, the transcoding live tests, the notes
example with the README's snippets moved into it, and CI's `live` job.
The server is connect-go with Vanguard, the canonical Connect stack.
The runner's `XMLHttpRequest` is its own: xhr2 was the candidate and
was not taken, being unmaintained since 2022, its timeout socket
idleness and its status text invented. The suite's tests of response
headers and trailers failed through `sendTraced` until the `Trace`
carried them, the same day. The receive limit was declared to the
suite on 2026-10-20, with the limit itself. Where: design §7.

### Vendored protos for the live suite

*2026-10-15.*

The protos the example and the conformance suite generate from are
vendored, exported once with `buf export` at the commit the Buf Schema
Registry pinned and refreshed by `just protos-refresh`. Fetching them
was the alternative, and the first build: a dependency on the registry
being up whenever buf's cache was cold, a developer's first run or
CI's after a pin changed, and the registry was unavailable five times
in one day of runs. Where: design §7.

### Envoy through func-e, pinned through mise, in CI

*2026-10-21.*

The live suite runs Envoy's gRPC-JSON transcoder as its third
transcoder, locally and in CI's `live` job. func-e, pinned in
`mise.toml` with its checksums in `mise.lock`, downloads the Envoy
release that `conformance/live/envoy/envoy-version` names and runs it;
CI caches the download on that file. The alternatives were Docker,
which runs Envoy's own builds and can pin an image by digest, but is
not on GitHub's macOS runners and is heavy to run locally, and
Homebrew, which installs whatever Envoy it has that day and runs on
macOS only. func-e takes the same pinned version on Linux and macOS
without a daemon, and joins the toolchain the rest of the repository
already installs with mise. The cost accepted: the Envoy binary comes
from Tetrate's archive, checked against the digest in Tetrate's own
index, and the macOS build is Tetrate's, not the Envoy project's. Envoy
stays in CI unless the job's time grows out of proportion. Where:
design §7, docs/envoy.md.
