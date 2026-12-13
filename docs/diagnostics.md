# Diagnostics

Every problem elm-connect reports carries a code, such as
`naming::type_collision`, printed above its message. This page has one
entry for each code: what it reports and how to fix it. Search the page
for the code you were given.

- An **error** fails the run. A **warning** does not: its entry here
  begins "A warning."
- A run prints one report: a line counting what it found, then its
  warnings under `warnings:` and its errors under `errors:`. Warnings are
  printed whether the run fails or not.
- The help under each message names the fix for your case, with your
  names in it. This page says what the fixes are in general.
- A fix that is an option is written here as the protoc plugin takes it,
  then as the CLI does: `rename=notes.v1.Note:Memo` /
  `--rename notes.v1.Note:Memo`. The plugin's options go in
  `--elm-connect_opt=`, or under `opt:` in `buf.gen.yaml`;
  [generator.md](generator.md#options) describes each option.
- `<proto full name>` is an element's name as the proto declares it:
  `notes.v1.Note.page_count`, not `pageCount`.

## `input::`

The files the generator was given, and their syntax.

### `input::unknown_file`

A file was asked for that is not among the compiled files. Only a
program that calls the generator as a library can cause this: the CLI
and protoc ask for files they compiled.

- **Fix:** ask for a file the compiler was given. Check its name against
  the include paths.

### `input::file_not_found`

From the CLI only: a file named on the command line, or a file it
imports, was not found under any include path. For an import, the
snippet shows the `import` statement. The help says which include path
does not exist, if one does not, and lists the paths searched.

- **Fix:** add the directory the file is under with `-I`, and name the
  file relative to that directory.
- A `google/api` file other than the annotations the CLI carries needs a
  googleapis checkout on an include path
  ([install.md](install.md#googleapis)).

protoc reports a missing file in its own words.

### `input::not_proto3`

A file to generate is proto2: it declares `syntax = "proto2";`, or has no
`syntax` statement at all.

- **Fix:** make `syntax = "proto3";` the file's first statement.
- A file written as proto2 needs more than that line: `required` fields
  and default values have no Elm form.

### `input::editions`

A file declares an edition (`edition = "2023";`). elm-connect supports
only proto3.

- **Fix:** if the file uses nothing beyond proto3, declare
  `syntax = "proto3";` instead.

### `input::file_name`

A file's name contains a newline or another control character.

- **Fix:** rename the file.

### `input::field_name_conflict`

Two fields of one message have names that differ only in case and
underscores (`aB` and `ab`, `ID` and `Id`). protoc accepts such a file;
elm-connect does not.

- **Fix:** rename one of the fields in the proto. `rename` cannot help:
  the file is refused before any option applies.

## `options::`

The options: the plugin's parameter or the CLI's flags.

### `options::unknown_option`

The plugin parameter holds something that is not an option and its
value.

- **An option that does not exist** (`int_64=int`). The help asks "Did
  you mean `int64`?" when one is close.
- **A value the option does not take** (`int64=long`, `codec=proto`),
  for everything or for one element
  (`int64=notes.v1.Note.revision:long`). The help lists the values:
  "`int64` takes `string` (the default) or `int`".
- **A setting for one element given to an option that takes a value
  alone** (`unknown_json_fields=notes.v1:reject`).
- **A pair without `=`** (`streaming_methods`).

- **Fix:** correct the key or the value.
  [generator.md](generator.md#options) lists both.

The CLI's argument parser reports the same mistakes in its flags
itself, without the code.

### `options::duplicate_option`

An option is given twice.

- **Its value for everything, twice** (`bytes=string,bytes=bytes`).
- **Two settings for one element** (`int64=a.v1.B:int,int64=a.v1.B:string`),
  with the same value or not.
- **Two renames of one element.**

- **Fix:** keep the one you mean. An option may repeat only as `rename`,
  or to set it for different elements.

### `options::invalid_rename`

A `rename` is malformed, or gives a name its element cannot take.

- **Not `<proto full name>:<Elm name>`** (`rename=notes.v1.Note`). Give
  both sides: `rename=notes.v1.Note:Memo` / `--rename notes.v1.Note:Memo`.
- **A name that is not valid for the element.** The name is used as
  given, so it must be a valid Elm name of the right kind:

  | Element | Name | Example |
  |---|---|---|
  | message, enum, enum value, field of a oneof | starts with an uppercase letter; only ASCII letters and digits | `Memo` |
  | field, oneof, method | starts with a lowercase letter; only ASCII letters, digits and underscores; no underscore at the end; not an Elm reserved word | `heading` |
  | package | dot-separated parts, each starting with an uppercase letter; only ASCII letters, digits and underscores | `Notes.Api` |
  | service | one such part, without dots | `Notes` |

- **An enum value alias.** An alias shares the Elm constructor of the
  first value declared with its number: rename that value instead.

### `options::unknown_rename`

A `rename` names nothing in the generated packages. The message says
how far the name was followed; where that reached an element, the
snippet shows it.

- **A misspelled name.** The help asks "Did you mean …?" when a name is
  close. Name the element by its proto full name, as declared:
  `notes.v1.Note.page_count`, not `pageCount`. An enum value goes under
  its enum: `notes.v1.Visibility.VISIBILITY_PUBLIC`.
- **Something inside a field, a oneof, a method or an enum value.**
  Nothing is inside one: name the element itself.
- **An element of a package that is not generated.** Generate the
  package: pass `--include-imports` to `elm-connect gen` or
  `buf generate`, or name its file on protoc's command line.
- **A `google.protobuf` type.** These have fixed Elm types in the runtime
  and cannot be renamed.

### `options::invalid_target`

An option is set for one element, `key=<proto full name>:<value>`, in a
way it cannot be.

- **An empty name or value** (`int64=:int`). Give both:
  `int64=notes.v1.Note.revision:int` / `--int64 notes.v1.Note.revision:int`.
- **A misplaced wildcard.** A `*` is only ever the whole last part of a
  name, and covers the packages below that name: `notes.*` covers
  `notes.v1` and `notes.admin.v1`.
  - `no*es`, `notes.*.v1`: put the `*` last, after a `.`.
  - `*`, `.*`: to set the option for everything, give the value alone,
    `int64=int`.
  - `notes.v1.Note.*`, after something that is not a package: name the
    element itself, `int64=notes.v1.Note:int`, if the option can be set
    for it (next case).
- **A kind of element the option cannot be set for** (`codec` for a
  method, `unknown_enums` for a message). The snippet shows the element.

  | Option | Can be set for |
  |---|---|
  | `int64`, `bytes` | a field, message or package |
  | `unknown_fields` | a message or package |
  | `unknown_enums` | an enum or package |
  | `streaming_methods`, `unbound_methods` | a method, service or package |
  | `codec` | a service or package |

  Where there is an element to set it for instead, the help names it: a
  field's message for `unknown_fields`; a field's enum, an enum value's
  enum or the enums nested in a message for `unknown_enums`; a method's
  service for `codec`; the methods that take or return a message for
  `streaming_methods` and `unbound_methods`.
- **A method the option has no effect on**: `streaming_methods` for a
  method that does not stream, `unbound_methods` for a method that has a
  `google.api.http` rule. Remove the setting, or name the method,
  service or package you meant.
- **A field the option has no effect on**: `int64` for a field that
  holds no 64-bit integer or wrapper of one (a map's 64-bit keys do not
  count), `bytes` for a field that holds no `bytes` or `BytesValue`.
  Remove the setting, or name the field, message or package you meant.

### `options::unknown_target`

An option is set for something that is not in the generated packages.

- **A misspelled name.** The help asks "Did you mean …?" when a name is
  close. Name the element by its proto full name, as declared.
- **The start of a package name** (`notes`, where the files declare
  `notes.v1`). A package is named exactly: `int64=notes.v1:int`. For
  every package below a name, use a wildcard: `int64=notes.*:int` /
  `--int64 'notes.*:int'`.
- **A wildcard that covers no generated package.** If the packages below
  the name are not generated, generate them (next case). If the name is
  itself a package with none below it (`notes.v1.*`), name the package:
  `int64=notes.v1:int`.
- **An element of a package that is not generated.** Generate the
  package: pass `--include-imports` to `elm-connect gen` or
  `buf generate`, or name its file on protoc's command line.
- **A `google.protobuf` type.** elm-connect never generates
  `google.protobuf`. For `int64` and `bytes`, set the option for the
  field that uses the type instead.
- **A map field's entry message** (`notes.v1.Note.LabelsEntry`). A map
  field becomes a `Dict`, with no type for its entries. Set the option
  for the map field (`int64`, `bytes`), for the field's message
  (`unknown_fields`) or for the enum of its values (`unknown_enums`).

### `options::invalid_module_prefix`

`module_prefix` is not an Elm module name.

- **Fix:** `module_prefix=Api.Notes` / `--module-prefix Api.Notes`: parts
  separated by dots, each starting with an uppercase letter, followed by
  letters, digits or underscores.

## `naming::`

An Elm name that cannot be formed, or that another element already has.

Most of these have the same two fixes. Renaming the element in the proto
changes it for every client. Giving it an Elm name with
`rename=<proto full name>:<Elm name>` /
`--rename <proto full name>:<Elm name>` changes only the generated Elm.
A package's Elm name is a whole module name, such as `Notes.Api`, so its
`rename` is written `rename=<package>:<Elm module>` /
`--rename <package>:<Elm module>`. The help writes the `rename` out for
the element at fault.

### `naming::invalid_module`

A package has no Elm module name.

- **A part of the package name does not start with a letter**
  (`inventory.v1._2024`). Rename the package, or give it an Elm module
  name: `rename=<package>:<Elm module>` /
  `--rename <package>:<Elm module>`, as in
  `rename=inventory.v1._2024:Inventory.V1.Y2024`.
- **A file to generate has no `package` statement.** Add one, such as
  `package notes.v1;`. No `rename` can name such a file.

### `naming::invalid_type`

A message or enum has no valid Elm type name: its name is only
underscores, or has a digit before its first letter (`_3dModel`).

- **Fix:** rename it in the proto, or
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.

### `naming::invalid_field`

A field or oneof has no valid Elm record field name: its name is only
underscores, or has a digit before its first letter (`_2nd_label`).
Any other name is converted, not refused: `Label` becomes `label`.

- **Fix:** rename it in the proto, or
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.
- **A field of a oneof** (`_1x`) is reported for its value in the
  message's descriptor module, which follows its proto name. Rename it in
  the proto: a `rename` changes its constructor, not that value.

### `naming::invalid_method`

A method has no valid Elm value name: its name is only underscores, or
has a digit before its first letter (`_9Lives`). Any other name is
converted, not refused: `HTTPGet` becomes `httpGet`.

- **Fix:** rename it in the proto, or
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.

### `naming::invalid_service`

A service's name does not start with a letter (`_2Jobs`), so it has no
Elm module name.

- **Fix:** rename it in the proto, or
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.

### `naming::field_collision`

Two fields of a message, or a field and a oneof, become the same Elm
record field (`display_name` beside a oneof `displayName`).

- **Fix:** rename one of them in the proto, or give one another Elm name:
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.
- If a `rename` gave one of them the name, the help points at it: change
  it there.

### `naming::type_collision`

Two messages, enums or oneofs of a package become the same Elm type. A
package's types all go in one Elm module, with nested names joined:
`Outer.Inner` becomes `OuterInner`, which a message `OuterInner` also
is.

- **Fix:** rename one of them in the proto, or give one another Elm name:
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.

### `naming::constructor_collision`

Two names of a package become the same Elm constructor. Enum values,
oneof cases and message record constructors share one set of names: an
enum value `STATUS_ACTIVE` meets a message `StatusActive`.

- **Fix:** rename one of them in the proto, or give one another Elm name:
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.
- **An enum kept by `unknown_enums`** gets an extra constructor, its Elm
  name followed by `Unrecognized`, which an enum value
  `STATUS_UNRECOGNIZED` meets. Rename the other element; the extra
  constructor has no name of its own to change.

### `naming::value_collision`

Two values of one generated module get the same name.

- **Two methods of a service** (`GetSettings` beside `Get_Settings`).
- **A method and another method's descriptor or route function.** Each
  method `GetNote` also gets `descriptorGetNote` and, for each HTTP
  binding, `routeGetNote0`, which methods named `DescriptorGetNote` or
  `RouteGetNote0` meet. A service whose `codec` is `binary` has no route
  functions.
- **Two fields of a message, in its descriptor module.** This can
  happen when a `rename` gives a field the name a field of a oneof has.

- **Fix:** rename one of them in the proto, or give one another Elm name:
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.

### `naming::codec_collision`

A type is named for another type of its package with a codec's affix,
so the two get codecs of the same name. It is reported whatever `codec`
is set to.

- **`Binary` at the end** (`NoteBinary` beside a message or oneof
  `Note`): `encodeNoteBinary` is both `Note`'s binary encoder and
  `NoteBinary`'s JSON encoder. An enum has no binary codecs, so a type
  named for an enum this way meets nothing.
- **`Maybe` in front of an enum's name** (`MaybeStatus` beside an enum
  `Status`): both get the JSON decoder `decodeMaybeStatus`.
- **`With` at the end** (`NoteWith` beside a `Note` that can contain a
  `google.protobuf.Any`): both get the JSON decoder `decodeNoteWith`.

- **Fix:** rename one of them in the proto, or give one another Elm name:
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.

### `naming::module_collision`

Two proto names become the same Elm module, or modules whose names
differ only in case, which are one file on macOS and Windows. Packages,
services, messages and enums each become a module: `notes.v1.Note`
becomes `Notes.V1.Note`, which a package `notes.v1.note` also is.

- **Fix:** rename one of them in the proto, or give one another Elm name:
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`; for a package,
  `rename=<package>:<Elm module>` / `--rename <package>:<Elm module>`.

### `naming::reserved_name`

A generated type or constructor takes a name its module already uses
for one of elm/core's: `String`, `Maybe`, `Nothing`, or `Dict` in a
package with a map field. It is reported only where the module uses the
name, so a message `Dict` in a package without a map field is fine.

- **Fix:** rename it in the proto, or give it another Elm name:
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>`.
- If a `rename` gave it the name, the help points at it: change it there.

### `naming::reserved_module`

A generated module has a name it cannot have.

- **The name of a module of the runtime, or of a package the runtime
  depends on** (`Time`, `Json.Decode`, `Proto.Json.Encode`). Give it
  another name with `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>` (for a package,
  `rename=<package>:<Elm module>` / `--rename <package>:<Elm module>`),
  or move every generated module with `module_prefix=Api` /
  `--module-prefix Api`.
- **A part that is a file name Windows reserves** (`CON`, `PRN`, `AUX`,
  `NUL`, `COM1` to `COM9`, `LPT1` to `LPT9`, in any case: a message
  `Con`, a package `devices.aux`). It is reported on every system, so
  that the generated code can be checked out anywhere. Give it another
  name with `rename`; a prefix does not help.

### `naming::runtime_namespace`

A warning. Generated modules are named `Rpc` or `Proto`, or sit inside
one (`Rpc.V1`, `Proto.Notes`). Those names are the runtime's: a later
release may add a module of the same name, and imports of it would then
be ambiguous. One warning per run lists the modules.

- **Fix:** move every generated module with `module_prefix=Api` /
  `--module-prefix Api`, or rename the packages with
  `rename=<package>:<Elm module>` / `--rename <package>:<Elm module>`.
- **If `module_prefix` itself begins with `Rpc` or `Proto`**, change the
  prefix. Renaming a package does not help: its module goes under the
  prefix too.

### `naming::shadowing_module`

A warning. A generated module takes the name of a module of elm/html,
elm/browser, elm/url, elm/svg, elm/file, elm/random, elm/regex,
elm/parser or elm/virtual-dom (`Html`, `Url.Parser`). The generated code
compiles, but an application that also uses that package cannot import
the module. One warning per module.

- **Fix:** give it another name with
  `rename=<proto full name>:<Elm name>` /
  `--rename <proto full name>:<Elm name>` (for a package,
  `rename=<package>:<Elm module>` / `--rename <package>:<Elm module>`),
  or move every generated module with `module_prefix=Api` /
  `--module-prefix Api`.

## `types::`

A proto type with no Elm form, or types nested deeper than most
runtimes read.

### `types::unsupported_well_known`

A field, request or response uses a `google.protobuf` type that
elm-connect does not support, such as `Api` or `Type`.

- **Fix:** use a message of your own, or a supported well-known type:
  `Timestamp`, `Duration`, `FieldMask`, `Empty`, `Any`, `Struct`,
  `Value`, `ListValue` or a wrapper such as `Int32Value`.

### `types::deep_nesting`

A warning. The generated messages hold each other in a chain of more
than 100, counting the outermost. Most protobuf runtimes refuse a
message nested more than 100 deep. The help says whether the generated
Elm code refuses this chain too
([calling.md](calling.md#nesting-depth) says when it does). One warning
per run, for the longest chain.

- **Fix:** shorten the chain to 100 messages: merge levels into one
  message, or hold the deep part as `bytes`.

## `services::`

A method the generator refuses or leaves out.

### `services::streaming`

A method streams requests, responses or both. elm-connect generates
unary calls only.

- **Fix:** leave the method out and generate the rest:
  `streaming_methods=<proto full name>:skip` /
  `--streaming-methods <proto full name>:skip` for one method (or, with
  its name, for a service or a package), or `streaming_methods=skip` /
  `--streaming-methods skip` for every streaming method.

It is a warning, not an error, for a method `streaming_methods` already
skips: no call is generated for it.

### `services::unbound_method`

A method has no `google.api.http` rule, and `unbound_methods` is `error`
for it.

- **Fix:** add a rule to the method.
- If the server serves the method at
  `POST /<package>.<Service>/<Method>`
  ([transcoding.md](transcoding.md#methods-without-an-http-rule) says
  which servers do), allow that instead:
  `unbound_methods=<proto full name>:implicit` /
  `--unbound-methods <proto full name>:implicit` for the method, or
  `unbound_methods=implicit` / `--unbound-methods implicit` for every
  method.

## `route::`

A `google.api.http` rule the client cannot follow, or two that no
server serves side by side.

### `route::rule`

An HTTP rule is not one a client can send.

- **No path.** Set one of `get`, `put`, `post`, `delete` or `patch` to a
  path, or `custom` to a kind and a path.
- **A `custom` kind that is not an HTTP method name**, or is `CONNECT`,
  `TRACE` or `TRACK`, which browsers refuse to send. Use a method name
  such as `HEAD`.
- **Additional bindings inside an additional binding.** Move them into
  the rule's own `additional_bindings`.

### `route::template`

An HTTP rule's path is not valid.

- **It does not parse.** The message says why. A path is `/` followed by
  segments separated by `/`: literals, `*`, `**` (last only) and
  variables such as `{name}` or `{name=messages/*}`. A custom verb such
  as `:cancel` may end it.
- **A `*` or `**` outside a variable.** Put it in one, such as
  `{name=*}`, so that a request field fills it.

### `route::path_field`

A path variable names something a path cannot hold.

- **No such field in the request.** The help asks "Did you mean …?" when
  a field is close.
- **A field that is repeated, a map or a message.** A path variable holds
  one value: a scalar, an enum, or a `Timestamp`, `Duration`, `FieldMask`
  or wrapper.
- **A field inside a well-known type** (`{at.seconds}`). A path holds
  such a type as one value, not field by field: bind the field that
  holds it, `{at}`. The help names it.
- **The same field twice.** Remove one.

- **Fix:** name a field of the request that is not repeated and holds one
  of those. A field inside a message field is written `{book.name}`.

### `route::body_field`

`body` names something that is not a message field of the request. The
help asks "Did you mean …?" when a field is close.

- **Fix:** set `body` to `*` for every field not in the path, or to the
  name of a non-repeated message field of the request, or leave it out.

### `route::get_body`

A `get` rule, or a `custom` one of kind `GET` or `HEAD`, has a `body`.
A browser sends those without one, so the body's fields would never
reach the server.

- **Fix:** leave `body` out, which sends the fields outside the path as
  query parameters, or bind the method with `post`, `put` or `patch`.

### `route::response_body`

`response_body` names something that is not a field of the response.
The help asks "Did you mean …?" when a field is close.

- **Fix:** name one of the response's own fields, or leave
  `response_body` out to read the whole response.

### `route::query_field`

A rule would send something as query parameters that cannot be sent
that way. Every request field outside the path and the body is a query
parameter.

- **A field that is a map, a repeated message, a message that contains
  itself, an `Any`, a `Struct`, `Value` or `ListValue`, or nested more
  than 100 messages deep.** Send the field in the body (`body: "*"`, or
  a `body` field that contains it), or move it out of the request.
- **The request itself is a well-known type** other than `Empty`, and
  the rule has no `body`. Send the request as the body: `body: "*"`,
  under `post`, `put` or `patch`.

### `route::ambiguous_binding`

A warning. Two bindings have the same HTTP method and the same path
shape, so they match the same requests: `/v1/{name=messages/*}` and
`/v1/messages/{id}` are both `/v1/messages/*`. Additional bindings
count, and so does every method's own route,
`POST /<package>.<Service>/<Method>`. Servers disagree on which of the
two answers such a request, and none serves both
([envoy.md](envoy.md#where-envoy-and-the-fixtures-part)). One warning
per pair, at the second binding.

- **Fix:** give one of them a different path or HTTP method.

## `generate::`

The set of packages to generate, and how they refer to each other.

### `generate::not_generated`

A generated package refers to a type of a package that is not
generated.

- **Fix:** generate that package too. Pass `--include-imports` to
  `elm-connect gen` or `buf generate`, or name the package's file on
  protoc's command line.

### `generate::import_cycle`

Generated packages refer to each other in a cycle. Each package becomes
an Elm module, and Elm modules cannot import each other in a cycle.

- **Fix:** move the types that refer to each other into one package.

## `internal::`

A bug in elm-connect, reported instead of generating wrong code.

### `internal::untyped_route`

The generator accepted a `google.api.http` binding and then could not
write its route function. The message names the method, the binding's
number (0 for the rule's own, then each additional binding) and its
HTTP method and path.

- **Fix:** none in your protos. Please report it at
  <https://github.com/bruckner/elm-connect/issues> with the method's
  request message and its rule. Until it is fixed, removing that binding
  from the rule lets the rest generate.

## Notes

**What may change.** Within a major version codes are added, and none is
removed or changes its meaning
([design §8.3](design.md#83-the-surfaces-and-their-promises)). The words
of a message or a help, and how they are rendered, may change in any
release.

**Warnings an error explains.** A run leaves out a warning that one of
its errors causes: a module-name warning about a module inside a package
reported as `naming::reserved_module`, or about the name a refused
`rename` leaves in place.

**For contributors: where each is tested.** A case in
[`conformance/cases`](../conformance/cases) pins each code's rendered
output, from the case's `input/` protos and its `options.txt`
parameter. Six codes the corpus cannot reach are tested elsewhere:

| Code | Why not the corpus | Tested by |
|---|---|---|
| `input::unknown_file` | the corpus asks for every file it compiles | `crates/elm-connect-gen/tests/ir/build.rs`, the plugin's tests |
| `input::editions` | the corpus's compiler cannot parse an editions file | `crates/elm-connect/tests/compile_errors.rs`, the plugin's tests |
| `input::file_name` | the corpus cannot hold such a file | `crates/elm-connect-gen/tests/ir/build.rs` |
| `input::file_not_found` | the corpus's compiler stops first | `crates/elm-connect/tests/compile_errors.rs` |
| `input::field_name_conflict` | the corpus's compiler refuses the file itself | `crates/elm-connect/tests/compile_errors.rs`, the plugin's tests, `crates/elm-connect-gen/src/diagnostics/field_names.rs` |
| `internal::untyped_route` | no binding the generator accepts reaches it | unit tests in `crates/elm-connect-gen/src/emit.rs` |
