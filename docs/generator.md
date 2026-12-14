# The generator

The generator turns `.proto` files into Elm modules. It comes as two
binaries with the same options and the same output: `elm-connect`, a CLI
that compiles the protos itself, and `protoc-gen-elm-connect`, a plugin
for protoc and buf. [install.md](install.md) installs them.
`elm-connect --help` says where to start, and `elm-connect guide` prints
the [guide](guide.md), for a reader with only the binary.
The protobuf language and the JSON mapping the generator follows are
listed, with links, in [specs.md](specs.md).

## What a proto becomes

Each package becomes a module of its types and their codecs
(`notes.v1` → `Notes.V1`), each service a module of one function per
method (`Notes.V1.NotesService`), and each message and enum a module of
its descriptor (`Notes.V1.Note`, [descriptors.md](descriptors.md)). The
forms below are those of the default options unless a row says
otherwise.

| Proto | Elm |
|---|---|
| `message Note` | `type alias Note = { … }`, a record with a field per proto field in declaration order, named in lowerCamelCase (`create_time` → `createTime`); with it `defaultNote`, `encodeNote`, `decodeNote` and `messageNote : Proto.Message.Message Note`, its typed value. Build a message from its default by record update, `{ defaultNote | title = "x" }`, rather than as a record literal: the update keeps compiling when the message gains a field. Elm's record update takes an unqualified name, so `{ Notes.V1.defaultNote | … }` does not compile; bind the default first, `let note = Notes.V1.defaultNote in { note | title = "x" }` ([quick start](quickstart.md#4-send-a-call)). When the message keeps unknown fields (`unknown_fields=keep`, for everything or by target) the record ends in `unknownFields_ : Proto.Unknown.Fields`, the fields read from a protobuf binary whose field numbers or types are unrecognized |
| `string`, `bool` | `String`, `Bool` |
| `int32`, `uint32`, `sint32`, `fixed32`, `sfixed32` | `Int` |
| `double`, `float` | `Float` |
| `int64`, `uint64`, `sint64`, `fixed64`, `sfixed64` | `String`, the exact decimal value (default `"0"`); under `int64=int`, `Int`. A field's `jstype` option overrides either: `JS_STRING` gives `String`, `JS_NUMBER` `Int`; a target naming the field overrides that ([Options](#options)) |
| `bytes` | `String`, the base64 text as received; under `bytes=bytes`, `Bytes.Bytes` from elm/bytes |
| a field without presence (`string title = 2;`) | the value itself, its default when absent (`""`, `0`, `False`, the enum's zero value) |
| `optional string subtitle = 1;` | `Maybe String` |
| a singular message field, `optional` or not | `Maybe Author` |
| `repeated string tags = 4;` | `List String` |
| `map<string, V>` | `Dict String V` |
| `map<K, V>` with a 32-bit integer key | `Dict Int V` |
| `map<K, V>` with a 64-bit integer key | `Dict String V`, under `int64=int` too |
| `map<bool, V>` | `List ( Bool, V )`, since `Bool` is not `comparable` |
| `enum Visibility` | `type Visibility = VisibilityUnspecified \| VisibilityPrivate \| …`: one constructor per value, the type's name in front of the value's with the enum's own prefix dropped (`VISIBILITY_PRIVATE` → `VisibilityPrivate`), an alias folded into its first value; with it `encodeVisibility`, `decodeVisibility`, `enumVisibility : Proto.Enum.Enum Visibility`, and its number conversions `numberOfVisibility : Visibility -> Int` and `numberToVisibility : Int -> Visibility` ([Binary codecs](#binary-codecs)). A value the client does not know is dropped: a field without presence reads it as the zero value, an `optional` field as `Nothing`, a list or map leaves it out and a oneof is not set by it; an unknown number is dropped unless the enum is kept (`unknown_enums=keep`, for everything or by target), and an unknown name too, but under `unknown_json_fields=reject`, where it fails the decode. Every enum also gets `decodeMaybeVisibility : Json.Decode.Decoder (Maybe Visibility)`, which `optional`, repeated, map and oneof placements read it with, `Nothing` for a value it drops; a type named `MaybeVisibility` beside it is `naming::codec_collision`. When the enum is kept the type ends in `VisibilityUnrecognized (Proto.Enum.Unrecognized Visibility)`, which holds a number the proto does not declare and is written back as that number; `numberToVisibility : Int -> Visibility` gives it for any such number, and `Proto.Enum.number` reads the number held |
| `oneof kind { string text = 11; string link = 12; }` | a field `kind : NoteKind`, with `type NoteKind = NoteKindNotSet \| NoteKindText String \| NoteKindLink String`; a `google.protobuf.Empty` member has no argument |
| `google.protobuf.Timestamp` | `Maybe Proto.Timestamp.Timestamp` (bare in a list, map or oneof): seconds and nanoseconds, exact; `Proto.Timestamp.toPosix` and `fromPosix` convert at the edges. One read from protobuf binary is held as the peer wrote it, which may not be a valid timestamp; `Proto.Timestamp.isValid` says, and a proto3 JSON write refuses one that is not. A timestamp is not `comparable`, and its text does not sort by the instant (it has 0, 3, 6 or 9 fractional digits), so code that keyed a `Dict` or sorted by RFC 3339 strings uses the fields `Proto.Timestamp.toSecondsAndNanos` gives |
| `google.protobuf.Duration` | `Maybe Proto.Duration.Duration` (bare in a list, map or oneof): seconds and nanoseconds, exact. One read from protobuf binary is held as the peer wrote it, which may not be a valid duration; `Proto.Duration.isValid` says, and a proto3 JSON write refuses one that is not |
| `google.protobuf.FieldMask` | `Maybe Proto.FieldMask.FieldMask`, an alias of `List String`: the paths by proto name, `Just [ "create_time" ]`; `Nothing` is no mask and `Just []` the empty one, which are sent apart. `Proto.FieldMask.toString` gives its proto3 JSON text, `Nothing` for a mask with a path that is empty or holds a comma, or whose lowerCamelCase form reads back as another path (`"address_line_1"`, or a camelCase path such as `"createTime"`); a proto3 JSON write refuses such a mask, and protobuf binary carries it |
| `google.protobuf.Empty` | `Maybe ()` (bare `()` in a list or map, and as a request or response): `Nothing` is absent and not written, `Just ()` is written `{}` |
| `google.protobuf.Struct` | `Maybe Proto.Value.Struct` (bare in a list, map or oneof), an alias of `Dict String Proto.Value.Value`: a JSON object's members by key |
| `google.protobuf.Value` | `Maybe Proto.Value.Value` (bare in a list, map or oneof), a union of JSON's six kinds whose `==` compares content; `Just ValueNull` is a `Value` set to null |
| `google.protobuf.ListValue` | `Maybe Proto.Value.ListValue` (bare in a list, map or oneof), an alias of `List Proto.Value.Value`: a JSON array's elements |
| the wrappers (`StringValue`, `Int32Value`, …) | `Maybe` of the wrapped type's form: `Maybe String`, `Maybe Int`; `Int64Value` and `UInt64Value` follow `int64`, `BytesValue` follows `bytes` |
| `google.protobuf.Any` | `Maybe Proto.Any.Any` ([descriptors.md](descriptors.md#any)) |
| `google.protobuf.NullValue` | `()`, written `null`: a singular field, `optional` too, is never written, since its one value is the default; a list or map holds `null`s; a oneof member has no argument and `null` sets it |
| a recursive message (`repeated Node children`) | the field that closes the cycle holds a wrapper, `List Node_`, with `type Node_ = Node_ Node`; fields that close no cycle hold the record itself. Its codecs take the nesting depth, as those of every message that nests (next row) |
| a message that nests: one that reaches, through its fields at any depth, a message on a cycle, a `Value`, `Struct` or `ListValue`, or an `Any` (a recursive message does) | `decodeNestedNote : Int -> Json.Decode.Decoder Note` (`decodeNestedNoteWith` when it takes the registry), its decoder at a nesting depth, which reads at most 100 levels counting it as one ([calling.md](calling.md#nesting-depth)); `decodeNote` is `decodeNestedNote 1`, and the message holding it reads it one level deeper. A oneof of it with a member that counts on from the message (one that nests, a `Value`, `Struct`, `ListValue` or `Any`) gets `decodeNestedNoteKind` likewise. A message that does not nest gets none of these |
| a nested message or enum (`Outer.Inner`) | a type named by its path, `OuterInner`, in the package's module |
| a type of another generated package | the type from that package's module, `Users.V1.User` |
| `service NotesService` | a module `Notes.V1.NotesService`: per unary method a call, `getNote : Notes.V1.GetNoteRequest -> Rpc.Call Rpc.Json Notes.V1.GetNoteRequest Notes.V1.Note`; per binding of its `google.api.http` rule a route function, `routeGetNote0 : Notes.V1.GetNoteRequest -> Proto.Route.Route` (for a method with a body that holds a value a JSON write can refuse, such as an `Any`, a `Timestamp` or a `Value`, a function of the request and the JSON the send writes, `Notes.V1.CreateNoteRequest -> Json.Encode.Value -> Proto.Route.Route`), which the call holds ([transcoding.md](transcoding.md)); and its method descriptor, `descriptorGetNote`, the proto's facts about it as data, which the call does not hold |
| a request message whose bindings put fields in the query | `queryOfListNotesRequest : ListNotesRequest -> List ( String, String )` in its package's module, the query parameters its route functions share. It exists when a service generated in the same run binds the message's fields to the query, so a service's module and its request messages' module generated in separate runs can disagree, and the compiler reports the missing `queryOf`: generate a service with the packages it uses in one run. A `Timestamp`, `Duration` or `FieldMask` parameter's text is its type's `toString`, which has none for a value that is not valid, or a mask with no JSON form: a singular one is then left out, as an unset one is (`Maybe.andThen`), and a repeated parameter leaves that element out and keeps the rest (`List.filterMap`). A send over JSON refuses such a request before it builds the route |
| a streaming method | a diagnostic; where `streaming_methods` is `skip` for it, left out with a warning |
| comments and `deprecated` | each type, call and descriptor is documented with the proto's comment for it, its one-line declaration, and `Deprecated.` where the proto says so; a call also names its Connect path, its HTTP bindings and its codecs (`Codecs: JSON.`), and a package's module carries the comment on its `package` statement |
| `google.protobuf` itself | nothing: the well-known types map to the runtime |

Every generated module starts with a line naming the elm-connect
version and the protos that produced it, and defines
`elmConnectVersion_`, which [install.md](install.md#versions) explains.
A package is generated whole, from every given file declaring it.

## Names

The Elm names follow from the proto's, by a fixed rule:

- Fields, oneofs and methods become lowerCamelCase from their proto
  names (`create_time` → `createTime`, `GetNote` → `getNote`), not from
  `json_name`, which only changes the wire. A field whose JSON or proto
  name is a property every JavaScript object inherits (`constructor`,
  `toString`, `__proto__`, …) is read with the `Own` form of its step
  (`Proto.Json.Decode.fieldOwn`), and a message with a `__proto__` JSON
  key is written with `Proto.Json.Encode.objectWithProto`, so these
  read and write like any other field.
- A leading run of capitals is lowercased as one word: `ID` → `id`,
  `URLPath` → `urlPath`, `HTTPGet` → `httpGet`, and a plural acronym
  with its `s`, `IDs` → `ids`. Leading underscores are dropped
  (`_internal` → `internal`).
- An Elm reserved word gets a trailing underscore: a field `type` is
  `type_`, still `"type"` on the wire.
- Messages, enums and services keep their proto spelling (`URLPath`
  stays `URLPath`); a nested message or enum is prefixed with the names
  of the messages enclosing it (`Outer.Inner` → `OuterInner`). A
  package's segments are capitalized (`notes.v1` → `Notes.V1`).
- An enum value drops the enum's own prefix, or for a nested enum the
  whole nesting path, whichever it starts with, and takes the type's
  name in front: in `message Note { enum Kind { … } }`, both
  `KIND_DRAFT` and `NOTE_KIND_DRAFT` become `NoteKindDraft`.
- The runtime's types are written qualified (`Proto.Timestamp.Timestamp`,
  `Proto.Duration.Duration`, `Proto.Any.Any`, `Proto.Value.Value`), so a
  message may share a name with one: a `message Duration` holding a
  `google.protobuf.Duration` generates as it is. Only elm/core's names that generated code writes
  bare (`String`, `Maybe`, `Just`, `Dict` in a module with a map field,
  and the like) are refused as `naming::reserved_name`.

Two names that meet after these rules are a diagnostic, never a silent
rename ([diagnostics.md](diagnostics.md)), and `rename` (below) gives
any element another name. The design's
[§3.7](design.md#37-naming) has the full rule and its edge cases.

## Options

Both binaries take the same options: the protoc plugin as
`--elm-connect_opt=key=value,key=value`, the CLI as flags.

An option that takes targets also takes a value for one proto element:
`key=<proto full name>:<value>` beside `key=value`, which sets it for
everything. The element is named by its full name, as `rename` names
one, and a target may be given once per element, any number of times;
the value for everything is given once. On the CLI the flag repeats
and takes either form. A target covers what is inside its element: a
message its fields and the messages nested in it, a service its
methods, and a package the messages and services declared in it. A
package target names a package that a
generated file declares, exactly: `notes` covers `notes`, not
`notes.v1`, which is a package of its own. To cover the packages below
a name, end it in a wildcard: `notes.*` covers `notes.v1` and
`notes.admin.v1`, every package whose name is `notes.` and one or more
further parts, but not `notes` itself. The wildcard is only ever the
whole last part, as in `google.api`'s selectors, and an option that
takes package targets takes it. Where several settings cover an
element, the most specific wins: a target naming the element, then the
target of each message enclosing it from the inside out (a field's own
message first) or of a method's service, then its package's, then each
wildcard covering its package from the longest prefix to the shortest,
then the value for everything, then the default. Every option but
`unknown_json_fields`, `rename` and `module_prefix` takes targets.
`int64` and `bytes`, which decide how a field holds its values, take
targets naming a field, a message, a package or the packages below a
name; `unknown_fields`, which a message decides for itself, takes
targets naming a message, a package or the packages below a name;
`unknown_enums`, which an enum decides for itself, takes targets naming
an enum, a package or the packages below a name; `streaming_methods`
and `unbound_methods`, which decide what a method gets, take targets
naming a method, a service, a package or the packages below a name;
`codec`, which a service decides for itself, takes targets naming a
service, a package or the packages below a name.

| Option | CLI flag | Values | Effect |
|---|---|---|---|
| `int64` | `--int64` | `string` (default), `int`; targets: field, message, package | How 64-bit integers are held, map values and the `Int64Value` and `UInt64Value` wrappers included; a map's keys are text under either. `string` is exact; `int` gives Elm `Int`s, and a value outside ±(2^53 − 1) fails to decode. A field's `jstype` option (`JS_NUMBER`, `JS_STRING`) beats every value but a target naming that field. A target naming a field whose code it does not change (a `string` field, a message field) is `options::invalid_target`: name the message instead. One record may hold one field as `Int` and another as `String`. |
| `bytes` | `--bytes` | `string` (default), `bytes`; targets: field, message, package | How `bytes` fields are held, map values and the `BytesValue` wrapper included. `string` is the base64 text as received; `bytes` gives elm/bytes' `Bytes` (add elm/bytes to your `elm.json`). `Proto.Bytes` converts either way under both. A target naming a field whose code it does not change (a `string` field, a message field) is `options::invalid_target`: name the message instead. One record may hold one field as `String` and another as `Bytes`. Beware: Elm's `==` does not look inside a `Bytes`, so any two compare equal: a record differing only in a `Bytes` field equals the other, `Expect.equal` passes when the bytes differ, and a check for whether your model changed misses a change to them. |
| `unbound_methods` | `--unbound-methods` | `implicit` (default), `error`; targets: method, service, package | What a method without a `google.api.http` rule gets. `implicit`: a call like any other, sent over transcoding on the implicit route ([transcoding.md](transcoding.md#methods-without-an-http-rule)). `error`: a `services::unbound_method` diagnostic, for servers that serve rules alone. Each method gets what its own setting says, so one service may be checked and another not. A target naming a method that has a rule is `options::invalid_target`, as is one naming a message, field, oneof, enum or enum value. |
| `streaming_methods` | `--streaming-methods` | `error` (default), `skip`; targets: method, service, package | What a client, server or bidirectional streaming method gets. `error`: a `services::streaming` diagnostic. `skip`: left out of its service's module, with a warning on stderr, and the rest generated. Each streaming method gets what its own setting says, so one run may skip some and report others. A service left with no method gets no module. A target naming a unary method is `options::invalid_target`, as is one naming a message, field, oneof, enum or enum value. |
| `codec` | `--codec` | `both` (default), `json`, `binary`; targets: service, package | The codec each method's calls are typed at, the `codec` in `Rpc.Call codec req res`, and so which clients send them. It does not decide which codecs exist: every message gets both, its typed value and its package's `registry` whatever it says. `both`: free in the codec; calls are `Rpc.Call codec req res`, which any client sends. `json`: proto3 JSON alone, which Connect's JSON codec and transcoding speak; calls are `Rpc.Call Rpc.Json req res`. `binary`: protobuf binary alone, which Connect's binary codec (its `application/proto`) and gRPC-Web speak; calls are `Rpc.Call Rpc.Binary req res`. `json` and `binary` are for an application that speaks one codec: narrower call types, and the other codec's code behind each call left out of its bundle; a minimal JSON client is 7.2 KB gzipped (40 %) smaller and starts 1.3 ms sooner under `json` than under the default. Each service's module follows its own setting, so one package may hold a service typed at JSON, one at binary and one at both; a request message gets a query encoder when a service whose calls carry JSON puts its fields in a query. A target naming a method is `options::invalid_target`: name its service, since the codec is the service's; as is one naming a message, field, oneof, enum or enum value. A service with no generated method takes a target too. See [Binary codecs](#binary-codecs) and [calling.md](calling.md#choosing-the-codec). |
| `unknown_fields` | `--unknown-fields` | `drop` (default), `keep`; targets: message, package | What becomes of a field that protobuf binary carries and the message's schema does not know, such as one a newer server added. `drop`: skipped, so a message read and written back loses it. `keep`: the message's record gains a last field, `unknownFields_ : Proto.Unknown.Fields`, in which a binary read keeps such fields (and a declared field in a wire type its declaration does not take); a binary write puts them back after the known fields, and `==` sees them. Proto3 JSON carries none: a JSON read gives none and a JSON write leaves them out. Every record literal of a message that keeps them then names the field, `unknownFields_ = Proto.Unknown.empty`; a record built from the default (`{ note \| title = "x" }`) needs nothing. Each message follows its own setting, its record, default and codecs alike: a kept message may hold a dropped one and the reverse, and each keeps or drops its own. A target naming a field, oneof, enum, service or method is `options::invalid_target`: name the message. Messages the runtime holds as its own types (the well-known types) and map entries keep nothing. The `Proto.Unknown` module documents the field and what `==` calls equal. The cost: about 0.7 KB gzipped on the notes example and 0.5 KB on a minimal binary client; a binary decode 1 to 2 % slower with no unknown fields to keep, and slower as more arrive (decisions.md, "Unknown fields kept in the record, by option"). |
| `unknown_json_fields` | `--unknown-json-fields` | `ignore` (default), `reject` | What proto3 JSON does with a name the client's schema does not have: an object key its message has no field for, and an enum value name its enum does not declare. `ignore`: the key is skipped and the enum name dropped, read as if the field, list element, map entry or oneof member holding it had not been sent (a field without presence reads it as the zero value), so a field or value a newer server adds does not fail the message it is in, as protobuf-go and protobuf-es read JSON when told to ignore unknown input, which connect-go and connect-es do by default. `reject`: the decode fails at that key or name, as protobuf's own parsers do by default; a key fails naming the message (`Expecting only the fields of notes.v1.Note`), a name naming the enum (`Expecting a value of enum "Visibility"`), each at its place in the failure's path. A field is known under its JSON name and its proto name. Under `reject` a `google.protobuf.Empty` reads from `{}` alone, and an `Any` holding a well-known type in its `"value"` form takes no key but `"@type"` and `"value"`. An unknown enum number is not a name: `unknown_enums` decides it. What stays lenient under `reject`: a Connect error body and `google.rpc.Status`, the runtime's own typed values (the well-known types, `Proto.ErrorDetails`), and an `Any` whose packed type was generated without the option, since the registry's entry for the type reads its fields. An error detail of a type generated under `reject` that holds an unknown key reads as an `Err` for that detail alone; the error and its other details still arrive. It applies to every message and enum of the invocation. Packages can take different values only from separate invocations, each into its own out directory and checked the same way, and only when no message of one refers to a type of another, since a reference to a package the invocation does not generate is `generate::not_generated`. |
| `unknown_enums` | `--unknown-enums` | `drop` (default), `keep`; targets: enum, package | What becomes of the number of an enum value the proto does not declare, read from protobuf binary or as a proto3 JSON integer, such as one a newer server added. `drop`: read as if the field, list element, map entry or oneof member holding it had not been sent; a field without presence reads it as the zero value. `keep`: the enum gains a last constructor, `VisibilityUnrecognized (Proto.Enum.Unrecognized Visibility)`, holding the number: the field holds it, a list keeps it in its place, a map keeps the entry, an `optional` field is `Just` it and a oneof is set to that member; it is written back as the number, in binary, as a bare JSON integer, and as decimal digits in a URL path or query ([transcoding.md](transcoding.md#what-a-call-sends)). `Proto.Enum.number` reads the number and `==` compares it; only the generated conversion from a number makes one. An unknown name carries no number, so it stays `unknown_json_fields`'s, and a JSON integer outside `int32` reads as under `drop`. Every `case` on a kept enum then needs a branch for the new constructor, and a declared value whose constructor would take its name is `naming::constructor_collision` (rename the value). Each enum follows its own setting, wherever it is used: one message may hold a kept enum and a dropped one, in any placement and from any package. A target naming a message is `options::invalid_target`, even for the enums nested in it, since keeping is the enum's: name each enum (`notes.v1.Note.Kind`) or its package; a target naming a field names the enum it holds instead. The cost: 222 B minified, 82 B gzipped on the notes example, and decoding 100 packed enums about 5 % slower from binary and up to 11 % from JSON (decisions.md, "Unknown enum numbers kept by option, in an opaque payload"). |
| `rename` | `--rename` | `<proto full name>:<Elm name>`, repeatable | An Elm name in place of the one the naming rules derive, for a package (its module), service, method, message, enum, field, oneof or enum value. The escape for names that collide or have no Elm form. |
| `module_prefix` | `--module-prefix` | dot-separated Elm module segments, such as `Api.Notes` | A module every generated module goes inside: with `Api`, `notes.v1` becomes `Api.Notes.V1`, written to `Api/Notes/V1.elm`, and its services' modules follow. A renamed package's module is prefixed too. The runtime's modules are never prefixed. |

For example, to give `notes.v1.Note` the Elm type `Memo` and its field
`title` the record field `heading`:

```sh
protoc -I proto -I googleapis --elm-connect_out=generated \
  --elm-connect_opt=rename=notes.v1.Note:Memo,rename=notes.v1.Note.title:heading \
  notes/v1/notes.proto
elm-connect gen -I proto notes/v1/notes.proto --out generated \
  --rename notes.v1.Note:Memo --rename notes.v1.Note.title:heading
```

To hold every 64-bit integer as an `Int` but `notes.v1.Note.revision`,
which stays an exact `String`:

```sh
protoc -I proto -I googleapis --elm-connect_out=generated \
  --elm-connect_opt=int64=int,int64=notes.v1.Note.revision:string \
  notes/v1/notes.proto
elm-connect gen -I proto notes/v1/notes.proto --out generated \
  --int64 int --int64 notes.v1.Note.revision:string
```

A wildcard is written the same way. Imported third-party packages are
where it helps most: here every 64-bit integer is an `Int` but those of
the `google` packages generated with them (`google.type`, say), which
stay `String`. On the CLI the target is quoted, since the shell would
otherwise expand the `*` against file names:

```sh
protoc -I proto -I googleapis --elm-connect_out=generated \
  --elm-connect_opt=int64=int,int64=google.*:string \
  notes/v1/notes.proto
elm-connect gen -I proto notes/v1/notes.proto --out generated \
  --include-imports --int64 int --int64 'google.*:string'
```

`bytes` takes targets the same way: `bytes=<proto full name>:bytes` in
the plugin parameter, or `--bytes <proto full name>:bytes` on the CLI,
holds the `bytes` values of that field, message or package as `Bytes`
and every other as the base64 `String`.

`unknown_fields` takes targets naming a message or a package. To keep
the unknown fields of `notes.v1.Note`, and of the messages nested in
it, and drop every other message's:

```sh
protoc -I proto -I googleapis --elm-connect_out=generated \
  --elm-connect_opt=unknown_fields=notes.v1.Note:keep \
  notes/v1/notes.proto
elm-connect gen -I proto notes/v1/notes.proto --out generated \
  --unknown-fields notes.v1.Note:keep
```

`unknown_enums` takes targets naming an enum or a package. To keep the
numbers `notes.v1.Visibility` does not declare, wherever a message
holds it, and drop every other enum's:

```sh
protoc -I proto -I googleapis --elm-connect_out=generated \
  --elm-connect_opt=unknown_enums=drop,unknown_enums=notes.v1.Visibility:keep \
  notes/v1/notes.proto
elm-connect gen -I proto notes/v1/notes.proto --out generated \
  --unknown-enums drop --unknown-enums notes.v1.Visibility:keep
```

`streaming_methods` and `unbound_methods` take targets naming a method,
a service or a package. To require a rule of every method of the notes
example but `Ping`, which its server serves on the implicit route:

```sh
protoc -I proto -I googleapis --elm-connect_out=generated \
  --elm-connect_opt=unbound_methods=error,unbound_methods=notes.v1.NotesService.Ping:implicit \
  notes/v1/notes.proto
elm-connect gen -I proto notes/v1/notes.proto --out generated \
  --unbound-methods error --unbound-methods notes.v1.NotesService.Ping:implicit
```

To leave out one streaming method of Eliza's service, `Introduce`, and
still report any other:

```sh
protoc -I proto --elm-connect_out=generated \
  --elm-connect_opt=streaming_methods=connectrpc.eliza.v1.ElizaService.Introduce:skip \
  connectrpc/eliza/v1/eliza.proto
elm-connect gen -I proto connectrpc/eliza/v1/eliza.proto --out generated \
  --streaming-methods connectrpc.eliza.v1.ElizaService.Introduce:skip
```

Eliza's `Converse` streams too, so that run reports it; the service's
target, `connectrpc.eliza.v1.ElizaService:skip`, would leave out both.

`codec` takes targets naming a service or a package. To type the calls
of the notes example's `NotesService` at protobuf binary and those of
every other service at JSON:

```sh
protoc -I proto -I googleapis --elm-connect_out=generated \
  --elm-connect_opt=codec=json,codec=notes.v1.NotesService:binary \
  notes/v1/notes.proto
elm-connect gen -I proto notes/v1/notes.proto --out generated \
  --codec json --codec notes.v1.NotesService:binary
```

Two services of one package, one targeted `json` and one `binary`:

```elm conformance/cases/codec_targets/expected/Shop/V1/Catalog.elm excerpt
listItems : Shop.V1.ListItemsRequest -> Rpc.Call Rpc.Json Shop.V1.ListItemsRequest Shop.V1.ListItemsResponse
listItems =
    Rpc.call
        (Proto.Method.initJson "shop.v1.Catalog"
            "ListItems"
            Shop.V1.encodeListItemsRequest
            (\_ -> Shop.V1.decodeListItemsResponse)
            |> Proto.Method.withRoutes [ routeListItems0 ]
        )
```

```elm conformance/cases/codec_targets/expected/Shop/V1/Ledger.elm excerpt
listPriced : Shop.V1.ListItemsRequest -> Rpc.Call Rpc.Binary Shop.V1.ListItemsRequest Shop.V1.ListItemsResponse
listPriced =
    Rpc.call
        (Proto.Method.initBinary "shop.v1.Ledger"
            "ListPriced"
            Shop.V1.encodeListItemsRequestBinary
            Shop.V1.decodeListItemsResponseBinary
        )
```

A kept enum and a dropped one, side by side, from one package:

```elm conformance/cases/unknown_enums_targets_default/expected/UnknownEnumsTargetsDefault/V1.elm excerpt
type Visibility
    = VisibilityUnspecified
    | VisibilityPublic
    | VisibilityUnrecognized (Proto.Enum.Unrecognized Visibility)
```

```elm conformance/cases/unknown_enums_targets_default/expected/UnknownEnumsTargetsDefault/V1.elm excerpt
type Priority
    = PriorityUnspecified
    | PriorityHigh
```

A record then holds each field as its setting says; here a message
targeted `string` under `int64=int`, its `balance` declared
`[jstype = JS_NUMBER]` and its `tallies` targeted `int`:

```elm conformance/cases/int64_targets/expected/Int64Targets/V1.elm excerpt
type alias Ledger =
    { number : String
    , balance : Int
    , serial : String
    , amounts : List String
    , byDay : Dict String String
    , limit : Maybe String
    , change : LedgerChange
    , first : Maybe LedgerEntry
    , totals : Maybe LedgerTotals
    , tallies : List Int
    }
```

To generate every module inside `Api`, so `notes.v1` becomes `Api.Notes.V1`
in `generated/Api/Notes/V1.elm`:

```sh
protoc -I proto -I googleapis --elm-connect_out=generated --elm-connect_opt=module_prefix=Api notes/v1/notes.proto
elm-connect gen -I proto notes/v1/notes.proto --out generated --module-prefix Api
```

These examples use the layout of the [quick start](quickstart.md):
the protos under `proto/`, and for protoc the googleapis files under
`googleapis/` ([install.md](install.md#with-protoc)). protoc writes only
into an out directory that exists (`mkdir -p generated`); the CLI
creates it. The CLI needs no googleapis for `google/api/annotations.proto`,
`google/api/http.proto` and `google/api/field_behavior.proto`, the three
googleapis files it carries ([install.md](install.md#googleapis)).

`rename` and targets take the proto's names as declared
(`notes.v1.Note.page_count`, not `pageCount`;
`notes.v1.NotesService.ListNotes`, not `listNotes`). A target that names
nothing generated, or a wildcard that covers no generated package, is
`options::unknown_target`, as is a map field's entry message
(`notes.v1.Note.LabelsEntry`), which is a `Dict` in its message's
record rather than a message of its own; one naming a kind of element
the option does not take, a field whose code it does not change, a
method the option decides nothing for (a unary method for
`streaming_methods`, one with a rule for `unbound_methods`), or a `*`
anywhere but as the whole last part of a package name, is
`options::invalid_target`.

The second line of every generated module records the options it was
generated with, in the plugin parameter's form, each option not at its
default in the order of the table above, its targets after its value
in proto-name order, and the `rename` entries in proto-name order:
`-- Options: int64=int, int64=notes.v1.Note.revision:string,
module_prefix=Api`, or `-- Options: defaults`. A target is recorded
whatever its value. The plugin and the CLI record the same options the
same way, and `elm-connect check` reads them back.

## Binary codecs

Each package module has, after its decoders, two sections of binary
encoders and binary decoders, written against the runtime's
`Proto.Binary`, whatever the `codec` option says: a program that never
speaks binary nor packs an `Any` drops them as dead code.

| Proto | Elm |
|---|---|
| `message Note` | `encodeNoteBinary : Note -> Bytes.Encode.Encoder`; `decodeNoteBinary : Proto.Binary.Decoder Note`; `mergeNoteBinary : Note -> Proto.Binary.Decoder Note`, which reads a `Note` into the one given, as protobuf merges a message that arrives twice (`decodeNoteBinary` is `mergeNoteBinary defaultNote`) |
| `enum Visibility` | no codec of its own: binary writes and reads an enum through its number conversions, `numberOfVisibility : Visibility -> Int` and `numberToVisibility : Int -> Visibility`. The JSON decoders read a JSON integer through them too, so they have a section of their own before the encoders, and a program that speaks JSON alone keeps these two (plain `Int` functions, nothing of elm/bytes); an unknown number reads as the zero value, and the `optional`, repeated, map and oneof placements drop it; for an enum kept by `unknown_enums=keep` it reads as `VisibilityUnrecognized`, holding it, which every placement keeps and `numberOfVisibility` gives back |
| a oneof | an encoder of its set member, `encodeNoteKindBinary` |
| a recursive message's wrapper | `encodeNode_Binary` and `mergeNode_Binary`, and `mergeNestedNode_Binary` |
| a message that nests | `mergeNestedNoteBinary : Int -> Note -> Proto.Binary.Decoder Note`, its merge at a nesting depth, which reads at most 100 levels; `mergeNoteBinary` is `mergeNestedNoteBinary 1` |
| `repeated int32 marks = 7 [packed = false];` | written one element per field, as declared; every other repeated scalar is packed |

A message's typed value is built from both its codecs (the `codec_round_trips`
corpus case):

```elm conformance/cases/codec_round_trips/expected/Codec/V1.elm excerpt
messageLeaf : Proto.Message.Message Leaf
messageLeaf =
    Proto.Message.init "codec.v1.Leaf" encodeLeaf decodeLeaf encodeLeafBinary decodeLeafBinary
```

one whose fields reach a `google.protobuf.Any` by
`Proto.Message.initWith`, from `encodeNote` and `decodeNoteWith`, the
JSON decoder that takes a registry (below), and one that nests and
reaches no `Any` by `Proto.Message.initNested`, from its decoder at a
nesting depth, so that read inside an `Any` it counts on from the `Any`
(the `depth_cycles` corpus case):

```elm conformance/cases/depth_cycles/expected/Cycles/V1.elm excerpt
messageChain : Proto.Message.Message Chain
messageChain =
    Proto.Message.initNested "cycles.v1.Chain" encodeChain decodeNestedChain encodeChainBinary decodeChainBinary
```

The `codec` option says
which codecs a method carries. Under `json` a method is built by
`Proto.Method.initJson` from its service's full name, its name, its
request's JSON encoder (`Notes.V1.encodeGetNoteRequest`, run with the
client's registry) and its response's JSON decoder, taking the
registry (`\_ -> Notes.V1.decodeNote` for a type that reaches no
`Any`). Under
`both`, the default, it is built by `Proto.Method.init` from those, then
the request type's `encode…Binary` and the response type's
`decode…Binary`, and its idempotency and routes as under `json`. Under
`codec=binary` it is built from the binary codecs alone (the `codec_binary`
case):

```elm conformance/cases/codec_binary/expected/Ledger/V1/LedgerService.elm excerpt
getEntry : Ledger.V1.GetEntryRequest -> Rpc.Call Rpc.Binary Ledger.V1.GetEntryRequest Ledger.V1.Entry
getEntry =
    Rpc.call
        (Proto.Method.initBinary "ledger.v1.LedgerService"
            "GetEntry"
            Ledger.V1.encodeGetEntryRequestBinary
            Ledger.V1.decodeEntryBinary
        )
```

`Proto.Binary.encode` and `Proto.Binary.decode` run the binary codecs
on a whole body. A method generated under `codec=binary` is told apart
by its type.
Its calls are `Rpc.Call Rpc.Binary req res`, which only a
`Rpc.Protocol.connectBinary` or `grpcWeb` client sends: transcoding
speaks JSON only, so such a method gets no route functions, and a
message that only such methods take gets no query encoder.

`int64` and `bytes` apply to the binary codecs as to the JSON ones: the
same Elm types, so a value read from binary is the record JSON would
give. A 64-bit integer held as `Int` fails to decode outside
±(2^53 − 1); `bytes=bytes` reads a `bytes` field without a base64 round
trip.

A message's binary names are its JSON ones with `Binary` at the end,
as is a oneof's encoder. A type named for a message or oneof with
`Binary` at the end, `NoteBinary` beside `Note`, would have JSON codecs
of the same names, which is `naming::codec_collision` under every
option; `rename` one of the two. An enum's number conversions are a
prefix and its name like its other values, so a type named
`VisibilityBinary` beside it meets nothing.
The same holds for an enum's second JSON decoder, `decodeMaybeVisibility`,
and a type named `MaybeVisibility`.

## JSON encoders

Every message has one JSON encoder, which `Proto.Json.Encode.encode` (or
`encodeWith`, with a registry) writes. Its type says whether the write
can refuse the value:

- `encodeGetNoteRequest : GetNoteRequest -> Proto.Json.Encode.Encoder x` for a
  message that holds nothing a write can refuse. It works for any `x`,
  so `Proto.Json.Encode.encodeTotal (encodeGetNoteRequest request)` gives its
  `Json.Encode.Value` with no `Result`.
- `encodeNote : Note -> Proto.Json.Encode.Encoder Proto.Error.Error` for a
  message that holds, at any depth and across packages, a value proto3
  JSON may have no form for (a `Timestamp`, `Duration`, `FieldMask`,
  `Struct`, `Value` or `ListValue`) or an `Any`. A write refuses a
  `Timestamp` or a `Duration` that is not valid (one read from protobuf
  binary outside protobuf's range or with nanoseconds out of form), a `FieldMask` path that is empty, holds
  a comma or does not survive lowerCamelCase, and a number in a `Value` that is NaN or infinite or a
  `Value` whose kind is not set (one read from protobuf binary), with
  `Proto.Error.BadValue { typeName, path, message }`.

A message holding nothing refusable is written by plain code, wrapped
once; one that can refuse writes its fields in declaration order, as runs
of plain fields and of fields that can be refused, so both write the
same text for the same value (the `well_known` corpus case):

```elm conformance/cases/well_known/expected/WellKnown/V1.elm excerpt
encodeEvent : Event -> Proto.Json.Encode.Encoder Proto.Error.Error
```

A message that gains a refusable field, at any depth, changes its
encoder's type: `encode` and `encodeWith` take both, and only an
`encodeTotal` of it stops compiling. A method's call writes its
request with the same encoder and, over JSON, refuses a request it
refuses before sending anything
([calling.md](calling.md#writing-json-yourself)).

## `Any` and the registry

A `google.protobuf.Any` holds its message's protobuf binary, so its
binary codec (`Proto.Binary.any`) needs no table. Its proto3 JSON goes
through a `Proto.Registry.Registry`: every message, oneof and recursion
wrapper that reaches an `Any`, through its fields at any depth and
across packages, has a JSON decoder taking one, `decodeNoteWith :
Proto.Registry.Registry -> Json.Decode.Decoder Note`, and no
`decodeNote`; its encoder is written with `Proto.Json.Encode.encodeWith
registry`. A type named for one of them with `With` at the end
(`NoteWith`) is `naming::codec_collision`.

Each package module holds `registry`, its own messages' typed values,
nested ones included, and nothing else:

```elm conformance/cases/codec_round_trips/expected/Codec/V1.elm excerpt
registry : Proto.Registry.Registry
registry =
    Proto.Registry.empty
        |> Proto.Registry.register messageScalars
```

No imported package's messages, no well-known type, no error detail: an
application gives its client the union of the registries its `Any`s
need (`Proto.Registry.unionAll`, `Rpc.Client.withRegistry`,
[descriptors.md](descriptors.md#registries)). `descriptors`, a
`Proto.Descriptors.Descriptors`, holds no codecs and `registry` no
descriptors, so a program using one keeps nothing of the other.

Calls go as protobuf binary over Connect with a client of
`Rpc.Protocol.connectBinary`
([calling.md](calling.md#choosing-the-codec)). A call generated under
the default `codec=both` goes to any client. One generated under
`codec=binary` given to a client speaking JSON, or one generated under
`codec=json` given to a `connectBinary` client, does not compile.

## Imported packages

Each package of the given files is generated whole, from every file
declaring it. A package they only import is not generated, as with any
protoc plugin, and a reference to one of its types is the diagnostic
`generate::not_generated`, naming the ways to add it: `buf generate
--include-imports`, the file on protoc's command line, or the CLI's
`--include-imports`. `google.protobuf` maps to the runtime instead.

Packages that refer to each other in a cycle cannot be generated at all, together or
apart (`generate::import_cycle`), since Elm modules cannot import each
other in a cycle. An application replacing another generator's output
replaces all of a related set together: the modules are named after
their packages (`Users.V1`), so the old module and the new cannot both
be on the source directories: Elm refuses an import two files answer.
`module_prefix` (above) names the new modules apart, for an application
that moves over one related set at a time.

The CLI alone also takes `--include-imports`, named after buf's: it
also generates every imported file that declares a message or enum the
given files' packages refer to, transitively, each imported package
from those files alone (bar `google/protobuf`, which maps to the
runtime). A file imported only for its options, such as
`google/api/annotations.proto` or `google/api/client.proto`, is not
generated. Off by default, so the CLI generates what protoc and buf do
from the same files.

The plugin never generates `google/api/http.proto`,
`google/api/annotations.proto` and `google/api/field_behavior.proto`,
which only carry the options the generator reads (`google.api.http` and
`google.api.field_behavior`), so `buf generate --include-imports` gives
no `Google.Api` module of their types; other files imported for their
options alone, such as `google/api/client.proto`, it generates when buf
asks for them. The CLI's `--include-imports` generates no file nothing
refers to, so none of these. Other `google/api` files, such as
`httpbody.proto`, generate when asked for or referred to.

## Checking generated code: `elm-connect check`

`elm-connect check` takes exactly `gen`'s arguments and options, `-I`
included, since a module's first line names its protos by their paths
under the include directory; and writes nothing: it generates in memory
and compares with the modules under `--out`, for CI to catch generated
code that has drifted from its protos or from the generator. It exits:

- 0 when they are current;
- 1 when a module is missing, differs (shown as a unified diff) or is
  stale;
- 2 when it cannot tell (bad arguments, a proto that does not compile,
  an unreadable directory).

A stale module is an `.elm` file under `--out` whose first line is
elm-connect's `-- Generated by elm-connect` notice naming one of the
same protos, but which generating no longer gives. Files without that
notice are left alone, so handwritten modules can share the directory,
and so are modules another `gen` writes there from other protos. `gen`
deletes nothing; it warns about the stale modules it leaves.

`check` says which of three things it found. When the modules record
other options than the check was given, it names each option that
differs, with its value on disk and in the check, and prints the `gen`
command that regenerates them with the options on disk, instead of
printing diffs. When the modules differ only in the version they name,
it says which version generated them. Otherwise they are out of date:
it prints the diffs and says to regenerate.

```sh
elm-connect check -I proto notes/v1/notes.proto --out generated --module-prefix Api
```

The protoc plugin cannot check, since protoc writes its files; with
protoc or buf, run `elm-connect check` on the same protos and options,
or regenerate and `git diff --exit-code` the output.

## Running the plugin

protoc finds the plugin on `PATH` by its name, from the
`--elm-connect_out` flag. With the protos under `proto/` and the
googleapis files under `googleapis/`, and the out directory created
first, since protoc does not create it:

```sh
mkdir -p generated
protoc -I proto -I googleapis --elm-connect_out=generated --elm-connect_opt=int64=int notes/v1/notes.proto
```

buf runs it from a `buf.gen.yaml`, with the options under `opt`, one
`key=value` per item:

```yaml
version: v2
plugins:
  - local: protoc-gen-elm-connect
    out: generated
    opt:
      - int64=int
```

[install.md](install.md#googleapis) has the googleapis files either needs
for `google.api.http`, and a complete `buf.yaml` and `buf.gen.yaml`. The
plugin also answers `--version` and `--help` without protoc.

## Diagnostics

A problem in the protos or the options is reported as a diagnostic with
a code, such as `services::unbound_method`, and fails the run. Both
binaries print the code above the message and say where in the proto
the problem is: the CLI quotes the lines with the problem marked, the
plugin gives each place as `file:line:column`. [diagnostics.md](diagnostics.md) lists every code with the
option or edit that gets past it.

A few diagnostics are warnings instead, which do not fail the run: a
streaming method `streaming_methods` skips, a module name in the
runtime's namespaces or one an elm/* package has, two HTTP bindings
that match the same requests, and messages nested deeper than most
protobuf runtimes read. A run reports its warnings whether it succeeds
or fails, on stderr, but leaves out one that an error of the same run
causes, such as a module-name warning about the name a refused rename
leaves in place.

Both binaries print one report for a run: a lead line counting what it
found, then the warnings under `warnings:` and the errors under
`errors:`, each section only when it has a problem, so the end of the
report is what failed:

```
  × elm-connect has 1 error and 2 warnings for the input protos

warnings:

services::streaming

  ⚠ The method `chat.v1.Chat.Listen` is server streaming, so no call is
  │ generated for it.
  …

errors:

services::streaming

  × The method `chat.v1.Chat.Talk` is bidirectional streaming, and elm-connect
  │ generates unary calls only.
  …
```

The CLI prints it to stderr, a successful run's when it has warnings,
a failed run's followed by a pointer to [diagnostics.md](diagnostics.md).
The plugin prints a successful run's to stderr, and sends a failed
run's whole report to protoc as its error, which protoc and buf print.

The design ([§3](design.md#3-generated-types) for the generated types,
[§4](design.md#4-calls) for calls, [§6](design.md#6-generator) for the
generator) has the reasons behind each form.
