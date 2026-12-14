# elm-connect — design

This is the design contract: each section says what the system does
and the rules it keeps. Why a rule is what it is, what else was
considered and what it replaced are in [decisions.md](decisions.md);
what may come later is in [roadmap.md](roadmap.md), and the questions
still open are in §9. Change this document by pull request; the PR
discussion is the design record.

## 1. What this is

A code generator and a runtime that let an Elm application call a
protobuf-defined API over JSON. Three protocols are supported from the
same generated code, the third over protobuf binary alone (§5.3):

| Protocol | Wire | Server side |
|---|---|---|
| **Connect** | `POST /<pkg>.<Service>/<Method>`, JSON body, Connect error JSON | connect-go, connect-es, connect-python, Envoy's Connect-gRPC bridge in front of a gRPC server |
| **Transcode** | REST paths from `google.api.http`, proto3 JSON, `google.rpc.Status` errors | grpc-gateway, Envoy's gRPC-JSON transcoder, Vanguard, any hand-written REST layer that honours the annotations |
| **gRPC-Web** | `POST /<pkg>.<Service>/<Method>`, one framed protobuf binary message, the status in a trailers frame or headers | connect-go, Envoy's gRPC-Web filter, grpcwebproxy in front of a gRPC server |

The generator is written in Rust. The runtime is an Elm package,
`bruckner/elm-connect`. Both live in this repository.
The specifications behind the protocols are listed in
[specs.md](specs.md).

The runtime is written for the browser and runs wherever elm/http
does: a headless program (`Platform.worker` under Node, given an
`XMLHttpRequest` of the shape the live suite's `xhr.mjs` provides)
calls the same way. So the client sits between connect-web, the
browser transport, and connect-node in what it can be asked to do, and
a knob only the Node clients have can still earn its place (§5.1).

### 1.1 Why it exists

The Elm ecosystem's main protobuf stack
([protoc-gen-elm](https://www.npmjs.com/package/protoc-gen-elm) with
[eriktim/elm-protocol-buffers](https://package.elm-lang.org/packages/eriktim/elm-protocol-buffers/latest/)
and [elm-grpc](https://package.elm-lang.org/packages/anmolitor/elm-grpc/latest/),
last released in 2024; [compared.md](compared.md) has the versions and
the older generators, as of 2026-10-20) is binary-first:
protoc-gen-elm can also generate proto3 JSON codecs, but elm-grpc, its
transport, sends gRPC-Web only, unary and in protobuf binary. Nobody generates Elm clients for
`google.api.http` transcoding, and nobody speaks the Connect protocol
from Elm. Those two server shapes are what most protobuf-backed web
services actually expose to browsers.

This generator grew out of an in-house Elixir protoc plugin that has
generated a production Elm client since early 2026. That plugin proved the
JSON-only, zero-wrapper-type approach. This is its portable rewrite with
a second protocol and a public interface designed to be kept.

### 1.2 Goals

- Generated code a reader can open and understand without the runtime's
  source. Plain records, plain custom types, plain decoders.
- Generated code is protocol-neutral within its codec: a call is data,
  and the protocol is chosen in the client it is sent with (§2). Every
  method generated with proto3 JSON can be called over either protocol;
  a method without a `google.api.http` rule goes over the implicit
  route (§4).
- Diagnostics in the register of Elm's own compiler: the proto source
  with the problem underlined, and a sentence saying what was expected.
- One binary, no protoc required, on every platform Elm runs on. And
  a conventional protoc plugin from the same library, for build chains
  already built around protoc or Buf. Both entry points are first-class.
- A conformance corpus that pins the generated output and the routes it
  produces, so a server-side transcoder and this client cannot drift.

The rule that orders them: correctness and protocol conformance come
first, with no surprises out of the box; convenience, and size or speed
beyond that, are opt-ins, easy to find when looked for (progressive
discovery). A default that is wrong for some programs, or lossy where
the protocol is exact, is not a convenience: an `Any` of a type the
client cannot convert fails loudly rather than travelling in a form no
other reader accepts (§3.5), and a cheaper reading is something a
program asks for by name.

### 1.3 Non-goals (for 1.0)

- Streaming of any kind, on any protocol. Connect streaming uses
  enveloped frames; grpc-gateway streams newline-delimited JSON, and
  Envoy a JSON array by default. A streaming method is a diagnostic, or
  with `streaming_methods=skip` is left out (§3.8). Server streaming is planned
  as a minor release ([roadmap.md](roadmap.md)); client and
  bidirectional streaming cannot be done from a browser.
- gRPC-Web's text mode (`application/grpc-web-text`, base64 over the
  frames), which exists for clients that cannot send or read a binary
  body; XHR can.
- proto2 syntax, and editions. A proto2 file to generate is
  `input::not_proto3`, under the CLI also when it does not parse, as a
  proto3 file with its `syntax` line changed does not, in place of the
  parser's errors. A file that declares an edition
  (`edition = "2023";`) is `input::editions`, from either binary, before
  anything is generated, even where its features would reduce to proto3
  semantics: protox, under the CLI, does not parse editions, and the
  plugin answers protoc before building its descriptor pool, which
  cannot take an editions file. The plugin does not claim
  `FEATURE_SUPPORTS_EDITIONS`, so protoc says the same in its own words.
  Supporting the editions that reduce to proto3 is additive, an error
  becoming output (roadmap).
- Server code generation.

## 2. The layering

Generated code carries no protocol. Three layers, the first two data:

1. **Types and JSON codecs.** Records for messages, custom types for
   enums and oneofs, `encode*` and `decode*` for each, in the package's
   module (`Notes.V1`). Identical under either protocol because both
   use proto3 JSON.
2. **Calls are data.** One module per service (`Notes.V1.NotesService`),
   with one function per method that, applied to a request, gives an
   `Rpc.Call codec req res`: the service and method names,
   idempotency, the request and response codecs and the method's route
   functions (§4). Nothing in a call picks a protocol; its type says
   the codec its generated code has (free under the default
   `codec=both`, `Rpc.Json` under `codec=json`, `Rpc.Binary` under
   `codec=binary`).
3. **A client says where and how, and one runtime module sends.** An
   `Rpc.Client codec` holds a protocol (`Rpc.Protocol`: Connect over
   JSON or protobuf binary, or transcoding, with their options), base
   URL, headers, timeout, credentials and retry (§5.1). The runtime's
   one module, `Rpc`, takes a client and a call of the same codec and
   sends it as a `Task` or a `Cmd`, or gives the HTTP request it stands
   for and reads the answer without sending anything (§5.2).

This is connect-es's shape since its v2 (service descriptors from
`protoc-gen-es`, transport in the runtime) and the shape anmolitor's
protoc-gen-elm uses (service module as data, elm-grpc as transport).
One plugin emits layers 1 and 2, whichever protocol a call takes; the
protocol is chosen in the client, which an application builds once or
per call.

Every method with JSON codecs can be called over either protocol. A
method without an

HTTP rule goes over the implicit route the transcoders serve (§4), so
whether a method has a rule is not in its type: in the type, it would
split every helper an application writes around calls into two, to
guard against a server configuration the generator cannot see.
`unbound_methods=error` (§6) gives that guard to the servers that need
it (decisions.md: Calls are data, with pure halves).

### 2.1 Before and after

A small service, as a proto:

```proto
package notes.v1;

service NotesService {
  rpc GetNote(GetNoteRequest) returns (Note) {
    option idempotency_level = NO_SIDE_EFFECTS;
    option (google.api.http) = { get: "/v1/{name=notes/*}" };
  }
  rpc CreateNote(CreateNoteRequest) returns (Note) {
    option (google.api.http) = { post: "/v1/notes" body: "note" };
  }
  rpc Summarize(SummarizeRequest) returns (Summary);   // no HTTP rule
}
```

The in-house generator this grew out of emitted one `Http.request` per
RPC with helpers inlined into every module:

```elm
getNote : Config -> GetNoteRequest -> (Result Http.Error Note -> msg) -> Cmd msg
getNote config request toMsg =
    Http.request
        { method = "GET"
        , headers = authHeaders config
        , url = config.baseUrl ++ ("/" ++ "v1" ++ "/" ++ request.name)
        , body = Http.emptyBody
        , expect = Http.expectJson toMsg decodeNote
        , timeout = Nothing
        , tracker = Nothing
        }
```

Under this design the package module `Notes.V1` holds the types and
codecs, and the service gets a module of its own (§4):

```elm
-- Notes/V1/NotesService.elm (generated)


module Notes.V1.NotesService exposing (..)

import Notes.V1
import Notes.V1.GetNoteRequest
import Proto.Http
import Proto.Method
import Proto.Route
import Rpc



-- CALLS


getNote : Notes.V1.GetNoteRequest -> Rpc.Call Rpc.Json Notes.V1.GetNoteRequest Notes.V1.Note
getNote =
    Rpc.call
        (Proto.Method.initJson "notes.v1.NotesService"
            "GetNote"
            Notes.V1.encodeGetNoteRequest
            (\_ -> Notes.V1.decodeNote)
            |> Proto.Method.withIdempotency Proto.Method.IdempotencyNoSideEffects
            |> Proto.Method.withRoutes [ routeGetNote0 ]
        )


summarize : Notes.V1.SummarizeRequest -> Rpc.Call Rpc.Json Notes.V1.SummarizeRequest Notes.V1.Summary
summarize =
    Rpc.call
        (Proto.Method.initJson "notes.v1.NotesService"
            "Summarize"
            Notes.V1.encodeSummarizeRequest
            (\_ -> Notes.V1.decodeSummary)
        )



-- ROUTES


routeGetNote0 : Notes.V1.GetNoteRequest -> Proto.Route.Route
routeGetNote0 request_ =
    let
        name_ =
            request_.name
    in
    { method = "GET"
    , path = "v1/" ++ Proto.Route.segments name_
    , query = []
    , body = Nothing
    , invalid = Proto.Route.checkSegments "name" [ "notes", "*" ] name_
    }



-- DESCRIPTORS


descriptorGetNote : Proto.Method.Descriptor
descriptorGetNote =
    Proto.Method.descriptor "notes.v1.NotesService"
        "GetNote"
        Proto.Method.IdempotencyNoSideEffects
        "notes.v1.GetNoteRequest"
        "notes.v1.Note"
        [ Proto.Http.binding
            { method = "GET"
            , path =
                [ Proto.Http.literal "v1"
                , Proto.Http.variable
                    { fieldPath = [ Notes.V1.GetNoteRequest.name ]
                    , template = [ Proto.Http.literal "notes", Proto.Http.wildcard ]
                    }
                ]
            , customVerb = Nothing
            , body = Proto.Http.noBody
            , responseBody = Nothing
            , query = []
            }
        ]


descriptorSummarize : Proto.Method.Descriptor
descriptorSummarize =
    Proto.Method.descriptor "notes.v1.NotesService"
        "Summarize"
        …
        []   -- no rule: the implicit route
```

Application code applies a method to its request and sends the call
with a client:

```elm
import Notes.V1.NotesService as Notes
import Rpc
import Rpc.Protocol


client : Rpc.Client Rpc.Json
client =
    Rpc.client Rpc.Protocol.connect "https://api.example.com"


rest : Rpc.Client Rpc.Json
rest =
    Rpc.client Rpc.Protocol.transcode "https://api.example.com"


-- POST https://api.example.com/notes.v1.NotesService/GetNote
Notes.getNote { name = "notes/42" } |> Rpc.task client
    : Task Rpc.Error Note

-- the same, as a command giving GotNote the result
Notes.getNote { name = "notes/42" } |> Rpc.send client GotNote
    : Cmd Msg

-- GET https://api.example.com/v1/notes/42
Notes.getNote { name = "notes/42" } |> Rpc.task rest

-- POST https://api.example.com/notes.v1.NotesService/Summarize, the implicit route
Notes.summarize request |> Rpc.task rest
```

An application usually sends every call through one function of its
own, which builds the client from its state:

```elm
rpc : Shared -> Rpc.Call Rpc.Json req res -> Task Rpc.Error res
rpc shared call =
    Rpc.task (client shared) call
```

## 3. Generated types

### 3.1 Modules

- **The runtime's modules** follow seven rules. (1) A module per proto concept
  holds whatever that concept has: its typed value if it has one, its
  descriptor, and the unions its descriptor holds. Several types to a
  module is the normal Elm shape (`Http`, `Html`). So `Proto.Message`
  holds `Message a` and `Descriptor`, `Proto.Enum` holds `Enum a` and
  `Descriptor`, `Proto.Method` holds `Method codec req res` and `Descriptor`,
  `Proto.Field` holds `Descriptor` with `Cardinality`, `Kind` and
  `Scalar`, and `Proto.EnumValue` holds `Descriptor`. (2) A builder is
  named for the type it builds (`descriptor` a `Descriptor`, `enum` an
  `Enum`), or `init` for a typed value of codecs (`Proto.Message.init`,
  `Proto.Method.init`). Readers are plain nouns
  (`name`, `fields`); a typed value's reader for its descriptor is
  `toDescriptor`, a conversion like `Url.toString`. No reader name is
  shared by two types in one module: a message's typed value is read by
  `typeName`, and a descriptor's full name is `fullName`, for messages
  and enums alike. (3) A union's constructors carry
  the union's name as a prefix, without exception
  (`CardinalitySingular`, `KindMessage`, `ScalarString`), so any of them
  can be exposed with `(..)` beside another union's and beside
  `Rpc.Code(..)` without a clash. (4) An `Internal` module holds what
  the package needs but does not promise: a constructor two public
  modules must build or match (`Rpc.Internal.Call`, built by `Rpc`,
  read and modified by `Rpc.Call`; `Rpc.Internal.Trace`, built by
  `Rpc`, read by `Rpc.Trace`; `Rpc.Internal.Protocol` and
  `Rpc.Internal.Client`, built by `Rpc.Protocol` and `Rpc.Client` and
  read by `Rpc`; `Rpc.Internal.Retry`; `Proto.Internal.Binding`, built by
  `Proto.Http`, which also holds the interpreter of binding data the
  tests use as an oracle (`withBindings`, unexposed); `Proto.Internal.Any`,
  and `Proto.Internal.Registry`, which holds the conversion of an
  `Any`'s message to proto3 JSON that `Proto.Json.Encode` writes, so that
  `Proto.Json.Encode` imports no `Proto.Any` and sits below
  `Proto.Message` and `Proto.Method`, whose builders name its encoder;
  `Proto.Internal.Any` also holds the one helper both JSON modules use,
  the list of well-known types whose `Any` JSON holds their form under
  `"value"`;
  `Proto.Internal.Duration` and `Proto.Internal.Timestamp`, which the
  binary reader builds and the JSON writer and `Proto.Route` print,
  §3.5;
  `Proto.Internal.Method` and `Proto.Internal.Message`, the unions
  `Proto.Method.Method` and `Proto.Message.Message` alias, §8.3;
  `Proto.Internal.Binary`, the decoder type `Proto.Binary` aliases and
  `Proto.Message` holds, §5.5),
  or implementation kept out of the public modules so that they read as
  API (`Rpc.Internal.Http`, the elm/http adapter; `Rpc.Internal.Plan`,
  the protocols' `Rpc.Internal.Connect`, `Rpc.Internal.Transcode` and
  `Rpc.Internal.GrpcWeb`, and `Rpc.Internal.Status`,
  `Rpc.Internal.Envelope` and `Rpc.Internal.Limit`, §5.2;
  `Proto.Internal.Binary.Wire`, the binary format's values as bytes
  beneath `Proto.Binary`'s codecs, §5.5;
  `Proto.Internal.Percent`, the percent-encoding `Proto.Route` and the
  protocols share, under `Proto` so that the route helpers reach no
  `Rpc` module, rule 7). A type one
  module both builds and reads is an ordinary opaque type in that module
  (`Rpc.Body`). The internal modules are one per shared type rather than
  one `Rpc.Internal`, because a single module would cycle: `Trace` holds
  a `Request`, which holds a `Body`. (5) A record several modules depend
  on lives in a leaf module that imports nothing above it, so that none
  of them imports the facade: `Rpc.Request` and `Rpc.Response`. The
  functions that make them stay in `Rpc`, because they take a `Client`
  and a `Call`: `Rpc.toRequest` builds a `Request` (or the error sending
  it would fail with), and `Rpc.readStringResponse`
  reads an answer into the errors that keep a `Response`. The codec
  tags are such a leaf too, `Proto.Codec`: `Proto.Method` indexes a
  method by them and `Rpc.Protocol` and `Rpc` alias them, so they sit
  under `Proto`, where `Proto.Method` reaches them without importing
  `Rpc` (rule 7), and are public, so that `Proto.Method`'s signatures
  name a module the package site documents (§5.1). (6) The JSON
  codecs live in two modules by direction, as elm/json's do:
  `Proto.Json.Encode` and `Proto.Json.Decode`. A decoder and its
  encoder share a noun, named for what they read and write (`int64`,
  `timestamp`, `boolMap`, `double`, `any`); a decoder taking a
  registry takes it as its first argument (`Proto.Json.Decode.any
  registry`). An encoder works at one of three levels: a value encoder
  gives a `Json.Encode.Value`, or an `Encoder Proto.Error.Error` when
  it can refuse (`int64`, `timestamp`); a field encoder gives a
  `Maybe Json.Encode.Value`, `Nothing` to leave the field out, or a
  `Field x` when it can refuse (`repeated`, `checkedRepeated`); a
  message encoder always gives an `Encoder x` (every generated
  `encodeNote`, `object`, `checkedObject`). Where a name exists in both
  forms, the one that accepts or gives something that can refuse is
  prefixed `checked` (`checkedObject`, `checkedRepeated`,
  `checkedFields`); a name in one form alone has no prefix (`optional`,
  `timestamp`, `any`); and a field encoder that unwraps a message
  encoder that cannot refuse begins with `total` (`totalOptional`)
  (§3.4). A step that looks its key up among the object's own keys, for
  a field named like a property every JavaScript object inherits, ends
  in `Own` (`fieldOwn`, `memberEitherOwn`), and a message encoder that
  keeps a `__proto__` key in `WithProto` (`objectWithProto`). Names may match elm/json's
  (`Proto.Json.Encode.object`, `Proto.Json.Decode.float`), since every
  reference, in generated code and in the runtime, is qualified. Every
  well-known type's codecs are there, `Any`'s included. (7) The imports point one way: no `Proto`
  module imports an `Rpc` one, and `Rpc` reads four internal modules of
  the `Proto` side, `Proto.Internal.Any`, `Proto.Internal.Method` (a
  method's codec halves, whose types are therefore elm/core's, elm/json's and elm/bytes', §5.1),
  `Proto.Internal.Percent` and `Proto.Internal.Registry` (one reader,
  `unregistered`, which names the registry miss in a status detail's
  JSON failure; reading the detail through `Proto.Message.decodeJson`
  instead would carry `Any`'s binary codecs into every JSON-only
  program), and no others, so that the codecs could
  become a package of their own without changing
  ([decisions.md](decisions.md#no-package-split)).

- **Generated codecs are `encodeX` and `decodeX`.** A package module's codecs for a message or enum are the
  pair `encodeNote : Note -> Proto.Json.Encode.Encoder x` and
  `decodeNote : Json.Decode.Decoder Note`, so a type's two codecs sit
  together in a search and the ENCODERS and DECODERS sections each read
  as one prefix. The noun convention of rule 6 applies to the runtime,
  whose decoders each read a kind.
- One Elm module per proto **package**: `notes.v1` → `Notes.V1`.
  Per-file modules would leak the server's file layout into the
  client and make cross-file references within a package awkward.
- **Lists in generated code.** A list literal
  with elements puts each on its own line, a list of one too, so a list's
  layout does not change as it grows and every element is a line of its
  own in a diff. Four lists stay on one line where they fit, since each
  reads as one token of the proto source: a path variable's path of
  field descriptors and its template (`Proto.Http.variable { fieldPath =
  [ Notes.V1.GetNoteRequest.name ], template = [ Proto.Http.literal
  "notes", Proto.Http.wildcard ] }`), a query parameter's path of field
  descriptors (each path reads as the dotted field path the rule
  writes), and a field's behaviors (`Proto.Field.withBehavior [ … ]`).
  Layout is not API (§8.3): it can change in any release.
- **Values in the package module, descriptions beside it.** The package module holds what a program sends and
  receives: the types (messages, oneofs, recursion wrappers, enums),
  their defaults and codecs, the typed values (`messageNote`,
  `enumVisibility`) and the package's `descriptors`. What the proto says about a type
  lives in a module of the type's own inside the package's, named by
  its Elm type name: `Notes.V1.Note` holds one
  `Proto.Field.Descriptor` per field, named as its record field
  (`title`, `pageSize`; a oneof member for the end of its constructor,
  §3.7), and
  `descriptor : Proto.Message.Descriptor` built from them;
  `Notes.V1.Visibility` holds `descriptor : Proto.Enum.Descriptor`; a
  nested `Outer.Inner` is `Notes.V1.OuterInner`, flat as its type's
  name is (§3.7), so that one naming rule names
  both. Imports go one way:
  the package module imports its descriptor modules (for the typed
  values and `descriptors`), a message's descriptor module imports the
  descriptor modules of the enums its fields hold (another package's
  included), and a service module imports the descriptor modules its
  routes name (§4); nothing imports a package module from below, so no
  cycle can form. Why: a field's descriptor is something a program can
  name (`Notes.V1.Note.title`), which routes build on (§5.3) and UI
  code can, and the package module of values reads as the API a
  program uses. The cost is a module per type, which a program pays
  for only as far as it reaches (§3.9). A
  descriptor module is a generated module like any other: it opens
  with `elmConnectVersion_`, `module_prefix` applies to it, and its
  name is claimed with every other module's, so a message or enum
  named like a service of its package (`notes_service` beside
  `NotesService`), like a package nested in its own (`Note` beside
  `notes.v1.note`), or like another type but for case (`ShopItem`,
  `Shopitem`) is `naming::module_collision`, with `rename` the escape
  (`descriptors_module_collision` and `descriptors_module_case`
  cases).
- **A descriptor module's values.** Its
  values share a namespace with the message's field names, so the
  generator claims as few names there as it can. It claims one,
  `descriptor`, which the protobuf style guide already lists among the
  names a field should avoid
  (<https://protobuf.dev/programming-guides/style/#collisions>); a
  field named `descriptor` gets the value `descriptor_` instead, with
  no diagnostic, and keeps `descriptor` as its record field in the
  package module (`descriptors_value_escape` case). Any value the
  generator adds to a descriptor module later ends in `_`, as
  `elmConnectVersion_` does: a field's derived name ends in `_` only as
  the escape of one of the fourteen reserved words (`type_`) or as
  `descriptor_`, and a `rename` of a field, oneof or method to a name
  ending in `_` is `options::invalid_rename` (§3.7), so a later
  addition that avoids those fifteen cannot collide with a field, and
  adding one breaks no proto that generates.
- Elm forbids import cycles; proto allows cycles between packages across
  files. The generator detects a package-level cycle and reports it as a
  diagnostic naming the files involved, rather than folding the
  packages of a cycle into one module, which would make module names
  depend on a property users cannot see in their protos (decisions.md:
  Package import cycles refused).
  It is `generate::import_cycle` (`packages_cycle` case): it names
  each package with its files and points at a reference along the
  cycle in each.
- An optional `module_prefix` option (`Api.Notes.V1`). It puts every module the run generates inside the prefix:
  each package's, a renamed one too (`rename=notes.v1:Memos` under
  `module_prefix=Api` gives `Api.Memos`), each service's inside its
  package's, and any other generated package's, such as `Google.Rpc`;
  file paths, imports, qualified references and the module names in
  diagnostics follow, while the runtime's modules (`Proto.*`, `Rpc`,
  `Rpc.*`) are never prefixed. The value is dot-separated Elm module segments,
  given at most once (`module_prefix` case, `tests/ir/module_prefix.rs`).
  A file-level `elm_package` file option (like `java_package` or
  `go_package`), if one is added, composes under the prefix: with both, a
  package's module is `<module_prefix>.<elm_package>`.
- **The runtime's namespaces.** The runtime's
  modules are `Rpc` and `Proto` and modules inside them, and it may add
  more there in any release (§8.3). A generated module that takes one
  of its modules' names is `naming::reserved_module`, an error. Any
  other generated module named `Rpc` or `Proto` or inside one (`Rpc.V1`
  from `package rpc.v1`, `Proto.Notes` from `package proto.notes`,
  every module under `module_prefix=Proto`) generates, with one
  `naming::runtime_namespace` warning per run listing them in sorted
  order: it compiles today, and a module the runtime adds later of the
  same name would make every import of it ambiguous. That is the
  user's risk, which `module_prefix` or a `rename` of the package
  avoids (`naming_runtime_namespace` and `module_prefix_runtime`
  cases). Why a warning and not an error: the root `Proto` is the
  runtime's, but nothing is wrong with the output until the runtime
  takes the name, and an application may accept that risk.
- **Modules of an application's packages.** A
  generated module named like a module of elm/html, elm/browser,
  elm/url, elm/svg, elm/file, elm/random, elm/regex, elm/parser or
  elm/virtual-dom (a fixed list of their exposed modules,
  `naming::APPLICATION_MODULES`, beside the dependencies'
  `DEPENDENCY_MODULES`) generates with a `naming::shadowing_module`
  warning, one per module (`naming_shadowing_module` case). Generated
  code imports none of those packages, so the module compiles, but an
  application that depends on the package cannot import it: Elm reports
  the import as ambiguous. A warning, not an error, because an
  application that never imports the package's module (a worker that
  never imports `Html`) is fine. Escape: `rename` the package or type,
  or `module_prefix`.
- Only packages with a requested file are generated: protoc's
  `file_to_generate`, or the files named to the CLI. Each is generated in full, from every compiled file that
  declares it (protoc's `proto_file` holds every import): its types, its
  enums and its services, so a package's module is the same whichever of
  its files were asked for (`packages_whole` case). A file without a package is not one package with the other
  files without one; only requested ones are taken, each
  `naming::invalid_module`.
  A generated package that refers to a package with no requested file
  is `generate::not_generated` (`packages_not_generated` case), the
  request and response types of methods included (`services_invalid`
  case). It points at the reference, names the file to add, and names
  the ways to add it: `buf generate --include-imports`, the file on
  protoc's command line, or the CLI's `--include-imports` (§6), which
  adds the imported files declaring what the named files' packages
  refer to, transitively.
  `google.protobuf` is never generated as a package: its supported
  types map to the runtime (§3.5), and the rest are
  `types::unsupported_well_known`.
  Nor are the googleapis files that declare the options the generator
  reads, `google/api/http.proto`, `google/api/annotations.proto` and
  `google/api/field_behavior.proto`, the ones the CLI embeds
  (`googleapis::FILES`, §4; `googleapis::is_embedded`).
  The plugin drops them from `file_to_generate`, and the CLI's
  `--include-imports` never adds them, as it adds no file nothing refers
  to (§6). Why: they are options plumbing, not API types, and `buf
  generate --include-imports` asks for every import, so every API with
  HTTP rules would otherwise get a `Google.Api` module of `Http`,
  `HttpRule` and `CustomHttpPattern` that nothing refers to (and every
  API with field behaviors one of `FieldBehavior`). The rule
  is by file name and no wider: other `google/api` files, such as
  `httpbody.proto`, declare types APIs take and return, and generate
  when asked for. `just live-gen` runs the notes example under `buf
  generate --include-imports` and checks it gives the committed files.
  Why not generate the closure by default: a protoc plugin generates
  `file_to_generate` and resolves the rest from `proto_file`, and buf
  already offers the closure as an opt-in (`--include-imports`, and
  `--include-wkt` for the well-known types). Under buf's per-directory
  strategy each plugin run gets one directory's files; a plugin that
  also wrote its imports' packages would have two runs write the same
  module (`Users/V1.elm`), and buf rejects a duplicate output path.
  A reference to another generated package is qualified with its module
  (`Users.V1.User`, `Users.V1.RoleUnspecified`), which is imported
  plainly, without an alias or an exposing list (`packages` case).
- **Comments and declaration lines.** The
  declaration a proto element becomes is documented with the proto's
  comment for it and the element's one-line declaration, as a reader of
  Java's, C++'s or protobuf-es's generated code finds them (a method's
  and a service's: §4). Every doc gives the comment first and the
  declaration after it. A message's record alias carries its comment,
  `` `message notes.v1.Note` `` and an item per record field: the Elm
  name, the field's comment, then its `google.api.field_behavior` as
  words (`` `title`: The title, shown first. Required. ``; `Output
  only.`, `Input only.`, `Immutable.`, `Identifier.`, `Unordered.`;
  `OPTIONAL` and `NON_EMPTY_DEFAULT` are not written), a oneof's item
  its comment and its custom type's name. The field's full declaration
  is on its descriptor value, so the list stays readable. An enum's
  custom type carries its comment, `` `enum notes.v1.Visibility` `` and
  an item per constructor with its value's proto name and its aliases'
  (`` `VisibilityPublic` (`VISIBILITY_PUBLIC`, also `VISIBILITY_OPEN`) ``),
  the value's comment and `Deprecated.` if it is (values are not broken
  out of their enum's doc; the numbers are on the descriptor); a oneof's
  custom type its comment, `` `oneof kind` of `notes.v1.NoteEvent` ``
  and an item per constructor, shaped as a field's. A descriptor's doc
  is the comment and the declaration line, nothing more: the module
  name says whose it is. A field's descriptor value carries the field's
  comment and line, `, in oneof kind` for a member (so a field's comment
  is in both places), and an enum's descriptor every declared name with
  its line and comment; codecs, defaults and typed values get one
  sentence naming their type, and no proto text, and `descriptors` two
  saying what it holds and resolves. A deprecated element's
  doc starts with `Deprecated.`, a field's item with it. A comment of
  several paragraphs stays whole in its item, which makes the list
  loose (blank lines between items), as Markdown does.
  Modules carry docs too. A package's module has the package's
  comment: each file's leading comment on its `package` statement or,
  where that has none, on its `syntax` statement, where a file's
  overview often sits (a trailing comment on either line is left out),
  as paragraphs in file order, a comment that several files repeat
  written once; a package with none has no module doc. A service's
  module has the service's comment and its declaration (§4). A
  descriptor module has one line naming what it holds
  (`` The descriptor of `notes.v1.Note` and its fields. ``,
  `` The descriptor of `notes.v1.Visibility`. ``); the message's
  comment stays on its `descriptor`.
  The docs link to each other as the package site and elm-doc-preview
  resolve links, `#name` within a module and `Module-Name#name` (dots
  as dashes) to another: a type's declaration line to its descriptor
  module's `descriptor` (`` [`message notes.v1.Note`](Notes-V1-Note#descriptor) ``),
  each field item's name to its descriptor value, a oneof item to its
  custom type, a member's constructor to its value; a `descriptor`
  back to its type (`` Describes [`Notes.V1.Note`](Notes-V1#Note). ``);
  codecs, defaults, typed values and wrappers to the type they name; a
  call to its descriptor. A runtime
  type a doc names (`Proto.Any.Any`) links by absolute URL, which an
  editor's hover makes clickable, to its module's source in the
  repository at the generator's release
  (`https://github.com/bruckner/elm-connect/blob/0.1.0/src/Proto/Any.elm`),
  as the binaries' help links the docs, and the doc says the package
  site documents it once the runtime is published there. The package
  site has a page only for a release on its index, so a link there
  fails until the runtime is published, and it has no per-major or
  per-minor path to name instead of an exact release.
  The comment is the leading comment, then the trailing one as a
  paragraph of its own; detached comments are left out, as
  protoc-gen-go and Java leave them out. Each line loses the space
  after `//` and trailing whitespace, and blank lines stay as paragraph
  breaks. A declaration line is rebuilt from the descriptor in canonical
  spacing, never copied from the source and never a body: the type by
  keyword or full name, `map<K, V>`, `optional` only for a proto3
  optional field, and the options in brackets as a proto writes them,
  `json_name` (when set) first and custom options in parentheses
  (`[json_name = "heading", (google.api.field_behavior) = REQUIRED]`),
  each value in protobuf's text format on one line. Why the line: it
  says what the Elm type does not (the field number, the proto type
  behind an `Int` or a `String`, the options), in one line rather than
  the body Java and C++ print for a message. Elm comments nest, so
  `{-` and `-}` in a comment are written `{ -` and `- }`. elm-format
  re-renders a doc comment's Markdown, and generated code must be in
  its form (`elm-format --validate`, §7), so the printer puts every doc
  comment there: it ports the Markdown parser elm-format 0.8.8 vendors
  and its printer (`elm::markdown`), and repeats them until the text
  stops changing. Lists become `  - ` and `1.  `, emphasis `_` and
  `**`, setext headings `#`, a bare URL `<url>`; `\`, `` ` ``, `_` and
  `*` in text are escaped; tabs become spaces; lines are never
  reflowed. Where elm-format would lose text, the printer keeps it
  instead in a form elm-format leaves alone: code elm-format would
  format as Elm (indented, or fenced without a language or as `elm`) is
  fenced as `text`, since a proto comment's code is not Elm and
  formatting it as Elm rewrites it (`GET /v1/notes` becomes
  `GET / v1 / notes`); a line starting `@docs`, which elm-format would
  read as a list of names, sets `@docs` as code; a heading after the
  first block of a list item, which elm-format would move out of the
  list, becomes strong text; a link reference definition it cannot
  read back is kept as code; an empty code block, on which elm-format
  fails, is dropped. Each comment is settled on its own before it is
  placed among the declaration's items, so a fence it leaves open
  cannot take in what follows (`comments` and `comments_awkward`
  cases).

### 3.2 Messages

- A record type alias per message. Nested messages are flattened into
  the package module with the outer name as a prefix
  (`Outer.Inner` → `OuterInner`).
- The record's fields are in declaration order, the order the `.proto`
  file writes them in, not field-number order; a oneof's field sits
  where its first member is declared (§3.6). The
  record's constructor is positional, so this order is API, and the
  defaults, descriptors (§3.9), encoders and decoders follow it too
  (decisions.md: Record fields in declaration order). The `field_order` conformance case
  pins it.
- Scalars use proto3 zero values directly, not `Maybe`. A
  missing JSON field decodes to the zero value, and `null` decodes to
  the zero value, matching proto3 JSON.
- Message-typed fields are `Maybe`. proto3 `optional` fields are
  `Maybe`.
- `repeated` → `List`. `map<K, V>` → `Dict K V` with `K` restricted to
  `String` and `Int` as proto allows.
  `string` and 64-bit integer keys give `Dict String V`, 32-bit
  integer keys `Dict Int V`. JSON object keys are strings, so integer
  keys are read from their decimal strings and written with
  `String.fromInt` (32-bit) or as held (64-bit). Every integer key is
  validated and canonicalised like a value of its kind, by a decoder
  per kind: `Proto.Json.Decode.int32Dict` (−2^31 to 2^31 − 1), `uint32Dict`
  (0 to 2^32 − 1), `int64Dict` (−2^63 to 2^63 − 1), and `uint64Dict`
  (0 to 2^64 − 1). Each reads
  a key as `Proto.Json.Decode.int64` reads a string, so `"07"`, `"-0"` and
  `"1e2"` are keys and `"+5"`, `"1.5"` and `"abc"` are not. A 64-bit key is held
  in the canonical decimal form `int64` gives (`"007"` is the key
  `"7"`). Two keys that canonicalise to one (`"7"` and `"07"`) fail the
  decode (`Expecting distinct map keys`, the map beside the text in
  elm/json's failure), rather than one silently replacing the other.
  protobuf's own parsers (protobuf-go's protojson) reject the same keys:
  out of range, not an integer, or a duplicate.
  An absent or `null` map decodes as `Dict.empty`.
- `map<bool, V>` → `List ( Bool, V )`. The Elm form is an
  association list because `Bool` is not `comparable`; a map has at
  most two entries. The encoder (`Proto.Json.Encode.boolMap`) writes a
  JSON object keyed `"true"` and `"false"`; the decoder
  (`Proto.Json.Decode.boolMap`) reads one, fails on any key but exactly
  `"true"` or `"false"`, and gives the pairs in the object's key order.
  An absent or `null` map decodes as `[]`.
- Empty messages (zero fields) become `type alias Foo = {}`.
  The decoder (`Proto.Json.Decode.emptyMessage`) accepts any JSON object,
  ignoring its keys, and fails on anything else, as every other message
  does.
- **Unknown keys.** A JSON object key the message has no field for is
  skipped, under the default `unknown_json_fields=ignore`, so a field a newer
  server adds does not fail the message it is in, as protobuf-go and
  protobuf-es read JSON when told to ignore unknown input, which
  connect-go and connect-es do by default. Under `unknown_json_fields=reject`
  (recorded in the header) every message decoder is
  `Proto.Json.Decode.messageRejecting "<full name>" [ <keys> ] <pipeline>`,
  given each field's and oneof member's JSON name and, where it differs,
  its proto name: inside the one `andThen` the message step has anyway
  it lists the object's keys once and looks each up, and a key naming
  nothing fails there, at the key, so the key is in the failure's path
  and never in its text, `Expecting only the fields of notes.v1.Note`.
  A message without fields gives no names, so it reads `{}` alone; so
  does every `google.protobuf.Empty` generated code reads
  (`Proto.Json.Decode.emptyRejecting`); and an `Any` decoder is given to
  `Proto.Json.Decode.anyRejecting`, which refuses a key beside
  `"@type"` and `"value"` in a well-known type's value form (§3.5). The
  same option decides an unknown enum name (§3.3). Between sibling
  fields the one the pipeline reads first is reported, the last
  declared; an object's own unknown key before anything below it. What
  stays lenient: the Connect error body and `google.rpc.Status`, which
  the runtime reads; the runtime's own typed values (the well-known
  types, `Proto.ErrorDetails`); and the fields of an `Any`'s packed
  message, which the registry's entry for its type reads, strictly only
  when that type was generated under `reject`. So an error detail of a
  type generated under `reject` that holds an unknown key is an `Err`
  for that detail alone; the error and its other details arrive. With
  the default the generated code is what it was, and no bundle changes
  (decisions.md, "One switch for unknown JSON names: `json_unknown`").
- **Unknown fields, under `unknown_fields=keep`.** The option
  (`drop|keep`, default `drop`, recorded in the header) gives a
  message's record a last field, `unknownFields_ : Proto.Unknown.Fields`, after
  the proto's fields and so last in the positional constructor too: the
  fields read from a protobuf binary whose field numbers or types are
  unrecognized (§5.5). The default holds `Proto.Unknown.empty`, the JSON
  decoder gives it (`Json.Decode.map` of the constructor applied to
  `Proto.Unknown.empty`, after the steps), and the JSON encoder leaves
  it out; the binary encoder writes it last, after every known field.
  An empty message's record is `{ unknownFields_ : Proto.Unknown.Fields }`.
  The trailing underscore marks the name as the generator's own, as in
  `elmConnectVersion_`: the naming rules never end a field's name in
  `_` but to escape a reserved word, and a `rename` cannot, so no
  proto field takes it (a proto field `unknown_fields` is
  `unknownFields` beside it). Every record literal of a message that
  keeps them names the field, which is why it is an option and not the
  default (decisions: "Unknown fields kept in the record, by option").
  The option takes targets (§6) naming a message (it and the messages
  nested in it) or a package: `unknown_fields=notes.v1.Note:keep`.
  Each message's record, default, doc, JSON decoder, binary encoder
  and merge follow the one value the IR resolved for it
  (`Message::unknown_fields`), so a kept message may hold a dropped one
  and the reverse: a message never consults the value of a message it
  holds or is held by, a recursion wrapper follows its message, and a
  module imports `Proto.Unknown` exactly when its code refers to it.
  Nothing else the generator writes depends on the option: the JSON
  encoder, the descriptors, the registry, the typed values, a service
  module's calls and routes are the same under either value.
  `Proto.Unknown` is a runtime module whatever the option says, so a
  package `proto.unknown` is `naming::reserved_module`. The
  `unknown_fields_keep` case pins the output: a message under the merge
  steps' record-literal cap and one over it, a oneof, a nested message,
  a map and an empty message; `unknown_fields_targets` pins a tree of
  kept and dropped messages across three packages, on one cycle and
  behind a service.
- Every message gets `defaultFoo`, so callers write
  `{ defaultFoo | title = "x" }` and
  `Maybe.withDefault defaultFoo.stars msg.stars` without knowing the
  proto default. `defaultFoo : Foo` holds every field at
  its proto3 default, the value it decodes to when absent: `0`, `0.0`,
  `False`, `""`, `"0"` for a 64-bit integer held as a `String` (`0` as
  an `Int`), an enum's zero constructor, `Nothing`, `[]`, `Dict.empty`,
  `()` for `NullValue`, and each oneof's
  unset constructor. The name is the naming layer's (`default` + the
  type name), in the value namespace with the encoders and decoders,
  where it cannot collide (§3.7). The generated module has a
  `-- DEFAULTS` section between its types and its encoders. A recursive
  message's default needs nothing special: a field that closes a cycle
  is a `Maybe`, `List` or `Dict` of the wrapper, so its default is
  empty, and the wrapper has no default of its own. The defaults take
  the place of a getter per field (decisions.md: Defaults rather than
  getters).
- Recursive messages: `type alias Node = { children : List Node }` is
  illegal in Elm, so a recursive message is wrapped in a custom type,
  as protoc-gen-elm does. The shape:

  ```elm
  type alias Node =
      { label : String
      , children : List Node_
      }

  type Node_
      = Node_ Node
  ```

  - A message is recursive when it reaches itself through fields
    (singular, optional, repeated or map values), directly or through
    other messages. Each recursive message gets the wrapper `<Name>_`,
    whose one constructor has the same name, with `encode<Name>_` and
    `decode<Name>_`. Generated type names never contain an underscore
    otherwise, so the name is always free.
  - Exactly the fields that close a cycle hold the wrapper: a field
    whose message type reaches back to the message holding it. In a
    mutual pair (`Person.employer : Maybe Company_`,
    `Company.staff : List Person_`) both sides are wrapped, so the rule
    needs no choice of where to cut. A message off the cycle that refers
    to a recursive one (`Forest.trees : List Node`) holds the plain
    record.
  - The wrapper's decoder reads the message through
    `Json.Decode.lazy`, which keeps the decoders of a cycle from being
    defined directly in terms of each other.
  - A cycle through a oneof member needs no wrapper (the oneof's custom
    type already breaks the alias cycle), but its decoders still refer
    to each other, so the member that closes the cycle decodes through
    `Json.Decode.lazy`.
  - Every message that nests is read at most 100 levels deep (§5.5
    counts a level the same way). A message nests when, through its
    fields, map values and oneof members, at any depth, it reaches a
    message on a cycle of references, a `Value`, `Struct` or
    `ListValue`, or an `Any`; a message on a cycle nests. Read at the
    top it is level 1, and every message that nests below it is a level,
    against one budget with the `Any`s and the arrays and objects of the
    `Struct`, `Value` and `ListValue` it holds: those count on from its
    depth (`Proto.Json.Decode.nestedStruct depth`, `nestedListValue`,
    `nestedValue`, `nestedAny`). Its codecs take the depth: `decodeNode =
    decodeNestedNode 1`, and so for every message that nests. A message
    that does not nest holds nothing a read could count, and generates
    what it would in a schema with nothing that nests (decisions: "A
    union for `google.protobuf.Value`, one depth budget", the note of
    2026-11-24). Whether a message nests is found as `ir::reach` finds
    what reaches an `Any` (`ir::counted`), and depends only on the
    messages it reaches, the packages it imports, so a package generates
    the same code whatever else the build holds.
  - A message on a cycle makes its decoders once: `decodeNestedNode =
    Proto.Json.Decode.memo (\depth -> …)`, whose fields on the cycle read
    `Json.Decode.lazy (\_ -> decodeNestedNode (depth + 1))`. `memo`
    makes the decoder for each depth from 1 to 100 once, when
    `decodeNestedNode` is evaluated, and a read looks the next level's
    up (lazily, since the decoders are being made when the decoder is).
    A message of another cycle is read at the next depth directly,
    `decodeNestedTree (depth + 1)` (no `lazy`: nothing on its cycle
    leads back). A message on no cycle that nests has a function of the
    depth instead, `decodeNestedNote depth = …`, read by its holder with
    `Proto.Json.Decode.deeperLazy depth decodeNestedNote`, which builds it as
    the value is read: a table of 100 decoders per such message costs
    start-up for depths a schema without recursion never reaches (about
    90 µs a message, measured), and a decoder built when its holder's is
    would be built once for every path to it, which a lattice of
    messages makes exponential. A oneof with a member that counts on
    from the message (one that nests, a `Value`, `Struct`, `ListValue`
    or `Any`) takes the depth the same way (`decodeNestedNodeKind
    depth`), made at each depth by its message's. A message that reaches
    an `Any` takes the registry, so its decoders cannot be made before
    it is given: `decodeNestedNodeWith types depth` builds the next
    level's as the value is read (`Proto.Json.Decode.deeperLazy`, or
    `Proto.Json.Decode.deeper` for one on no cycle, built once as its holder's
    decoder is, which is itself built as it is read, as such a
    message's plain decoder always was), and `decodeNodeWith types`
    starts at the depth the registry carries, or 1
    (`Proto.Json.Decode.registryDepth types`), so a message read inside an
    `Any` counts on from it. The encoder of a message that reaches an
    `Any` is given no depth: the registry it is run with carries it, as
    the decoder reads it. It writes each field holding a message that
    nests and reaches an `Any` one level deeper
    (`Proto.Json.Encode.deeper`, once per field), and an `Any` counting on
    from its message's depth (`Proto.Json.Encode.any`), so an `Any` is
    refused where a read refuses it. A message that nests and reaches no
    `Any`, and the well-known `Struct`, `Value` and `ListValue`, has a
    typed value built by `Proto.Message.initNested` from its decoder at a
    depth (`decodeNestedNode`): read inside an `Any` it starts at the
    depth the registry carries, or 1, by the same
    `Proto.Json.Decode.registryDepth`, so it counts on from the `Any` and
    is refused exactly where a message that reaches an `Any` would be in
    its place. A message that does not nest holds nothing a read could
    count, so it keeps `Proto.Message.init` and its plain decoder. A JSON read is so one budget of 100
    levels through every `Any` (§5.5 bounds a binary read written as JSON
    apart, at about 200). Past 100 the
    read fails with "Expecting messages nested at most 100 deep". The
    `Nested` after the verb, like the `Bytes` and `With` suffixes,
    breaks the prefix rule of §3.7's names: the codecs of a type
    `NestedNode` beside a recursive `Node` would
    take `decodeNestedNode` and `mergeNestedNodeBinary`, and the
    compiler, not the generator, reports the name defined twice
    (`rename` is the escape). Every name at a depth comes from one
    function of the generator, `naming::nested`.
  - No diagnostic: the wrapper is in the generated output, where the
    Elm compiler points at it the first time a record is built without
    it. A note at generation time would repeat what the types already
    say.

### 3.3 Enums

- A custom type per enum. Constructor names are the enum name plus the
  value name with the conventional prefix stripped:
  `enum Status { STATUS_UNSPECIFIED = 0; STATUS_ACTIVE = 1; }` →
  `StatusUnspecified | StatusActive`.
- **A nested enum's prefix.** The conventional
  prefix is the enum's own name in `UPPER_SNAKE_CASE`, as the protobuf
  style guide, buf's `ENUM_VALUE_PREFIX` lint rule and AIP-126 write
  it, and for a nested enum its whole nesting path is accepted as well:
  the longer of the two the value starts with is stripped, so in
  `message Note { enum Kind { … } }` both `KIND_DRAFT` and
  `NOTE_KIND_DRAFT` → `NoteKindDraft` (`nesting` case). Two values that stripping makes one
  constructor (`KIND_DRAFT` beside `NOTE_KIND_DRAFT`) are
  `naming::constructor_collision`, with `rename` the escape.
- Encoding uses the proto name string. Decoding accepts the name and
  also the integer form, as the JSON spec allows.
- **Unknown values.** By default (`unknown_enums=drop`) a value the
  client does not know is **dropped**:
  read as if the field, list element, map entry or oneof member holding
  it had not been sent. A field without presence reads as its zero
  value, as absence does; an `optional` field is `Nothing`; a list skips
  the element, the others keeping their order; a map skips the entry; a
  oneof member does not set the oneof (from binary, a member read
  before it on the wire stays set; in JSON, it does not count as
  present, neither setting the oneof nor counting as a second member).
  An enum decoded on its own, with `decodeStatus` or
  `Proto.Enum.decoder`, reads as the zero value, since there is nothing
  to drop it from. An unknown **number**, from binary or JSON, is
  dropped so under either `unknown_json_fields` value: forward-tolerant, so a stale
  client survives a server that added a value, and lossy, since the
  value is not kept to be written back (§3.8); `unknown_enums=keep`,
  below, keeps it. An unknown **name** is
  dropped so too under the default, `unknown_json_fields=ignore`, and fails
  the decode under `unknown_json_fields=reject`, as protobuf-go's protojson
  does by default: `Expecting a value of enum "Priority"`, the enum
  named as declared within its package (`Outer.Inner.Kind` when
  nested). A name is matched exactly, so a known name in another case
  is unknown.
- **`unknown_json_fields=ignore|reject`** decides an unknown name, as it
  decides an unknown object key (§3.2), one switch for the names a
  client's schema may lack, as protojson's `DiscardUnknown` and
  protobuf-es's `ignoreUnknownFields` are. The default, `ignore`, drops
  the name, so nothing a JSON string or integer holds fails an enum's
  decode (`enums_placements` case), as protobuf-go and protobuf-es
  read one when told to ignore unknown input, which connect-go and
  connect-es do by default: a value a newer server adds reaches a JSON
  client as a name, and an old client must not fail the whole message
  on it. `reject` fails it (`unknown_json_fields_reject` case). An unknown
  number is never refused under either: every peer keeps or accepts
  numbers in both of its modes ([decisions.md](decisions.md),
  "One switch for unknown JSON names: `json_unknown`"); it is
  `unknown_enums`'s to drop or keep.
  `Proto.Enum.fromName` and `fromNumber` are lookups, not decodes, and
  give `Nothing` for an undeclared name or number under every option
  value; the generated conversion from a number, `numberToStatus :
  Int -> Status`, is the total one.
- **`unknown_enums=keep`** holds an unknown number. A kept enum gains a
  last constructor, `StatusUnrecognized (Proto.Enum.Unrecognized
  Status)`, whose payload holds the number. A number read from binary,
  or as a JSON integer within `int32`, is held in every placement: the
  field holds it, a list keeps it in place, a map keeps the entry, an
  `optional` field is `Just` it and a oneof is set to that member
  (`enums_keep` case). It is written back as the number: a varint in
  binary, a bare JSON integer in JSON, as protobuf-go, protobuf-es and
  the conformance suite write a held number, and its decimal digits in
  a URL path or query (transcoding: [transcoding.md](transcoding.md)
  says what servers do with them). A held value is never the zero value,
  so a field without presence always writes it. A name carries no
  number, so `keep` leaves names to `unknown_json_fields`: dropped under
  `ignore`, failing under `reject`; and a JSON integer outside `int32`,
  which no enum value has, reads as it does without the option (the
  zero value in a field without presence, dropped elsewhere). An
  aliased number reads as its one constructor and is never held.
  `Unrecognized` is opaque: only `Proto.Enum.orUnrecognized` makes one,
  called by the generated conversion with the enum's declared numbers
  and wrapping only a number they do not hold, so a declared number has
  one spelling and 0, which proto3 always declares, is never held; its
  type parameter keeps a payload taken from one enum's constructor out
  of another's, where its number might be declared; `Proto.Enum.number`
  reads it, and `==` compares the numbers. This closes the door to
  accident, not to intent: Elm cannot limit a function to generated
  code, so a program can call `orUnrecognized` with a mapping that
  gives nothing and wrap a declared number. The option takes targets
  (§6) naming an enum or a package: `unknown_enums=notes.v1.Visibility:keep`.
  Keeping is a property of the enum's type, so each enum follows the one
  value the IR resolved for it (`Enum::unknown_enums`), and so does
  every use of it: one message may hold a kept enum and a dropped one in
  every placement, and an enum of one package keeps or drops its numbers
  in a message of another as its own setting says. Only the enum's own
  declarations depend on the option, its type and its doc, its number
  conversions, its JSON encoder's branch and the doc of its decoder
  giving `Nothing`; every field codec, route, typed value, descriptor,
  registry and import refers to the enum through those by name and is
  the same under either value, so a use site never consults the option
  (`unknown_enums_targets` case). A message is no target, even for the
  enums nested in it: a field holds an enum, it does not keep its
  numbers. It
  is never the default: every `case` on a kept enum gains a branch, and a
  JSON client meets a value a newer server adds as a name, which
  nothing holds ([decisions.md](decisions.md), "Unknown enum numbers
  kept by option, in an opaque payload"). In a kept enum, a declared
  value whose constructor would be `StatusUnrecognized` is
  `naming::constructor_collision`, with renaming the value the escape
  (`naming_unrecognized_collision` case); a dropped enum claims no such
  name.
- Generated shape: the encoder is a `case` with one
  `Json.Encode.string "NAME"` branch per constructor, so the compiler
  checks it is total. The decoder is one call to the runtime's
  `Proto.Json.Decode.enum` (`Proto.Json.Decode.enumRejecting` under
  `unknown_json_fields=reject`), given the enum's proto name, its conversion
  from a number, `numberToStatus : Int -> Status`, and a
  `( "NAME", Constructor )` row per value name. A JSON integer within
  `int32` reads as the conversion gives it, as a binary number does; an
  integer outside `int32` and an unknown name (under `ignore`) read as
  the zero value, what the conversion gives for 0. The JSON decoders so
  know nothing of `unknown_enums`: the conversion carries it. Inlined,
  the decoder would need a `case` over names with a fallback branch,
  about twice the lines per value and nothing a reader learns from them.
  A field without presence reads the enum with it. Every enum also gets
  `decodeMaybeStatus : Json.Decode.Decoder (Maybe Status)`, the same rows
  and both conversions given to `Proto.Json.Decode.enumMaybe`
  (`enumMaybeRejecting` under `reject`), `Nothing` for a value it drops;
  an `optional` field reads the enum with it, and a repeated, map or
  oneof placement with `Proto.Json.Decode.filteredList`, `filteredDict`,
  `filteredBoolMap` and `filteredMembers`, which leave `Nothing` out. It is
  generated whether or not a field uses it, so an enum's module depends
  on the enum alone, not on which fields of the build hold it. An
  optimized build of a program that reads an enum only in fields without
  presence carried none of it in the sizes measured (decisions.md,
  2026-12-09). From binary they read with
  `Proto.Binary.enumField`, `enumRepeated` and `enumMapEntry`, given the
  same conversions. In both codecs a number is declared when the value
  it reads as is written as that number again, so they need no more
  generated code. As for messages, the bare name is the lenient reading
  and `…Rejecting` the strict one. For a kept enum the
  encoders' `case` gains a branch writing the held number
  (`Json.Encode.int (Proto.Enum.number unrecognized)`, and the number
  itself for binary), and `numberToStatus` is
  `Proto.Enum.orUnrecognized` of a function giving `Just` each declared
  number's constructor and `Nothing` for any other, and of
  `StatusUnrecognized`. Everything else is generated as under `drop`:
  the JSON decoders read a number through that conversion, which holds
  it, so `decodeMaybeStatus` gives `Just` for every integer within `int32`;
  and binary reads the placements with `enumField`, `enumRepeated` and
  `enumMapEntry`, which drop none, since every number the conversion
  reads is written as that number again. Reading them with the plain
  builders and `Proto.Binary.enum` made 100 packed enums about a third
  slower to decode, so the generated binary reads are the same under
  both values.
- Aliases (`allow_alias`) collapse. The values
  sharing a number are one constructor, named for the first declared
  value with that number, which the encoder writes. The decoder accepts
  every alias name and the number: each alias is a row of its own,
  after its constructor's, so `URGENT = 2` after `HIGH = 2` adds
  `( "URGENT", PriorityHigh )`, and the conversion reads 2 as
  `PriorityHigh`. An alias claims no constructor name,
  so it cannot collide with one (§3.7). `HIGH` and `URGENT` are one
  value on the wire and in every other protobuf runtime, so they are
  one in Elm (decisions.md: Enum aliases as one constructor).
- Values are in declaration order, the zero value first, whatever their
  numbers.

### 3.4 Scalars

| proto | Elm | why |
|---|---|---|
| `double`, `float` | `Float` | |
| `int32`, `sint32`, `sfixed32`, `uint32`, `fixed32` | `Int` | |
| `int64`, `sint64`, `sfixed64`, `uint64`, `fixed64` | `String`, or `Int` under `int64=int` | proto3 JSON encodes them as strings; Elm's `Int` loses precision past 2^53 (see below) |
| `bool` | `Bool` | |
| `string` | `String` | |
| `bytes` | `String` (base64, as on the wire), or `Bytes` under `bytes=bytes` | see below |

A message's encoder is a `Proto.Json.Encode.Encoder x`, which
`Proto.Json.Encode.encode` writes, and whose type says whether the write can
refuse the value (decisions.md: "Accept on read what the wire admits,
refuse on a JSON write"):

- A message that holds nothing a write can refuse, at any depth
  (`AnyReach::refusable`), is written by plain code wrapped once:
  `encodeNote : Note -> Proto.Json.Encode.Encoder x`,
  `Proto.Json.Encode.object` (`objectWithProto` for a message with a
  `__proto__` key, below) over `( jsonName, Maybe Json.Encode.Value
  )` pairs, one per field, `Nothing` leaving the field out. It works for
  any `x`, so `Proto.Json.Encode.encodeTotal` writes it with no `Result`, and a
  message holding it unwraps it in place (`Proto.Json.Encode.totalOptional
  encodeAuthor value.author`, `totalRepeated` for a list; a map
  passes `\entry -> Proto.Json.Encode.encodeTotal (encodeAuthor entry)` to
  `Proto.Json.Encode.dict` or `boolMap`, which take a function per entry
  anyway).
- A message that holds an `Any`, or a `Timestamp`, `Duration`,
  `FieldMask`, `Struct`, `ListValue` or `Value`, at any depth, is
  `encodeNote : Note -> Proto.Json.Encode.Encoder Proto.Error.Error`: its
  fields in declaration order, given to `Proto.Json.Encode.checkedObject`
  (`checkedObjectWithProto` likewise) as runs,
  each run of consecutive fields that cannot be refused a
  `Proto.Json.Encode.fields` of the same pairs and each run of those that
  can a `Proto.Json.Encode.checkedFields` of `Proto.Json.Encode.Field`s
  (`Proto.Json.Encode.optional Proto.Json.Encode.timestamp value.at`), then
  each oneof's members as a run of its own. It writes the same text as
  the plain form would, in the same order; a refusal stops the write
  with `Proto.Error.BadValue { typeName, path, message }`, the path to
  the value gathered on the way out and the message saying what is wrong
  with it. Only a part that converts an `Any` waits for the registry the
  encoder is run with.

Encoders leave out every field at its default:

- A field without presence (a plain scalar or enum) is left out at its
  proto3 default (`Proto.Json.Encode.implicit zero encoder value`: `0`, `"0"`,
  `""`, `False`, the zero enum value); a float only at `0`
  (`Proto.Json.Encode.implicitDouble`), so `-0`, NaN and the infinities are
  written, `-0` as `0`: JavaScript's JSON writer has no negative zero,
  and a server reads `+0` either way.
- A field with presence (`Maybe`: `optional`, a message, a wrapper,
  `Timestamp`, `Duration`, `FieldMask`, `Empty`, `Struct`, `ListValue`,
  `Value`, `Any`) is left out when `Nothing` and written when `Just`, at
  its default too (`Just 0` writes `0`, `Just` an empty message or
  `Just ()` writes `{}`, `Just ValueNull` writes `null`): presence is what the `Maybe` says
  (`Maybe.map encoder value`, or `Proto.Json.Encode.optional` for a value a
  write can refuse).
- A oneof's set member is always written, at its default too; an unset
  oneof writes nothing (§3.6).
- A repeated or map field is left out when empty (`Proto.Json.Encode.repeated`,
  `Proto.Json.Encode.dict`, `Proto.Json.Encode.boolMap`).

Why: request bodies shrink to what the message holds; protobuf-go's
`protojson`, and so connect-go, writes the same way unless
`EmitUnpopulated` is set; and every proto3 JSON parser, this runtime's
decoders included, reads a missing field as its default, so nothing is
lost. proto3 JSON allows writing defaults too; the encoders do not.

Decoders accept every form proto3 JSON requires a parser to accept, not
just the form encoders write.

- 32-bit integers as numbers or strings, in exponent notation too
  (`42`, `"42"`, `1e2`, `"1e2"`), through `Proto.Json.Decode.int32` (`int32`,
  `sint32`, `sfixed32`) and `Proto.Json.Decode.uint32` (`uint32`, `fixed32`).
  A fractional value fails, and so does one outside the proto type's
  range: −2^31 to 2^31 − 1 signed, 0 to 2^32 − 1 unsigned.
  A string is read as `Proto.Json.Decode.int64` reads one, then range-checked,
  so `"007"` is 7 and `"+5"`, `"1.e3"` and `"0x10"` fail, as they do
  for a 64-bit value and for every integer map key.
- Strings through `Proto.Json.Decode.string`, and `string` map keys through
  `Proto.Json.Decode.stringDict`, which fail on one holding a UTF-16
  surrogate without its pair (`"\udc00"`): JavaScript's JSON parser
  reads the escape into the string as it is, and such a string is not
  Unicode text and has no UTF-8 form. A string shorter than 32 code
  units is read once, character by character (`String.all`); a longer
  one is written with `JSON.stringify`, which since ECMAScript 2019
  writes a lone surrogate as a `\uXXXX` escape with lowercase hex digits
  and a pair as it is, so JSON holding no `\ud` proves the text well
  formed in one native pass. Text whose JSON holds one (which a
  backslash before `ud` in the text also gives) is read character by
  character, and an engine that does not escape lone surrogates, tested
  once at start, reads every string that way. Below 32 units the walk
  costs less than the pass.
- Floats as numbers, numeric strings, and `"NaN"`, `"Infinity"`,
  `"-Infinity"`, through `Proto.Json.Decode.double` (`double`) and
  `Proto.Json.Decode.float` (`float`). A number past a double's range fails
  (JavaScript's JSON parser reads `1e999` as an infinity, which proto3
  JSON writes only as a string), and for a `float` so does a finite
  value whose magnitude is past 3.4028234663852886e38, the largest
  `float`; a value within it is kept, not rounded to a `float`.
- 64-bit integers as strings or numbers, in exponent
  notation too (`"1e3"`, `"1.5e3"`, `1E2`, `"-2e0"`). The
  `String` form (`Proto.Json.Decode.int64`) is always the canonical decimal
  string (`"1000"`, `"1500"`, `"100"`, `"-2"`; `"007"` reads as `"7"`),
  found by moving the decimal point as text, never through a `Float`,
  so a string past 2^53 keeps every digit. A value that is not an
  integer (`"1.5e0"`) fails, and so does one outside its type's range:
  −2^63 to 2^63 − 1 for `Proto.Json.Decode.int64`, 0 to 2^64 − 1 for
  `Proto.Json.Decode.uint64`, checked by comparing the canonical digits with
  the bound's as text, by length and then digit by digit, so no `Int`
  arithmetic rounds them. More than
  20 digits fails before the digits are written out, which bounds the
  text an exponent can ask for. A JSON number reaches the decoder as
  the double JavaScript's JSON parser made of it, and is read as that
  double's exact value, as a runtime with big integers reads it: past
  2^53 the value is split into exact parts by float arithmetic and
  printed from them, not with `String.fromInt`, which writes
  JavaScript's shortest form (`9223372036854774784` as
  `9223372036854775000`). So `-9223372036854775808`, the largest
  doubles below 2^63 and 2^64, and every other integral double in
  range keep every digit. A number no double holds was rounded by
  the parser before any decoder ran, and the decoder cannot tell: it
  reads the rounded value (`9223372036854775807` as 2^63, out of
  range; `9007199254740993` as `9007199254740992`). proto3 JSON writes
  64-bit integers as strings, where every digit is kept.
  `Proto.Json.Decode.int64AsInt` reads the same forms within its range. A
  64-bit map key is validated, range-checked and canonicalised the same
  way (§3.2).
- A field under its JSON name or under its proto field name. The
  generated step names the field once when the two are equal and twice
  when they differ, JSON name first:

  ```elm
  |> Proto.Json.Decode.field "title" "" Proto.Json.Decode.string
  |> Proto.Json.Decode.fieldEither "displayName" "display_name" "" Proto.Json.Decode.string
  ```

  An object holding both keys fails, naming them (`Expecting
  "displayName" or "display_name", but got both`), even when one of them
  is `null`: protobuf's own parsers (protobuf-go's protojson) reject it
  as a duplicate field. The same holds for every two-name
  helper (`memberEither`, `nullMemberEither`,
  `nullFieldEither`). The
  two names are equal only for one-word fields without an explicit
  `json_name`, so in practice most multi-word fields use `fieldEither`. Two names are the most there can
  be (decisions.md: Decoder steps).
- A key written twice in one object (`{"title":"a","title":"b"}`) is
  not refused, as protobuf's parsers refuse it: it reads as its last
  value. JavaScript's JSON parser keeps only the last, so the decoders
  never see the first, and only the response text does. Finding one
  takes a pass over every body that tells strings from structure and
  keeps each object's keys; that pass alone, without the keys, costs
  more than the decode (in the performance spike's benchmark, 2.3 µs
  against 5.6 µs for a note, 565 µs against 2,989 µs for a page of
  1,000 notes, and four times `JSON.parse`'s own time), for a body no
  protobuf writer produces.
- One step serves every cardinality. Its second argument is the value
  an absent or `null` field reads as, so a field with presence reads
  `field "author" Nothing (Json.Decode.map Just decodeAuthor)` and a
  repeated one `field "tags" [] (Json.Decode.list Proto.Json.Decode.string)`,
  and the reader sees the zero value.
- A step finds its field with `Json.Decode.field` (JavaScript's `in`),
  in constant time, so a message decodes in time linear in its fields
  rather than reading the whole object once per field. `in` also finds
  inherited properties, so the step reads a key as given only for a
  name that is not one of `Object.prototype`'s (`constructor`,
  `toString`, `__proto__`, …). The generator knows each field's names:
  a field either of whose names, JSON or proto, is one of them is read
  with the `Own` form of its step (`fieldOwn`, `fieldEitherOwn`,
  `nullFieldOwn`, `memberOwn`, …), which looks the key up among the
  object's own keys, in time linear in them; every other field with the
  plain step, which makes no test. Likewise a message with a `__proto__`
  key (possible only through `json_name`) is written with
  `objectWithProto` or `checkedObjectWithProto`, which keep it, and
  every other one with `object` or `checkedObject`. So a program whose
  messages have no such name carries none of the test. Code written by
  hand chooses for itself: the plain steps read an inherited name's
  property in every object, which their docs say. Map and `Struct` keys
  are data, not field names: they keep the safe paths
  (`Proto.Json.Encode.dict`, `Proto.Value`). A message fails
  on any JSON that is not an object, arrays included, whether or not it has fields; the check is constant-time
  too, and never lists the keys, and an empty message
  (`Proto.Json.Decode.emptyMessage`) makes the same check. A generated decoder
  makes it once: `Proto.Json.Decode.message` wraps the field steps
  (`field` and its siblings), which then look a key up without
  checking the object again, and fail as elm/json does
  (`Expecting an OBJECT`) when it is not one. A oneof's
  decoder reads the message object on its own and makes its own check,
  so a message of oneofs alone is not wrapped. The package requires elm/json 1.1.4,
  which lists an object's keys without calling the object's own
  `hasOwnProperty`, so a key of that name decodes wherever keys are
  listed: a prototype-named field, a map, a `Struct` or an `Any`.

**Bytes.** The rule:

- By default a `bytes` field is a `String` holding the base64 text
  exactly as received; nothing normalises it. `Proto.Json.Decode.bytes`
  validates it at decode time: the standard alphabet (`A`–`Z`, `a`–`z`,
  `0`–`9`, `+`, `/`) or the URL-safe one (`-`, `_`), not both in one
  string, with or without `=` padding. It fails on any other character,
  on a length no base64 has (after stripping the padding, length mod 4
  is 1), and on padding that does not complete the last group to four
  characters. The encoder writes the string unchecked. The zero value is
  `""`, the base64 of no bytes.
- The option `bytes=bytes` makes every `bytes` value elm/bytes'
  `Bytes`: singular `Bytes`, `optional` `Maybe Bytes`, repeated
  `List Bytes`, a map value `Dict K Bytes`, a oneof member `… Bytes`,
  and the `BytesValue` wrapper `Maybe Bytes` (bare `Bytes` repeated or
  as a map value, as for the other wrappers). The decoder
  (`Proto.Json.Decode.bytesAsBytes`) accepts what `Proto.Json.Decode.bytes` accepts;
  the encoder (`Proto.Json.Encode.bytesAsBytes`) writes the standard
  alphabet with `=` padding, as proto3 JSON writers do, so a value does
  not re-encode as the text it arrived as. The zero value is
  `Proto.Bytes.empty`.
- `Proto.Bytes` converts either way (`fromBase64`, `toBase64`) for an
  application on the `String` default that wants the bytes at one
  place. It is always there, whatever the option.
- Elm's `==` does not look inside a `Bytes` value: any two compare
  equal, whatever they hold (elm/bytes 1.0.8: `encode (unsignedInt8 1)
  == encode (unsignedInt8 2)` is `True`), because the kernel compares a
  `DataView` by its enumerable keys, of which it has none. So a record
  holding a `Bytes` field equals one differing only there, `Expect.equal`
  passes when it should fail, and a model's change check misses the
  change. Generated code does not use `==` on such a field: a singular
  one is left out at its default by its width (`Proto.Json.Encode.implicitBytes`)
  rather than through `Proto.Json.Encode.implicit`, which would leave out every
  value. `docs/generator.md`'s option row and `Proto.Bytes`'s documentation say
  this where a user meets `Bytes`.
- Why `String` is the default: the trap above. A record of `String`s
  compares, tests and diffs as its users expect; one holding `Bytes`
  silently does not, which is a bad thing to hand anyone who did not ask
  for it.
- Why in the runtime: elm/http, which the runtime requires, already
  depends on elm/bytes, so every application has it and the runtime's
  direct dependency adds nothing to install.
- The option takes targets (§6), as `int64` does:
  `bytes=notes.v1.Note.digest:bytes` for a field, `bytes=notes.v1.Note:bytes`
  for a message (its fields and its nested messages') and
  `bytes=notes.v1:bytes` for a package (the messages declared in
  `notes.v1`). The most specific setting wins, so one record can hold one
  `bytes` field as `String` and another as `Bytes`; nothing warns about
  it. Every place a field's value is written or read follows the one
  setting the IR resolved for it (`Field::holding`): its record type,
  its default (`""` or `Proto.Bytes.empty`), its JSON encoder (left out
  at its default by `Proto.Json.Encode.implicit` or by its width,
  `implicitBytes`) and decoder, its binary codec (`bytes` or
  `bytesAsBytes`, `bytesValue` or `bytesValueAsBytes` for the wrapper),
  a route's path segment (`Proto.Route.viaJson` or `bytesText`) and a
  query encoder (`Proto.Query.string` or `bytes`). A module imports
  elm/bytes' `Bytes` exactly when one of its values is held so. A
  `BytesValue` that is a method's request or response, which no target
  names, follows the value for everything. Descriptors, the registry
  and the typed values do not depend on the option.
- Protobuf has no standard field option for `bytes`, as `jstype` is for
  64-bit integers, so nothing sits between a field's own target and its
  message's. No custom proto option is defined for it.

**64-bit integers.** The rule:

- By default the five 64-bit kinds are `String`, the decimal integer,
  exact for every value. Their zero value is `"0"`, which re-encodes as
  a valid int64. The runtime's `Proto.Int64` converts (`toInt`, which
  gives `Nothing` outside ±(2^53 − 1), and `fromInt`).
- The option `int64=int` makes them `Int`. The decoder
  (`Proto.Json.Decode.int64AsInt`) accepts a JSON number or a decimal string
  and fails on a non-integer or a value outside ±(2^53 − 1), where Elm's
  `Int` stops being exact; it never rounds silently. The encoder
  (`Proto.Json.Encode.int64AsInt`) writes the decimal string, proto3
  JSON's canonical form. The zero value is `0`.
- The option takes targets (§6): `int64=notes.v1.Note.revision:string`
  for a field, `int64=notes.v1.Note:int` for a message (its fields and
  its nested messages') and `int64=notes.v1:int` for a package (the
  messages declared in `notes.v1`, and in no other package). The most specific
  setting wins, so one record can hold one 64-bit field as `Int` and
  another as `String`; nothing warns about it. Every place a field's
  value is written or read (its record type, its JSON and binary
  codecs, a route's path segment and a query encoder) follows the one
  setting the IR resolved for it (`Field::holding`).
- The standard field option `jstype` overrides the option per field:
  `[jstype = JS_NUMBER]` makes the field `Int` (range-checked) under
  `int64=string`, `[jstype = JS_STRING]` keeps it `String` under
  `int64=int`, and `JS_NORMAL` defers to the option. It beats the
  value for everything and every message or package target, and loses
  only to a target naming that very field: the command line is the
  more specific when it names the field. It applies to
  singular, `optional` and repeated fields and oneof members; protobuf
  allows it only on 64-bit integer fields, and the generator ignores it
  anywhere else.
- The option reaches every 64-bit value without a `jstype`: map values
  and the `Int64Value`/`UInt64Value` wrappers too, as a field's setting
  or, for a wrapper that is a method's request or response, as the
  value for everything. Map **keys** stay
  `String` under either setting, since they are strings on the wire,
  but are validated and canonicalised as the `String` form's values are,
  and two keys that canonicalise to one fail (§3.2).
- The unsigned 64-bit kinds refuse a negative value when decoded
  (`Proto.Json.Decode.uint64`, `uint64AsInt`), as the 32-bit ones do; the
  encoders are the signed ones.
- There is no opaque `Proto.Int64.Int64`, as protoc-gen-elm has
  (decisions.md: 64-bit integers and bytes as `String`). A 64-bit value a program mostly passes
  through or displays, such as an ID, a revision or a count, gains
  nothing from a wrapper it must unwrap to show or compare;
  `int64=int` and `jstype` exist for arithmetic within 2^53; and
  `Proto.Int64.toInt` and `fromInt` convert at the edge. The cost
  accepted is that an `int64` field and a `string` field have the same
  Elm type, so the compiler does not tell them apart. `bytes` is the
  same choice for the same reasons: a base64 `String` by default, with
  `bytes=bytes` as the typed escape and `Proto.Bytes` converting at the
  edge, rather than an opaque wrapper (see **Bytes** above).

### 3.5 Well-known types

The runtime provides the Elm types.

| proto | Elm | notes |
|---|---|---|
| `google.protobuf.Timestamp` | `Proto.Timestamp.Timestamp` (opaque: seconds and nanoseconds) | `Time.Posix` holds milliseconds; RFC 3339 on the wire, parsed and printed in the runtime, with no third-party date package |
| `google.protobuf.Duration` | `Proto.Duration.Duration` (opaque: seconds and nanoseconds) | Elm has no duration type; `"1.5s"` on the wire |
| `google.protobuf.FieldMask` | `Proto.FieldMask.FieldMask`, an alias of `List String`: the paths | comma-separated lowerCamelCase on the wire; `Proto.FieldMask` converts |
| `google.protobuf.Empty` | `()`; a singular field `Maybe ()` | see below |
| `google.protobuf.Struct` | `Proto.Value.Struct`, an alias of `Dict String Proto.Value.Value` | a JSON object; see below |
| `google.protobuf.ListValue` | `Proto.Value.ListValue`, an alias of `List Proto.Value.Value` | a JSON array; see below |
| `google.protobuf.Value` | `Proto.Value.Value`, a union of JSON's six kinds; a singular field `Maybe Proto.Value.Value` | any JSON; see below |
| `google.protobuf.*Value` wrappers | `Maybe` of the scalar | null or the value on the wire |
| `google.protobuf.Any` | `Proto.Any.Any` (opaque: type URL and the message's protobuf binary) | the message's JSON plus `"@type"` on the wire |
| `google.protobuf.NullValue` (an enum) | `()`, without presence | `null` on the wire; see below |

The runtime package is required anyway (§5), so the RFC 3339 parser
lives there and a `Timestamp` is a runtime type, not a `String`.

#### Representation and validity

The well-known types follow these rules (decisions.md: "Well-known
types: validity by source"). The opaque types they cover so far:
`Duration` and `Timestamp`.

1. **Representation.** Elm's own type where it is lossless and its `==`
   is exact (the wrappers as `Maybe`, `Empty` and `NullValue` as `()`);
   an opaque runtime type where the proto states an invariant
   (`Timestamp`, `Duration`, `Any`); an exposed union where the proto
   is a choice of kinds (`Value`).
2. **Lossless.** Every valid value survives both codecs exactly. A
   lossy view is a function that says what it drops (`toPosix`,
   `toSeconds`, `toMillis`).
3. **Validity depends on where a value comes from and where it goes.**
   - Built by the application: always valid. No public function gives
     an invalid value. The builders from Elm values (`fromPosix`,
     `fromSeconds`, `fromMillis`) are total and clamp to protobuf's
     range; the exact two-part builder (`fromSecondsAndNanos`) returns
     a `Maybe`; text parses to a `Maybe` (`fromString`).
   - Read from proto3 JSON: as strict as protojson. A value out of
     range or malformed fails the read.
   - Read from protobuf binary: tolerant, and held as read. Whatever
     fields the wire carries are kept, neither normalised (no peer
     normalises them) nor clamped. The constructor that can hold such a
     value is internal to the package.
   - Written to proto3 JSON: refused (`Proto.Error.BadValue`, §5.4) when
     the value is not valid, as protojson refuses it. Only JSON writes
     refuse.
   - Written to protobuf binary: total, as held.
4. **Where normalising happens** (the nanoseconds carried into the
   seconds; for a `Duration` both parts then given one sign, for a
   `Timestamp` the nanoseconds left 0 to 999,999,999, before 1970 too):
   the application's builders; arithmetic, when there is any; the lossy
   views, which normalise, then clamp to the range, then convert; and
   one explicit function, `normalize`, which carries (and fixes the
   sign) but does not clamp, so a value whose seconds end up out of
   range stays invalid and `isValid` still says so.
5. **Consequences.** Two values read from binary that mean the same
   instant or span but were written differently are not `==`;
   `normalize` makes them `==`. Every value the application built or
   read from JSON is valid and in normal form, so `==` is exact among
   those. `toString` gives a `Maybe`, `Nothing` for a value that is not
   valid. The types give no order, `comparable` key or arithmetic: each
   would have to say what a value that is not valid means, which is the
   application's to say, over the fields `toSecondsAndNanos` gives.
   Seconds outside ±(2^53 − 1), which an Elm `Int` does not hold
   exactly, are held exactly all the same: the internal record's third
   field, `wideHigh`, is 0 for seconds an `Int` holds and otherwise
   their upper 32 bits, with `seconds` the lower 32, as the binary
   reader read them; only the internal module knows that encoding. The
   read does not fail, a write gives the same bytes and `==` stays
   exact. Such a value is never valid; `toSecondsAndNanos` gives the
   nearest `Int`, the lossy views clamp by sign, and `normalize` gives
   it back as it is.
6. **Vocabulary.** `fromX` and `toX` for conversions;
   `fromString : String -> Maybe T`; one module per type; the JSON
   codecs in `Proto.Json.Encode` and `Proto.Json.Decode`, the decoder
   and the encoder under the same noun (`Proto.Json.Decode.duration`,
   `Proto.Json.Encode.duration`), the
   binary codec in `Proto.Binary`, the typed value in `Proto.WellKnown`.
   Generated code writes every runtime type qualified
   (`Proto.Timestamp.Timestamp`, `Proto.Duration.Duration`,
   `Proto.FieldMask.FieldMask`, `Proto.Any.Any`, `Proto.Value.Value`)
   and imports no runtime module
   exposing a name, so no runtime type reserves a name in a generated
   module (§3.7).
7. **No generator option** changes these types.

Each opaque type is defined in an internal module
(`Proto.Internal.Duration`, `Proto.Internal.Timestamp`) that exposes its
constructor to the package, for the binary reader; the public module
aliases it, as `Proto.Any.Any` aliases `Proto.Internal.Any.Any`, and
exposes no way to reach an invalid value. Each type has one printer, its
`toString`, which gives `Nothing` for a value that is not valid: the
JSON encoder writes its `Just` and refuses on `Nothing`, with the reason
the internal module gives (`whyInvalid`), and a route's path and query
(§4) print with it too, a value that is not valid printing as an unset
one does.

In detail:

- A field of `Timestamp`, `Duration` or `FieldMask` is a message
  field, so a singular one is a `Maybe` (§3.2):
  `Maybe Proto.Timestamp.Timestamp`, `Maybe Proto.Duration.Duration`,
  `Maybe Proto.FieldMask.FieldMask`.
- `Empty` carries nothing but its presence, so a singular field of it,
  `optional` or not, is a message field like any other (§3.2):
  `Maybe ()`, `Nothing` when absent, and left out when `Nothing`;
  `Just ()` is written `{}` in proto3 JSON and as the field with an
  empty payload in protobuf binary. It decodes as `Nothing` from an
  absent key or `null` and as `Just ()` from an object, and from
  binary as `Just ()` when the field is present, so a read followed by
  a write sends what arrived (decisions.md, "A singular `Empty` field
  holds its presence"). Repeated it is `List ()`, as a map value
  `Dict K ()`. A oneof member of it is a constructor without an
  argument (`ActionClear`, not `ActionClear ()`): the case is the
  presence. It is encoded as `{"clear": {}}` and decoded from the
  member's key holding an object; a member present as `null` reads as
  unset, as for any member (a `Proto.Json.Decode.member` mapping
  `Proto.Json.Decode.empty` onto the constructor). A method's request
  or response of it is `()`. `Proto.Json.Decode.empty` reads any
  object; under `unknown_json_fields=reject` generated code reads it with
  `Proto.Json.Decode.emptyRejecting`, which reads `{}` alone (§3.2).
- `NullValue`, the enum whose one value `NULL_VALUE` proto3 JSON writes
  as `null`, is `()`: its one value carries nothing. A singular field of it, `optional` too, has no presence and
  is left out like any field at its default, so an `optional` one that
  protojson would write as `null` is not written; it decodes as `()`
  from `null`, `"NULL_VALUE"`, `0` or an absent key. Repeated it is
  `List ()` written as `null`s, as a map value `Dict K ()`. A oneof
  member of it is a constructor without an argument, written `null`,
  and `null` sets it, as protojson reads it
  (a `Proto.Json.Decode.nullMember` mapping `Proto.Json.Decode.nullValue` onto the
  constructor; `nullMember` is the member for which `null` is not
  absent, which a `Value`'s uses too). The codecs are `Proto.Json.Decode.nullValue`
  and `Proto.Json.Encode.nullValue`; a descriptor names it through
  `Proto.WellKnown.nullValue : Proto.Enum.Enum ()`, whose `toName` is
  `""` since its encoder writes no string. Why `()` and not a generated
  `type NullValue = NullValue`: `google.protobuf` is never generated as
  a package, so the type would be the runtime's, and a one-constructor type
  says nothing `()` does not.
- A wrapper is `Maybe` of its scalar directly (`Maybe Int`, never
  `Maybe (Maybe Int)`); repeated or as a map value it is the bare scalar.
- `Value` is `Proto.Value.Value`, a union of one case and JSON's kinds:
  `ValueKindNotSet | ValueNull | ValueBool Bool | ValueNumber Float
  | ValueString String | ValueStruct (Dict String Value)
  | ValueList (List Value)`, the constructors prefixed by the type's name
  (§3.1, rule 3), the case that is not set first, as in a generated
  oneof (§3.6). `ValueKindNotSet` is a `Value` message whose `kind` oneof is
  not set, which only protobuf binary carries (the empty message) or the
  application builds. `Struct` is `Proto.Value.Struct`, an alias of
  `Dict String Value`, and `ListValue` is `Proto.Value.ListValue`, an
  alias of `List Value`, as `Proto.FieldMask.FieldMask` names a
  `List String`: generated code and the runtime's signatures name the
  protobuf type, and every `Dict` or `List` function works on one. The
  constructors spell the two types out, so the union's definition shows
  what each holds. Both codecs convert at the read and the
  write, so `==` compares content: an object's key order never matters
  (a `Dict`), `1` equals `1.0` and `-0` equals `0`, and only NaN equals
  nothing, as anywhere in Elm. elm/json's `Json.Encode.Value`, which
  these were held as before, has a `==` that walks only the left
  value's keys. Generated code writes the types qualified,
  `Proto.Value.Value`, `Proto.Value.Struct` and `Proto.Value.ListValue`,
  so they reserve no name in a user's module.
  `Proto.Value.toJson` and `fromJson` convert to and from elm/json for
  a port or the application's own decoders: `toJson` gives `Nothing` for
  a value that is not valid (`Proto.Value.isValid`: a number that is not
  finite or a `ValueKindNotSet`, at any depth), and `fromJson` gives
  `Nothing` for what is not JSON and for nesting past the read limit.
  `structFromJson` and `listFromJson` read a `Struct`'s members or a
  `ListValue`'s elements the same way, starting at the object or array
  and trying no other kind; a `ListValue` read first tries the array as
  scalars alone, in one run with nothing to unwrap, and reads it member
  by member only when an element is an array or object. Each of the
  three has a `…ToDepth` form,
  given how many levels of arrays and objects may nest, the container
  itself counting: below 0 nothing reads, and above 100 no deeper than
  100. `Proto.Json.Decode.value` is the decoder to
  compose into the application's own decoders, with the reason a read
  failed: conversions live with the type, and the codecs generated code
  calls live in `Proto.Json.Decode` and `Proto.Json.Encode`. Generated
  code reads a `Value` held by a message, which then nests, at the
  message's depth, as `Proto.Json.Decode.value` reads one from the top:
  `Proto.Json.Decode.nestedValue depth`, through `Proto.Json.Decode.nullField`
  for a singular field, through `Proto.Json.Decode.nullMember` for a oneof member,
  and as any other value in a list or map.
  (decisions.md: "A union for `google.protobuf.Value`, one depth budget".)
- The conversion counts depth as it goes: each array and object is a
  level, in JSON and in binary alike (a binary `Struct` or `ListValue`
  is one, the `Value` holding it none), against the read budget of
  §5.5, shared with the messages around it. A number that is not
  finite, which only protobuf binary, a port or the application can
  give, is kept: binary holds it as read and writes it back as it came,
  JSON text cannot hold one so a JSON read never gives it, and a proto3
  JSON write, which has no form for it, refuses it
  (`Proto.Error.BadValue`, "a number is NaN or infinite"), as protobuf's
  writers do; `Proto.Value.toJson` gives `Nothing`. A `Value` with no
  kind set is held the same way: binary reads it as `ValueKindNotSet` (at
  the top, as a `Struct` member, a `ListValue` element or a field) and
  writes it back as the empty message, so a read then a write keeps the
  bytes, while `ValueNull` writes an explicit `null_value`; a JSON read
  never gives it; a JSON write refuses it ("a value's kind is not set"),
  as protobuf-go and protobuf-es do. A refusal names the first of the
  two causes it meets, in key and element order. `Proto.Value.toJson`
  checks and builds in one walk, which builds nothing past the first
  part with no JSON, and a JSON write works out the reason only when it refuses. A
  `Dict` writes an object's keys sorted,
  and of duplicate keys in JSON the last wins. A `__proto__` key is
  kept, written as text and parsed rather than assigned.
- The JSON read is `Proto.Value`'s, one reader for all three types. A
  scalar is read with one `oneOf` of the four scalar kinds. An array or
  object is read in one elm/json run that takes each scalar member as
  its value and each other member as raw JSON, and only those are read
  again, a level down, by a recursion as deep as the JSON and at most the
  limit; the loops over a container's members call themselves only in
  tail position, which the compiler turns into loops, so width takes no
  stack. `Proto.Json.Decode.value`, `struct`, `listValue` and
  their `nested` forms (and so every field, member, list or map element
  of these types) call `Proto.Value.fromJsonToDepth`,
  `structFromJsonToDepth` or `listFromJsonToDepth` with the levels left
  below their depth, and when the read gives `Nothing` fail afresh with
  a short error; the reader builds no failure of its own, so nothing of
  the levels above a refusal reaches an error. Below depth 0, which only
  a caller of a `nested` form can ask for, the decoder takes a `Struct`
  or `ListValue` apart itself, its members a level down, so every depth
  reads as it always has. A `Value` fails
  only past the limit, with "Expecting messages nested at most 100
  deep" at the field holding it; where inside the value the limit was
  passed is not said, since it is the deep part itself. A `Struct` or
  `ListValue` given JSON of another kind fails as elm/json does
  (`Expecting an OBJECT`, `Expecting a LIST`), however deep that JSON
  is; a `Struct` or `ListValue` read starts with its own kind, so JSON of
  another kind is refused at once. No table of decoders is built for
  these types. (decisions.md: "A union for `google.protobuf.Value`, one
  depth budget"; "One reader for `Value`, `Struct` and `ListValue`, a
  read per kind".)
- `Struct` and `ListValue` are messages, so presence is kept: a
  singular field of either is a `Maybe` like any message field, and an
  absent or `null` field (`Nothing`) is distinct from an empty object
  or array (`Just Dict.empty`, `Just []`). Their decoders
  (`Proto.Json.Decode.struct`, `Proto.Json.Decode.listValue`) fail on anything but an
  object or an array; their encoders are `Proto.Json.Encode.struct` and
  `Proto.Json.Encode.listValue`, which refuse a value that is not valid. A `Value`'s
  are `Proto.Json.Decode.value`, which reads any JSON, and
  `Proto.Json.Encode.value`.
- A singular `Value` field, `optional` or not, is `Maybe
  Proto.Value.Value`. `Value` is a message, and `null` is one of its
  values: protojson reads `"payload": null` as set, holding
  `NullValue`, and only a missing key as unset. So a missing key is
  `Nothing`, and any JSON under the key is `Just` it, `null` included
  (`Just ValueNull`); `Nothing` leaves the field out and `Just` writes
  its JSON, `null` too. The step is `Proto.Json.Decode.nullField`
  (`nullFieldEither` when the names differ) of
  `Proto.Json.Decode.nestedValue depth`, at the message's depth, since a
  message holding a `Value` nests; it gives `null` to the decoder where
  `field` reads it as the default. This keeps a default message
  `{}` and matches `Struct` and `ListValue`, and a client that never
  touches the field never sends it (decisions.md: `google.protobuf.Value`
  fields as `Maybe`). Repeated, as a map value and as a oneof member it
  is a bare `Proto.Value.Value`. A `Value` member of a oneof that
  arrives as `null` is set and holds `ValueNull`, as protojson reads
  it, unlike any other member (§3.6).
- `Timestamp` (`Proto.Timestamp`, opaque, under the rules above): held
  exactly, as seconds since 1970-01-01T00:00:00Z and nanoseconds
  forward from them like protobuf, rather than as a `Time.Posix`, which
  counts milliseconds. A valid timestamp lies in years 1 to 9999
  (0001-01-01T00:00:00Z to 9999-12-31T23:59:59.999999999Z) with
  nanoseconds 0 to 999,999,999, before 1970 too (`isValid`).
  `fromPosix` is exact and clamps: a `Time.Posix` outside the range
  gives its limit (0001-01-01T00:00:00Z or 9999-12-31T23:59:59Z, no
  nanoseconds). `toPosix` normalises, clamps, then truncates toward the
  past (before 1970 too; never rounded up into the next millisecond).
  `now` is `Time.now` through `fromPosix`.
  `fromSecondsAndNanos` normalises and is `Nothing` outside the range;
  `toSecondsAndNanos` gives the two fields as held. `fromString` reads
  RFC 3339 with a fraction of up to nine digits, every digit kept, and
  `Z` or an offset, which is applied; years 1 to 9999. A leap second
  (`23:59:60`), which proto3 JSON parsers must accept, is read as
  `23:59:59` with its fraction. The `T` and the `Z` are uppercase only:
  RFC 3339 allows `t` and `z`, proto3 JSON does not. `toString` prints
  in UTC with `Z` and 0, 3, 6 or 9 fractional digits, the fewest that
  keep every nanosecond, as protobuf does, and is `Nothing` for a
  timestamp that is not valid. There is no order, key or arithmetic on
  `Timestamp`; the text does not sort chronologically (`…:45Z` sorts
  after `…:45.5Z`), so an application orders and keys by the fields
  `toSecondsAndNanos` gives. A proto3 JSON write refuses a
  timestamp that is not valid, saying whether its time or its
  nanoseconds are out of range, in protojson's order.
- `Duration` (`Proto.Duration`, opaque, under the rules above): held
  exactly, as seconds and nanoseconds like protobuf, rather than as a
  `Float` of seconds. The range is protobuf's, ±315,576,000,000 s, and
  a valid duration has nanoseconds below one second of the seconds'
  sign (`isValid`). `fromSeconds` and `fromMillis` clamp: a value whose
  whole seconds are past the range gives its limit (nanoseconds zero),
  and `fromSeconds` gives zero for NaN and the infinities.
  `fromSecondsAndNanos` normalises and is `Nothing` past the range. At
  the limit all three keep the nanoseconds, as protobuf and `fromString`
  do: a valid duration is never clamped. `toSecondsAndNanos` gives the
  two fields
  as held. The `Float` views (`fromSeconds`, `toSeconds`) are exact to
  the nanosecond only below 2^53 ns (about 104 days); `fromMillis` and
  `toMillis` are exact. `toString` prints with 0, 3, 6 or 9 fractional
  digits, the fewest that keep every nanosecond, as protobuf does, and
  is `Nothing` for a duration that is not valid; `-0s` reads as zero
  and prints `0s`. There is no order, key or arithmetic on `Duration`,
  and no plain readers `seconds` and `nanos`. The readers are `toSeconds` and `toMillis`, as
  `Proto.Int64.toInt` and `Proto.Bytes.toBase64` are, and not the nouns
  `seconds` and `milliseconds`: elm-units names its constructor
  `Duration.seconds`, so the noun would read as the opposite conversion.
  A proto3 JSON write refuses a duration that is not valid, saying
  whether its range, its nanoseconds or their sign is wrong.
- `FieldMask`: the Elm list holds paths with proto field names
  (`"author.email_address"`); the wire form joins them with commas and
  writes each field name in lowerCamelCase, as proto3 JSON requires.
  `Proto.FieldMask.toString` and `fromString` are the conversions. A
  mask has a JSON form when its text reads back as the same paths: no
  path is empty or holds a comma, and each path's lowerCamelCase form
  reads back as the path. `toString` is `Nothing` otherwise, and the
  JSON write refuses the mask, saying whether a path is empty or holds
  a comma (`""`, `"a,b"`) or does not survive lowerCamelCase
  (`"address_line_1"`). A text read must hold no `_` and no empty path;
  the empty string is the empty mask. So a mask `toString` writes reads
  back as the same paths, and a text `fromString` reads is written back
  as the same text. Nothing else about a path is checked: `*`, a
  wildcard inside a path (`authors.*.given_name`) and a map key
  (`reviews.42`), which an API may accept beside field names, are
  written and read as they are. Protobuf binary holds and writes any
  paths, those with no JSON form too. A mask is a message, so presence
  is kept, as for `Struct` and `ListValue` below: `Nothing` is no mask
  and `Just []` the empty mask, which JSON writes as `""`, binary as an
  empty message and a route's query as `update_mask=` (§4), where an
  unset mask has no key, no field and no parameter. The two mean
  different things: AIP-134 has a service read an update with no mask
  as changing the fields the request populates, and one with an empty
  mask as changing nothing. `normalize`, `union` and `intersect`
  combine masks as protobuf-go's `fieldmaskpb` does: `normalize` sorts
  the paths name by name and drops each one another covers (`"author"`
  covers `"author.email_address"`), `union` normalizes the paths of two
  masks, and `intersect` keeps, wherever a path of one mask covers a
  path of the other, the deeper of the two. They compare paths as text
  and take no descriptor, so `*` is a name like any other. The list
  stays a plain `List String`, with no opaque type or checked builder
  (decisions, "A field mask stays its paths").
- `Any` is in the runtime as `Proto.Any`: an opaque `Any` holding a
  type URL and the packed message's protobuf binary, as in Go, Java and
  protobuf-es, whatever codec the calls use. One type, no codec
  phantom: binary is the canonical form and proto3 JSON a projection
  through a registry (`Proto.Registry`, §3.9). It holds the binary as
  base64 text, so that `==` compares two by content (Elm's `==` finds any
  two `Bytes` equal). `pack` (prefix `type.googleapis.com/`) and
  `packWith` (another prefix) take the message's typed value (§3.9) and
  a value; `tryUnpack` gives the value or a `Proto.Error.Error`
  (§5.4), `TypeMismatch` naming both types, asked for and inside, or
  `BadBinary` for binary that is not the message (`BadJson` for an `Any`
  a lenient registry holds as JSON alone, read with the message's JSON
  decoder), and `unpack` is that as a `Maybe`. `is` tests the type,
  `typeUrl` and `typeName` read it, `bytes` reads the binary (`Nothing`
  for one a lenient registry holds as JSON alone, §3.10), `toJson
  registry` gives the `Any`'s proto3 JSON, `"@type"` and all, as
  `Proto.Json.Encode.any` writes it, and `fromJson registry` reads that
  back, as `Proto.Json.Decode.any` does, its failure a
  `Proto.Error.Error` as `Proto.Message.decodeJson`'s is,
  and `describe` looks its descriptor up in `Proto.Descriptors`. `toJson`
  gives `UnregisteredType` with the type URL for a type the registry lacks, or the `BadBinary` of binary
  that is not the message; an `Any` the message holds, at any depth,
  fails the same ways, named by its own type, since a message's codecs
  carry `Proto.Error`, which sits below `Proto.Message`.
  `Proto.WellKnown.any : Message Any` is its typed value, and
  `Proto.WellKnown.descriptors` holds its tree (`type_url`, `value`).
- `Any` on the wire is proto3 JSON's: the packed message's own object
  plus `"@type"`, or, for a well-known type with a JSON form of its own
  (`Timestamp`, `Duration`, `FieldMask`, `Empty`, `Struct`, `Value`,
  `ListValue`, the wrappers and `Any` itself), `{"@type": …, "value":
  <that form>}`. The codecs are `Proto.Json.Decode.any registry`, which
  converts the JSON to binary through the registry's entry for the type,
  and `Proto.Json.Encode.any`, which converts back through the registry the
  write is run with (`Proto.Json.Encode.encodeWith registry`), beside every other
  well-known type's codecs. Both are strict, as protojson,
  Java's `JsonFormat` and protobuf-es are: an `"@type"` the registry
  lacks fails the read, naming the URL, and an unregistered type fails
  the write with `UnregisteredType`; there is no `{"type", "value"}`
  fallback, since every form but proto3 JSON's is one a reader mistakes
  or refuses. A lenient registry, the opt-in, reads an `"@type"` it lacks
  as the `Any`'s JSON alone (§3.10). `Proto.Json.Decode.any` fails on an object without
  `"@type"`, except `{}`, which is the empty `Any` (no type URL), as
  protojson reads it, and on a `"@type"` that is not a type URL: empty,
  without a `/`, or with nothing after the last one. They are in
  `Proto.Json.Encode` and `Proto.Json.Decode` so that generated code
  reaches every well-known type's codecs there. `Proto.Binary.any : Codec Any` reads and writes the
  binary as it is and needs no registry. Under `unknown_json_fields=reject`
  generated code gives the `Any` decoder to
  `Proto.Json.Decode.anyRejecting`, which fails, at the key, on any key
  but `"@type"` and `"value"` in a well-known type's value form; the
  packed message's own keys are the registry entry's to judge (§3.2).
- A field of `Any` is a message field, so a singular one is a
  `Maybe Proto.Any.Any`; repeated it is `List Proto.Any.Any`, as a map
  value `Dict K Proto.Any.Any`, and a oneof member holds it bare. Every
  message, oneof and recursion wrapper that reaches an `Any`, through its
  fields at any depth and across packages, recursion included
  (`ir::reach`), has a JSON decoder taking the registry,
  `decodeNoteWith : Registry -> Decoder Note`, and no `decodeNote`: a
  decoder bound to the package's own registry would read only that
  package's `Any`s. Its encoder, `encodeNote : Note -> Proto.Json.Encode.Encoder
  Proto.Error.Error`, takes no registry: `Proto.Json.Encode.encodeWith registry`
  runs it, and an `Any` that cannot be written refuses the write. A
  message that reaches no `Any` keeps its plain decoder. A method's calls
  pass the client's registry (§5.1). Its descriptor kind is `Message
  "google.protobuf.Any"`. A method taking or returning one uses the same
  codecs (`any_field` case). Unpacking is left to the application, which
  knows the types it expects.
- An `Any` field has no query form: its JSON is the packed message's,
  whose fields the route cannot know (`route::query_field`, §5.3).

### 3.6 Oneof

A oneof is a custom type with a `NotSet` constructor, and its field is
typed as the custom type: `kind : NoteEventKind` where
`NoteEventKind = NoteEventKindNotSet | NoteEventKindCreated Created | ...`.
The unset case is a constructor of the union itself, with no `Maybe`
wrapper, so every case is in one `case` (decisions.md: Oneofs as a
union with an unset constructor).

In detail:

- The record holds the oneof's field where its first member was
  declared, so the record constructor's argument order follows the
  proto.
- The oneof's encoder gives the set member as a one-element list of
  `( jsonName, Just value )`, or `[]` when unset, and the message's
  encoder appends it to its fields: `Proto.Json.Encode.object ([ ... ] ++
  encodeNoteEventKind value.kind)`; in a message that can refuse, the
  list is a run of its own, and a oneof with a member that can be refused
  gives its member as a `Proto.Json.Encode.Field` (`Proto.Json.Encode.member`). The member is written at its
  default too: being set is what a oneof says (§3.4).
- The oneof's decoder is `Proto.Json.Decode.members "kind"
  NoteEventKindNotSet [ ... ]`, given the oneof's proto name (for error
  messages), its unset constructor and a `Proto.Json.Decode.member` per
  member (`memberEither` when the JSON and proto names differ). A oneof
  with an enum member is `Proto.Json.Decode.filteredMembers` instead,
  every member's value in a `Maybe` (`Json.Decode.map
  (NoteEventKindTitle >> Just) Proto.Json.Decode.string`) and the enum's
  read with `decodeMaybeStatus` (`Json.Decode.map (Maybe.map
  NoteEventKindStatus) decodeMaybeStatus`). Kept apart from `members`,
  so that a oneof without an enum member pays nothing for it: folding it
  into `members` through a `Member` that may decline either read a
  present enum member twice (12–13 % slower) or added code to every
  program with a oneof, and slowed a oneof without one either way
  (decisions.md, 2026-12-09). The message's decoder reads it
  with a `Proto.Json.Decode.oneof` step.
- Decoding is strict, as protobuf-go's protojson is.
  - A member is present when its key holds a value other than `null`;
    a member present as `null` reads as absent. The exception, as in
    protojson, is a member of `google.protobuf.Value`: `null` is a
    value of it, so a member present as `null` is set and holds
    `ValueNull` (`Proto.Json.Decode.nullMember`, given `Json.Decode.map
    NoteEventKindPayload (Proto.Json.Decode.nestedValue depth)`).
  - An enum member whose value the enum does not hold (an unknown name
    under `unknown_json_fields=ignore`, or a number it drops) reads as absent:
    `decodeMaybeStatus` gives `Nothing` for it, and `filteredMembers`
    leaves out a member whose value reads as `Nothing`, so such a member
    neither sets the oneof nor counts as a second member (§3.3).
  - No member present decodes as the unset constructor.
  - A member present with a value its decoder rejects (`{"title": 1}`
    for a string member) fails the message, as a malformed plain field
    does; it never reads as unset.
  - More than one member present fails, naming the keys found, in
    declaration order: `Expecting at most one member of oneof "kind",
    but got "created" and "titleChanged"`. Members present as `null`
    do not count (a `Value` member does).
  - A member written under both its JSON name and its proto name fails
    as a duplicate (§3.4).
- A member of `google.protobuf.Empty` is a constructor without an
  argument (`NoteEventKindArchived`), encoded as `{"archived": {}}` and
  decoded by a `Proto.Json.Decode.member` step of `Json.Decode.map (\() ->
  NoteEventKindArchived) Proto.Json.Decode.empty`, which reads the key as set
  when it holds an object; `null` reads as unset, as for any member, and any
  other value fails (§3.5).
- `members` reads the members together: `Json.Decode.oneOf` over them
  cannot see two members at once, and would let a malformed member
  read as unset.

### 3.7 Naming

- Field names → lowerCamelCase from the proto name (not `json_name`;
  `json_name` only affects the wire). Elm reserved words get a trailing
  underscore (`type` → `type_`). A name starting with
  capitals or underscores is converted too: after the underscores are
  dropped, the leading run of uppercase letters is lowercased, except
  that a run followed by a lowercase letter keeps its last letter, which
  starts the next word. `Label` → `label`, `ID` → `id`, `URLPath` →
  `urlPath`, `HTTPRequest` → `httpRequest`, `XCoord` → `xCoord`,
  `_internal` → `internal`, `__Label` → `label`. A run of two or more
  followed by a lone `s` (then the end, an uppercase letter, a digit or
  `_`) is a plural acronym, lowercased with its `s`: `IDs` → `ids`,
  `URLs` → `urls`, `APIs` → `apis`, `UUIDs` → `uuids`, `IDsSeen` →
  `idsSeen`. The rule cannot tell `ID` + `s`
  from `X` + `Is`, so `XIs` → `xis` too; that misreading is accepted,
  and a `rename` gives such a name another. Methods, oneofs
  and oneof members' descriptor values follow the same rule (`HTTPGet` →
  `httpGet`, `_Ping` → `ping`); types, enum constructors, modules and
  services do not (a message `URLPath` stays `URLPath`), and neither
  does a `rename`, which is taken as written. A name that is only
  underscores, or has a digit before its first letter (`_1x`), is still
  `naming::invalid_field` or `naming::invalid_method`: any Elm name for
  it would be invented (`naming_first_letter` case).
- Collisions after casing (`foo_bar` and `fooBar` in one message, or
  a oneof `ID` beside a field `id`, which protoc accepts since it checks
  only fields' JSON names against each other) are
  `naming::field_collision`, not a silent rename. This is about
  collisions only: converting one name to its Elm form is not a rename.
- Nested messages and enums are flattened into their package's module,
  prefixed with the names of the messages enclosing them:
  `Outer.Inner` → `OuterInner`, `Outer.Inner.Kind` → `OuterInnerKind`.
  There is no submodule per message (`Pkg.Outer.Inner`): a parent
  referring to its own nested
  type would be an Elm module cycle. The descriptor modules (§3.1) are
  flat for the same reason, `Notes.V1.OuterInner` beside `Notes.V1.Outer`,
  and hold no types, so a message containing itself or its nested type
  needs no import between them (a field names a message by full name).
- Type names that collide after nested-message flattening are a
  diagnostic.
- **Windows device names.** A module path
  segment that is, ignoring case, `CON`, `PRN`, `AUX`, `NUL`, `COM1` to
  `COM9` or `LPT1` to `LPT9` is `naming::reserved_module` on every OS,
  as case-only module collisions are (§3.8): each segment is a
  directory or a file (`Notes.V1.Con` is `Notes/V1/Con.elm`), Windows
  reserves those names whatever the extension, so the file cannot be
  created there, and git refuses to check it out. A message `Con` and a
  package `devices.aux` are refused (`naming_reserved_module` case); a
  package's problem covers the modules inside it. Escape: `rename`. An
  option to accept them, for output that never reaches Windows, may
  come if asked; it is not built.
- **The refusals.** Each of these
  is a refusal, because any name the generator invented in its place
  would be unpredictable, or would depend on what else the protos
  declare, so that adding a message in a minor release of an API could
  silently rename an existing type. Each has an escape, and an escape
  added later is additive:
  - a name with no letter before its first digit, or only underscores
    (`_1x`, `_`): `naming::invalid_field`, `invalid_method`,
    `invalid_type`, `invalid_service`, or `invalid_module` for a package
    segment; escape `rename`, but for a oneof member's descriptor value,
    which follows the proto name: rename the member in the proto;
  - a file without a package: `naming::invalid_module`; escape: declare
    a package;
  - names that collide after casing (`display_name` beside `oneof
    displayName`, `Book` beside `book`, `GetNote` beside `get_note`, a
    service module beside a package's): the `naming::*_collision`
    codes; escape `rename` one of them;
  - a oneof beside a nested type of the same name (`oneof kind` and
    `message Kind`, both `XKind`): `naming::type_collision`; escape
    `rename` the oneof, which renames its type;
  - module names that differ only in case (`ShopItem`, `Shopitem`):
    `naming::module_collision` on every OS; escape `rename`;
  - reserved names: a type or constructor its module uses for a
    library's (`naming::reserved_name`), a module of the runtime or of
    its dependencies, or a Windows device name (`naming::reserved_module`);
    escape `rename`, and for a module `module_prefix`.

  Two module names compile and are warnings instead: one in the
  runtime's namespaces (`naming::runtime_namespace`) and one of an
  application's elm/* packages (`naming::shadowing_module`), both
  escaped by `module_prefix` or `rename` (§3.1).

- **Field names the front end refuses.** Two
  fields of one message whose names are the same once lowercased
  without underscores (`aB` and `ab`, `ID` and `id`, `ID` and `Id`)
  never reach the naming rules: prost-reflect, which both binaries build
  their descriptors with, refuses them in any file but a proto2 one,
  while protoc accepts them, since it compares only the fields' JSON
  names. The refusal comes before any option applies, so `rename`
  cannot help; the escape is renaming a field in the proto. It is
  `input::field_name_conflict`, in elm-connect's words, rather than the
  library's uncoded text, since codes freeze at 1.0 (§8.3). Accepting
  such fields as protoc does, once the library's rule matches protoc's,
  turns an error into output, a minor ([roadmap](roadmap.md)); those
  whose Elm names are the same (`ID` and `id`, both `id`) would then be
  `naming::field_collision`, as a field and a oneof are today.

As the `naming` and `naming_collision` cases show:

- The reserved words are the fourteen of Elm 0.19.3's parser (`if`,
  `then`, `else`, `case`, `of`, `let`, `in`, `type`, `module`, `where`,
  `import`, `exposing`, `as`, `port`). `alias` and `infix` are legal
  field names and stay as they are. Oneof names follow the field rule
  (`oneof case` → `case_`); member constructors are PascalCase, so a
  reserved word needs no escape there (`TagCaseThen`).
- Casing keeps digits and capitals as written: `http_url` → `httpUrl`,
  `v2_count` → `v2Count`; enum value `SHAPE_2D` → `Shape2d`,
  `SHAPE_V3_MESH` → `ShapeV3Mesh`. A value without the conventional
  prefix gains the enum's name (`CUBE` → `ShapeCube`); the prefix of a
  multi-word enum is matched word by word (`HTTP_METHOD_GET` →
  `HttpMethodGet`), and a nested enum's prefix may be its own name or
  its whole path (`Outer.Inner.Kind`: `KIND_DRAFT` and
  `OUTER_INNER_KIND_PUBLISHED` → `OuterInnerKindDraft`,
  `OuterInnerKindPublished`; §3.3).
- An enum claims one constructor per number: an alias (§3.3) has no
  constructor, so its would-be name (`PRIORITY_LOW` beside `LOW`, both
  `PriorityLow`) is not a collision.
- A package module's top-level values are a prefix and a type name:
  `encodeFoo`, `decodeFoo`, `defaultFoo`, `messageFoo` and `enumFoo`
  (§3.9), `queryOfFoo`, a request message's query encoder (§4), and
  `numberOfFoo` and `numberToFoo`, an enum's conversions to and from its
  number (§3.10), with the exceptions the next bullets name. Type
  names are unique in a module and start with an uppercase letter, and
  no prefix is another's, so these never collide. The one other,
  `descriptors`, is all lowercase, so it is none of them, though it
  starts with `descriptor`, the prefix of a method's descriptor in its
  service's module; `registry` is kept free on the same terms. The typed values
  take a prefix too, since under a suffix `encodeFooMessage` would be
  both the encoder of `FooMessage` and the typed value of `EncodeFoo`.
- A message's binary codecs (§3.10) reserve `encodeFooBinary`,
  `decodeFooBinary` and `mergeFooBinary`: named for the JSON codecs with
  a suffix, so that the two sit side by side and read as a pair, at the
  cost the bullet above names. A type `FooBinary` beside a message `Foo`
  has JSON codecs `encodeFooBinary` and `decodeFooBinary`, which are
  `Foo`'s binary codecs; whatever the `codec` option, since every
  message has both, that is `naming::codec_collision`, pointing at both
  types, its help naming the `rename` of the `Binary` one
  (`codec_name_clash` case). A oneof's binary codec is an encoder alone,
  so a type named for a oneof's with `Binary` meets only that. An enum
  has no binary codecs, only its number conversions, which are a prefix
  and its name, so a type `FooBinary` beside an enum `Foo` meets nothing;
  nor is `Bytes` a codec suffix: `FooBytes` beside `Foo` meets nothing
  (`codec_name_bytes` case). `merge` begins no JSON codec, so a merge
  never meets one.
- An enum's second JSON decoder (§3.3) is `decodeMaybeFoo`: the decoder's
  name with `Maybe` before the enum's, so that the two read as a pair
  (`decodeFoo`, `decodeMaybeFoo`). It is also the JSON decoder of a type
  named `MaybeFoo`; every enum has one, so a type `MaybeFoo` beside an
  enum `Foo` is `naming::codec_collision` under every option, its help
  naming the `rename` of one of the two (`codec_name_clash_maybe` case).
  A message or oneof `MaybeFoo` that reaches an `Any` has no plain JSON
  decoder (`decodeMaybeFooWith`), so it meets nothing. Since every enum
  has this decoder, every module with an enum writes `Maybe` in a type
  annotation, so a type named `Maybe` there is `naming::reserved_name`
  (`naming_reserved_maybe` case); a module with no enum and no other use
  of `Maybe` leaves the name free (`naming_reserved_maybe_unused` case).
- A descriptor module's values are `descriptor` and one per field,
  named as its record field, but that a field or member named
  `descriptor` takes `descriptor_` (§3.1). A oneof member has no record
  field, so its value is the end of its constructor converted by the
  field rule: `NoteEventKindCreated` gives `created`, `URL` gives `url`,
  and `_legacy`,
  whose constructor is `EventKindLegacy`, gives `legacy`
  (`oneofs_member_underscore` case). It is the derived constructor's
  end, so a member's `rename`, which renames the constructor, leaves it
  alone; a member whose name has no letter after its leading
  underscores (`_1x`) has a constructor but no value, and is
  `naming::invalid_field` (`oneofs_member_invalid` case). A renamed
  field that meets another field's or a member's name is
  `naming::value_collision`, naming both (`descriptors_value_collision`
  case).
  A field named like a value Elm imports by default (`max`, `min`,
  `always`) needs nothing: a descriptor module's own top-level value
  shadows the default import (`descriptors_default_names` case). A
  renamed field or message is named by its new name wherever a route
  names it (`rename_routes` case).
- Two plain fields cannot collide in practice: protoc and protox reject
  a message whose fields' JSON names clash, and the Elm name is the
  default JSON name. The collision a user meets is a field and a oneof
  (`display_name` and `oneof displayName`), which
  `naming::field_collision` reports with both sites.

**Rename map.** The naming rules are
fixed, so a proto name they turn into no Elm name, or into one that
collides, or simply into an unwanted one, needs a way past them that
leaves the protos alone: the option `rename=<proto full name>:<Elm
name>`, repeatable (`--elm-connect_opt=rename=notes.v1.Note:Memo,
rename=notes.v1.Note.title:heading`; CLI `--rename notes.v1.Note:Memo
--rename ...`). `:` separates the two because protoc splits its
parameter on commas and `=` is taken. The given name replaces the
converted one as it is, and what it names decides what it becomes, by
what the proto name resolves to among the generated packages:

- a package (`notes.v1`): its whole module name, dotted (`Notes.Api`);
  its service modules sit under it (`Notes.Api.NotesService`);
- a service (`notes.v1.NotesService`): its module's last segment;
- a method (`notes.v1.NotesService.GetNote`): its value;
- a message or enum, nested ones in proto's dotted form
  (`notes.v1.Note`, `notes.v1.Note.Revision`, `notes.v1.Visibility`):
  its type, flattened or not;
- a field (`notes.v1.Note.title`): its record field;
- a oneof (`notes.v1.Note.kind`): its record field, and its custom type,
  which is named from the oneof (`kind` gives `NoteKind`) and so from
  the new name (`body` gives `NoteBody`, and `NoteBodyNotSet`,
  `NoteBodyText`);
- a field of a oneof (`notes.v1.Note.link`): its constructor;
- an enum value, under its enum (`notes.v1.Visibility.VISIBILITY_PUBLIC`,
  though protobuf scopes it beside the enum): its constructor.

Names derived from a renamed one follow it through the rules above: a
type's codecs, default, typed value and descriptor module (`Memo`
gives `encodeMemo`, `defaultMemo`, `messageMemo`, `Notes.Api.Memo`), a
recursive message's wrapper (`Memo_`),
an enum's other constructors (`Audience` gives `AudienceUnspecified`),
a oneof's type and constructors, and a nested type's name (renaming
`Note` to `Memo` makes `Note.Revision` `MemoRevision`, unless it is
renamed too). Wire names, the descriptors and the JSON never change.

The given name must suit its role, or it is `options::invalid_rename`,
naming the role and the rule: a module name's segments (and a service's
one segment) an ASCII uppercase letter followed by letters, digits or
underscores; a type or constructor an ASCII uppercase letter followed
by letters and digits, with no underscore, so it cannot meet a
recursive wrapper's (`Node_`); a value or record field an ASCII
lowercase letter followed by letters, digits or underscores, not ending
in an underscore, and not a reserved word. A derived value ends in `_` only as the
reserved-word escape (`type_`) or `descriptor_`, and the generator's
own values end in one (`elmConnectVersion_`), so the promise of §3.1
that a value it adds later cannot collide holds for renamed names too
(`rename_invalid` case). An enum
value alias has no constructor of its own to
rename, which is `options::invalid_rename` too. A proto name that
resolves to nothing in the generated packages is
`options::unknown_rename`. It names the longest prefix of the name that
resolves, what kind of element that is, and the member it lacks, sited
on that element's declaration, with a suggestion among that element's
members only; or that the element's package is not generated, and how
to generate it; or, when nothing resolves, the generated packages, with
a suggestion among them (`suggestions` and `rename_unknown` cases). Names that collide after renaming are the
`naming::*_collision` diagnostics, as without a rename, and each `naming::*` help
text names the escape, the `rename` of the element at fault by its proto
full name (of a collision's second claimant, when renaming it would part
them), with a placeholder for the Elm name (`rename` and
`rename_invalid` cases). When a rename gave one of them the name, its
site says so ("renamed to `title` by `rename`") and the help points at
that rename instead (`rename_collision` case).

### 3.8 Dead ends

Valid proto constructs whose Elm form drops a distinction the proto
makes, or that the generator refuses with a diagnostic.

The policy: diagnostics are the default, and
each diagnostic names its escape, a generator option (§6) that gets the
user past it, in its help text. An escape either generates the
construct some other way or leaves it out; what it leaves out it
reports as a warning (`services::streaming` for a method
`streaming_methods` skips),
which never fails the run, and is reported whether the run succeeds or
fails: in the run's report, which the CLI prints to stderr and the
protoc plugin prints there too for a successful run (protoc has no
other channel for it) and sends as its error for a failed one, and by
the library beside the files, or beside the errors of a failed run. Custom proto options spelling
the same escapes in the protos are on the roadmap. The entries
below each say their escape, or "no escape yet".

Dropped distinctions:

- **Unknown enum numbers** are dropped by default (§3.3): read as if
  the value holding them had not been sent, so a field without presence
  cannot tell one from the zero value, and none is written back, not
  even under `unknown_fields=keep`, where protobuf would keep a closed
  enum's in the unknown fields. Escape: `unknown_enums=keep`, which holds
  the number in the enum's last constructor and writes it back (§3.3).
  The default `unknown_json_fields=ignore` drops unknown names so too, and
  `reject` refuses them instead: no option keeps a name, which carries
  no number.

It is not a diagnostic.

Refused (each a diagnostic, pinned in the conformance corpus where a
case names it):

- **Names that collide in Elm**: two types after nested-message
  flattening (`naming::type_collision`, one problem for two messages,
  whose record constructors collide with their types), two constructors
  in one module, such as enum values or oneof members
  (`naming::constructor_collision`),
  and a field and a oneof of one message (`naming::field_collision`,
  `naming_collision` and `naming_type_collision` cases). Escape: rename one of them with `rename=`
  (§3.7).
- **Names with no Elm form**: a package segment, type, field or method
  whose converted name is not a valid Elm identifier
  (`naming::invalid_module`, `naming::invalid_type`,
  `naming::invalid_field`, `naming::invalid_method`, `naming_invalid`
  and `services_invalid` cases). Escape: give it a name with `rename=` (§3.7). A file without a
  package declaration (`naming::invalid_module` too) has no escape yet:
  a rename names its element by proto full name, and the file's
  package has none; its help text says to add a package.
- **A `google.protobuf` type without a mapping**
  (`types::unsupported_well_known`, `types_unsupported` case), such as
  `Api` or `Type`. No escape
  yet.
- **Package import cycles** (`generate::import_cycle`, `packages_cycle`
  case): Elm forbids import cycles. No escape yet; a module map,
  sending the packages of a cycle to one Elm module, would be one.
- **A generate set not closed under package references**
  (`generate::not_generated`, `packages_not_generated` case), the
  request and response types of methods included (`services_invalid`
  case). Escapes: request the imported files too, with `buf generate
  --include-imports`, by naming them on protoc's command line, or with
  the CLI's `--include-imports` (§3.1, §6). The plugin cannot add them
  itself: it generates only what it is asked to.
- **Streaming methods** (`services::streaming`, `services_streaming`
  case): client, server and bidirectional (§1.3). Escape:
  `streaming_methods=skip` leaves each one out of its service's module, a
  `services::streaming` warning, and generates the rest
  (`services_streaming_skip` case); a target leaves out one method, a
  service's methods or a package's, and each streaming method gets what
  its own setting says (§6), so one run may skip some and report others
  (`streaming_methods_targets`, `streaming_methods_targets_error`
  cases). The error's help names the target for the method first, then
  the value for everything. A service left with no methods gets no module,
  as one declared without methods does: Elm rejects a module that
  declares nothing.
- **HTTP rules a client cannot follow** (`route::*`, `routes_invalid`
  case): a template that does not parse or has a bare wildcard, a path
  variable, `body` or `response_body` naming no suitable field, a
  request field with no query form, a rule without a path, nested
  additional bindings (§4, §5.3; with `services_invalid`). No escape
  yet; a `route` skip, leaving such a method out as `streaming_methods=skip`
  does, would be one. Two bindings of the generated methods with one
  HTTP method and one path shape (each variable written as what it
  matches, so `/v1/{name=messages/*}` and `/v1/messages/{id}` are both
  `/v1/messages/*`; implicit routes included) match the same requests,
  which no router serves both of, and generate with a
  `route::ambiguous_binding` warning (`routes_ambiguous_binding` case).
- **Method values that collide**: two methods of one service whose
  values have one name (`GetSettings` and `Get_Settings`), or a method
  named for another's descriptor (`DescriptorDefaultSettings` beside
  `DefaultSettings`; `naming::value_collision`,
  `services_value_collision` case). Escape: rename one with `rename=`
  (§3.7).
- **Modules that collide**: two services of one package whose module
  names coincide (`Archive` and `archive`), a service module that is
  also a package's (`NotesService` in `notes.v1` beside the package
  `notes.v1.notes_service`), and two packages with one module name
  (`naming::module_collision`, `services_module_collision` case); and a
  service whose name has no module form (`naming::invalid_service`,
  `services_invalid` case). Escape: rename the service or package with
  `rename=` (§3.7). Two module names that differ only in case (`Shop.Api`
  and `Shop.API`) collide too, since their files are one file on the
  case-insensitive file systems macOS and Windows default to
  (`naming::module_collision`, `naming_module_case` case).
- **Names an application already has**: a generated
  module named like a module of the runtime (`Rpc`, `Proto.Json.Encode`; the
  `exposed-modules` of `elm.json`) or of a package it depends on (elm/core's
  `Dict`, `Time`, `Json.Decode`, `Http`; `naming::reserved_module`,
  `naming_reserved_module` case), since every import of it would be
  ambiguous; and a type or constructor named like one its module's code
  uses unqualified (`naming::reserved_name`, `naming_reserved` case). The
  latter are the default imports of elm/core the emitter writes bare
  (`Int`, `Float`, `Bool`, `String`, `List`, `Maybe`, `Just`, `Nothing`,
  `False`) and the one type it imports exposed, elm/core's `Dict`; every
  runtime type is written qualified (`Proto.Duration.Duration`), so a
  message named `Duration` compiles. The check is of what the module
  uses: a message `Dict` in a package without a map field compiles and
  is left alone (both in the `naming_reserved_unused` case), and gains the diagnostic with its
  first map field. Both are errors, not warnings, as the output would
  not compile. A module that compiles but is a risk to the application,
  one inside the runtime's namespaces or one an elm/* package an
  application uses has, is a warning instead (`naming::runtime_namespace`,
  `naming::shadowing_module`, §3.1). A `rename` to such a name is the same problem. Escape:
  `rename=`, and for a module `module_prefix=` (§3.7, §3.1); the help
  writes them as the front end in use takes them (`--rename` and
  `--module-prefix` from the CLI). Whether to qualify the library names
  in an affected module instead is open (§9).
- **Methods without an HTTP rule, when asked**: where
  `unbound_methods` is `error`, each one is `services::unbound_method`
  (`services_unbound_error` case; §4), and a target makes it `error` or
  `implicit` for one method, a service's or a package's
  (`unbound_methods_targets`, `unbound_methods_targets_error` cases;
  §6). The option is the user's own choice, and its escape is
  `implicit`, the default, which the help names for the method first,
  then for everything.

### 3.9 Descriptors

Every message and enum gets a descriptor, in a module of its own
beside the package's (§3.1), and a typed value, in the package's
module: an enum's holds its codecs and zero value with the descriptor,
a message's its full name and both its codecs, which `Any` packs and
unpacks with and a registry registers:

```elm
-- Notes/V1/Visibility.elm
descriptor : Proto.Enum.Descriptor
descriptor =
    Proto.Enum.descriptor "notes.v1.Visibility"
        [ Proto.EnumValue.descriptor "VISIBILITY_UNSPECIFIED" 0
        , …
        ]


-- Notes/V1/Note.elm
descriptor : Proto.Message.Descriptor
descriptor =
    Proto.Message.descriptor "notes.v1.Note"
        [ name
        , visibility
        , text
        , …
        ]


name : Proto.Field.Descriptor
name =
    Proto.Field.descriptor "name" "name" 1 Proto.Field.CardinalitySingular (Proto.Field.KindScalar Proto.Field.ScalarString)


visibility : Proto.Field.Descriptor
visibility =
    Proto.Field.descriptor "visibility" "visibility" 3 Proto.Field.CardinalitySingular (Proto.Field.KindEnum Notes.V1.Visibility.descriptor)


text : Proto.Field.Descriptor
text =
    Proto.Field.descriptor "text" "text" 11 Proto.Field.CardinalitySingular (Proto.Field.KindScalar Proto.Field.ScalarString)
        |> Proto.Field.inOneof "kind"


-- Notes/V1.elm, in its TYPED VALUES and REGISTRY sections
enumVisibility : Proto.Enum.Enum Visibility
enumVisibility =
    Proto.Enum.enum encodeVisibility decodeVisibility VisibilityUnspecified Notes.V1.Visibility.descriptor


messageNote : Proto.Message.Message Note
messageNote =
    Proto.Message.init "notes.v1.Note" encodeNote decodeNote encodeNoteBinary decodeNoteBinary


descriptors : Proto.Descriptors.Descriptors
descriptors =
    Proto.Descriptors.union
        (Proto.Descriptors.fromDescriptors
            [ Notes.V1.Note.descriptor
            , …
            ]
            [ Notes.V1.Visibility.descriptor
            ]
        )
        (Proto.Descriptors.union Users.V1.descriptors Proto.WellKnown.descriptors)


registry : Proto.Registry.Registry
registry =
    Proto.Registry.empty
        |> Proto.Registry.register messageNote
        |> …
```

- **The layout.** A descriptor module holds
  its `elmConnectVersion_`, then `descriptor`, then a message's fields
  in declaration order, each oneof's members where the oneof is, each
  value documented (what the field is, and its oneof). The package
  module's sections are types, defaults, typed values (each enum's,
  then each message's), the registry section (`descriptors` and
  `registry`), enum numbers (each enum's conversions to and from its
  number, §3.10), encoders and decoders, then binary encoders and binary
  decoders (§3.10), whatever the `codec` option says; a package without
  types has `descriptors` alone.

- The naming: `Proto.Thing.Descriptor` is the data-only tree,
  `Proto.Thing.Thing` the typed value beside it, in one module (§3.1):
  `Proto.Message.Descriptor` and `Proto.Message.Message a`, which holds
  the type's full name and both codecs but not its descriptor or
  default (those are the generated `descriptor` and `defaultNote`),
  `Proto.Enum.Descriptor` and `Proto.Enum.Enum a`, which carries its
  descriptor, `Proto.Method.Descriptor` and `Proto.Method.Method codec
  req res` (§4, which holds the codecs of its types but not their typed
  values). A message's typed value has no codec phantom: every message
  has both codecs. Nothing about a type is
  written twice: an enum's names and numbers are its descriptor's, and
  `Proto.Enum` reads them through the codecs (below).
- **The typed values are opaque**, built by positional functions and
  read by functions of the same module: `Proto.Message.init name encode
  decoder encodeBytes decodeBytes`, and `initWith` for a message that
  reaches an `Any`, whose JSON decoder takes the registry, both taking
  the encoder as `a -> Proto.Json.Encode.Encoder Proto.Error.Error` (read by `typeName`; `Proto.Any` and
  `Proto.Registry` reach the codecs), `Proto.Enum.enum encode decoder
  zero descriptor` (read by `encode`, `decoder`, `default`,
  `toDescriptor`, `toName`, `fromName`, `toNumber`, `fromNumber`) and
  `Proto.Method.initJson service name encodeRequest responseDecoder`
  (§4, given its idempotency and routes by `withIdempotency` and
  `withRoutes`, and built from its binary codecs by
  `Proto.Method.initBinary` or from both by `Proto.Method.init`, §3.10).
  Why: an Elm record alias that generated code writes
  as a literal can never gain a field. The field is a major by Elm's
  package rules, and every module generated before it stops compiling
  on the literal rather than on the sentinel (§8.2). Built by a
  function, a type grows by a new modifier and a new reader, a minor,
  and code generated before compiles against the newer runtime. A
  builder takes its arguments positionally, never as one record
  argument, which would freeze the shape the same way.
- **The trees are opaque too**, for the same reason, each built by a
  `descriptor` function and read in the module of its concept (§3.1):
  `Proto.Message` (`descriptor fullName fields`; `fullName`, `typeUrl`,
  `fields`, `oneofs`), `Proto.Field` (`descriptor name jsonName number
  cardinality kind`, `inOneof`, `withBehavior`, `withDeprecated`;
  `name`, `jsonName`, `number`, `cardinality`, `kind`, `oneof`,
  `behavior`, `deprecated`), `Proto.Enum` (`descriptor fullName
  values`; `fullName`, `values`), `Proto.EnumValue` (`descriptor name
  number`, `withDeprecated`; `name`, `number`, `deprecated`) and
  `Proto.Method` (`descriptor service name idempotency input output
  bindings`; the same six). The unions a descriptor holds are public, to
  match on, in the module beside it: `Cardinality`, `Kind`, `Scalar` and
  `Behavior` in `Proto.Field`, `Idempotency` in `Proto.Method`. A
  property a field has beyond the five every field has is a modifier
  written only when set: `|> Proto.Field.inOneof "kind"` for a oneof
  member, `|> Proto.Field.withBehavior [ … ]` for its
  `google.api.field_behavior` values, `|> Proto.Field.withDeprecated`
  for `[deprecated = true]`; an enum value likewise takes
  `|> Proto.EnumValue.withDeprecated`. A message's oneofs are the ones
  its fields name, in order of first appearance, derived by
  the builder rather than written a second time. Generated code refers
  to every runtime module qualified in full
  (`Proto.Field.CardinalitySingular`); whether to import them under an
  alias is open (§9).
- The trees are faithful to the proto, not to the
  Elm mapping: a message's full name, its fields in declaration order
  (name, JSON name, number, cardinality, kind, oneof, behavior,
  deprecation) and its oneofs' names; an enum's full name and its value
  names in declaration order, an alias an entry of its own, each with
  its deprecation. A singular message field is
  `CardinalitySingular` of `KindMessage "…"` though Elm holds it as a
  `Maybe`; a proto3 `optional` field is `CardinalityOptional`, its
  synthetic oneof not listed. `Cardinality` has `CardinalityRequired`
  for proto2's `required`, which the generator, reading proto3 alone,
  never gives. A field of a message type refers to it by full name,
  never by value, since a message can contain itself and Elm forbids
  cyclic values; `Proto.Descriptors` resolves the names. A field of an
  enum type holds the enum's descriptor, `KindEnum
  Notes.V1.Visibility.descriptor`: an enum contains nothing, so it
  cannot lead back to the field, and its zero value's name is wanted
  wherever the field is read alone, by a route's default path or query
  text (§5.3) and by UI code that renders the field. `Proto.Field`
  imports `Proto.Enum`, which imports only `Proto.EnumValue`, so no
  import cycle forms either.
- **The omission rule reads the cardinality.**
  Whether a path variable or query parameter is sent at its field's
  default lives in the runtime (`Proto.Http.variable` and `param`,
  §5.3), which reads presence from the last field's descriptor: a
  `CardinalitySingular` field outside any oneof and not of a message
  type has none, and is left out at its default; any other is left out
  only when unset or empty. That is exactly proto3's presence, and it
  is sound because the generator accepts proto3 alone. A later syntax
  (proto2, editions) must map explicit presence to
  `CardinalityOptional` (or `CardinalityRequired`), never to
  `CardinalitySingular`, or the runtime would drop a field set to its
  default; a generated module carries no rule of its own to fix.
- `Proto.Field.Behavior` mirrors `google.api.FieldBehavior` but its
  unspecified zero: `BehaviorOptional`, `BehaviorRequired`,
  `BehaviorOutputOnly`, `BehaviorInputOnly`, `BehaviorImmutable`,
  `BehaviorUnorderedList`, `BehaviorNonEmptyDefault`,
  `BehaviorIdentifier`, and `BehaviorUnknown Int` for a number this
  release does not name, since `google.api.FieldBehavior` keeps growing
  (2020, 2021, 2023) and the union is frozen (§8.3). The prefix keeps them apart from
  `CardinalityOptional` and `CardinalityRequired`, which mean something
  else (§3.1). The CLI embeds `google/api/field_behavior.proto` (§4,
  with the `google.api.http` files), so a proto importing it compiles
  without a googleapis checkout; both binaries read the extension when
  the descriptor pool has it, which it does exactly when a proto
  imports it; a number this release does not name is kept as
  `BehaviorUnknown` and the unspecified zero is dropped.
- **Descriptor data is added sparingly.** A program that uses a
  package's `descriptors` keeps every tree in it, and every program pays for the
  trees' source size, so a property joins the trees only when a use
  needs it: behavior for update masks and forms, deprecation for
  tooling. Comments (which are in the documentation, §3.1), proto2
  default values, extensions in general and a method's streaming kind
  are not in them.
- `Proto.Enum` derives names and numbers (`toName`, `fromName`,
  `toNumber`, `fromNumber`) from the descriptor and the codecs: the
  encoder writes a value's name, the decoder reads every declared name
  and number, aliases included, and the descriptor says which names
  and numbers are declared, so an undeclared one is `Nothing` rather
  than the zero value the decoder would give. A value the encoder does
  not write as a string has no name: `toName` gives `""`, and
  `toNumber` gives the number the encoder writes instead. Under
  `unknown_enums=keep` the unrecognized constructor is such a value:
  written as its number, it has that number and no name (§3.3).
  `fromName` and `fromNumber` stay lookups of what the descriptor
  declares under every option, `Nothing` for anything else; the total
  conversion from a number is the generated `numberToStatus`.
  The typed value holds no list of Elm values of its
  own: that would be the descriptor again, and it is sound only while
  the descriptor is always written (§3.9 has no option to leave it
  out).
- The well-known types' typed values are the runtime's, in
  `Proto.WellKnown` (`empty`, `timestamp`, `duration`, `fieldMask`,
  `any`, `struct`, `value`, `listValue` and the wrappers, the 64-bit
  ones in both `int64` forms), built with `Proto.Message.init` (`any`
  with `initWith`), and `Proto.WellKnown.descriptors` holds their trees;
  `Proto.ErrorDetails` gives `google/rpc/error_details.proto`'s the same
  way (§5.4). They live apart from
  `Proto.Message` so that the value for `google.protobuf.Any`
  (`Proto.Any`, §3.5), whose module needs `Proto.Message` and
  `Proto.Descriptors`, can join them without an import cycle.
- The typed values serve `Any` (§3.5), error details (§5.4) and the
  registry; reflection reads the descriptors; calls carry codecs only
  (§4), because Elm's dead-code
  elimination keeps a top-level value whole: a method holding a typed
  value would bring both of the type's codecs into every program that
  calls it, whatever its protocol. For the same reason
  each descriptor is a top-level value of its own (in its descriptor
  module) and a package's `descriptors` is built from those, never from
  the typed values, which hold none; and a typed value holds no
  descriptor, so that a program packing an `Any`, or registering a type,
  keeps no tree.
- Each method's descriptor is a value of its own in its service's
  module, `descriptorGetNote`, which its call does not refer to (§4):
  the call holds its service's and its own name, its idempotency and
  its route functions, which is all sending reads, so a program keeps
  the descriptor, its type names, its bindings as `Proto.Http` data and
  the field descriptors they name only if it names the descriptor. Its
  name is derived from the method's, so it can collide only with a
  method named for it (`DescriptorGetNote` beside `GetNote`), which is
  diagnosed, as is one named for a route function (`RouteGetNote0`).
  There is no service, file or package descriptor: nothing consumes
  one, and a service module's namespace is its methods' calls, route
  functions and descriptors, so any fixed value name could collide with
  a method.
- **The package's descriptors.** Each package module has a registry
  section holding `descriptors : Proto.Descriptors.Descriptors`,
  transitive: the package's own descriptors, then the `descriptors` of
  the generated packages its module imports (each holding its own
  imports'), then `Proto.WellKnown.descriptors`, joined with
  `Proto.Descriptors.union`, which keeps the left one of two with one
  name (diamonds hold each type once). Packages a service refers to but
  the package's types do not are not in it: importing them could make a
  cycle Elm rejects. It is a top-level constant, built once at start-up
  and dropped by dead-code elimination when nothing uses it. A package
  without types has a module holding its `descriptors` alone. It names
  each descriptor module's `descriptor`, so the package module imports
  every one of them. The name is all lowercase, so no prefix and type
  name can take it (§3.7).
- **Descriptors apart from the registry.** `Proto.Descriptors` serves
  reflection and resolves the names a descriptor only mentions;
  `Proto.Registry` is the table an `Any` resolves through (§3.10),
  holding codecs and no descriptors. They are two types so that
  a program using one keeps nothing of the other, and the names follow
  the split other runtimes make between a pool of descriptors and the
  types a message resolves through: Go's `protoregistry.Files` and
  `Types`, C++'s `DescriptorPool` and `TypeResolver`, protobuf-es's
  `FileRegistry` and `Registry` (decisions.md: Descriptors apart from
  the registry).
- **No option to leave the trees out.** Such an option would save
  generated bytes only, and would make a tree with no fields mean
  either a message with none or descriptors switched off, a doubt every
  reader of the trees (`Proto.Any.describe`, a `Proto.Descriptors` lookup,
  `Proto.Enum`'s names and numbers) would carry (decisions.md: No
  option to leave the descriptors out).
- **Cost.** The trees are always written, and the cost falls on the
  programs that use them. Dead-code elimination works per top-level
  value, so a program pays for what it reaches: one that leaves
  `descriptors` unused keeps no message tree, one that only encodes and
  decodes keeps no descriptor at all, and `elmConnectVersion_` is
  dropped from every bundle. Each descriptor module adds a header,
  imports and `elmConnectVersion_`, and each field a top-level value
  with its doc comment, to the generated source. The measurements are
  in decisions.md (No option to leave the descriptors out; Descriptors
  in a module per type).

### 3.10 Binary codecs and the registry

- **Every message has both codecs.** Whatever the `codec` option says, a
  package's module holds each message's proto3 JSON codecs and its
  protobuf binary codecs, its typed value built from both
  (`Proto.Message.init`, §3.9), and its `registry`. A program pays only
  for what it reaches: the binary codecs and typed values of a program
  that never packs an `Any` nor speaks binary are dead code, so a
  `codec=json` program's bundle is what it was when they were not
  generated (decisions.md: Binary is the Any's canonical form).
- **Every package's binary codecs.** Two sections after the decoders,
  binary encoders and binary decoders, written against `Proto.Binary`
  (§5.5): per message `encodeFooBinary : Foo -> Bytes.Encode.Encoder`,
  `mergeFooBinary : Foo -> Proto.Binary.Decoder Foo` and
  `decodeFooBinary = mergeFooBinary defaultFoo`; per enum its number
  conversions, `numberOfBar : Bar -> Int` and
  `numberToBar : Int -> Bar`, which the JSON decoders read a number
  through too, so they are named as conversions rather than binary
  codecs and sit in a section of their own before the encoders, not in
  these two (an unknown number reads as the zero
  value, or under `unknown_enums=keep` as the constructor holding it,
  §3.3; a negative number is an `if` in the fallback, since Elm has no
  negative literal patterns); per oneof an encoder of its set member;
  per recursion wrapper a pair that unwraps and wraps through
  `Proto.Binary.map`, so the merges of a cycle refer to each other
  through functions only. An encoder is `Bytes.Encode.sequence` of one
  field helper per field in field-number order, a oneof's encoder where
  its first member's number falls (a oneof with another field numbered
  between its members is written as a `case` per run of members, each
  where its run falls, so the set member keeps field-number order too); a
  merge is `Proto.Binary.merge` of the message's full name, which a
  decoding failure's path names it by, a step that `case`s on the field
  number into the record with that field set and a finish that reverses
  the lists the step built front first. The record is written out whole,
  every other field copied, for a message of up to 64 fields, and as a
  record update above that: Elm copies a record update's fields in a
  `for…in` loop, so a message read field by field decodes five to seven
  times faster from literals, but a literal names every field, and a
  message's merge grows with the square of its fields (decisions:
  "Binary codecs, faster within elm/bytes"). A
  repeated scalar declared `[packed = false]` is written with
  `listUnpacked`, the option read from the field's own options (the
  descriptor pool reports such a field packed). A well-known request or
  response type takes the runtime's codec through
  `Proto.Binary.messageEncoder` and `Proto.Binary.messageDecoder`.
  `int64=` and `bytes=` choose the codecs as they choose the JSON ones
  (`int64AsInt`, `bytesAsBytes`).
- **The option is the calls' codec.** `codec=both|json|binary` (CLI
  `--codec`), default `both`, says which codec a method's calls are typed
  at, the `codec` parameter of `Rpc.Call codec req res`, and so which
  codecs a method carries and which protocols its calls go over; it does
  not choose which codecs a message gets. The default lets any client
  send any call; `json` and `binary` are an opt-in for an application
  that speaks one codec, narrowing the calls' types and leaving the other
  codec's code behind them out of its bundle (decisions.md: Wire chosen
  by the client, not by import; The option is `codec=` again). The
  second header line records it like the others when it is
  not the default (`-- Options: codec=json`), and `check` regenerates
  with it. Under `json` each method is built by
  `Proto.Method.initJson`, under `binary` by `Proto.Method.initBinary`
  from its binary codecs, under `both` by `Proto.Method.init` from all
  four, the arguments stacked. A method's request encoder is the
  generated `Notes.V1.encodeGetNoteRequest`, run with the client's
  registry (§5.1), and its response decoder takes that registry:
  `Notes.V1.decodeNoteWith` for a type that reaches an `Any`, else the
  plain decoder under the generator's ignoring wrapper, `\_ ->
  Notes.V1.decodeNote`. A method generated under `binary` gets no route
  functions, nor its messages query encoders: transcoding takes JSON
  (§5.3). A method's codec is in its type, and so in its call's (§4):
  `Rpc.Json` under `json`, `Rpc.Binary` under `binary`, free under `both`;
  what reads a method's JSON half or takes its routes is typed at
  `Rpc.Json` (§5.1), so the type alone tells a method built with
  `initBinary`.
- **Names** are §3.7's: a message's or oneof's JSON names with `Binary`
  at the end, and `naming::codec_collision` where a type's name meets
  them, under every option; an enum's `numberOfBar` and `numberToBar`. The JSON codecs taking the registry end in `With`, and the same
  diagnostic meets a type named for one (`codec_name_clash_with` case).
- **`Any` fields** hold binary, read and written with `Proto.Binary.any`,
  which needs no table. Their proto3 JSON goes through a registry (§3.5).
- **The registry, normalized.** `registry : Proto.Registry.Registry`,
  beside `descriptors` in the package's module, holds the package's own
  messages, nested ones included, and nothing else: no imported
  package's, no well-known type's, no error detail's. It is built from
  the typed values, `Proto.Registry.empty |> Proto.Registry.register
  messageNote |> …`, and a package of enums alone has the empty one, so
  every package's module has one. A typed value's codecs are closed over
  its fields' types, and an entry takes the registry it is read through
  at read time, so a nested `Any` converts through the same table at any
  depth and registering one message needs nothing registered beside it
  but the types its `Any`s hold. The package is the unit an application
  composes, and the grain of what it pays for:

  ```elm
  Proto.Registry.unionAll
      [ Notes.V1.registry, Proto.WellKnown.registry, Proto.ErrorDetails.registry ]
  ```

  A miss is loud (§3.5). `Proto.Registry`'s surface is `Registry`,
  `empty`, `register : Message a -> Registry -> Registry` (message first,
  for a pipeline), `union` and `unionAll`; the entry builder
  from raw codecs is internal (`Proto.Internal.Registry`). The
  well-known types' registry is `Proto.WellKnown.registry`, beside their
  typed values. There is no
  `registerAll`: a list of `Message a` holds one `a`, so a list of types
  is a list of registries, which is `unionAll`. The registry is apart
  from `descriptors` and holds no trees, so that a program converting an
  `Any` keeps every registered message's four codecs and no descriptors,
  and one reading descriptors keeps no codecs (decisions.md: Normalized
  per-package registries).
- **Checked** by the binary round trips (§7), the corpus cases
  `codec_round_trips` (the codec protos under the default `codec=both`),
  `codec_binary`, `services_codec_both` and `codec_json` (a service under
  the default, and its two kinds of method under `codec=json`) and `any_field`,
  and the protobuf conformance suite (§7).

#### Lenient registries

`Proto.Registry.lenient : Registry -> Registry` marks a registry so that
a proto3 JSON read of an `Any` whose type it has no entry for holds the
`Any` as its JSON alone instead of failing; every registry is strict
until made lenient, `union` and `unionAll` are lenient when any side is,
and `register` keeps the mark. It is the opt-in a program reaches for
when it passes `Any`s along, or reads a few by type, without
registering every type it may meet; what it removes is the read's
failure, the one that is `UnregisteredType` on a write and in an
error's details (decisions.md: Lenient registries hold JSON-only
payloads).

An `Any` is in one of two states, and the registry it was read through
decides which:

| read | strict | lenient |
|---|---|---|
| protobuf binary | binary | binary |
| proto3 JSON of a registered type, every `Any` inside it of a registered type | binary | binary |
| proto3 JSON of a registered type holding an `Any` of a type the registry lacks | fails | JSON alone |
| proto3 JSON of a type the registry lacks | fails | JSON alone |
| proto3 JSON that is not its type's message | fails | fails |
| `pack` (no registry) | binary; JSON alone if the message holds an `Any` held as JSON alone | the same |

What each state does, whatever registry it is written through:

| state | written as proto3 JSON | written as protobuf binary | `unpack` | `Proto.Any.bytes` |
|---|---|---|---|---|
| binary | converted through the registry; `UnregisteredType` for a type it lacks | the binary | from the binary | `Just` |
| JSON alone | the JSON, as read, once the registry's entry for its type reads it as that message; with no entry, unread by a lenient registry and `UnregisteredType` from a strict one | the type URL alone: the message is lost | the message's JSON decoder, an `Any` inside it read leniently | `Nothing` |

The binary write of a JSON-alone `Any` is lossy, which is the accepted
cost: over JSON nothing is lost, and over binary a program tests
`Proto.Any.bytes` first, or registers the type. A lenient read keeps
the loss out of the binary state: an `Any` of a registered type is read
strictly first, and only when that fails for an `Any` inside it is it
read leniently, as JSON alone (so a known type holding an unknown `Any`
never gets binary that drops it). That lenient read only checks the
message, its binary dropped, so the `Any`s inside it are read
leniently at once rather than strictly first (a strict read that
succeeds implies a lenient one that does): every `Any` is read at most
twice, once strictly and once leniently, where reading each one inside
strictly first made a chain of them quadratic in its depth. `pack`
writes the message's JSON through a table that refuses a JSON-alone
`Any` first, and holds the packed `Any` as JSON alone when only that
refusal failed. A message
that cannot hold an `Any`, built by `Proto.Message.init` (§3.9), is
packed straight to binary, its JSON not written. A message
holding both an `Any` read from binary and one held as JSON alone packs
as binary, losing the latter (without a registry neither can be written
in the other's form). Under a lenient client registry a
`google.rpc.Status` body's detail of a type it lacks is `Ok` with a
JSON-alone `Any`, and the trace names no problem for it. A program that
reads every `Any` through `Proto.Registry.lenient Proto.Registry.empty`
reaches no registry entry and none of their binary codecs.

*2026-11-13:* a JSON-alone `Any` written as JSON answers to the
registry it is written through, as one holding binary does. A strict
registry with no entry for its type refuses it, as `UnregisteredType`;
one with an entry reads the JSON through the entry first, so a JSON
that is not its message fails as `BadJson`, and an `Any` inside it of a
type a strict registry lacks as that `UnregisteredType`. The JSON is
then written as held, not converted back from the read, which costs
the entry's JSON read and a binary write it throws away rather than
also a binary read and a JSON write, and gives JSON the type's codec
has just accepted. A lenient registry with no entry writes it unread.
Before, every registry wrote it unread, so a JSON-alone `Any` read
from an unchecked source went out through a strict one unchecked.
`Proto.Json.Encode.any`, and so every generated encoder, writes an `Any`
through `toJson`, so a request does the same. `Proto.Any.tryUnpack`
takes no registry: it reads the JSON with the typed value's own
decoder, which is the same check.

The JSON-alone state is the one exception to an `Any` having one shape
(decisions.md: An Any has one shape, so `==` is exact). `==` compares
two JSON-alone `Any`s by Elm's structural equality on their JSON, which
is not protobuf's (the same message written with and without its
defaults differs), and never finds one equal to an `Any` holding
binary. A strict registry never makes one.

## 4. Calls

Each service is an Elm module of its own, `Notes.V1.NotesService`
beside the package's `Notes.V1`, holding a calls section with one
function per method from its request to an `Rpc.Call` (§5.2), a routes
section with one function per HTTP binding of each method, and then a
descriptors section with each method's `Proto.Method.Descriptor`: what
a program uses comes first and its description after, as a message's
descriptor sits in a module apart from its type (§3.1). The `services`
conformance case pins the output:

```elm
-- CALLS


{-| `rpc GetNote(GetNoteRequest) returns (Note)`.
Connect: `POST /notes.v1.NotesService/GetNote`.
Transcode:

  - binding 0: `GET /v1/{name=notes/*}`;
  - binding 1: `GET /v1/{name=users/*/notes/*}`.

Codecs: JSON. Described by [`descriptorGetNote`](#descriptorGetNote).
-}
getNote : Notes.V1.GetNoteRequest -> Rpc.Call Rpc.Json Notes.V1.GetNoteRequest Notes.V1.Note
getNote =
    Rpc.call
        (Proto.Method.initJson "notes.v1.NotesService"
            "GetNote"
            Notes.V1.encodeGetNoteRequest
            (\_ -> Notes.V1.decodeNote)
            |> Proto.Method.withIdempotency Proto.Method.IdempotencyNoSideEffects
            |> Proto.Method.withRoutes [ routeGetNote0, routeGetNote1 ]
        )



-- ROUTES


{-| The route of [`getNote`](#getNote) over binding 0: `GET /v1/{name=notes/*}`.
-}
routeGetNote0 : Notes.V1.GetNoteRequest -> Proto.Route.Route
routeGetNote0 request_ =
    let
        name_ =
            request_.name
    in
    { method = "GET"
    , path = "v1/" ++ Proto.Route.segments name_
    , query = []
    , body = Nothing
    , invalid = Proto.Route.checkSegments "name" [ "notes", "*" ] name_
    }


routeGetNote1 : …   -- the additional binding



-- DESCRIPTORS


{-| `rpc GetNote(GetNoteRequest) returns (Note)`
-}
descriptorGetNote : Proto.Method.Descriptor
descriptorGetNote =
    Proto.Method.descriptor "notes.v1.NotesService"
        "GetNote"
        Proto.Method.IdempotencyNoSideEffects
        "notes.v1.GetNoteRequest"
        "notes.v1.Note"
        [ Proto.Http.binding
            { method = "GET"
            , path =
                [ Proto.Http.literal "v1"
                , Proto.Http.variable
                    { fieldPath = [ Notes.V1.GetNoteRequest.name ]
                    , template = [ Proto.Http.literal "notes", Proto.Http.wildcard ]
                    }
                ]
            , customVerb = Nothing
            , body = Proto.Http.noBody
            , responseBody = Nothing
            , query = []
            }
        , Proto.Http.binding { … }   -- the additional binding
        ]
```

Both builders put one argument per line however short their
arguments, so a method without bindings (`[]`) reads like one with
them; the emitter asks the printer for that layout, which elm-format
keeps. The modifiers follow one per line, each only when it says
something: `withIdempotency` when the proto declares a level other
than `IDEMPOTENCY_UNKNOWN`, `withRoutes` (`withJsonRoutes` when its
bodies hold an `Any`) when the method has a rule (never under
`codec=binary`), and after it `withResponseBody n "field"` for each
binding whose rule names a `response_body`:

```elm
    |> Proto.Method.withRoutes [ routeListNotes0 ]
    |> Proto.Method.withResponseBody 0 "notes"
```

- **A method's documentation shows its routes.** A call's doc comment gives the method's comment
  (§3.1), then its declaration line, its Connect path on a line of its
  own and its HTTP bindings as its `google.api.http` rule writes them,
  each with its `body` and `response_body` where set: one binding on
  the Transcode line, several as a list numbered as
  `Rpc.Call.viaBinding` counts them, binding 0 the rule's own; then, as
  a paragraph of its own, the codecs it was generated with (`Codecs:
  JSON.`, `protobuf binary.` or `JSON and protobuf binary.`), which a
  compiler error about a client of the other codec points back at, and
  a line linking its descriptor;
  `Transcode: no HTTP rule, follows the Connect path.` for a method
  without a rule, and `Deprecated.` first for a deprecated method. The
  request and response types in the declaration line are named as the
  service's package would write them, relative to it inside it and by
  full name outside (`returns (google.protobuf.Empty)`); the call's
  annotation already names their Elm types. Why: the call is the
  value a program uses, and the descriptor shows the routes it may take
  only as `Proto.Http` data. The descriptor carries the
  comment and the declaration line; each route function names its call
  and its binding as the call's documentation writes it.
  A service has no declaration of its own, so its module's
  documentation carries its comment and `` `service
  notes.v1.NotesService` ``.
- The service module imports `Rpc`, `Proto.Method` (for the method
  and its descriptor), `Proto.Route` (for the route functions),
  `Proto.Http` (for the bindings), the descriptor
  modules of the messages its bindings' fields belong to
  (`Notes.V1.GetNoteRequest`, §3.1), the package module and the modules of any other package
  its request and response types come from (`Proto.Json.Encode`,
  `Proto.Json.Decode`, `Proto.Any`,
  `Json.Encode` or `Json.Decode` for a well-known type's codecs), and
  refers to every one of them qualified. Each method is written
  point-free, `getNote = Rpc.call (…)`, binding no local name. So a
  method's name can clash with nothing but another method's call, route
  function or descriptor in its service, whatever it is: `value`,
  `identity` or `encodeNote` are all fine method names (the namespace
  rule is in the IR bullets below). A route function binds `request_`,
  a local per path value named for its field's JSON path
  (`name_`, `noteName_`), and `member_` and `message_` reading a oneof
  member, names no method's value can take, since a value name ends in
  `_` only as a reserved word's escape; a path value's local that would
  meet another gains a number.
- `Rpc.call` takes the method's `Proto.Method.Method codec req res`
  (§3.9), built under `codec=json` by `Proto.Method.initJson` from the
  fully-qualified service name and the method's name as declared,
  together its Connect path,
  then its request type's encoder, run with the client's registry, and
  its response type's decoder, taking that registry (§5.1): the
  generated `Notes.V1.encodeGetNoteRequest`, and `Notes.V1.decodeNoteWith`
  for a type that reaches an `Any`, else the plain decoder under the
  ignoring wrapper (`\_ -> Notes.V1.decodeNote`; for a well-known type
  the runtime's codecs a field of that type uses, `Proto.Json.Encode.value`
  for `Value`, `Proto.Json.Encode.succeed << Proto.Json.Encode.empty` and
  `Proto.Json.Decode.empty` for `Empty`, `Proto.Json.Encode.succeed <<
  Proto.Json.Encode.int64AsInt` for `Int64Value` under `int64=int`, `Basics.identity` qualified for
  `Value` so that a method called `identity` cannot capture it); then
  `withIdempotency` with its level and
  `withRoutes` with its route functions (below).
  Under `codec=both`, the default, it is built by `Proto.Method.init`
  from the names, those two codecs and the request type's `encode…Binary` and the response type's
  `decode…Binary`; under `codec=binary` by `Proto.Method.initBinary` from the
  binary two alone (§3.10), with no routes. A method holds no registry:
  the client's is the one table (§5.1). A method whose route bodies hold
  an `Any`, which has no total encoder, takes route functions of the
  request and its proto3 JSON (`withJsonRoutes`, below). A method holds both codec
  halves always: the one it was not built with is a filler, a leaf
  constructor no protocol of the method's codec calls (§5.1), so only a
  program whose methods have binary codecs carries their code. The
  builder fixes the method's codec, the first type parameter of
  `Proto.Method.Method` and of its calls: `Rpc.Call Rpc.Json` under
  `json`, `Rpc.Call Rpc.Binary` under `binary`, free in it under `both`,
  so that a client of either codec sends it. The codec is the method's
  service's: `codec` is a property of a service (§6), each service's
  module follows its own, and one package may hold a service typed at
  JSON beside one typed at binary. What a package module holds only for
  routes follows the services that have them: a request message has a
  query encoder when a service whose codec carries JSON has a route
  putting its fields in the query, and only such a service's methods
  claim their route functions' names (`naming::value_collision`).
  No `Proto.Method.Method` value is generated; `Rpc.Call.method` reads
  the method back from any call of it, and `Rpc.Call.serviceName`,
  `methodName`, `procedure` (`/notes.v1.NotesService/GetNote`, the path
  the Connect URL is built from) and `idempotency` its identity. A
  method carries only what its calls need, the codecs of its codec and
  not its types' typed values (§3.9), which hold both codecs and would
  bring the other into every program that calls it (decisions.md:
  Methods carry codecs only).
- **The descriptor is cold.** `descriptorGetNote : Proto.Method.Descriptor`,
  built by `Proto.Method.descriptor` from the service's full name, the
  method's name, its idempotency, the full names of its types and its
  bindings as data, is a value of its own that the call does not refer
  to, so a program keeps it only if it names it (decisions.md: Routes
  are generated functions, which measured what holding it cost). Its
  name is `descriptor` followed by the method's Elm name with its first
  letter uppercased, so a `rename` renames both.
- `idempotency` is the proto's `idempotency_level`, whole:
  `Proto.Method.IdempotencyUnknown` when unset,
  `IdempotencyNoSideEffects` or `IdempotencyIdempotent`. Connect sends
  only an `IdempotencyNoSideEffects` method as a GET; a retry policy
  (idempotent-only by default) retries either level, since an
  `IDEMPOTENT` method (a typical `Delete` or `Put`) is safe to repeat
  but not to cache. Transcoding takes its verb from the rule.
  `Rpc.Call.idempotency` reads it from a call. The generated call sets
  it with `withIdempotency` only when the proto declares a level;
  each builder starts from `IdempotencyUnknown`.
- **Routes are generated functions.** Each binding of the method's
  `google.api.http` rule (§4 routes, below), the rule's own first and
  then its `additional_bindings` in order, becomes a function of the
  typed request, `routeGetNote0 : GetNoteRequest -> Proto.Route.Route`,
  and the call holds them (`withRoutes`). A route is the verb, the path
  percent-encoded without a leading slash, the query pairs, the body as
  JSON, and `invalid`, the first path value its variable's template
  cannot match: the route is built whatever the request holds, and
  sending, and `Rpc.toRequest` with it, refuses an invalid one (a
  `BadCall`, §5.1). The response field a binding's answer is read
  from is not in its route: it is fixed per binding, so the method holds
  it as data (`withResponseBody n "field"`, `n` counting bindings as
  `withRoutes` lists them), and reading an answer builds no route
  (decisions.md: A binding's response field is the method's). A send
  over JSON writes the request's JSON before it builds a route and
  refuses a request with none (§3.4), so a route prints its path and
  query values unchecked, in their JSON text forms: what a request
  cannot carry as JSON is refused once, by that write, whatever the
  binding. A method with a binding whose body holds a value the write
  can refuse (an `Any`, a well-known value with no JSON form, `Value`
  included, or a message holding one) takes route functions of the
  request and that JSON (`withJsonRoutes`): such a body has no other
  writer. A `Value` body field is read with `Proto.Route.jsonValueField`,
  which keeps a `NullValue`'s `null`. The
  path reads each variable's field (through `Maybe.map` for a
  message on the way, a `case` for a oneof member, the field's default
  when unset) and checks it with `Proto.Route.checkSegment` or
  `checkSegments`; a value's text is its proto3 JSON text (a string as
  it is, `String.fromInt`, `Proto.Route.boolText`, an enum or float by
  its encoder through `Proto.Route.viaJson`, a timestamp by
  `Proto.Timestamp.toString`, a duration by `Proto.Duration.toString`
  and a field mask by `Proto.FieldMask.toString`, which have no text for
  one that is not valid, or a mask with no JSON form: the route then has
  what it has for an unset one (an empty path
  value, no query parameter; a repeated query parameter leaves that
  element out, by `List.filterMap`; the `routes_well_known_path` case
  pins both), and a request over JSON holding one is refused before its
  route is built (§3.5), `bytes` held
  as `Bytes` by `Proto.Route.bytesText`, base64 in the URL-safe alphabet,
  padded, the one alphabet every transcoder reads in a path; §5.3). A path
  through a message on a recursion cycle reads through its wrapper. The
  body is the request's encoder less the path's fields
  (`Proto.Route.without`) for `*`, the field's encoder (`{}` when unset)
  for one field: a cyclic field's by its wrapper's encoder, a `Value`
  field's the value itself (`null` set to null).
  The query
  is the request message's query encoder in its package's module,
  `queryOfListNotesRequest : ListNotesRequest -> List ( String, String
  )`, one per message a binding of a service generated in the same run
  queries (so a service generated apart from the packages of its
  requests can name a `queryOf` that module lacks, which the compiler
  reports), writing every field any
  generated binding puts in its query, in declaration order, depth first,
  each by its `Proto.Query` helper (`string`, `bytes`, `int`, `int64`,
  `bool`, `float`, `enum`, `optional`, `repeated`, `unlessZero`), which leaves
  a field without presence out at its default, one with presence when
  unset; a binding takes it less the fields its path and body hold
  (`Proto.Query.except`). A call picks an additional binding with
  `Rpc.Call.viaBinding n`, `Nothing` for a number the method has no
  route of, so additional bindings need no names of their own. Why:
  reading the typed request skips encoding the whole message to JSON
  and looking each field up again, which halves a transcoded request's
  time, and drops the interpreter and the binding data from the bundle
  (decisions.md: Routes are generated functions). The price: a route
  fix reaches an application when it regenerates, not when it upgrades
  the runtime.
- **A body holding an `Any` is read from the JSON.** Every binding the
  route resolver accepts is typed (`routes_typed_shapes` case holds the
  shapes once left to an interpreter). A body that reaches a
  `google.protobuf.Any` can be written only by the client's registry, and
  one holding a value a write can refuse only by its checked encoder, so
  every route of such a method is a function of the request and its
  proto3 JSON, `routeCreateNote0 : CreateNoteRequest -> Json.Encode.Value
  -> Proto.Route.Route`, held by `withJsonRoutes`: the path and query
  from the typed request, the body from the JSON (`Proto.Route.jsonField`
  for one field, `Proto.Route.jsonValueField` for a `Value` field, which
  keeps its `null`, `without` for `*`), which a send encodes once, with
  the client's registry, before any route is built, and checks for an
  `Any` it cannot write or a value it refuses (`unencodable`, §5.1). Every
  binding of such a method takes the JSON; a `Value` body field counts
  as one a write can refuse. A path or query prints its values from the
  typed request, by each type's own printer (a mask with
  `Proto.FieldMask.toString`): the send's check of the whole request's
  JSON, made on every call over JSON, has refused a value with no JSON
  form before the route is built.
  A binding the
  resolver accepts that the emitter cannot type is a bug, reported as
  `internal::untyped_route`. A method written by hand gives route
  functions of its own to `withRoutes` or `withJsonRoutes`. The
  runtime's interpreter of bindings as data
  (`Proto.Internal.Binding.withBindings`) is not exposed: the tests hold
  every generated route to it as an independent oracle.
- **The implicit route.** A method without a rule has no routes and
  `bindings = []` in its descriptor, and nothing else is generated for
  it: over the transcode protocol

  the runtime sends it as `POST /<package>.<Service>/<Method>` with the
  request as its JSON body (§5.3), which grpc-gateway
  (`generate_unbound_methods`), Envoy's transcoder (`auto_mapping`) and
  any Connect handler serve. That request is exactly the one Connect
  POSTs, so behind Vanguard, which from v0.5 serves rules alone, the
  Connect handler mounted beside it answers the route (§7).
- **`unbound_methods`** (§6) is `implicit` by default, the behaviour
  above. With `error`, each method without a rule is
  `services::unbound_method`, pointing at the method, for a server that
  serves rules alone. It takes targets naming a method, a service or a
  package (§6), and each method gets what its own setting says: the IR
  carries it (`Method::unbound_methods`), and the check runs after the
  IR is built, over the methods whose setting is `error`. Lenient is the
  default because grpc-gateway and
  Envoy's transcoder serve the implicit route when asked, a server with
  a Connect handler serves it always (Vanguard's beside it included),
  and an API whose
  every method has a rule loses nothing either way; strict is one
  option away for the rest.
- `Rpc.Call codec req res` keeps the request type, not just the response
  type. A call is a value an application can hold, log
  (`Rpc.Call.toJson`), read back (`Rpc.Call.requestMessage`) and send
  again, so a retry or token-refresh wrapper closes over it, and a
  queue can store it; `req` keeps those uses typed.

In the IR (`ir::Service`, `ir::Method`):

- Every service of a generated package, and each of its methods: the
  proto name, the Elm value name, the request and response types, the
  idempotency, and the `google.api.http` rule as written (verb, path
  template, `body`, `response_body`, additional bindings).
- Each service is an Elm module of its own, inside its package's:
  `Notes.V1.NotesService` for the service `NotesService` of `notes.v1`
  (`ir::Service::module`, from `naming::service_module`). The service
  name is converted to PascalCase as a package segment is (`notes`
  → `Notes`), so a conventionally named service keeps its name, and a
  name whose PascalCase form does not start with a letter is
  `naming::invalid_service`. The package module holds the types and
  codecs only, so a method's value shares no namespace with another
  service's methods or with the codecs and defaults (below).
- A method's value is its name converted as a field's is (`GetNote` →
  `getNote`, `HTTPGet` → `httpGet`), a reserved word escaped (`Type` →
  `type_`), and its descriptor's is
  `descriptor` followed by that with its first letter uppercased
  (`descriptorGetNote`), and its route functions' `route`, the same,
  and the binding's number (`routeGetNote0`). They share a namespace
  only with the other methods' values in its service: two methods that
  coincide (`GetNote` and `Get_Note`), or a method named for another's
  descriptor (`DescriptorGetNote` beside `GetNote`) or route function
  (`RouteGetNote0`, `services_route_collision` case), are
  `naming::value_collision`, never a rename. A query encoder is a
  prefix and a type name in the package's module (`queryOf`, §3.7). A method `DefaultSettings` beside a message
  `Settings`, or a `Get` in two services, is fine.
- Module names are unique across the build: a service module that is
  also a package's module (`NotesService` in `notes.v1` beside the
  package `notes.v1.notes_service`), two services whose module names
  coincide (`Archive` and `archive`), or two packages whose do
  (`notes.v1` and `notes.V1`) are `naming::module_collision`, each
  site labelled. So is a service named like a type of its package,
  whose descriptor module has the service module's name (§3.1): proto
  forbids the same name, but not two that convert to one
  (`notes_service` and `NotesService`).
- A method of `google.protobuf.Empty` or another supported well-known
  type takes or gives that type's Elm form (`()` for `Empty`), through
  the runtime's codecs for it (`services_types` case). Any other
  type outside the generate set is `generate::not_generated`, worded for
  the method ("The request of `notes.v1.Notes.Get` refers to ...").
- A streaming method is `services::streaming`, pointing at its
  `stream` keyword, rather than being skipped; where `streaming_methods`
  is `skip` for it (§6) it is skipped instead, with the same code as a
  warning (§3.8).
- `google/api/http.proto`, `google/api/annotations.proto` and
  `google/api/field_behavior.proto` (§3.9) are embedded in
  `elm-connect-gen` (`googleapis` module; Apache-2.0,
  `THIRD_PARTY.md`). The CLI resolves imports from its include paths
  first, then protox's `google/protobuf` files, then these, so a proto
  importing `google/api/annotations.proto` compiles without a googleapis
  checkout. The protoc plugin needs no copy: protoc sends every import.
  It builds its descriptor pool from the request's encoded files rather
  than from `prost_types`, which drops extension options such as
  `google.api.http`.

Routes (`elm-connect-gen::route`): each binding of
a rule (the rule's own, then each additional binding) is parsed and
checked against the request and response messages at generation time,
and becomes a `route::Route`: the verb, the path as literals and
variables, the custom verb, the body, the response body and the query
parameters, every field by its proto path and its JSON path. The
emitter writes it as a route function (above), and as data in the
descriptor; the runtime never parses a template.

- The template grammar is `google/api/http.proto`'s. A literal may not
  hold `{`, `}`, `*`, `=` or `:`, nor be empty; a variable may not nest
  another; `**` is the last segment only; the custom verb is the text
  after the last `:` that follows the last `/` outside braces.
- The runtime writes literals and the custom verb into the URL as they
  are, so each must be URL path text that stays where it is
  (`route::template` otherwise, `routes_unsafe` case): RFC 3986 `pchar`s
  alone (letters, digits, `-._~!$&'()+,;@`, and `%` only as an escape of
  two hex digits), so no `?`, `#`, space, control or non-ASCII
  character; and a literal is not a dot segment (`.`, `..`, or either
  with `%2e` for a dot), which a URL resolves against the segment before
  it and so could leave the base URL's path.
- A `custom` rule's kind is the request's method: an RFC 9110 token, and
  not `CONNECT`, `TRACE` or `TRACK`, which browsers refuse to send
  (`route::rule` otherwise).
- A bare `*` or `**` outside a variable is refused (`route::template`):
  a server can match it, but a client has no field to fill it from.
- A path variable names a non-repeated scalar or enum field, possibly
  through singular fields of generated messages (`{sub.subfield}`); not
  through a well-known type, whose fields have no JSON form of their own.
  A field bound twice is refused. Each violation is `route::path_field`.
- The variable's field may also be a well-known type whose JSON is one
  string or scalar: `Timestamp`, `Duration`, `FieldMask` and the nine
  wrappers, the set a query parameter holds, from one predicate in
  `route.rs` so the two cannot drift. Its text is that JSON value
  (`/v1/at/2026-10-20T12%3A34%3A56Z`), as grpc-gateway reads it. `Empty`,
  `Any`, `Struct`, `Value` and `ListValue` stay refused, as does a
  repeated one (`routes_well_known_path` case).
- The client checks a value against its variable's template
  (`notes/42` against `notes/*`) before sending: one that cannot match
  is refused unsent as a `BadCall` naming the field and the template
  (§5.1), since no server could route it to the method.
- `body` is empty, `*`, or a top-level singular message field
  (`route::body_field` otherwise). A path variable inside the body field
  (`patch: "/v1/{book.name=books/*}" body: "book"`, AIP-134's update
  shape) is allowed: the field is in both, the body is sent whole, and
  the server takes the path's value. That is the one way a field can be
  in both, so "a field in both path and body" is not a diagnostic.
- A `get` rule, or a `custom` one of kind `GET` or `HEAD` in any case,
  has no `body` (`route::get_body` otherwise, `routes_invalid` case):
  `google/api/http.proto` maps a body for the methods that allow one,
  and XHR and fetch drop a GET's or a HEAD's body unsent, so its fields
  would silently never reach the server. A `delete` may have one:
  http.proto does not forbid it, a browser sends it, and AIP-135's
  advice against it is a design rule, not the mapping's.
- `response_body` is any top-level field of the response
  (`route::response_body` otherwise).
- A request of a well-known type other than `Empty` has no fields of
  its own to put in a query (its JSON is not an object of its fields),
  so a rule for one has `body: "*"` (`route::query_field` otherwise).
  `Empty` sends nothing either way.
- Additional bindings follow the same rules and may not nest
  (`route::rule`, as is a rule with no pattern).

## 5. Runtime

**The runtime is a package.** Generated code is built against it
rather than carrying the JSON pipeline helpers and the well-known-type
codecs inlined into every generated module: a shared type (`Duration`)
must be one type across every generated module and the application,
which inlining cannot give; the RFC 3339 codecs for timestamps
and the `Int64` helpers are one copy rather than one per module; and
the protocols belong in it too.

### 5.1 Protocol and client

```elm
-- Rpc.Protocol: opaque, indexed by codec (Proto.Codec's tags, Rpc.Json and Rpc.Binary)
connect : Protocol Json                   -- Connect, proto3 JSON, every call POSTed
connectBinary : Protocol Binary           -- Connect, protobuf binary (application/proto)
transcode : Protocol Json                 -- google.api.http REST; the implicit route without a rule
grpcWeb : Protocol Binary                 -- gRPC-Web, unary, protobuf binary (application/grpc-web+proto)
withConnectGet : Protocol codec -> Protocol codec      -- Connect: NO_SIDE_EFFECTS as GET; others unchanged
withMaxGetUrl, withReadMaxBytes, withWriteMaxBytes : Int -> Protocol codec -> Protocol codec   -- a limit below 1 is none
withForeignErrors : Protocol codec -> Protocol codec   -- read a failure's status in every form, not only the protocol's own
name : Protocol codec -> String           -- "connect" | "transcode" | "grpc-web"
codec : Protocol codec -> String          -- "json" | "proto"
toJson : Protocol codec -> Json.Encode.Value

-- Rpc.Client: opaque
client : Protocol codec -> String -> Client codec       -- also Rpc.client; a trailing "/" is dropped
withHeaders : List ( String, String ) -> Client codec -> Client codec
withTimeout : Float -> Client codec -> Client codec     -- ms, > 0; Connect sends Connect-Timeout-Ms, gRPC-Web grpc-timeout
withCredentials : Client codec -> Client codec          -- Http.riskyRequest
withRetry : Rpc.Retry.Retry -> Client codec -> Client codec
withRegistry : Proto.Registry.Registry -> Client codec -> Client codec   -- Proto.Registry.empty until set
protocol, baseUrl, headers, timeout, credentials, retry, registry -- readers
toJson : Client codec -> Json.Encode.Value

-- Rpc.Retry: opaque
on : List Rpc.Code.Code -> Retry          -- 3 attempts, 200 ms doubling, 30 s cap, jitter, idempotent only
withAttempts : Int -> Retry -> Retry
withBackoff, withMaxBackoff : Float -> Retry -> Retry
withDeadline : Float -> Retry -> Retry    -- all attempts and waits; none by default
withoutJitter, allowNonIdempotent : Retry -> Retry
next : Retry -> { tried : Int, error : Rpc.Error.Error, idempotency : Proto.Method.Idempotency, now : Time.Posix, elapsed : Float } -> Maybe Float
```

A client says where and how a call is sent: a protocol, the server's
base URL, the headers, timeout, credentials and retry policy every
call takes, and the registry its calls convert an `Any` through. A protocol says how: Connect over proto3 JSON or protobuf
binary, HTTP transcoding, or gRPC-Web over protobuf binary, with its
options. Both carry a codec in
their type, `Rpc.Json` or `Rpc.Binary` (`Rpc` re-exports the tags, so
annotations and compiler errors read `Rpc.Json`), and a client sends
only calls of its codec: a `Client Json` takes the calls of code
generated with `codec=json` or `codec=both`, a `Client Binary` those of
`codec=binary` or `codec=both`. A pairing with no codecs in common is a
type error where the call is sent, not a failure at run time
(decisions.md: Protocol and client, indexed by codec).

**A protocol holds its code.** `Protocol codec` is one value with a data
half (its name, its codec, whether it reads routes, and its options:
`get`, `maxGetUrl`, `readMaxBytes`, `writeMaxBytes`) and, after it, a
function half, by the kind of body its messages travel in, as
`Rpc.Body` names them: `Text` (proto3 JSON) or `Bytes` (protobuf
binary), each a record of top-level
functions that build a request and read an answer (`build`, `message`,
the limit checks `tooLarge` and `overRead`, `timeoutHeader`, and for
bytes `base64` and `width`). A constructor chooses them, so a program
carries only the code of the protocols it names: a Connect program no
route code and no gRPC-Web framing, a JSON program no protobuf binary
and none of elm/bytes' kernel. Each function takes the options as an argument rather than
closing over them, so two protocols built alike hold the same functions
and equal data.

**Modifiers install behaviour.** `withConnectGet` installs the GET
builder, `withReadMaxBytes` and `withWriteMaxBytes` the limit checks
and the wording of their errors, and `Rpc.Retry.on` puts the policy's
math (`wait`, `budget`, the clock and the bounding of an attempt by the
deadline) on the policy (`Retry Policy Math`); a protocol or a policy
that names none of them carries none of their code, which `just
pay-for-use-check` holds the limits and the retry clock to. Two rules
keep this safe
(decisions.md: Modifiers install behaviour):

- every modifier that installs a function also writes the data, and the
  data comes first by position: a protocol is its data, then its
  functions (`Protocol data functions`); a policy its knobs, then its math
  (`Retry Policy Math`); a client its settings, then its protocol, its
  policy, and its registry last (`Client data protocol retry registry`).
  elm/core's `==` compares a constructor's arguments in order and stops
  at the first that differ, so `==` on two clients or protocols answers
  at the data before it could reach a function, on which it throws;
  built alike, they hold the same top-level functions, which `==`
  compares by reference first. A record's field order is not used: the
  compiler chooses it (0.19.0 to 0.19.2 alphabetically, 0.19.3 by length
  first). The order of a constructor's arguments is part of the
  language; how `==` walks them is elm/core's code, far steadier than a
  field order but not guaranteed, so the tests CI runs under the
  supported compilers are the backstop. Clients built alike are `==`
  when their registry is a top-level value, and two differing in
  anything but the registry compare unequal without throwing; a registry
  built where the client is holds fresh functions per `register`, and
  `==` on two clients otherwise alike throws on reaching it
  (decisions.md: Modifiers install behaviour, 2026-11-13 and
  2026-11-19);
- every binary function a modifier installs (the GET builder, the
  limit checks) reaches elm/bytes only through the `Bytes` functions:
  it runs an encoder with their `encode` and measures with their
  `encodedWidth` and `width`, never naming elm/bytes itself. A modifier
  names both kinds' functions, so a JSON program naming `withConnectGet` or a limit
  carries the binary one, but only a binary constructor names those
  three, so it still reaches no elm/bytes. `just json-only-check`
  compiles a JSON-only client naming every modifier and fails if its
  output holds any of elm/bytes' kernel.

`withConnectGet` and `withMaxGetUrl` are no-ops off Connect, as
documented: transcoding takes its verb from the rule, and gRPC-Web
POSTs every call. A client holds
functions, so it belongs in code (a top-level value, one built in
`init`, or one a wrapper builds per call from the application's state),
never in a message; `Rpc.Client.toJson` and `Rpc.Protocol.toJson` give
it as data, for logs and tests.

**Nothing else is a hook.** There are no interceptors, no token provider
and no logger on a client yet. Every use of an interceptor maps onto
something else:

- onto settings: headers, timeout, credentials and retry are the
  client's;
- onto update-time handling: logging reads the `Trace` (§5.2) a
  traced send returns, and refreshing a token is the application
  shell's job, single-flight, before it builds the client;
- onto the pure halves: arbitrary rewriting of a request is
  `Rpc.toRequest`, then any change, then `Rpc.taskFromRequest`; a call
  `Rpc.toRequest` refuses has no request to rewrite.

[calling.md](calling.md) shows the wrapper pattern this asks of an
application: one function, `rpc shared call = Rpc.task (client shared)
call`, through which every call goes, and a generic retry or refresh
wrapper that closes over the call value, which is data and can be sent
again. The client is where hooks would attach if a need for them
appears, each a field of the opaque record and a minor (roadmap).

- `Client` and `Protocol` are opaque, so a new knob is a new modifier, a
  minor: a protocol-level knob (compression, `Grpc-Timeout` for
  transcoding, a proxy's quirks, stream framing) on `Protocol`, and a
  protocol a new value of it; a retry knob on `Retry`; a per-call one on
  `Call`; a per-client one on `Client`; and JSON codec options are the
  generator's, decided when code is generated.
- Headers are name–value pairs rather than `Http.Header`, which is
  opaque, so a built request can be inspected and compared.
- GET is off by default (`connect`), as in connect-es: a GET is only
  worth it where a cache sits in front of the server, and the
  application knows that, not the generator.
  `withConnectGet` sends an `IdempotencyNoSideEffects` method's call as
  a GET, which
  puts the request in URLs, and so in history and logs;
  `withMaxGetUrl n` POSTs a call whose GET URL would be longer than `n`
  characters, for servers and proxies that cap URL length. `name` gives
  the protocol for traces and logs.
- `withReadMaxBytes n` refuses a successful answer whose body is longer
  than `n` bytes of UTF-8 (of protobuf binary over `connectBinary`; over
  `grpcWeb`, its response message, not the frame around it),
  before decoding it, on every protocol:
  connect-go's `WithReadMaxBytes` (4 MiB by default, 0 for none) and
  connect-node's `readMaxBytes` (none by default); connect-web, the
  browser transport, has no such knob. No limit by default here, as in
  connect-node: the browser has downloaded the body before the limit
  applies, so a default would surprise without saving bandwidth. It is
  a protocol-level knob, so it is on `Protocol`. The call fails with
  a `BadResponse`, code `ResourceExhausted`, that keeps the answer's
  status and headers without the body (§5.4). The size is the body as
  the browser decoded it, counted back into UTF-8 by a kernel loop
  (`String.foldl`) rather than a recursion, so a long body cannot
  exhaust the stack; `String.length` would count UTF-16 units. The
  browser has received the body by then, so the limit bounds what is
  decoded and held, not what is downloaded. An error answer is read
  whatever its size, for its status. A limit below 1 is no limit, as
  connect-go's 0 is: the modifier then installs nothing, and removes a
  limit set earlier, so the protocol is `==` to one never given a limit
  and a program that sets no real limit carries no check at run time.
- `withWriteMaxBytes n` is its twin for the request: connect-go's
  `WithSendMaxBytes` and connect-node's `writeMaxBytes`, no limit by
  default. A call whose request message, as the JSON a POST sends (for
  a GET, the same JSON before it is percent-encoded into the query; over
  transcoding, the whole message whichever fields the binding puts in
  the path, query or body), is longer than `n` bytes of UTF-8 is not
  sent: every way of sending fails it with
  a `BadCall`, code `ResourceExhausted`, checked beside the bad
  URL and the invalid header, and never retried, since nothing was sent
  and nothing would change. The size is the call's message, not a
  request rewritten for `taskFromRequest`. A limit below 1 is no
  limit, as for reading.

- A timeout is also the elm/http timeout, so the client gives up at the
  same moment it asked the server to. A timeout that is not a positive
  number (`0`, negative, NaN, infinite) is no timeout, as `Nothing` is,
  and a call's such timeout leaves the client's in force: elm/http
  hands the value to XHR, whose unsigned conversion makes a negative
  one weeks long and `0` or NaN none, while the header would claim
  1 ms or the maximum.
- A call's path is appended to `baseUrl`, so a `baseUrl` holding `?`
  or `#` would put it in the query or fragment. Such a call is not
  sent: every way of sending fails it as a `BadCall` whose message,
  `bad URL: the base URL holds a query or a fragment`, prints no URL
  (one can hold credentials, and over Connect's GET the request), and it
  is never retried. `Rpc.toRequest` gives the same error. A URL the browser refuses comes back from
  elm/http as `BadUrl_`, a `BadCall` too, `bad URL: the browser could
  not read it`. Nothing checks a
  client where it is built: the check is syntactic alone, and whether
  a base URL reaches the right server only a request shows (decisions,
  2026-11-13).
- A header a browser refuses is never handed to elm/http: a name that is
  not an RFC 9110 token, or a value that, once the spaces and tabs at
  either end are trimmed, holds NUL, CR or LF or a character above
  U+00FF, a lone surrogate among them (XHR's values are byte strings).
  XHR's `setRequestHeader` throws on such a header, and elm/http calls
  it outside any handler, inside the scheduler's step, so one bad value
  (a token with a newline, a display name in CJK) would stop every Elm
  process for good: no HTTP, no ports, no timers. Every way of sending (`send`,
  `sendTraced`, `task`, `taskTraced`, `taskFromRequest`) checks the
  client's and the call's headers first, and a call with one fails

  as a `BadCall` naming the header, nothing sent and never retried
  (the trace's `attempts` is `0`, as for a bad `baseUrl`). A header is
  never altered to fit: a changed credential would fail later and less
  clearly. `Rpc.toRequest` gives the same error.
- A transcoded call whose path value its variable's template cannot
  match is never handed to elm/http either: every way of sending checks
  the call's path values, and one that cannot match fails with
  a `BadCall` whose message names the field, by its JSON names joined
  with `.`, and the template, nothing sent and never retried. A value
  matches as `google.api.http` defines it: it is non-empty; a variable
  of one segment (`{name}`, `{name=*}`, or a literal alone, which only
  that literal matches) takes any value, its `/` escaped as `%2F`; any
  other is split at each `/`, every segment non-empty, a literal
  matching itself, `*` one segment and `**` any number. A value holding
  a surrogate without its pair (half of a character cut by
  `String.left`, say) matches none: it has no UTF-8 form, so no URL
  carries it as it is. Such a request
  can never reach the method: `GET /v1/` or `/v1/notes/a/b` for
  `{name=notes/*}` meets no route, or another method's, and the 404
  reads as `Unimplemented`. The value is never altered to fit, as a
  header is not, and `Rpc.toRequest` gives the same error.
  Connect, and the implicit route, have no path variables.
- A retry policy is `Rpc.Retry.on codes`: the codes are always the
  caller's, and the rest has defaults. It applies to any error whose
  code (§5.4) is one of `codes`, up to 3 attempts in all, and only to
  calls of an `IdempotencyNoSideEffects` or `IdempotencyIdempotent`
  method (§4) unless
  `allowNonIdempotent`, so a network failure retries when `Unavailable`
  is listed and a timeout when `DeadlineExceeded` is. Clients in the
  wild treat a network failure as the same event as a 503 and gate
  safety on idempotency; a timeout is the ambiguous case, since the
  request may have reached the server, and `DeadlineExceeded` belongs
  in `codes` only for calls safe to replay, which the idempotent-only
  default keeps to.
- The wait before the second attempt is bounded by the backoff, 200 ms
  by default, doubling before each one after, never above the cap, 30 s
  by default (`withMaxBackoff`), nor above 2^31 − 1 ms, past which
  `setTimeout` (under `Process.sleep`) runs at once. Each wait is
  drawn uniformly from zero to its bound, full jitter, so clients that
  failed together do not retry together. The draw needs no `Random`
  command: the loop reads `Time.now` when an attempt fails and hashes
  its milliseconds with the attempt number (a 32-bit integer hash), so
  clients a millisecond apart draw unrelated waits. `withoutJitter`
  waits each bound in full. Without the cap a long policy would
  overflow `setTimeout` into a tight loop, and without jitter clients
  would retry a recovering server in lockstep.
- A call's timeout applies to each attempt, as gRPC's per-try timeout
  does; `withDeadline ms` bounds all attempts and waits together, none
  by default, a value that is not a positive finite number meaning
  none, as for a timeout. The loop reads `Time.now` before the first
  attempt and counts from it: it begins no wait that would end at or
  past the deadline, ending with the last result instead, and gives
  each attempt as its timeout what is left of the deadline when it
  begins (at least 1 ms), or its own timeout if that is shorter, and
  over Connect sends that value as `Connect-Timeout-Ms`. Cutting the
  last attempt short is what makes it a deadline rather than only a
  stop between attempts. A traced send's request is the first
  attempt's.
- `Rpc.Retry.next policy { tried, error, idempotency, now, elapsed }` is
  the loop's decision as a pure function, the wait before the next
  attempt or `Nothing` to stop, so an application that runs its own
  loop (to show a wait, to cancel, to refresh between attempts) sends
  each attempt `withoutRetry` and takes the policy's schedule from it.
  It takes the failed call's whole `Rpc.Error.Error`, not its code, so
  a later setting that reads more of the answer (a `Retry-After`
  header, a `RetryInfo` detail) reaches `next` as it reaches the loop,
  without a new field in its argument. The loop and `next` call the
  same function in `Rpc.Internal.Retry`, so the two cannot drift: `Rpc.Retry.on` puts it
  on the policy, beside the budget a deadline leaves, the clock and
  the bounding of an attempt's timeout, and the loop reaches them only
  through a policy, so a program that never builds one carries the loop
  alone, without elm/time's kernel (decisions.md: Modifiers install
  behaviour).

### 5.2 Rpc

The runtime has two roots: `Proto.*` is the data, `Rpc.*` the calling.
`Rpc` is the one module that sends, beside a
module per type it takes or gives: `Rpc.Call` (below),
`Rpc.Protocol`, `Rpc.Client` and `Rpc.Retry` (§5.1), `Rpc.Trace`,
`Rpc.Body`, `Rpc.Request`, `Rpc.Response`, `Rpc.Error` and `Rpc.Code`
(§5.4). The first six are opaque. `Call`, `Protocol`, `Client`, `Retry`
and `Trace` have
their constructors in `Rpc.Internal.*` (where the rest of the internals
live) so that `Rpc` can build or read them and users cannot, and each
public module names its type by an alias; `Body`, which no other module
builds or matches, is defined in `Rpc.Body` (§3.1, rule 4). `Request` and
`Response` are frozen records, each declared once in its module so
that `Rpc`, `Rpc.Trace` and the internals share it without an import
cycle (§3.1, rule 5); `Rpc` aliases both, so annotations name them
`Rpc.Request` and `Rpc.Response`. `Rpc` itself holds
the public API and the running of a call (sending, retrying, timing a
trace); the work it runs is internal, a module per responsibility:
`Rpc.Internal.Plan` is the one place a call's method meets its
client's protocol, a `plan` made by one `case` on the wire kind (text
or bytes) that holds the request to build, the route's invalid path
value (a route built once for a send, by the method's route function,
§4), the binding's `response_body`, which the method holds as data, the
check that its request has proto3 JSON,
the write-limit check and the answer's reader, monomorphic from there
on. Over JSON a send's plan (`toSend`, which `Rpc.toRequest` and every way
of sending make) encodes the request exactly once, as it is made and
before any route is built, and hands that one value to each part that
reads it: the check, the route (a route read from the JSON by
`withJsonRoutes`), the body and the write limit. A
request with no JSON (a value proto3 JSON has no form for, an `Any` the
client's registry cannot write) builds no route and no request: the
plan's request is that error, which `Plan.checked`, the checks every
send makes in order, turns into the call's `BadCall`. The check runs on
every call over JSON, whatever its route, since a method's encoder does
not say whether its type can refuse and a path and a query print values
in their JSON forms; a `GET` over a typed route pays one encode it did
not need before. A plan made only to read an answer (`Rpc.readStringResponse`)
encodes nothing and builds no route: the response field is the method's
data, not the route's.
The functions a protocol is built of are one module per protocol, each
holding every function `Rpc.Protocol` installs for it:
`Rpc.Internal.Connect` Connect's POST and GET builders, for either
codec, and its readers; `Rpc.Internal.Transcode` the request over a
route and its reader; `Rpc.Internal.GrpcWeb` gRPC-Web's builder,
timeout format and reader, with the framing and trailers they share,
which only the `grpcWeb` value reaches. `Rpc.Internal.Status` reads a
failure's status into an `Error` in the forms a protocol holds: its own
(Connect's error body; transcoding's `google.rpc.Status` body or
`grpc-status` headers; gRPC-Web's headers, read by `Rpc.Internal.GrpcWeb`),
or every form, which `withForeignErrors` installs;
`Rpc.Internal.Protocol` holds the types alone. `Rpc.Internal.Retry`
holds the policy math and the attempt loop, and `Rpc.Internal.Http` is
the elm/http adapter, with the checks that decide whether a request can
be sent. `Rpc.Internal.Envelope` holds what more than one protocol
shares around a message: a procedure's URL, the timeout header's
milliseconds, the binary protocols' `encode` and `base64`, an answer's
metadata, its headers apart from its trailers, and what a 200's content
type makes of it. It imports no protocol's module and not `Status`, so
each of those imports it and none imports another for a helper;
transcoding alone imports `Connect`, for the POST of its implicit
route. `Rpc.Internal.Limit` holds both limit families, with the binary
protocols' `width` and `encodedWidth` (the write limits checked
before a request is sent, the read limits a successful answer is checked
against before it is decoded). The data modules, which generated code
calls whatever the protocol, are the codecs (`Proto.Json.Encode`,
`Proto.Json.Decode`, `Proto.Binary` (§5.5), `Proto.Timestamp`, `Proto.Duration`, `Proto.Value`,
`Proto.FieldMask`, `Proto.Int64`, `Proto.Bytes`), the typed values
and descriptor trees (`Proto.Message`, `Proto.Enum`, `Proto.Method`, and
`Proto.Field` and `Proto.EnumValue` for the descriptors' parts), the
HTTP bindings as data (`Proto.Http`), the route record and helpers
generated route functions and query encoders call (`Proto.Route`,
`Proto.Query`), the well-known types' values
(`Proto.WellKnown`), `Proto.Descriptors` (§3.9), `Proto.Registry`
(§3.10) and `Proto.Any` (§3.5).
The names `Rpc` and `Proto.*` say what the modules are: proto data, and
RPC calls over any protocol, with no product prefix tying proto3
JSON to one of the two (decisions.md: `Rpc` and `Proto` as the
top-level names). The
cost of short names is collision: an application with a module of its
own named `Rpc` (or `Proto.Json.Encode`) cannot import either, since Elm 0.19
refuses a module name defined twice: `AMBIGUOUS IMPORT`, "I found
multiple modules with that name. One in the … package, and another
defined locally", or with the runtime vendored as a source directory,
"I found multiple files in your `source-directories` with that name".
The application renames its own module; generated modules go under
`module_prefix` (§3.1, `docs/generator.md`'s option table); a package whose
module would be one of the runtime's is refused
(`naming::reserved_module`, §3.8). There is no option to move the
runtime's own modules under a prefix: it could only work where the
runtime is vendored or bundled rather than installed as a package.

```elm
-- Rpc.Request, Rpc.Response: frozen (§8.3)
type alias Request =
    { method : String, url : String, headers : List ( String, String )
    , body : Rpc.Body.Body, timeout : Maybe Float, withCredentials : Bool }
type alias Response =
    { url : String, statusCode : Int, statusText : String
    , headers : Dict String String, body : Rpc.Body.Body }

-- Rpc.Call
type Call codec req res      -- opaque: method, request, binding, per-call adjustments

-- per call (each `Call codec req res -> Call codec req res`)
withHeaders : List ( String, String ) -> …   -- after the client's
withTimeout : Float -> …                     -- replaces the client's
withRetry : Rpc.Retry.Retry -> …             -- replaces the client's
withoutRetry : …                             -- no policy, whatever the client's
withTracker : String -> …                    -- send without a policy in effect only
viaBinding : Int -> Call Json req res -> Maybe (Call Json req res)   -- transcoding only

-- reading
method : Call codec req res -> Proto.Method.Method codec req res
procedure, serviceName, methodName, requestMessage
idempotency : Call codec req res -> Proto.Method.Idempotency
requestJson : Registry -> Call Json req res -> Result Proto.Error.Error Json.Encode.Value
toJson : Registry -> Call Json req res -> Result Proto.Error.Error Json.Encode.Value   -- {"service","method","procedure","request"}

-- Rpc
type alias Json = Proto.Codec.Json   -- the codec tags; no values
type alias Binary = Proto.Codec.Binary
type alias Call codec req res = Rpc.Call.Call codec req res
type alias Client codec = Rpc.Client.Client codec
call : Proto.Method.Method codec req res -> req -> Call codec req res
client : Rpc.Protocol.Protocol codec -> String -> Client codec

-- sending
task : Client codec -> Call codec req res -> Task Error res
send : Client codec -> (Result Error res -> msg) -> Call codec req res -> Cmd msg
taskTraced : Client codec -> Call codec req res -> Task Never ( Rpc.Trace.Trace, Result Error res )
sendTraced : Client codec -> (Rpc.Trace.Trace -> Result Error res -> msg) -> Call codec req res -> Cmd msg
cancel : String -> Cmd msg                   -- Http.cancel by tracker; reports nothing

-- pure halves
type alias Request = Rpc.Request.Request
type alias Response = Rpc.Response.Response
toRequest : Client codec -> Call codec req res -> Result Error Request   -- Err: what sending would refuse
readStringResponse : Client Json -> Call Json req res -> Http.Response String -> Result Error res
readBytesResponse : Client Binary -> Call Binary req res -> Http.Response Bytes -> Result Error res
taskFromRequest : Client codec -> Call codec req res -> Request -> Task Error res

splitTrailers : Dict String String -> { headers : Dict String String, trailers : Dict String String }
```

- A call is data: a generated function per method applied to the
  request (§4). Per-call adjustments ride on it; `toJson` gives it a
  stable JSON form for logs, deduplication keys and queues.
- The codecs are the method's: both halves, JSON and binary, always
  present, the one the method was not built with a filler (§4, §3.10).
  `Proto.Method.encodeRequest registry` and `responseDecoder registry`
  read the JSON half, the former a `Result` (never `null` for a request
  it cannot write), and take a `Method Json`: which halves are real is
  the codec, so no reader meets a filler; the typed values serve `Any`,
  the registry and error details.
- **One table: the client's.** `Rpc.Client.withRegistry` sets the registry a
  client's calls convert an `Any` through between proto3 JSON and
  binary; a client starts with `Proto.Registry.empty`, and a method holds
  none. A method's JSON codecs take the registry at use time (a type
  that reaches no `Any` ignores it), and the client passes its own to
  every call it sends and to the details of its errors (§5.4), whose
  reader `withRegistry` installs with it. A JSON
  program whose messages hold an `Any` configures one, as protojson and
  connect-es require; over binary no table is needed. A request whose
  `Any` the registry cannot write is refused before anything is sent,
  a `BadCall` built by `Rpc.Error.badAny problem` (a value with no JSON
  form by `Rpc.Error.badValue`), from the one JSON write the send makes,
  not an encoding of its own; a response
  holding an `Any` of a type the registry lacks fails to decode, a
  `BadResponse` whose `protoError` is `UnregisteredType url`.
  `Rpc.Call.requestJson` and `toJson` take the registry too and give a
  `Result` (decisions.md: One table, the client's), and take a JSON
  call: a binary-only call has no JSON to write.
- **The codec is in the type.** `Method`, `Call`, `Protocol` and
  `Client` carry a phantom codec, `Rpc.Json` or `Rpc.Binary`, so a
  client only sends a call whose method has the half its protocol
  speaks, and the send path reads that half without asking which halves
  are real (decisions.md: Protocol and client, indexed by codec;
  Fillers, not optional halves). A pairing the phantom rules out cannot
  be built through the builders; were one built, its answer would fail
  to decode as an ordinary bad response, as "the body is not the
  response of svc/Method in protobuf binary". `Rpc.readStringResponse`
  and `readBytesResponse` take only the client of their codec; the text
  or bytes branch each cannot reach reads the answer as the failure it
  would be, adding no reader.
- A call's modifiers and readers live in `Rpc.Call`, the module its
  type is named in, as each opaque type has its own; `Rpc.call`, the
  constructor generated code applies, stays in `Rpc` beside an alias
  `Rpc.Call` of the type, so generated code imports `Rpc` alone and
  its `Rpc.Call Rpc.Json req res` annotations name the alias, and
  `Rpc.Json`, an alias in `Rpc` too, so that annotations, the package
  docs and compiler errors name the tags `Rpc.Json` and `Rpc.Binary`
  rather than the internal module that defines them.
- The readers are `method` (the `Method`), `procedure`,
  `serviceName`, `methodName` and `idempotency` (the method's, §4).
- `viaBinding n` is `Just` the call over binding `n` when the
  method has a route for it (`0` the rule's own, `1` and up its additional
  bindings), `Nothing` otherwise. It takes and gives a `Call Json`, since
  transcoding speaks JSON: a call free in the codec (`codec=both`) is
  pinned to JSON by it, and a binary-only call is refused by the
  compiler. A method without a rule gives
  `Nothing` for every number, and its unadjusted call takes the
  implicit route (§5.3). A call therefore always has a route, and
  sending never fails for want of a binding.
- `Request` is the data form of the record `Http.request` takes,
  without `expect` and `tracker`: elm/http has no request value of its
  own, and its headers and body are opaque. Headers are pairs, the body
  an opaque `Rpc.Body` (`none`, `text`, `bytes` and `bytesAs` for a
  content type of its own, read by `toText`, `toBytes` and
  `contentType`), and `withCredentials` picks `Http.request` or
  `Http.riskyRequest`. It stays a record, so a rewriter changes it with
  record syntax, and is frozen. `toText` is text only: bytes are never
  read as text, so a body's kind is never guessed. The body is opaque so
  that the kinds streaming envelopes and compression need can arrive as
  more constructors, a minor, rather than as fields (roadmap).
- `readStringResponse` reads an answer elm/http read as text
  (`Http.expectStringResponse`), `readBytesResponse` one read as bytes
  (`Http.expectBytesResponse`): under the binary codec a
  successful answer is protobuf binary, which text cannot hold, since
  the browser has replaced what is not UTF-8 by then. Two functions
  rather than one reading bytes: a JSON answer read as text is decoded
  by the browser, natively, and a program that reads none as bytes
  carries no elm/bytes. `send`, `task` and `taskTraced` take the one
  the protocol's functions installed.
- `task` is `taskFromRequest` of `toRequest`; the retry loop lives in
  `taskFromRequest`, between attempts `Process.sleep`, so a rewritten
  request is retried too.
- `send` and `sendTraced` take the message before the call, as
  `Task.attempt` and `Http.expectJson` take theirs before the data, so
  a call pipes into them as into `task`: `Notes.getNote req |> Rpc.send
  client GotNote`.
- The policy in effect is the call's when it has one and the client's
  otherwise: `withRetry` puts another in the client's place, as
  `withTimeout` does the timeout, and `withoutRetry` puts none, so one
  client serves calls that retry and calls that must not, a call the
  user may cancel or one the application retries itself. Every way of
  sending resolves the call's choice, then the client's, before the
  attempt loop runs.
- `send` without a retry policy in effect is one `Http.request`,
  carrying the call's tracker; with one, it is `Task.attempt` over
  `task`, and the tracker does not apply, since elm/http tracks commands
  only and retrying needs a task. The traced forms are tasks too.
- `cancel tracker` is `Http.cancel tracker`, and a cancelled call
  reports nothing, as elm/http's requests do: elm/http cancels by
  killing the process that runs the request, which aborts it and
  delivers no message. An application that cancels knows it did, and
  records it where it cancels, in its model or with a message it
  batches itself (`Cmd.batch [ Rpc.cancel "note-42", Task.perform
  identity (Task.succeed (Withdrew "note-42")) ]`). One race remains:
  an answer whose message was queued before the cancel ran is still
  delivered, so the application ignores, by its tracker or a request id
  of its own, a result for a call it withdrew. It is for `send`
  without a retry policy in effect, and for a request the application sends
  itself from `toRequest` with the tracker on its `Http.request`: a call
  sent with a retry policy has no tracker and cannot be cancelled, and
  the tasks (`task`, and `taskTraced` under `sendTraced`) ignore the
  tracker; one killed with `Process.kill` reports nothing and has no
  trace, its attempts and duration ending with the process.
  Unary cancellation is rare, and an application that cancels holds
  the locus of control to say so itself, so the runtime does not
  guess; a synthetic outcome would be wrong both ways, reported when
  nothing was in flight and, beside a retry policy, before the call's
  real result (decisions.md: Cancelling reports nothing). Every call
  reporting exactly one outcome is on the roadmap.
- `Rpc.Trace` is opaque, made only by the runtime and read by
  accessors: `serviceName` and `methodName` (as a call's are named),
  `procedure`, `protocol` and `codec` (`Rpc.Protocol.name` and `codec`
  of the client's), `binding`
  (`Nothing` when none was used: Connect, the implicit route),
  `request`, `httpStatus` (the last answer's, `Nothing` when none
  came), `headers` and `trailers` (its response metadata as
  `splitTrailers` divides it, both empty when there was no answer),
  `code` (`Rpc.Error.code` of the error the call ended with, `Nothing` on
  success, so a timeout is `Just DeadlineExceeded`), `duration`
  (milliseconds by `Time.now` before the first attempt and after the
  last) and `attempts`. `toJson` gives every field under stable keys
  (`service`, `method`, `procedure`, `protocol`, `codec`, `binding`,
  `request` with
  `method`, `url`, `headers` as pairs, `body`, `timeout` and
  `withCredentials`, `httpStatus`, `headers` and `trailers` as objects,
  `code` as Connect spells it or `"ok"`, `duration`, `attempts`); `service`,
  `method` and `procedure` are `Rpc.Call.toJson`'s keys for a call. `toString` is one

  log line without the request, whose URL and body hold the message
  and whose headers may hold credentials. It is opaque so that a new
  field (per-attempt statuses, sizes once compression exists) is a
  minor.
- `splitTrailers` is the Connect unary rule for an answer's metadata:
  a header named `trailer-<name>`, in any case, is the trailer
  `<name>`, and the rest are headers; every name is lowercased. A
  header named `trailer-` alone names no trailer and stays a header.
  The trace applies it whatever the protocol; the halves' caller
  applies it to `Http.Metadata` itself. A header sent more than once
  arrives as one value: the browser's `getAllResponseHeaders` and
  elm/http's `_Http_parseHeaders` join repeated names' values with
  `", "` in the order they came, and names differing only in case are
  joined the same way when lowercased. The conformance suite's
  duplicate-metadata tests accept the joined value.
- Only the pure halves are unit-tested; elm-test cannot run a `Task`,
  so `task`, `send`, the traced forms and the retry loop are checked by
  the compiler and by the retry policy's own tests, and run against a
  server by the live suite (§7, live verification): `sendTraced`,
  `send` with and without a retry policy, `task`, the retry loop over
  `UNAVAILABLE` and its idempotent-only gate, timeouts,
  `withCredentials` reaching the request, a tracker's progress, and
  each field of the `Trace`. The Connect conformance suite (§7) runs
  `Rpc.toRequest` and `Rpc.readStringResponse` with elm/http between them, and
  `sendTraced`. The live suite also runs `taskFromRequest` with a
  request rewritten after `Rpc.toRequest`, the rewritten header seen on
  the wire, on a retry too. `cancel` is run by both: the suite's
  cancellation test cancels calls sent through the halves (the tracker on `Http.request`), and a
  smoke case one sent with `send`; each is aborted, and the runner
  reports the cancellation it recorded itself, as an application
  does.
- The pure halves and the traced forms give the application an
  answer's headers and trailers; `task` and `send` give the response or
  the error and nothing more. The conformance suite's tests of response
  headers and trailers pass both through the halves and through
  `sendTraced`.

### 5.3 Protocols

#### Connect

Run against connect-go by the live suite (§7): POST and GET, the
timeout header, every method of the example API; and by the Connect
conformance suite's unary JSON test cases over HTTP/1.1 (v1.0.7, §7),
all 40 passing.

- Unary only. POST to `baseUrl/<service>/<Method>` with the request's
  JSON as an `application/json` body and `Connect-Protocol-Version: 1`.
  With `withConnectGet`, a call of an `IdempotencyNoSideEffects` method is a GET of the same URL with
  `?connect=v1&encoding=json&message=<JSON>`, the JSON percent-encoded
  (every byte but RFC 3986's unreserved characters), in the order the
  protocol recommends; no protocol-version header, which GET carries in
  the query.
- `Connect-Timeout-Ms` is the timeout rounded up to a whole
  millisecond, between 1 and 9,999,999,999 (ten digits); a timeout that
  is not a positive number sends none (§5.1).
- Success is status 200, as `application/json` or with no content type
  (parameters such as `charset` ignored), with a body the response
  decoder accepts; a 200 whose body it rejects is `Rpc.Error.badBody
  problem answer`, a `BadResponse`. Any other answer is read as an error (§5.4).
- A 200 of another of Connect's content types (`application/proto`,
  `application/connect+json`, `application/connect+proto`) is a
  `BadResponse` whose message names both types: the server answered, in a codec the
  call does not read. A 200 of a type that is not Connect's at all
  (`image/jpeg`, a proxy's `text/html`) is not the server's answer, and
  is read as an error is (§5.4): a status it carries is the error, a
  `BadStatus`, and one without is a `BadResponse`, code `Unknown`. connect-go draws
  the same line, and the conformance suite holds a client to it
  (`unexpected-content-type` wants `unknown`, `unexpected-codec`
  `internal`). No content type is the answer, since a proxy may drop the
  header. Transcoding keeps none of this: it reads any 2xx as its
  answer, since a hand-written REST server may label JSON `text/plain`.
- Bindings are carried on the call and ignored, `viaBinding` too:
  Connect has one route per method.
- The runtime's dependencies beyond core, json and time: elm/http
  (which brings elm/bytes and elm/file), and elm/bytes for the binary
  codecs. Percent-encoding is written out
  in the runtime rather than taken from elm/url, whose `percentEncode`
  keeps `!*'()`, which the transcoding rules require escaped.

#### The binary codec

`Rpc.Protocol.connectBinary` is Connect's binary codec, a `Protocol
Proto`; `connect`, a `Protocol Json`, is everything above. Run by the
live suite against connect-go (`cases/proto.json`: every method, the
five ways of sending, errors with details, both size limits, GET), and
by the Connect conformance suite's unary test cases with Connect's
`proto` codec (§7).

- **The codec is the protocol's.** `connectBinary`'s functions are `Bytes`,
  so only a call of a method with binary codecs (`codec=binary` or
  `codec=both`) can be sent over it, and the compiler says so of any
  other (§5.2). `transcode` is a `Protocol Json`: transcoding is JSON by
  definition, and so is the implicit route.
- **Requests.** A POST carries the request's protobuf binary as an
  `application/proto` body (`Rpc.Body.bytes`). A GET
  (`withConnectGet`) carries
  `?connect=v1&base64=1&encoding=proto&message=<base64>`, the binary in
  unpadded URL-safe base64, in the order the protocol recommends; the
  base64 is computed only for a call that goes as a GET.
- **Answers.** A 200 is the response's protobuf binary, read as bytes,
  and must come as `application/proto` or with no content type; another
  of Connect's types is a `BadResponse` keeping the bytes, and a type
  that is not Connect's is read as an error, as under `connect`. Any
  other answer is the protocol's
  JSON error, decoded as UTF-8 and read as over `connect` (§5.4), so
  errors are JSON whatever the codec. A body that does not decode is a
  `BadResponse` whose `protoError` is `BadBinary report`, the report
  naming the message, the reason, the fields and the offset. `withReadMaxBytes` measures the answer's bytes,
  `withWriteMaxBytes` the request's binary, encoded only when a limit is
  set. A trace gives a bytes request body as `body: null` and
  `bodyBase64`.
- **The binary code lives in the protocol and the method.** The method
  holds its binary half as its request's encoder and a reading of its
  response (§4); `connectBinary`'s `Bytes` functions are those that run them
  (`Bytes.Encode.encode` of the request, the reading of a binary answer,
  `width` for the limits, base64 for a GET and a trace).
  Elm's dead-code elimination is by reference, so a program that names
  no binary protocol reaches none of that code, no `Proto.Binary` and
  none of elm/bytes, whose kernel comes whole with a single
  `Bytes.width` anywhere it calls. A method generated without binary
  codecs holds the binary filler, `\_ -> Bytes.Encode.unsignedInt8 0`
  and `\_ -> Nothing`, a constructor rather than
  `Bytes.Encode.sequence []`, which measures widths and so would reach
  the kernel (590 B gzipped on a minimal program). What a JSON program
  still pays for the binary path is the two-way case on the wire kind
  and the bytes kind of `Body` (decisions.md: Fillers, not optional
  halves).

#### Transcode

Run against Vanguard by the live suite (§7): GET with query
parameters, POST with a body field, PATCH with an update mask in the
query, DELETE, a custom verb, percent-encoded path values and the
implicit route (which the Connect handler beside it answers); and every
route fixture (`conformance/routes/`), each
request checked against the fixture and Vanguard's reading of it
against the fixture's request, with three divergences recorded (§7).
Not verified live: `response_body` (no rule of either API has one),
and the fields refused a query form, which never reach a server.

A generated call carries one route function per binding of its
parsed `google.api.http` rule, the rule's own first and its
`additional_bindings` after (§4); `Rpc.Call.viaBinding n` picks one,
`0` by default, and is `Nothing` for a number the method has no route
of (§5.2). The request is the route the function builds: its verb, the
base URL, its path and its query pairs percent-encoded, and its body.
The bindings as data (`Proto.Http.binding`, with `literal`, `variable`,
`wildcard`, `doubleWildcard`, `noBody`, `wholeBody`, `bodyField` and
`param`) stay in the method's descriptor, which
`Proto.Method.bindings` gives back; no call is built from them. The
package's tests build the same route from them over the request's JSON
with the interpreter (`Proto.Internal.Binding.withBindings`, unexposed),
an oracle for the route functions. What follows says how a binding
reads its fields, for both.

- **Variables and parameters are paths of field descriptors.**
  A variable is `Proto.Http.variable { fieldPath,
  template }` and a parameter `Proto.Http.param fieldPath`, where `fieldPath`
  is the path of `Proto.Field.Descriptor`s from the request message
  down to the field, each from its message's descriptor module (§3.1):
  `[ Notes.V1.UpdateNoteRequest.note, Notes.V1.Note.name ]` for
  `{note.name}`. The runtime derives
  the rest once, when the binding is built: the JSON path from each
  field's `jsonName`, a parameter's name from the proto names joined
  with dots, the text of the default from the last field's kind (`""`
  for a string or bytes, `false`, `0` for any number, an enum's zero
  value's name, which is why `KindEnum` holds the enum's descriptor,
  §3.9), and whether a parameter is left out at that text from the
  last field: one without presence (`CardinalitySingular`, outside any
  oneof, not a message) is, any other only when unset or empty. The
  generator keeps what may be a variable or a parameter (below) and
  writes the descriptors; the derivation exists once, in the runtime.
  A variable of a
  well-known request (`{seconds}` of a `Timestamp`) is refused
  (`route::path_field`): its JSON is not an object of its fields.

- **A body field and a response body are field descriptors.**
  `Proto.Http.bodyField
  Notes.V1.CreateNoteRequest.note` and `responseBody = Just
  Notes.V1.ListNotesResponse.notes`, so that every field a binding
  names is named one way. Each is one descriptor, not a path: the
  generator accepts as `body` only a singular message field at the top
  of the request, and as `response_body` only a field at the top of the
  response. The runtime reads the field's `jsonName` as the key. A service module
  imports the response's descriptor module when a binding names a
  response body; descriptor modules import no service module, so no
  cycle forms. A body field of a well-known request (`body:
  "struct_value"` of a `google.protobuf.Value`) or a response body of
  a well-known response is refused (`route::body_field`,
  `route::response_body`): its fields have no descriptor module, and
  its JSON is not an object of its fields. grpc-gateway, Vanguard and
  Envoy accept the shape, since each reads the field from the message
  by reflection rather than from its JSON; the runtime here reads the
  encoded JSON by key, so the shape is refused until someone needs it.

- **The implicit route.** A method without a rule has no bindings, and
  is called as `POST /<package>.<Service>/<Method>` with the request as
  its JSON body, which grpc-gateway (`generate_unbound_methods`), Envoy
  (`auto_mapping`) and a Connect handler serve. That is exactly the request
  Connect POSTs, `Connect-Protocol-Version: 1` and `Connect-Timeout-Ms`
  included, so the runtime builds it from the descriptor and the
  generated code carries nothing for it; whether a method has a rule is
  not in the type. Its answer is read as a transcoder's (any 2xx).
  The live suite runs it against connect-go beside Vanguard, where the
  Connect handler answers it (§7).
- Every call has a route: its binding, or the implicit route when the
  method has no rule. A number the method has no binding of is refused
  where it is chosen, by `viaBinding`'s `Maybe`, never at send time.
- Success is any 2xx; an empty body reads as `{}`, and with
  `response_body` the answer is that field of the response.
- Path variables are percent-encoded (every byte but RFC 3986's
  unreserved characters); a variable matching one segment (`{name}`,
  `{name=*}`) escapes `/` as `%2F`, any other keeps it. A `bytes` value
  held as `Bytes` is written in the URL-safe base64 alphabet, padded, in a
  path and a query alike, since grpc-gateway's default unescaping splits
  a single segment on the `%2F` standard base64's `/` becomes, and every
  transcoder reads either alphabet in a query; one held as a `String` is
  sent as it holds it. A value its
  template cannot match, or holding a surrogate without its pair, is
  not sent (§5.1). A query value or a hand-built literal holding one
  is written with U+FFFD in its place, as the WHATWG URL encoder writes
  it. Text that one `JSON.stringify` shows to hold no such surrogate
  (as the string check of §3.4 reads it, at any length here) is folded
  as it is; other text is read through a fold that takes such a
  surrogate apart from its neighbours: elm/core's `String.foldr` and
  `String.all` read from the end and take a low surrogate with the code
  unit before it, and at the start of a string never return. A wildcard
  outside a variable never reaches the runtime (`route::template`).
- A binding's literal segments and custom verb are written as RFC 3986
  `pchar`: unreserved characters, sub-delimiters, `:` and `@` as they
  are, a `%` followed by two hex digits kept as an escape (never
  encoded twice), and every other byte percent-encoded. The generator
  already refuses a literal or verb outside that set, so generated
  bindings are written unchanged; this is a second line of defence for
  a binding built by hand with `Proto.Http.literal`, which could
  otherwise end the path with `#` or start a query with `?`.
- A path variable the request's JSON has no value for (a message on
  the way unset, or the field absent or `null`) is the text of the
  field's proto3 default, which the runtime reads from the variable's
  last field descriptor (`0`, `""`, `false`, an enum's zero name). An
  unset well-known field (a timestamp, a wrapper) is `""`, as an unset
  string is, so the server sees an empty segment there too; a
  well-known type has no zero text of its own to send. proto3 reads
  the field as its default there, and a server parses the segment as
  the field's type, so an empty segment fails where `0` is accepted
  (§7). A server reads every message on the way as set, which the wire
  cannot avoid (§7).
- Path from the template and the request; body from the `body` field
  (`*`, a named field, or none); remaining request fields as query
  parameters on GET and DELETE, omitting zero values.
- Query parameters: unless `body` is `*`, every
  leaf of the request that is not bound by the path and not under the
  body field, in declaration order, depth first through singular
  message fields (http.proto's rule, whatever the verb). A parameter is
  named by the dotted proto field path (`sub.subfield`,
  `page_size`), which http.proto prescribes and every transcoder
  accepts; JSON names (`pageSize`) are accepted by grpc-gateway but not
  by every transcoder. A field without presence is left out at its
  proto3 default (`""`, `0`, `false`, an enum's zero value), a field
  with presence (`optional`, a oneof member, a wrapper, a timestamp)
  only when unset, and a repeated field sends one parameter per element.
  Generated encoders already leave such fields out (§3.4); the runtime
  still compares a value with its parameter's default text, so JSON
  from another encoder (`Rpc.taskFromRequest`, the pure halves) gives
  the same query. Likewise a path variable missing from the JSON is
  its default's text, which is how every path field at its default
  is written.
  Values are written as proto3 JSON writes them, unquoted: enums by
  name, 64-bit integers in decimal, timestamps in RFC 3339, field masks
  comma-joined.
- Fields with no query form are refused rather than dropped
  (`route::query_field`): maps, repeated messages, `Struct`, `Value`,
  `ListValue` and `Any`, and a message that contains itself, directly or
  through other messages. That message is refused at the field holding it
  and not expanded, so a cycle of any length is one problem. A message
  held deeper than 100 messages below the request, protobuf's nesting
  limit for parsing ([proto limits]), is refused at the field holding it
  too, for the query and for a path variable: no server reads it, and
  the limit bounds the walk of a deep chain. An `Empty` field has no
  parameter: it has no fields to send.

[proto limits]: https://protobuf.dev/programming-guides/proto-limits/

#### gRPC-Web

`Rpc.Protocol.grpcWeb` is unary
[gRPC-Web](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-WEB.md),
a `Protocol Binary`. Run by the live suite against connect-go and against
Envoy's gRPC-Web filter in front of the same server (`cases/grpcweb.json`:
every method, the five ways of sending, errors with details, both size
limits, a timeout, the body's trailers in a trace), and by the Connect
conformance suite's gRPC-Web client cases (§7).

- **A protocol, not a Connect option.** It shares only the URL with
  Connect: no GET, protobuf binary only, its own timeout header and its
  own error channel. As an option of `connect` it would make
  `withConnectGet` and a JSON codec meaningless combinations; as a
  protocol, the GET modifiers leave it as it is, as they leave
  `transcode`, and its type rules JSON out (decisions.md: gRPC-Web as a
  protocol).
- **Requests.** A POST to `baseUrl/<service>/<Method>` of the request's
  binary in one uncompressed frame (flag `0`, a four-byte big-endian
  length, the message), as `application/grpc-web+proto`
  (`Rpc.Body.bytesAs`, since elm/http sets the content type from the
  body and joins a header of that name with it), with `X-Grpc-Web: 1`.
  A timeout is `grpc-timeout`: milliseconds rounded up, or seconds or
  hours (`S`, `H`) when milliseconds take more than eight digits; a
  retry deadline rewrites it as it rewrites `Connect-Timeout-Ms`.
- **Answers.** A 200 must come as `application/grpc-web` or
  `application/grpc-web+proto`, or with no content type. Another
  gRPC-Web type (`application/grpc-web+json`, `application/grpc-web-text`)
  is a `BadResponse` whose message names the types the call reads, whose framing would
  fail or decode garbage; a type that is not gRPC-Web's goes through the
  shared error reader (§5.4), as over Connect, so a
  proxy's page with no status is a `BadResponse`, code `Unknown`.
  A 200 with a body is read as frames: the trailers frame
  (flag `0x80`, `name: value` lines, names lowercased) holds the status,
  which wins over any `grpc-status` header. A 200 without a body is
  trailers-only, its status in the headers. Status 0 with exactly one
  message is the response; any other status is a `BadStatus` stating it, with
  `grpc-message` percent-decoded (kept as sent when it is not
  well-formed) and `grpc-status-details-bin` (base64, padding optional)
  read as a `google.rpc.Status` whose `details` are the error's, binary
  `Any`s that need no registry (§5.4), and whose code and message, when
  it has a code, win over `grpc-status` and `grpc-message`, as connect-go
  and connect-es read them (grpc-go takes the Status too, when the codes
  agree); one without a code leaves the trailers' standing. `source` is `GrpcTrailers` from a body and `GrpcHeaders` from
  headers. Any other HTTP status goes through the shared error reader
  (§5.4). Status 0 with no message or two, a compressed frame, a frame
  running past the end, or no status anywhere is a `BadResponse` whose
  message says which; the first two are `Unimplemented`, as connect-es and connect-go give them,
  and the rest `Internal` (decisions.md: A refused answer carries its
  code).
- **Limits.** `withReadMaxBytes` measures the response message, not its
  frame, so a limit means the same as over `connectBinary`;
  `withWriteMaxBytes` the request's binary. An error is read whatever
  its size.
- **Trailers reach the trace.** The reader adds a body's trailers to the
  answer's metadata as `trailer-<name>` headers, as a Connect unary
  answer carries them, so `Rpc.Trace.trailers` gives them and
  `Rpc.Trace.headers` the rest. An application reading the elm/http
  response itself through the pure halves has only its headers: the
  runtime has no public reader of a body's trailers.
- **Its code is the protocol's.** Every gRPC-Web function, the builder
  (`grpcWeb`), the reader (`grpcWebMessage`) and the timeout format, is
  a top-level function of `Rpc.Internal.GrpcWeb` that only the `grpcWeb`
  value installs in its `Bytes` functions, and `Plan.plan` keeps its one
  `case` on their kind, with no gRPC-Web arm. A program that never
  names `grpcWeb` carries none of it: Eliza and the notes example over
  Connect, as JSON or as protobuf binary, compile to the same bytes with
  it as without. Naming it costs 689 B gzipped on a notes program over
  protobuf binary, and 1,476 B on Eliza's, 894 B of which is the
  `google.rpc.Status` details decoder (`Proto.Binary.any` and base64)
  that the notes program already carries for its own messages.
- **Not built.** The text mode, `application/grpc-web-text`, base64 over
  the frames, which exists for clients that cannot send or read a binary
  body (§1.3); and streaming, as on every protocol (§1.3).

### 5.4 Errors

Every source is read from a live answer by the live suite (§7): a
Connect body, with details read from their binary, a `google.rpc.Status`
body, with details read through the client's registry (each such case
twice, with `Proto.ErrorDetails.registry` and with the empty registry),
`grpc-status` headers, a bare HTTP status, and over gRPC-Web a trailers
frame and trailers-only headers, with details read as binary. The
Connect conformance suite (§7) checks every code from a Connect body,
with its message (Unicode included) and details, and `fromHttpStatus`
on answers with no error body.

```elm
-- Rpc.Error; Rpc aliases the type (type alias Error = Rpc.Error.Error)
type Error                              -- opaque

-- the RPC
code : Error -> Rpc.Code.Code           -- see below
message : Error -> String               -- holds no value from the request or the answer
details : Error -> List (Result Proto.Error.Error Proto.Any.Any)   -- in wire order
source : Error -> Maybe Source          -- Nothing: no status was stated

-- the HTTP exchange underneath
type Cause                              -- frozen (§8.3); elm/http's error, the answer kept
    = BadCall                           -- the call could not be made; nothing was sent
    | NetworkError
    | Timeout
    | BadStatus Response                -- the server answered with a failure
    | BadResponse Response              -- the server answered 2xx, and the answer could not be used

cause : Error -> Cause
httpStatus : Error -> Maybe Int         -- the status of the answer, if one came

-- the codec underneath that
protoError : Error -> Maybe Proto.Error.Error   -- a body that did not decode, a request Any not written

toString : Error -> String              -- "<code>: <message>", or "<code>" when the message is empty

type Source
    = ConnectBody                       -- {"code": "not_found", …}
    | StatusBody                        -- google.rpc.Status, {"code": 5, …}
    | GrpcHeaders                       -- grpc-status / grpc-message headers
    | GrpcTrailers                      -- the trailers frame of a gRPC-Web body
    | ConnectEndStream                  -- reserved: Connect end-of-stream message

-- builders; the runtime builds every error with these
fromStatus : { code : Code, message : String, details : List (Result Proto.Error.Error Any), source : Source } -> Response -> Error
fromCode : Code -> Error                -- stated in a stand-in answer: the code's HTTP status, no headers, no body
fromResponse : Response -> Error        -- states no status: BadStatus, or BadResponse (Unknown) for a 2xx
timeout : Error
networkError : Error
badCall : Code -> String -> Error
badAny : Proto.Error.Error -> Error         -- an Any the registry cannot write: BadCall, Internal
badValue : { typeName : String, path : List String, message : String } -> Error   -- a request value with no JSON form: BadCall, InvalidArgument
badResponse : Code -> String -> Response -> Error
badBody : Proto.Error.Error -> Response -> Error
withMessage : String -> Error -> Error

-- Rpc.Response.Response, which Rpc aliases
type alias Response =                   -- elm/http's Http.Metadata, and the body; frozen (§8.3)
    { url : String, statusCode : Int, statusText : String
    , headers : Dict String String, body : Body }
```

```elm
-- Rpc.Code
type Code = Canceled | Unknown | … | Unauthenticated   -- gRPC's 1 to 16
```

`Rpc.Code` has `toString` / `fromString` (Connect's names), `toInt` /
`fromInt` (gRPC's numbers), `toHttpStatus` and `fromHttpStatus`.
Success has no code: the `Result` a call ends with says whether it
succeeded, as in connect-go, connect-es and connect-kotlin, whose
`Code` is the sixteen error codes alone. A failed answer whose
`google.rpc.Status` body says `0` reads as `Unknown`; a Connect body
saying `ok` takes the HTTP status's code, as an unknown name does
(below). A trace's `code : Maybe Code` is
`Nothing` on success (decisions.md: `Rpc.Code` without `Ok`).

- `toHttpStatus` is the status a Connect server sends with a code, the
  Connect protocol's table, which is `google/rpc/code.proto`'s HTTP
  mapping (`InvalidArgument` 400, `NotFound` 404, `Unavailable` 503,
  …). `fromHttpStatus` is not its inverse: it is gRPC's mapping
  (`doc/http-grpc-status-mapping.md`) for an answer with no error body,
  where a 400 means a proxy or the transport refused the request, so it
  reads as `Internal`, not `InvalidArgument`.

- One error type for every protocol, read in three layers, and an
  application reads the one it thinks in: the RPC (`code`, `message`,
  `details`, `source`); underneath, the HTTP exchange it went over
  (`cause`, which is elm/http's `Http.Error` with the answer kept, and
  `httpStatus`); and under that, the codec (`protoError`). The type is
  opaque and the views are readers, so a new fact about an error is a
  new reader, never a new constructor every `case` must cover
  (decisions.md: Rpc.Error read through views).
- The wire forms differ (`"code": "not_found"` against `"code": 5`), and
  knowing which one arrived tells a developer which side misbehaved:
  `source` keeps that without making every caller handle two types, and
  a server behind a transcoder can answer in either form.
- A failed answer is read in the forms its protocol's servers send:
  Connect a Connect error body, transcoding a `google.rpc.Status` body or
  the `grpc-status` headers (transcoders send both), gRPC-Web the
  `grpc-status` headers and trailers. The Connect protocol tells a client
  to infer the code from the HTTP status when the body is not a Connect
  error, and connect-go and connect-es read neither of the other forms
  on a Connect answer (decisions.md: Each protocol reads its own error
  forms). `Rpc.Protocol.withForeignErrors` installs the reading of every
  form, in order, which states a status when one of three readers finds
  one: a Connect error body (`code` a string the protocol names; `message`
  `""` and `details` `[]` when absent); a `google.rpc.Status` body as
  grpc-gateway and Envoy send it (`code` an integer; one outside 1 to
  16, `0` included, is `Unknown`, the number as sent left in the body);
  the `grpc-status` and `grpc-message` headers, when the browser
  exposes them (the message percent-decoded, the status text when
  absent). The shape of `code` tells the two bodies apart. A Connect
  body without a code the protocol names still states the error: the
  protocol tells a client to infer the code from the HTTP status when
  the body has no explicit one, and connect-go, connect-es and the
  conformance suite do, so a name the protocol does not define (`"ok"`
  among them, a failure never being ok) and a missing or `null` code
  take `fromHttpStatus`'s code, the body's `message` and `details`
  kept. A missing or `null` code counts only beside a string `message`,
  so `{}` and a REST server's own JSON state no status. A `source` of
  `ConnectBody` therefore means the server answered in the protocol's
  error shape, its code stated or inferred, not that it named a code.
  Such an error is `Rpc.Error.fromStatus status answer`, a `BadStatus`.
  An answer none of them reads is `Rpc.Error.fromResponse answer`:
  `code` infers its code from the HTTP status by the protocol's table,
  `message` is the status text (`HTTP <status>` when empty), and it has
  no details. gRPC-Web's 200 carries its status in a trailers frame or
  its headers, which gRPC-Web's own reader reads first (§5.3), a
  `BadStatus` on a 200; any other status of it is read from its
  `grpc-status` headers the same way, `grpc-status-details-bin`
  included, as Envoy's gRPC-Web filter states its own errors so, and
  with `withForeignErrors` the bodies are tried before them. A protocol
  holds `forms`, a function given its own reading (`Status.ownForms`, or
  `Status.everyForm`, which the modifier installs and records in the
  options as `foreignErrors`), so a program that never names the
  modifier carries no reader of another protocol's form: a Connect
  program none of the `google.rpc.Status` body reader, the `grpc-status`
  headers or the percent decoder.
- **A `BadResponse` is always a 2xx; a `BadStatus` is a failure status,
  or a success whose answer states a failing status.** A 200 over
  Connect or gRPC-Web whose content type is not the protocol's (§5.3)
  is not the protocol's answer: a status it carries is the error, and
  with none it is a `BadResponse` whose code `fromHttpStatus 200` gives
  as `Unknown`, as connect-go and the conformance suite want. Every
  builder that takes an answer gives the error the runtime would give
  for it: `fromResponse` of a 2xx is that `BadResponse`, and
  `badResponse` and `badBody` of a failure status are what
  `fromResponse` gives, so no builder breaks the invariant.
- Every error that had an answer keeps it, in its `BadStatus` or
  `BadResponse`: the URL it came from (after any redirect), the status,
  status text and headers as elm/http's `Http.Metadata` gives them, and
  the body, whichever reader recognised it, so an application can parse
  what the readers do not. Some servers cannot be changed to answer in
  a standard shape, and when the readers fall through to the status
  table the body that said more would otherwise be lost. An answer
  over the read limit keeps its status and headers with an empty body:
  keeping the body would keep what the limit is there to drop.
- **`cause` answers "did the request reach the server?" and "did the
  error come from it?"**: `BadCall` no and no; `NetworkError` probably
  not (a CORS refusal arrives so after the server acted) and no;
  `Timeout` unknown and no; `BadResponse` yes, and the client could not
  use it; `BadStatus` something answered, the server when `source` is
  not `Nothing`, otherwise possibly an edge or a proxy. These are a
  table in the documentation, not readers of their own: the constructors
  already say them.
- Every error has a code, the one the Connect clients give it when the
  server stated none: an unstated failure's by the status table, and
  the client's own by what went wrong: a timeout `DeadlineExceeded`, a
  network failure `Unavailable`, a bad URL, header or `Any` `Internal`,
  a path value its template cannot match `InvalidArgument` (a server
  checking the value would say so), a request or an answer over its
  limit `ResourceExhausted`, an answer that is not the protocol's
  `Unknown`, a unary gRPC-Web answer with status 0 and no message or
  two `Unimplemented`, and any other answer that could not be used
  `Internal`. So a client timeout reads as `DeadlineExceeded` through
  `code`, while `cause` says no answer came. Code that acts on what the
  server said checks `source /= Nothing`: the client's codes and the
  inferred ones have server meanings too (an edge's bare 429 reads as
  `Unavailable`, a request over the write limit as `ResourceExhausted`).
- **Messages hold no value from the request or the answer**, beyond the
  message a server stated, so every one is safe to log: `timeout`,
  `network error`, `bad URL: the base URL holds a query or a fragment`,
  `bad URL: the browser could not read it`, `invalid header "<name>"`
  (its value left out), `path field "<field>" does not match
  <template>` (the value left out), connect-es's `message size <size>
  is larger than configured writeMaxBytes <limit>` and `… readMaxBytes
  <limit>`, `bad Any`, `bad response body`, and `bad response:
  <problem>` for an answer whose framing, content type or status is
  malformed, which names content types and trailers, never the body.
  The problem with a body that did not decode, or with a request `Any`
  that could not be written, is `protoError`, a `Proto.Error.Error` a
  program matches without parsing text; `Proto.Error.toString` of it
  can quote the rejected value, and so the answer's or the request's
  data. A message is written where the failure is found, so the wording
  is linked into every program that can meet the failure, whether or
  not it reads a message.
- The errors and their readers are a module of their own, `Rpc.Error`,
  as each type has its module (§5.2); `Rpc` keeps the alias `Error`, so
  annotations naming `Rpc.Error` compile. The runtime builds every
  error with `Rpc.Error`'s public builders, and no internal module holds
  a constructor, so an error a test builds and one the runtime gives are
  `==` when they state the same things.
- A response's body is read through the client's registry, so a JSON
  response holding an `Any` of a type the registry lacks is a
  `BadResponse` whose `protoError` is `UnregisteredType url`, found as
  the status-detail reader finds it (below); a `response_body` field is
  decoded apart from the answer's text so that its decoder's error, and
  the miss in it, reaches `protoError` unflattened.
- A `BadCall` or a `BadResponse` is never retried, whatever the
  policy's codes: a call that could not be made fails the same way
  again, and an answer that could not be used comes the same way. So a
  request over the write limit is not retried though its code is
  `ResourceExhausted`, nor an answer over the read limit, nor a 200
  that is not the protocol's answer.
- The answer over the receive limit (§5.1) arrived, but was dropped
  before it was decoded. connect-go and connect-node have the knob and
  connect-web does not, and the conformance suite tests it only for
  servers (§7); it is kept because an Elm program is not only a browser
  one (§1), and because server streaming will check each message of a
  stream against the same limit, as connect-go's does. Its code is
  `ResourceExhausted` and its message connect-es's, as for the request
  over the send limit, a `BadCall`; `cause` tells the two apart.
- **Error details are `List (Result Proto.Error.Error Any)`**, in wire
  order: `Any` is the type `google.rpc.Status` holds (§3.5), and a detail
  that cannot be read says why rather than vanishing, with the proto
  layer's own error (below). A detail problem never fails the status
  read: the code, message and source are kept. The three wire forms:
  - **A Connect body detail**, `{"type": <name>, "value": <base64
    binary>, "debug": <JSON, optional>}`: `value` is the message's
    binary, so it reads into `Ok (Any url bytes)` with no registry,
    `type.googleapis.com/` prefixed unless the name holds a `/`, its
    base64 in either alphabet, padded or not, held in the canonical form
    (checked on the text, so reading an error reaches no bytes code).
    `debug` is not read. A detail with no `type`, or whose `value` is not
    base64, is `Err (BadJson …)`, elm/json's error over the detail.
  - **A `google.rpc.Status` body detail** (transcoding: grpc-gateway,
    Envoy, Vanguard) is a proto3 JSON `Any`, converted to binary through
    the client's registry (§5.2): an `"@type"` the registry lacks is
    `Err (UnregisteredType url)`, or, under a lenient registry, `Ok` with
    the `Any` held as its JSON alone (§3.10), and a known type whose JSON
    is not its message, and an entry with no `"@type"`, `Err (BadJson …)`.
    The miss is found in the JSON decoder's failure after the fact: the
    only channel out of a `Json.Decode.Decoder` is `Json.Decode.Error`,
    and the `Any` decoder fails a type it lacks with the `Any`'s object
    as the leaf failure's value, which `Proto.Internal.Registry.unregistered`
    reads (its `"@type"`, not in the registry) for the detail reader;
    messages are for people, the value for programs. The public read is
    `Proto.Message.decodeJson`, which names the miss the same way. The
    detail reader calls the internal function rather than `decodeJson`
    over `Proto.WellKnown.any`, whose binary codecs would put the binary
    reader into every program that reads a failed answer (measured
    +4.3 KB gzipped on a minimal Connect JSON client, `codec=json`), so
    `Rpc.Internal.Status` reads `Proto.Internal.Registry`, the fourth
    internal module §3.1's rule 7 allows. The status is read
    without the registry where the protocol reads the answer, and its
    details again in the plan, by the reader the client holds:
    `withRegistry` installs the one that converts through the registry
    (`Status.completeDetails`), and a client given none holds one that
    reads each detail's `"@type"` alone and gives what the empty registry
    gives (`UnregisteredType` for a type URL, else the `BadJson` the
    conversion fails with), so a program that never sets a registry
    carries none of the conversion of an `Any` from proto3 JSON (about
    0.6 KB gzipped in a program whose messages hold no `Any`; `just
    pay-for-use-check` holds it). `withRegistry` given the empty strict
    table installs nothing, since that table reads as the client's own
    reader does. The client's data records whether
    `withRegistry` was called, so two clients differing in it compare
    unequal there before `==` meets the two readers.
    `Proto.ErrorDetails.registry` holds `google/rpc/error_details.proto`'s
    messages, which is what `UnregisteredType`'s documentation names as
    the fix for these details.
  - **gRPC-Web's `grpc-status-details-bin`**: a binary `google.rpc.Status`
    whose details are each `Ok`; a header that does not decode is one
    `Err (BadBinary …)` of `google.rpc.Status` standing for the whole
    list; a header that is not base64 at all is a `BadResponse` with code
    `Internal`, as a frame that does not parse is, since the text is part
    of the answer's envelope and holds no bytes to blame.
  Details a proxy stripped (Envoy forwards none over transcoding, §7)
  are `[]`, not a problem. Unpack one with `Proto.Any.tryUnpack` and the
  type's typed value (`Proto.ErrorDetails.badRequest`, or a generated
  one); there is no reader of typed details beside it (decisions.md:
  Error details as results). A call's trace names its detail problems
  (`detailProblems` in `Rpc.Trace.toJson`, each its
  `Proto.Error.toString`, and a count in `toString`), so
  a logged trace shows them without code.
- **`Proto.ErrorDetails`** is written by hand like `Proto.WellKnown`:
  Elm records and typed values of `google/rpc/error_details.proto`'s
  messages (`ErrorInfo`, `RetryInfo`, `DebugInfo`, `QuotaFailure` and
  `QuotaFailureViolation`, `PreconditionFailure` and
  `PreconditionFailureViolation`, `BadRequest` and
  `BadRequestFieldViolation`, `RequestInfo`, `ResourceInfo`, `Help` and
  `HelpLink`, `LocalizedMessage`), nested names flattened as the
  generator flattens them, and `registry` holding all of them. Not
  `google.rpc.Status`, which `Rpc.Error` reads. Its codecs are
  generated code adapted, so a program that never names it pays
  nothing. `just error-details-check`, in the gate, compiles it beside
  the module the generator gives for the vendored proto under the
  default options and fails on a difference in any message's fields, in the
  messages the two hold, or in what their codecs write and read
  (`conformance/README.md`, "Error details"); a failure is ported from
  the generated module by hand.

#### The proto layer's errors

`Proto.Error` is the one error type of the `Proto` modules, a leaf
that imports only elm/json, so every module below `Proto.Any` can
carry it: a message's codecs (`Proto.Message`) and the registry's
entries hold it, so a nested `Any`'s failure reaches the caller as it
was, never erased to a failure of the outer one.

A failure text the `Proto` JSON decoders write says what was expected and
never what was found (`Expecting an integer`, `Expecting distinct map
keys`): elm/json's `Failure` holds the rejected value beside its text,
and `Proto.Error.toString` prints it there, so the text repeating it
would show it twice and keep it out of reach of a reader that leaves
the value out. Every text is value-free so; an application that reports
a `BadJson` walks its path and texts (calling.md, "The codec"), and the
package ships no renderer of its own (decisions.md: Rpc.Error read
through views). A schema name (an enum's, a field's, a type URL the
registry knows) is not a value and may appear. A JSON `Any` whose
message does not decode fails again where its message did, under the
`Any` (under its `"value"` for a well-known type with a JSON form), so
the inner failure's path and text stand as any other failure's do,
rather than as one text quoting it.

```elm
-- Proto.Error
type Error
    = BadBinary Binary                  -- protobuf binary that is not the message
    | BadJson Json.Decode.Error         -- proto3 JSON that is not the message; elm/json's path locates it
    | TypeMismatch { expected : String, actual : String }    -- an Any unpacked as another type, both full names
    | UnregisteredType String           -- an Any's type URL the registry has no entry for

type alias Binary =
    { typeName : String                 -- the message decoded, outermost, a full name
    , reason : Reason
    , path : List ( String, Int )       -- (message full name, field number), outermost first
    , offset : Int                      -- the first byte that could not be read
    }

type Reason
    = Truncated | LengthOverrun | InvalidTag | InvalidWireType Int
    | MalformedVarint | IntOutOfRange | InvalidUtf8 | Unlocated
    | MissingRequired Int               -- reserved for proto2's required; never given yet
    | TooDeep                           -- a recursive message nested past 100 levels

toString : Error -> String              -- for a log, as Json.Decode.errorToString
```

- An operation that fails one way gives that way's own type, and one
  that fails several ways gives `Error`: `Proto.Binary.decode` gives a
  `Binary`, which lifts into `Error` as `BadBinary`.
- `Binary` is what the binary decoder can say for nothing on the happy
  path (§5.5): the reason, the path and the offset, built only as a
  failure unwinds. Field names are not in it: a decoder carries message
  names and field numbers, and `Proto.Descriptors` holds the names.
  `Unlocated` is the decoder's backstop, reachable only through a bug in
  its readers. `MissingRequired` is reserved: the generator reads proto3
  alone, so no decoder gives it, but a proto2 `required` field absent
  from binary is a failure protobuf-go reports, and naming it after the
  union is frozen would be a major (§8.3); it carries the field's
  number, and the path ends at the message that lacks it. `TooDeep` is
  a message nested past 100 levels of a cycle, as protobuf
  implementations refuse (§5.5). `Proto.Message.fieldNumbered` and `fieldNamed` find a
  field in a descriptor, so a program that keeps descriptors names a
  path entry's field in four lines; there is no walker over a `Binary`
  until a caller shows the output it wants, and `Proto.Error` stays a
  leaf (it cannot import `Proto.Descriptors` without a cycle).
- **The names.** A `Binary`'s `typeName` is the message the program
  decoded, the outermost. `UnregisteredType` carries what came off the
  wire, the `Any`'s type URL as `Proto.Any.typeUrl` gives it, and takes
  it alone, so it is bare. `TypeMismatch` is a record of two full names,
  `expected` (the type the program unpacked the `Any` as) and `actual`
  (the `Any`'s, as `Proto.Any.typeName` gives it), as Go's report of the
  same mismatch names them: two strings of one kind, told apart by the
  assertion words, where a name beside a URL was told apart by nothing
  but its field name. The `Any` in the caller's hand still has the URL.
  `BadJson` carries elm/json's error alone: its path locates the
  failure, and a type name would have to be plumbed from every caller.
- **Scrubbed of deep JSON.** elm/json keeps, in each `Failure`, the
  JSON the failing decoder ran on: for a read refused at the depth
  limit, everything below the level it stopped at (for a `Value`,
  `Struct` or `ListValue`, the whole value), and for a field given a
  deep value of the wrong type, the whole value. Printing it
  with `Json.Decode.errorToString` threw past about 2,000 (Firefox) to
  12,000 (WebKit) input levels. So every `BadJson` the runtime returns
  (`Proto.Message.decodeJson`, an answer's body and its error details,
  an `Any`'s conversion and `tryUnpack`) holds, in place of a failure's
  JSON nested more than 50 levels deep, the string `"(JSON nested more
  than 50 levels deep, left out)"`; paths and texts are kept
  (`Proto.Internal.JsonError.scrub`, a bounded walk that runs only on
  a failure). `Proto.Error.toString` scrubs a `BadJson` before printing,
  so one an application built prints too. An error from the
  application's own `Json.Decode.decodeString` with a generated decoder
  never passes through the runtime and is not scrubbed (decisions: "A
  union for `google.protobuf.Value`, one depth budget").
- **What each operation gives.**

  | Operation | Gives | Fails with |
  |---|---|---|
  | `Proto.Binary.decode`, `Proto.Message.decodeBinary` | `Result Binary a` | the report |
  | `Proto.Message.decodeJson`, `Proto.Any.fromJson` | `Result Error a` | `UnregisteredType` for an `Any` the registry lacks, else `BadJson` |
  | `Proto.Any.tryUnpack` | `Result Error a` | `TypeMismatch`, `BadBinary` |
  | `Proto.Any.toJson`, `Proto.Message.encodeJson`, `Proto.Json.Encode.encode`, `encodeWith` | `Result Error Value` | `BadValue { typeName, path, message }` for a value proto3 JSON has no form for (§3.5); for an `Any`, `UnregisteredType`, or the `BadBinary` of the `Any` that failed, at any depth, named by its own type, or `TooDeep` named `google.protobuf.Any` for one nested past 100 (§5.5); a JSON-alone `Any` that is not its message, `BadJson` (§3.10) |
  | `Proto.Json.Decode.any`, generated `decodeNoteWith` | `Json.Decode.Decoder` | elm/json's error, a registry miss named in its message |
  | `Rpc.Error.protoError` of a request that cannot be written (`badValue`, `badAny`) | `Maybe Error` | as `encodeWith` |
  | `Rpc.Error.details` | `List (Result Error Any)` | `UnregisteredType`, `BadJson`, `BadBinary` (above) |

  An answer whose body is not the response stays a `BadResponse`, an
  answer read but not understood, its `protoError` the error itself:
  `BadBinary` for binary, `BadJson` or `UnregisteredType` for JSON.
- `toString` holds every reason's text, one clause each, with the path
  innermost first and the offset: `Not a notes.v1.Note in protobuf
  binary: a string is not UTF-8, at byte 36, in field 1 of
  notes.v1.Revision in field 3 of notes.v1.Note.`

### 5.5 The binary wire format

`Proto.Binary` reads and writes protobuf's binary encoding over
elm/bytes: one `Codec a` per scalar and well-known type, holding both
directions, its default and whether a repeated field of it packs, and
a handful of field helpers that binary codecs are written with
(`merge`, `field`, `fieldInto`, `repeated`, `mapEntry`, `skip` to
read; `implicit`, `optional`, `present`, `list`, `listUnpacked`,
`dict`, `boolMap` to write; `mergeKeep` and `unknown` under
`unknown_fields=keep`). Generated code calls it; an application
meets `decode`, `encode` and `Decoder`. The generator writes binary
codecs against it under `codec=binary` or `codec=both` (§3.10), and
Connect's binary codec sends them (§5.3). It holds the codecs, the
message loop and the well-known types. The values as bytes are beneath
it in `Proto.Internal.Binary.Wire`, which knows no codec, field or
message: the varint, fixed-width and length-delimited reads and writes,
each read in its fast and its bounded form (below), the UTF-8 check, a
field's key and the skip of a value by its wire type, and a 64-bit
value as two halves with its decimal text.

- **A decoder knows its length.** elm/bytes has no end-of-input test,
  no position and no backtracking, so a decoder cannot find where a
  message ends: every read reports its width and the message loop
  counts down the message's length, which `decode` takes from
  `Bytes.width` and a nested message from its length prefix, read in
  place from the same input. `Proto.Binary.Decoder a` is opaque over
  the message's full name and two readers given that length (below),
  so the length stays plumbing and the representation can change
  without touching user code. It is defined in `Proto.Internal.Binary`,
  with what runs one, since `Proto.Message`, `Proto.Any` and
  `Proto.Registry` hold and run decoders and `Proto.Binary` builds them:
  each imports that module and none the other side, and the package
  site shows the internal name.
- **A decoder reads twice, only when it fails.** `decode : Decoder a ->
  Bytes -> Result Proto.Error.Binary a`. Each decoder holds two readers
  built by the same combinators: a fast one, which reads as protobuf
  does and says only whether the bytes are the message, and a locating
  one, which `decode` runs over the same input only when the fast one
  fails. The fast reader is what every message pays for; the locating
  reader is given the bytes left in the region it reads in (the input,
  a message, a packed run, a map entry), never reads past them, and
  builds the report as a failure unwinds: the message's full name (the
  generated `merge` passes it, and every nested decoder carries its
  own), the `Proto.Error.Reason` (§5.4), the fields it is in as (message full
  name, field number) pairs outermost first, and the offset of the
  first byte that could not be read. A read past the end of a region
  is `Truncated` at the top and `LengthOverrun` inside a region the
  input holds whole. The readers fail on the same inputs (a corpus
  test holds them to it, and to an independently made report for each
  failure); were they to disagree, the report is `Unlocated`, a bug. A
  failing input pays both passes: about twice a successful decode when
  the fast reader reads to the end before failing. The fast reader
  does not check a length against the bytes left before reading that
  many, so a cut input still reads to its end before failing: the check
  saved over 90 % on that failure and cost 4 to 5 % on a successful
  decode of a small message of strings (decisions: "The binary decoder
  reads twice").
- **Encoding is deterministic.** Fields go in field-number order; a
  field without presence is left out at its default (a float at `0` or
  `-0`; NaN is written), and so is a map entry's default key or value;
  a repeated scalar is packed unless declared `[packed = false]`
  (`listUnpacked`); a map's entries go in its `Dict`'s order, a
  `bool`-keyed map's `False` first. elm/bytes cannot tell an encoder's
  width without running it, so a nested message, a packed run or a map
  entry is encoded first and copied in after its length.
- **64-bit integers** travel as two unsigned 32-bit halves, held as the
  JSON codecs hold them: exact decimal text, or an `Int` (the `AsInt`
  codecs) that fails to decode outside ±(2^53 − 1).
- **Merge.** Fields are read in any order and the last of a singular
  field wins. A message field that arrives twice, or a oneof's message
  member set twice, is merged into the one read before it, as protobuf
  merges: `mergeFooBinary : Foo -> Decoder Foo` is `merge step finish`,
  which starts from `finish existing`, since a finish that only reverses
  lists gives back the state the step conses onto, and
  `decodeFooBinary = mergeFooBinary defaultFoo`. Repeated fields inside
  it are joined, a later map entry replaces the earlier one for its key
  (`insertBool` for a `bool`-keyed map). The well-known types held as
  Elm values merge as protobuf-go merges their messages: a `Timestamp`
  or a `Duration` field by field, its seconds or nanoseconds replacing
  the earlier one's (held as merged, not normalised, §3.5); a wrapper's value replaces the
  earlier one when present; a `Struct`'s members joined, a member of
  the same name replacing; a `ListValue`'s elements and a `FieldMask`'s
  paths appended; a `Value` replaced unless both hold an object or both
  a list, which are merged as a `Struct` or a `ListValue`; an `Any`'s
  type URL and value each replaced when present.
- **Unknown fields are skipped** by default, by their wire type, and so
  is a field of a wire type its declaration does not take, as
  protobuf-go files it under unknown fields rather than failing; a
  message read and written again loses them. A group, field number 0, a
  length past the end of its message, a varint longer than ten bytes
  and a `string` that is not UTF-8 fail the decode, each with its
  `Proto.Error.Reason`, whatever the option.
- **Unknown fields are kept under `unknown_fields=keep`**, for
  everything or for the messages its targets cover, in the record's
  `unknownFields_` (§3.2), as `Proto.Unknown.Fields`: a list
  of (field number, value) pairs, each value by its wire type (a varint
  or a fixed64 as two unsigned 32-bit halves, a fixed32 unsigned, a
  length-delimited value as base64), sorted by field number with
  arrival order kept within one number. That order is protobuf-go's
  `proto.Equal` order, and makes `==` the comparison: fields of
  different numbers in another order are equal, fields of one number in
  another order are not (to a schema that knows the field, that order
  is a repeated field's), an overlong varint equals its shortest form,
  and a length-delimited value compares as its bytes, so a nested
  unknown message with its fields reordered, or a packed run against
  the same numbers unpacked, is not equal. The merge is
  `Proto.Binary.mergeKeep`, given beside the step and the finish a
  table of the wire types each field number takes (a scalar's own; a
  repeated packable scalar's and 2; a message, map or length-delimited
  scalar 2) and the record's getter and setter (the setter a record
  literal under the merge steps' 64-field cap, `unknownFields_`
  counted). A field whose number the table does not take, or whose
  wire type it does not, is read as an unknown value and consed onto
  the record's fields, newest first; the finish turns them into
  canonical order, and is applied to the value read into first, as the
  generated finish is, so that a message merged into one already
  holding unknown fields puts the held ones first within each number.
  Both readers keep them, so the fast and the locating reader still
  fail on the same inputs. A message with none pays the table's lookup
  per field and one test of the field after the finish. They are
  written after the known fields (`Proto.Binary.unknown`, the
  encoder's last item), so a nested message's length includes them.
  The code lives in `Proto.Binary` but builds on its existing helpers
  and writes no record: Elm's optimized output names record fields by
  their use across every module a program loads, and a new use there
  would rename fields in every bundle, the option on or off. They
  reach generated messages alone: the messages the runtime holds as its
  own types (`Timestamp`, `Duration`, `FieldMask`, `Struct`,
  `ListValue`, `Value`, `Empty`, the wrappers and `Any`'s own two
  fields), map entries, `Proto.ErrorDetails` and the error bodies the
  protocols read skip them. An `Any`'s payload is kept as it arrived,
  unknown fields and all, until it is unpacked.
- **Strings are UTF-8, as the schema says.** proto3 requires a `string`
  field to hold UTF-8, and `Proto.Binary.string` checks it, failing the
  field with `InvalidUtf8`; so do a map's string keys, `StringValue` and
  an `Any`'s type URL, all proto3. Each string is read from its own
  slice of the input, since elm/bytes takes a byte that does not begin
  a character as the lead of four and would read a string ending on
  one past its end. elm/bytes does not check UTF-8 itself, so the
  bytes are checked after decoding, only when they hold a byte past
  ASCII: elm/bytes gives one UTF-16 code unit per ASCII byte and fewer
  units than bytes for any other, so a string as long as its bytes is
  ASCII and valid, and costs nothing more. A string with a multi-byte
  character costs about 8.5 ns a byte. proto2 and editions' `NONE`
  validation would read strings unchecked, but the generator accepts
  neither (decisions: "Strings are checked as the schema says").
- **`Any`**: `Proto.Binary.any : Codec Any` reads its type URL and
  binary and writes them back as they are, needing no registry; an `Any`
  always holds binary (§3.5), so a program that only speaks binary keeps
  no table, no JSON codecs and no `Proto.Timestamp` through an `Any`.
  `Proto.Any.tryUnpack` decodes the binary with the message's typed
  value; a failure is reported as `decode` reports one (§5.4's
  `Proto.Error`). One that arrives twice is merged field by field.
- **Depth.** A message on a cycle of references (through fields or
  oneof members) can nest without bound, and each level is a few frames
  of JavaScript stack, so deep enough input would overflow it (elm/bytes
  catches the overflow, and the report would say `Unlocated`). Reads
  are limited to 100 levels instead: every message that nests (§3.2:
  one that reaches a cycle, a `Value`, `Struct` or `ListValue`, or an
  `Any`) is a level, the outermost at 1, as protobuf-es and prost count
  messages (protobuf-go counts a map entry as a level too, and allows
  10,000). The merge carries the depth: `mergeNodeBinary =
  mergeNestedNodeBinary 1`; for a message on a cycle
  `mergeNestedNodeBinary = Proto.Binary.memo (\depth -> …)`, which makes
  the merges for depths 1 to 100 once, and for one on no cycle a
  function of the depth, made as a holder reads it. A field of a message
  whose merge takes the depth, of a message that nests, is read by
  `Proto.Binary.recursive depth …`, which reads it one level deeper and
  fails with `TooDeep` past 100, in the fast and the locating read
  alike. A message that does not nest generates the code it did. A
  chain of such messages is bounded by the schema, and the generator
  measures the longest chain (a cycle along it counted as its members
  once, a well-known type ending it) and warns past 100, the outermost
  counted (`types::deep_nesting`), since most protobuf runtimes refuse
  such a message: a chain whose messages nest is refused here too past
  100, and one whose messages do not is read to its end.
  The same budget counts each array and object of a `Struct`, `Value`
  or `ListValue`, a binary `Struct` or `ListValue` being one level and the
  `Value` holding it none, so 100 levels read the same in binary and
  JSON; a message that nests reads them on from its depth
  (`Proto.Binary.nestedStruct depth`, `nestedListValue`, `nestedValue`). An `Any` read
  from binary holds its message's bytes, unread, so it nests nothing
  there. Writing it as JSON converts it through the registry, and that
  counts the `Any`s as a read does: a generated encoder of a message that
  reaches an `Any` writes each field holding a message that nests one
  level deeper in the registry it is run with (`Proto.Json.Encode.deeper`),
  and an `Any` with `Proto.Json.Encode.any`, all counting from the
  message's depth, the registry's or 1, whichever is more, as the decoder
  starts it (`Proto.Json.Decode.registryDepth types`), so an `Any` held
  through any messages is counted where the read counts it. Each `Any`
  is a level, and an `Any` past 100 fails with
  `TooDeep`, named `google.protobuf.Any`, exactly where a JSON read of
  the same message refuses it. A JSON read counts the message inside an
  `Any` on from the `Any` (§3.2: a typed value built by
  `Proto.Message.initWith` or `initNested` starts its decoder at the
  registry's depth), so JSON is read against one budget of 100 through
  every `Any`. The binary read of the `Any`'s message
  starts its own count of messages at 1, since a binary read cannot be
  told a depth without a field in every decoder, and the write counts
  only `Any`s, so the messages inside an `Any` read from binary are
  limited to 100 of their own: what a binary read accepts writes as
  JSON within about 200 levels or fails. Writing is otherwise not
  limited (decisions: "A nesting depth limit on reads", "A union for
  `google.protobuf.Value`, one depth budget").
  The limit is defined once on each side: `Proto.Internal.Depth.limit`
  in the runtime, from which every comparison, table of readers and
  failure takes it (a read at depth `d` enters the level below only
  while `d < limit`, so the 101st level is the first refused), and
  `ir::nesting::LIMIT` in the generator, which the `types::deep_nesting`
  warning and the route checker (§4) use, each from its own starting
  point; `crates/elm-connect-gen/tests/lockstep.rs` holds the two equal.
  The number is written out for readers too, and a change of the limit
  changes them: the failure text (`Proto.Internal.Depth.tooDeepText`,
  which a test holds to the limit); the doc strings of `Proto.Json.Decode`,
  `Proto.Json.Encode`, `Proto.Binary`, `Proto.Value` and `Proto.Error`; `Code::DeepNesting`'s
  doc in `diagnostics.rs`; the calling guide's "Nesting depth", the
  generator guide's rows for messages that nest, `types::deep_nesting` in
  diagnostics.md, and this document (§3.2, §3.5, §4, §5.4, here); the
  corpus cases `depth_cycles` and `routes_query_depth`; the tests that
  pin the boundaries (`tests/Proto/DepthTest.elm`, `BinaryTest`,
  `BinaryCorpus`, `ErrorTest`, `RegistryTest`, `ValueTest`, and
  `crates/elm-connect-gen/tests/ir/nesting.rs` and `routes.rs`). Dated
  decisions and released notes keep the number they were written with.
  The 50 levels past which an error's JSON is left out
  (`Proto.Internal.JsonError`) is a separate number.

## 6. Generator

- Rust. One workspace: `elm-connect-gen` (library), `protoc-gen-elm-connect`
  (protoc plugin, reads `CodeGeneratorRequest` on stdin; it answers
  `--version` and `--help` without reading it, and run from a terminal
  with no arguments prints its usage), `elm-connect`
  (standalone CLI on `protox`, compiles `.proto` directly; no protoc).
- Output is produced from a typed Elm AST and a printer tuned to match
  `elm-format` (`elm-connect-gen::elm`). The conformance suite runs
  `elm-format --validate` on every golden file to keep that true.
  The printer is not Wadler-style: fixed rules choose
  one line or several per construct, laid out on a port of elm-format's
  own block model (text, tab stops, prefix, indent), and a corpus test
  holds the output to `elm-format --validate` and `elm make`.
- Options (`--elm-connect_opt=` or CLI flags): `int64=string|int` and
  `bytes=string|bytes` (both also with targets, below),
  `unbound_methods=implicit|error`, `streaming_methods=error|skip`
  (both also with targets), `codec=both|json|binary` (also with
  targets), `unknown_fields=drop|keep` (also with targets),
  `unknown_json_fields=ignore|reject`, `unknown_enums=drop|keep` (also
  with targets),
  `rename=<proto full name>:<Elm name>` (repeatable) and
  `module_prefix=`.
  As the plugin and the CLI take them: `int64` (§3.4; `--elm-connect_opt=int64=int`, or
  `elm-connect gen --int64 int`; repeated with targets), `bytes` (§3.4;
  `--elm-connect_opt=bytes=bytes`, or `elm-connect gen --bytes bytes`;
  repeated with targets),
  `unbound_methods` (§4;
  `--elm-connect_opt=unbound_methods=error`, or `elm-connect gen
  --unbound-methods error`; repeated with targets), `streaming_methods`
  (§3.8; `--elm-connect_opt=streaming_methods=skip`, or `elm-connect gen
  --streaming-methods skip`; repeated with targets), `codec` (§3.10, §4;
  `--elm-connect_opt=codec=json`, or `elm-connect gen --codec json`;
  repeated with targets),
  `unknown_fields` (§3.2, §5.5;
  `--elm-connect_opt=unknown_fields=keep`, or `elm-connect gen
  --unknown-fields keep`; repeated with targets), `unknown_json_fields` (§3.2, §3.3;
  `--elm-connect_opt=unknown_json_fields=reject`, or `elm-connect gen
  --unknown-json-fields reject`), `unknown_enums` (§3.3;
  `--elm-connect_opt=unknown_enums=keep`, or `elm-connect gen
  --unknown-enums keep`; repeated with targets), `rename` (§3.7; `--elm-connect_opt=rename=notes.v1.Note:Memo`,
  repeated, or `elm-connect gen --rename notes.v1.Note:Memo`, repeated),
  `module_prefix` (§3.1; `--elm-connect_opt=module_prefix=Api.Notes`, or
  `elm-connect gen --module-prefix Api.Notes`).
  The plugin parameter is comma-separated `key=value` pairs; an unknown
  key or value, or a key other than `rename` given twice, is an error,
  as is a `rename` without its `:` or one renaming a proto name twice,
  or a `module_prefix` that is not dot-separated Elm module segments,
  each an `options::*` diagnostic, all of a parameter's reported
  together.
- Targets. An option may take, beside its one `key=value`, any number
  of `key=<proto full name>:<value>`, each the option's value for one
  proto element (`int64=int,int64=notes.v1.Note.revision:string`; on
  the CLI the flag repeats, `--int64 int --int64
  notes.v1.Note.revision:string`). It is `rename`'s form: a proto full
  name holds no `:` and no `,`, so neither form is ambiguous, and one
  parser (`options::parse_setting`) reads both for the flag and the
  parameter. An option that takes targets is an
  `options::Targeted<T>`, its value for everything and its targets,
  and `T` declares the option's key, values, the kind of element it is
  a property of (`Targetable::ELEMENT`) and the kinds of element its
  targets name (`Targetable::KINDS`, that element and the kinds that
  hold one). `int64` and `bytes` are properties of a field and take
  targets naming a field, a message or a package; `unknown_fields` is a
  property of a message and takes targets naming a message or a
  package; `unknown_enums` is a property of an enum and takes targets
  naming an enum or a package, not a message, whose fields hold enums
  without keeping their numbers; `streaming_methods` and
  `unbound_methods` are properties of a method and take targets naming
  a method, a service or a package; `codec` is a property of a service
  and takes targets naming a service or a package, nothing finer, since
  a service's module is typed at one codec. Every option but
  `unknown_json_fields`, `rename` and `module_prefix` takes targets. The IR builder resolves every option the same way: as it
  builds an element of the option's kind it asks one function,
  `Builder::setting`, for the option's value there, given the element's
  full name and package (`ElementOption` says where the builder keeps
  the option), and the IR carries the result, which the emitter reads
  in place of the options. An option of fields also says how a value
  sets a field's `Holding` (`FieldOption`), the one slot each field
  carries for them; a message carries its `unknown_fields`, an enum its
  `unknown_enums`, a method its `unbound_methods`, a service its
  `codec`. A streaming method's
  `streaming_methods` is used where it is resolved: the method is
  reported, or left out with a warning, and built no further. An option
  of methods also says which methods it decides anything for
  (`MethodOption::applies`).
  - Coverage: a target covers what is inside its element. A field is
    inside its message, a nested message inside the message declaring
    it, a method inside its service, and a message or service inside its
    package. A package is inside no other:
    `notes.v1` and `notes` are separate `package` statements that share
    a prefix of their names, so a target `notes` covers what is
    declared in `notes` alone. A wildcard, `notes.*`, covers every
    package whose name is `notes.` and one or more further parts, not
    `notes`; it is `google.api`'s selector form, allowed only as the
    whole last part, and its reach is so written where it is used. It
    is a package-level target: an option takes it exactly when it takes
    package targets (`options::wildcard`, `check_targets`).
  - Precedence: the most specific setting wins. For a field: a target
    naming it, then its proto annotation (`jstype` for `int64`), then
    its message's target, each enclosing message's from the inside
    out, its package's, each wildcard covering the package from the
    longest prefix to the shortest, the value for everything, and the
    default. For a message: a target naming it, each enclosing
    message's from the inside out, then the same from its package's
    on; `unknown_fields` has no proto annotation. For an enum: a target
    naming it, then the same from its package's on; `unknown_enums` has
    no proto annotation either. For a method: a target naming it, its
    service's, then the same from its package's on; neither option of
    methods has a proto annotation. For a service: a target naming it,
    then the same from its package's on; `codec` has no proto
    annotation.
    `Targeted::resolve` is that order, given the element's full name
    and its package; the IR builder resolves each element once and the
    IR carries the result, which every emitter path reads.
  - Matching: a target is matched as a `rename` is (§3.7), by the same
    resolution of a full name against the same files, reaching only the
    generated packages; a package target names a generated package
    exactly, and a wildcard matches when a generated package is below
    its prefix. A message, service, package or wildcard target is a
    scope, accepted whether or not it holds anything the option changes;
    so is a `codec` target on a service left with no generated method.
  - Errors, all reported together with the parameter's other problems:
    an empty name or value, a `*` anywhere but as the whole last part,
    or a value the option does not take (`options::invalid_target`,
    `options::unknown_option`); a wildcard after a message or other
    element but a package (`options::invalid_target`); a wildcard that
    covers no generated package (`options::unknown_target`: the
    packages below its prefix are not generated, or its prefix is a
    generated package with none below it, which the wildcard does not
    cover); a target
    given twice for one element, with the same value or not
    (`options::duplicate_option`); a name that resolves to nothing
    generated (`options::unknown_target`, naming what it reaches in a
    package that is not generated, or the generated packages and either
    the packages below it by name, when it is a prefix of theirs, or the
    nearest generated name); a map field's entry message, which is no
    generated message (`options::unknown_target`, naming the map field,
    or for an option of messages the message that holds it, or for an
    option of enums the enum of its values, if any); a kind of
    element the option does not take (`options::invalid_target`: for
    `int64` and `bytes` an enum, enum value, oneof, service or method;
    for `unknown_fields` also a field, and the help of a target naming
    a member of the element the option is a property of, a field or
    oneof of a message here, names the element that holds it; for
    `unknown_enums` anything but an enum or package, a message too,
    the help naming the enum that holds a value, the enum a field or
    oneof member holds, or the enums a message nests, and a map entry's
    help the enum of its values; for `streaming_methods` and
    `unbound_methods` a message, field, oneof, enum or enum value, a
    message's help naming the generated methods that take or return
    it; for `codec` a method, field, message, oneof, enum or enum value,
    a method's help naming the service that holds it); a method the option decides nothing for
    (`options::invalid_target`: a unary method for `streaming_methods`,
    one with a `google.api.http` rule for `unbound_methods`); and a
    field whose generated code
    the option does not change, that is whose Elm type and codecs are
    the same under each of its values (`options::invalid_target`: for
    `int64` any field whose values are not a 64-bit integer or its
    wrapper, a map whose keys alone are 64-bit among them; for `bytes`
    any field whose values are not `bytes` or a `BytesValue`). That
    last check compares what the emitter gives under each value, so it
    follows the code.
  - The header records each target after the option's value, in
    proto-name order, as the `rename` entries are recorded
    (`int64=int, int64=notes.v1.Note.revision:string`), a wildcard as
    written (`int64=notes.*:int`), and `elm-connect check` reads them
    back; its regenerate command quotes a wildcard target for the
    shell (`--int64 'notes.*:int'`). A conformance case sets options with an
  `options.txt` holding that parameter, and a case whose parameter has
  problems expects them as its `diagnostics.txt`.
- The CLI's `--include-imports` flag, named after buf's: the CLI also generates every
  imported file that declares a message or enum the requested packages
  refer to, through fields and method types, transitively (a file
  generated is generated whole, so its own references count too), bar
  `google/protobuf/*` (the runtime's). A package such a file declares is
  generated from those files alone, not whole as a requested package is
  (§3.1): an import used only for its options, such as
  `google/api/client.proto`, `field_behavior.proto` or the googleapis
  files the CLI embeds for `google.api.http`, contributes nothing,
  rather than a `Google.Api` module of some thirty unused types,
  `HttpRule` among them, in every API that imports one. A service is
  never referred to, so an imported file of services
  alone is not generated either (`crates/elm-connect/tests/generate.rs`).
  The plugin cannot do the same under `buf generate --include-imports`,
  which sends every import as a file to generate: there it skips only
  the embedded googleapis files. Off by default, so the CLI generates
  what protoc and buf generate from the same files (§3.1). It is the
  CLI's driver choosing the generate set, not a generator option:
  protoc and buf choose it themselves, and the plugin cannot widen it.
  The corpus cannot set it (`options.txt` is the plugin parameter), so
  `crates/elm-connect/tests/generate.rs` covers it.
- Diagnostics carry spans from `SourceCodeInfo` and render in the style
  of Elm's compiler, each under a code. The codes, what each reports and
  its escape are listed in [`diagnostics.md`](diagnostics.md), which a
  test (`crates/elm-connect-gen/tests/catalogue.rs`) holds to the
  generator's own list.
  A help that names an option writes it as the reader gave it: a flag
  under the CLI (`--streaming-methods skip`), a parameter under the plugin
  (`streaming_methods=skip`), from `Options::spelling`, which each binary sets.
  The plugin has no proto sources, so no snippet: it names each site
  as `path/to/file.proto:3:9` from the request's `SourceCodeInfo` before
  the message, and lists the sites with their labels when there are
  several; the CLI renders snippets.
  The CLI's compile errors are protox's, rendered as protox renders them
  and not in the catalogue, but a file or import found on no include
  path, which is `input::file_not_found` with a help naming the include
  paths searched and any that does not exist, rendered as the
  catalogue's other problems are, under the header and above the
  pointer to the catalogue: at the import statement, with its snippet,
  for a missing import, and at the file, without one, for a file named
  on the command line.
  The `naming::reserved_*` checks (§3.8) are errors: what they report
  would not compile, and an error at generation names the proto element
  and the escape where the Elm compiler's error would name neither.
  A diagnostic is an error, failing the run, or a warning, reporting
  what an escape left out (§3.8) without failing it: rendered the
  same way with miette's warning styling (`⚠`), and returned by the
  library as `Generated::warnings` beside `Generated::files`, or, for
  a failed run, as `Failure::warnings` beside `Failure::errors`.
  Warnings and errors are independent findings: a run reports every
  warning it found whether or not it fails. Both binaries print a run's
  problems as one report (`diagnostics::report`): one lead line for the
  whole run, `elm-connect has 1 error and 2 warnings for the input
  protos` (only the kinds present, errors first; the subject is the
  input protos, the options, or both; an error's `×` when there is an
  error, a warning's `⚠` otherwise), then the warnings under
  `warnings:` and the errors under `errors:`, each section only when it
  has a problem, each problem rendered on its own as the corpus shows
  it. The errors come last, so that the end of the report is what
  failed. The CLI prints a successful run's report when it has warnings
  and a failed run's always, then the pointer to the catalogue; the
  plugin prints a successful run's to stderr and sends a failed run's
  whole report as the response's `error`, printing nothing else. A warning an error of
  the same run causes is left out: a module inside a package module
  reported as `naming::reserved_module`, or the derived name a refused
  rename of a package or service leaves in place, gets no module-name
  warning (`naming::runtime_namespace`, `naming::shadowing_module`).

## 7. Conformance

The harness is `conformance/cases/` and the
`conformance` test of `elm-connect-gen`, described in
`conformance/README.md`. A case pins its warnings, if any, in
`expected/warnings.txt`, rendered as `diagnostics.txt` is, beside its
modules or its `diagnostics.txt`.

- `conformance/cases/<case>/input/*.proto` and `expected/*.elm`. A test
  regenerates and diffs, the patch of the version on each module's
  header line read as a placeholder, `0.2.X` (§8.4); a second test runs
  `elm make` over all expected output against the runtime at the repo's
  version; a third runs `elm-format --validate`.
- The plugin replays the corpus as protoc runs it
  (`crates/protoc-gen-elm-connect/tests/plugin.rs`): the built binary is
  sent each case's `CodeGeneratorRequest` on stdin, and its response must
  carry the expected modules, or the errors in `error`, and its stderr
  the warnings either way. protoc sends no sources, so its rendering
  names the proto elements; it is compared with the generator's own
  without sources and, by problem code, with `diagnostics.txt` and
  `warnings.txt`.
- Route fixtures: a JSON file of `(template, request) → (path, query,
  body)` expectations, checked against the generator's parser. A
  server-side implementation can consume the same file, so the two
  ends can prove agreement without sharing code.
  They are `conformance/routes/` (layout in
  `conformance/README.md`): `routes.proto` gives the request messages and
  the rules, since a request's JSON names fields by JSON name and the
  rule by proto name, and only the schema joins them; each fixture names
  a method and binding, repeats the rule (verb, template, body) and
  gives the request as proto3 JSON and the expected path, query pairs
  (percent-encoded, in order) and body. They cover http.proto's own
  examples, percent-encoding (`/` as `%2F` in a single-segment variable,
  kept by `**` and multi-segment ones, reserved characters, UTF-8),
  query names, value forms and omission (scalars, enums, 64-bit
  integers, bytes, repeated fields, presence, well-known types, nested
  messages, oneofs), typed path values, custom methods and verbs,
  bodies (`*` without nested path fields, a field sent whole, an unset
  field), and the implicit route of a method without a rule (`binding`
  and `rule` `null`; the expected headers carry
  `Connect-Protocol-Version: 1`, §4, §5.3).
  Both ends are checked: in Rust against a reference built on
  prost-reflect's proto3 JSON parser and field presence, independent of
  the JSON walk the runtime does, and in Elm by replaying each fixture
  through the request a call's plan builds with a transcode client
  (`Rpc.toRequest`'s, before it refuses a path value its template cannot
  match, which the fixtures print too), the call built by the
  generated service module and its binding chosen with
  `Rpc.Call.viaBinding` (a fixture naming a binding the method lacks fails
  rather than falling back to the implicit route). Bodies compare with
  `null`s and defaults dropped.
- Property tests, in two layers. Elm fuzz tests
  (`tests/Proto/JsonFuzzTest.elm`, `tests/RpcFuzzTest.elm`, fuzzers in
  `tests/Fuzzers.elm`) check laws of the runtime alone: each proto3
  JSON codec round-trips across its type's whole range (32- and 64-bit
  integers past 2^53, floats with their special values, bytes in both
  base64 alphabets, timestamps of years 1 to 9999, durations to
  ±315,576,000,000 s, field masks, enums, maps, repeated fields,
  `Struct`, `ListValue`, `Value`), decoders accept the other forms
  proto3 JSON allows, the generated codecs of `routes.proto` leave out
  defaults (a default message is `{}`; `{}` decodes to it, and
  `encode (decode (encode x)) == encode x`), and the request built over
  Transcode keeps structural laws (a path segment percent-decodes to its
  field's value, a field bound in the path is in neither the query nor
  a `*` body, a body field is not in the query, the URL holds only
  unreserved characters, escapes and its delimiters). The second layer
  is the route fixtures' machinery run on requests the Rust test samples
  for every binding of `routes.proto` from a fixed seed (strings needing
  escapes, integer bounds, floats' special values, unset and empty
  messages, repeated and map fields, wrappers at their defaults,
  well-known types): the reference gives each one's HTTP request,
  written as Elm data at test time (`tests/Generated/Routes/`, as the
  codec round trips' samples are) and replayed through the request a
  call's plan builds as the fixtures are, which also runs the generated decoders and encoders
  on prost-reflect's proto3 JSON (written with and without defaults,
  under JSON and proto names). Neither layer proves a server agrees: the
  samples are not sent live, the second layer is only as right as the
  reference's reading of http.proto and proto3 JSON, and a float's text
  in a path or query is held to one form (ECMAScript's, which proto3
  JSON does not require). Timestamps are sampled whole and to the
  millisecond, the microsecond and the nanosecond, so that each length
  of fraction is printed. A sample that fails is a
  finding, not a case to exclude; `-0` is the one value the codec laws
  hold apart, since it is written as `0` (§3.4).
- Codec round trips: the corpus's expected modules
  are compiled and diffed, never run, so a construct built wrong (a
  wrong key, combinator, default or omission) passes once blessed.
  `conformance/codec/codec.proto` (with `other.proto`, a second package)
  holds every construct the codecs handle, one per message, and a
  message nesting them all: every scalar kind, `optional`, repeated
  fields, a map of every key kind, a oneof of scalar, `int64`, enum,
  message, `Empty`, `Value`, `Timestamp` and wrapper members, `json_name`
  overrides, a nested message and enum, a message recursive directly and
  through a list, a map and a oneof, `Any`, `Struct`, `ListValue`,
  `Value`, the other well-known types and every wrapper, and references
  across packages. The Rust test (`crates/elm-connect-gen/tests/codec.rs`)
  samples each message with the route properties' sampler from a fixed
  seed, plus each oneof member and the scalars' bounds and special
  values by construction, and prost-reflect writes each sample in three
  forms: canonical (defaults left out), with defaults written, and under
  proto names with an unknown field in every message object. The
  samples become Elm data with what the encoders must write back,
  prost-reflect's canonical form but for one difference the design
  allows: a float without presence received as `-0` is written as `0`
  (§3.4); an `Any`'s packed message comes back as it arrived. The test writes
  them, with the modules generated from the protos under the default
  options, `int64=int`, `bytes=bytes`, `unknown_fields=keep` and
  `unknown_json_fields=reject`, into
  `tests/Generated/` on every run (`just tests-gen`); none of it is
  committed, since the corpus already shows a change to the generator's
  output in review and the fixed seed makes the samples the same each
  run. `tests/Codec/RoundTripTest.elm` decodes every form with each set's
  generated decoder, re-encodes it and compares the JSON structurally,
  numbers by value (under `unknown_json_fields=reject` the form with an unknown
  field must fail instead), then checks what each option changes. Its known
  gap: the sampler is the generator's own reading of the descriptors
  and the oracle is prost-reflect's, so a misreading both share passes,
  and a value prost-reflect cannot write is not sampled (a `DoubleValue`
  or `FloatValue` holding NaN or an infinity, which it writes as
  `null`; an `Any` without a type URL).
- Binary round trips, over the same samples: the test also writes each
  sample's protobuf binary, deterministic where prost-reflect's is not
  (a map's entries in the order of the Elm `Dict` holding them, a
  `bool`-keyed map's `False` first; each
  `Any`'s packed message re-encoded the same way and a kind-less `Value`
  given `null_value`), and checks that prost-reflect reads each back as
  the sample. The protos are generated under `codec=both` (also with
  `int64=int`, with `bytes=bytes` and with `unknown_fields=keep`, also
  with targets dropping some messages') and `codec=binary`, and
  `tests/Codec/BinaryRoundTripTest.elm` decodes every sample's binary
  with the generated decoder and re-encodes it to the same bytes, with
  unknown fields of every wire type appended and without (where the
  message keeps them, re-encoded with them, by field number); a tree of
  kept and dropped messages carrying unknown fields at every level
  writes back each one's as its own setting says
  (`tests/Codec/UnknownFieldsTargetsTest.elm`); a message holding a
  kept and a dropped enum in every placement, read from binary and
  from JSON with a number neither declares, writes back the kept
  enum's numbers alone (`tests/Codec/UnknownEnumsTargetsTest.elm`, on
  the corpus case `unknown_enums_targets_default`); where the set
  has JSON codecs, the value read from binary writes the JSON the value
  read from JSON writes, and the value read from JSON encodes to the
  same bytes; an `Any` read from JSON and written back from binary is
  converted through the registry the table builds (the packages' and
  the well-known types', `binaryJson` in the samples). Byte identity with
  bytes prost-reflect reads is the oracle that prost-reflect reads what
  the encoders write. An older schema, `codec.proto` with every
  odd-numbered field left out but each oneof's last, is generated under
  `unknown_fields=keep`, and `tests/Codec/UnknownRoundTripTest.elm`
  reads every sample's binary with it, writes it, and reads that with
  the full schema: the value read is the sample, and its bytes the
  sample's.
- The protobuf conformance suite: protobuf's `conformance_test_runner`
  (v32.0-rc2, as bufbuild/protobuf-conformance builds it) drives
  `conformance/protobuf/`, an Elm worker over the Elm generated under
  `codec=both`, `unknown_fields=keep` and `unknown_enums=keep` from the
  suite's `test_messages_proto3.proto`, with an
  oracle independent of prost-reflect: protobuf's own parsers. The
  messages are generated twice, under the default `unknown_json_fields` and under
  `unknown_json_fields=reject`: a JSON case of the plain category is read with
  the second, as it expects a parser's default, failing on an unknown
  key or enum name, and one of the ignore-unknown category, and every
  binary input, with the first. Each generation's
  registry is `Proto.Registry.unionAll [ Proto3.registry,
  Proto.WellKnown.registry ]`, set explicitly, since a generated
  registry holds its own package's messages alone (§3.10); an `Any` of
  a type it lacks fails to parse and to serialize, as the suite
  expects. Protobuf
  binary and proto3 JSON run in and out, every way between them, 1,468
  cases; JSPB, text, proto2 and editions are answered skipped. The cases
  it fails are `conformance/protobuf/failure_list.txt`, each group a
  design choice the suite disagrees with (a key
  written twice read as its last value, §3.4); the testee is generated
  with `unknown_fields=keep` and `unknown_enums=keep`, the options that
  conform, so unknown fields and unknown enum numbers are written back;
  no fix candidate (an
  input the JSON decoders accept and the specification refuses) has
  remained since 2026-10-25.
  `just protobuf-conformance` is
  opt-in, outside `check` and `live`, and CI runs it only when
  dispatched.

### Live verification

The corpus and the route fixtures prove what is generated and what
request a call becomes; the live suite proves that a server accepts
that request and that the runtime reads its answer, over the HTTP path
(`Rpc.task`, `send`, `sendTraced`, retries, timeouts,
`withCredentials`, trackers, the error reader and the transcoding
request builder), which unit tests cannot run. It has five parts:

1. **Runner**: one example API, one server answering it over
   Connect and transcoding from one process, and a headless runner
   that drives the compiled runtime from Node over ports.
2. **Connect conformance suite** (`connectrpc/conformance`): a Node
   wrapper makes the runner a client under test, with
   a config declaring what is supported (unary, the JSON codec,
   HTTP/1.1, no compression, GET for idempotent methods). Streaming is
   declared unsupported rather than known-failing; the binary codec and
   gRPC-Web each run under a config of their own.
3. **Transcoding live tests**: a table of calls against the server
   asserting path, query, body, response and the `google.rpc.Status`
   error body, reusing the route fixtures' expectations where they
   overlap. A case's config names the client's registry, `"registry":
   "empty"` (the default, as a client starts), `"errorDetails"`
   (`Proto.ErrorDetails.registry`), `"build"` (the build's packages
   and the well-known types, which a case calling over JSON with an
   `Any` in its messages needs, as an application would) or
   `"lenient"` (the empty registry made lenient, §3.10). Each case
   reading a `google.rpc.Status` body's details runs three times: with
   `"errorDetails"` its details read and unpack, with the empty
   registry they are `UnregisteredType` with their type URLs, the code
   and message kept, and with `"lenient"` they are read as JSON alone
   and unpack to the same typed values, no problem traced. A Connect
   body's and gRPC-Web's details are read with the empty registry,
   their binary needing none. The runner writes a read detail as proto3
   JSON through its own table, whatever the client's (one held as JSON
   alone unpacked with its `google.rpc` typed value and written as
   that value), and a problem as `{"unregisteredType": url}` or
   `{"invalidDetail": {"type", "reason"}}`.
4. **Examples**: `examples/notes/` holds a browser application over
   either protocol and a walkthrough, and the README's snippets live
   in it, so CI compiles them.
5. **CI**: a `live` job on Ubuntu, built with the
   runner and given its caches with the examples.

Decisions:

- The server is Go: connect-go and Vanguard, the canonical Connect
  stack, whose transcoder is the likeliest one in front of a Connect
  service. connect-go v2 and Vanguard v0.5 mount side by side
  (`connecthttp.Mount`, `vanguard.Mount`); Vanguard serves the rules
  alone, and a method without one is reached on its Connect route,
  which is the implicit route (§5.3).
- buf generates the example, so the plugin runs under buf for real:
  googleapis is a module of the example's workspace, its files reach the
  plugin as imports only, and nothing is generated for them. `just
  live-gen` also generates the Elm under `buf generate
  --include-imports` (`buf.gen.include-imports.yaml`) and checks it
  gives the committed files, so the googleapis files that only carry
  `google.api.http` are not generated when asked for either (§3.1).
- The protos generation reads are vendored, not
  fetched: googleapis' few files the example imports
  (`examples/notes/third_party/googleapis/`) and the conformance suite's
  (`conformance/live/suite/proto/`), each exported once with `buf export`
  at the commit the Buf Schema Registry pinned and refreshed by `just
  protos-refresh`. Fetched, they would depend on the registry being
  up whenever buf's cache is cold, a developer's first run or CI's
  after a pin changes; vendored, `buf generate` needs no network
  (decisions.md: Vendored protos for the live suite).
- HTTP/1.1 only, without TLS: elm/http cannot choose a protocol, and a
  browser handles the rest.
- The runner sends through its own `XMLHttpRequest` over `node:http`
  (`conformance/live/xhr.mjs`), the subset elm/http uses, with a
  browser's whole-exchange timeout; it hides no response header and
  reports each exchange, so a case can assert what went over the wire.
- `just live` is not part of `just check`, which needs neither Go nor
  the network; CI runs it as its own job.

The live suite (`conformance/live/`, layout in `conformance/README.md`): the
example API and server under `examples/notes/`, the runner (`Live.elm`,
a dispatch table per service, `run.mjs`) and the smoke suite
`cases/notes.json`, which runs every method over both protocols, the
error reader's four sources (a Connect body, a `google.rpc.Status`
body, `grpc-status` headers, a bare status) with `ErrorInfo` and
`BadRequest` details decoded from each body, timeouts (a
`Timeout`, the server never answering first), retries,
Connect GET (with the client's and the call's headers) and `maxGetUrl`,
percent-encoded path values, `viaBinding`
in and out of range, and `sendTraced`, `send`, `task` and
`taskFromRequest` (a header rewritten between `Rpc.toRequest` and it,
seen on the wire on every retry).

The Connect conformance suite: `connectconformance`
v1.0.7, fetched from its GitHub release with its SHA-256 pinned per
platform (a Go `tool` dependency would have put the suite's modules in
the example server's `go.mod`), runs its reference server and
`conformance/live/conformance.mjs`, which reads the suite's
`ClientCompatRequest`s with the JavaScript protoc-gen-es generates, makes
each call through the runner with the Elm protoc-gen-elm-connect
generates from the same protos (`streaming_methods=skip`; the three streaming
methods are its only warnings; the protos are v1.0.7's, vendored in
`conformance/live/suite/proto/`), and reports what the runtime gave. The
config (`conformance.yaml`) selects 40 test cases: basic success,
`Unimplemented`, every error code, Connect's mapping of a bare HTTP
status, error metadata, duplicate metadata, Unicode messages, deadline
propagation, a timeout, Connect GET and cancellation. The proto-codec
suites (unexpected and empty answers, error end-streams) do not apply.

- Calls go through the pure halves (`Rpc.toRequest`, elm/http,
  `Rpc.readStringResponse`), which give an application the answer's headers, and
  are run again through `Rpc.sendTraced`, whose `Trace` gives them
  split into headers and trailers. 40 of 40 pass through the halves, 39
  through `sendTraced`; `known-failing.txt`, for what fails whichever
  way, lists none.
- Cancellation is live: `Client Cancellation/unary/cancel-after-close-send`
  becomes an envelope with `cancelAfterMs`, the runner sends the call
  under a tracker and issues `Rpc.cancel` that long after, records the
  cancellation itself as an application does, and reports whichever
  outcome comes first, so the race of §5.2 is reported once.
  The smoke case `connect cancel` does the same through `send`, and
  asserts the exchange was aborted.
- Known failing through `sendTraced` only (`known-failing-send.txt`):
  `cancel-after-close-send`: `sendTraced` and `task` ignore the tracker,
  so the runner refuses to cancel a call sent so rather than report it
  cancelled while it runs on. `Basic/unary/success`, `Connect with
  GET/success`, `Duplicate Metadata/unary/success` and `unary/error`, and
  `Errors/unary/error-with-metadata` assert the answer's headers and
  trailers; they pass through `sendTraced`, whose `Trace` carries
  them, and would fail through `send` and `task`, which do not
  give them (§5.2).
- A transport failure is reported to the suite as an error, `Timeout`
  as `deadline_exceeded`: the wrapper's reading of the runtime's
  `Timeout` cause, as a Connect client gives its own deadline.
- The receive limit is declared (`supportsMessageReceiveLimit: true`):
  the wrapper applies a request's `message_receive_limit`
  with `withReadMaxBytes` (0 is no limit) and reports the answer over
  it, a `BadResponse`, by its code, `resource_exhausted`. v1.0.7 has no client-mode case that relies on
  it (its one such suite, Server Message Size, tests servers over the
  `proto` codec), so the count stays 40; the live suite's `readMaxBytes`
  cases in `cases/notes.json` run the knob against the example server
  over Connect and transcoding. The suite has no client feature for the
  send limit; the `writeMaxBytes` cases there show a refused
  call sends nothing, and a GET's limit counts the JSON before
  it is percent-encoded.
- The binary codec has a run of its own (`conformance-proto.yaml`, `just
  live-proto`): the same suite under `CODEC_PROTO`, through the halves
  and with `sendTraced`, each envelope's `codec: "proto"` set from the
  suite's request and the result read back from `okBinary` and
  `detailsBinary` (§5.3, the binary codec). The suite runs its error-body
  cases (unexpected and empty answers, error end-streams) only when the
  `proto` codec is listed, so it selects 56 test cases to the JSON run's
  40. 56 of 56 pass through the halves and 55 through `sendTraced`,
  which fails `known-failing-send.txt`'s cancellation case;
  `known-failing-proto.txt` lists none. Its three error-body cases
  without an explicit code (`missing-code`, `null-code`,
  `unrecognized-code`) pass since a Connect body without a code the
  protocol names takes the HTTP status's code (§5.4).
Transcoding live tests: the example server also serves the
route fixtures' `routes.v1.Routes` under Vanguard, each method echoing
the request Vanguard decoded, and `conformance/live/routes.mjs` sends
every fixture through the runtime with its binding. It checks (a) the
request against the fixture (verb, path, query pairs as sent, body
compared as the fixtures' own checks compare it, a fixture's headers),
(b) HTTP 200 and the echo equal to the fixture's request, both read as
proto3 JSON (a field without presence at its default left out, one
with presence kept when set, 64-bit integers as strings, enums by name,
bytes, durations and timestamps in one form), and (c) the runtime's
`ok` equal to the echo. `cases/transcode.json` adds the error bodies as
they go over the wire. Found, and recorded in
`conformance/live/known-divergent-vanguard.json`, where the run asserts
Vanguard's answer so that a change either way is noticed:

- `routes.proto` cannot be served whole: `GetMessage`'s first and third
  bindings are both `GET /v1/messages/*`, and `UpdateMessage` and
  `UpdateMessageWhole` share `PATCH /v1/messages/{message_id}`. Vanguard
  refuses the second route; the server serves each refused binding on a
  second transcoder under `/layer/1`, and its fixture runs there. The
  fixtures join http.proto's separate examples into one rule; a client
  can follow it, no router can serve it.
- A `google.protobuf.StringValue` set to `""` is sent as `label=`, which
  Vanguard rejects (it quotes a wrapper's value for protojson only when
  non-empty). Vanguard's bug; it accepts `maybe_name=` for a plain
  string. The empty `FieldMask`, sent as `update_mask=` (the fixture
  "an empty update mask is sent as an empty parameter"), is rejected
  the same way. The fix for both (connectrpc/vanguard-go#208) was merged
  upstream on 2026-10-16 and is in no release yet; v0.5.0 is pinned.
- A path variable under an unset message is sent as the field's
  default (§5.3), and Vanguard accepts
  `/v1/typed/0/false/KIND_UNSPECIFIED/0/0`; it reads
  `inner` and `inner.deep` as set and empty where the request left
  them unset. Neither end is wrong: a path segment sets its field and
  every message on the way, and no path leaves them unset.
- An unset body field sent as `{}` reaches the server as a set, empty
  message. Neither end is wrong: the wire has no other form for it.

Also seen, not a divergence: with `body: "*"` the runtime sends
`"sub": {}` for a message whose only field the path holds, which the
fixtures' comparison drops.

Examples: `examples/notes/elm/` is a browser
application (`Main.elm`) that lists, creates, edits with an update
mask, archives and deletes notes, and shows each error's code, message,
source and details (`google.rpc.BadRequest` and `ErrorInfo` by type,
read with the runtime's `Proto.ErrorDetails`), with a toggle
between the two protocols. Every call goes through one function,
`Api.rpc`, the wrapper §5.1 describes. It reuses the generated
tree the runner compiles, `examples/notes/elm/generated`, whose drift
`just live-gen` checks. The server's `-static` flag serves the page and
the API from one origin; `just example-notes` builds and runs both. The
walkthrough (`examples/notes/README.md`), the root README and the `docs/`
guides quote it:
each Elm, proto, JSON or YAML block names the file it is from in its
fence (a `region` comment pair, consecutive lines, or `excerpt` for lines
in order from a generated file), `examples/check-snippets.sh` checks
every one in `just check`, and `just live` compiles the application and
`src/Snippets/`, the README's and the guides' examples the application does not
contain. A snippet that computes something, the update mask's, has
tests in the example's `tests/`, which `just check` runs against the
generated notes modules. The service-module snippets of §2.1 and §4 are illustrations:
they elide (`…`) what the generated module spells out, and §4's is
pinned by the `services` case's expected output. Not verified: the
application is driven by hand in a browser, not by the live suite; the
calls it makes are the suite's.

CI: the `live` job caches Go's modules and
build cache, npm's downloads, Elm's packages and the `connectconformance`
binary, each keyed on the files that pin it (`go.sum`;
`package-lock.json`; the `elm.json`s; `fetch-conformance.sh`), and
Envoy's release, keyed on `conformance/live/envoy/envoy-version`, and
runs `just live`, which builds the example.

grpc-gateway: the example server mounts grpc-gateway
v2.34.0 under `/gateway` beside Vanguard, in front of the same service,
and `just live` runs the transcode cases of `cases/notes.json` (`run.mjs
--protocol transcode`; they make the notes they delete, so they run
alone), `cases/transcode.json` and the route fixtures against it
(`--prefix /gateway`), each fixture's divergence recorded
in `conformance/live/known-divergent-gateway.json` as Vanguard's are in
`known-divergent-vanguard.json`, with a reading and the answer the run
asserts.

- The gateway proxies over gRPC, as one deployed in front of a gRPC
  service does: generated with `protoc-gen-go-grpc` and
  `protoc-gen-grpc-gateway` (`generate_unbound_methods=true`, so a
  method without a rule is served at its implicit route), registered
  over a `grpc.NewClient` connection to the server's own address, where
  connect-go serves gRPC; the server accepts HTTP/2 without TLS for it.
  connect-go's gRPC handler sends a service error with its details, and
  the gateway writes it as a `google.rpc.Status` body: the error cases
  pass unchanged. Calling the service in process
  (`Register…HandlerServer`) would skip the hop but needs the errors
  translated by hand, which is not what a deployment does.
- The gateway runs with its defaults (`runtime.NewServeMux()`), as a
  deployed one most likely does; where an option changes an answer, the
  reading says so.
- protoc-gen-grpc-gateway refuses two bindings with one verb and path
  template in a service ("duplicate annotation"), so `routes.proto`
  cannot be generated whole: `UpdateMessageWhole` is left out of
  `buf.gen.gateway.yaml` (buf's `exclude_types`) and generated alone,
  standalone, by `buf.gen.gateway-apart.yaml`, onto a second gateway mux
  under `/gateway/layer/1`. Templates that differ but match the same
  paths, `GetMessage`'s `GET /v1/{name=messages/*}` and `GET
  /v1/messages/{message_id}`, are both generated, and the mux tries the
  binding registered last first, so the fixture for the first is
  answered by the second. Neither end is wrong: no router can serve that
  rule whole.
- grpc-gateway keeps a `google.protobuf.FieldMask` query value's paths
  as written, so the JSON form the runtime sends (`mask=displayName`)
  reaches the service as a path no field has; the gateway is wrong by
  proto3 JSON. Two fixtures fail with it, with `UNKNOWN`: the
  well-known types in the query, and `UpdateResource`'s `update_mask`.
- A single-segment variable holding `/` (`%2F`) is not found: the
  gateway's default unescaping mode splits the decoded path. The gateway
  is wrong by http.proto; `UnescapingModeAllExceptReserved`, which it
  documents as the next default, serves the fixture.
- As under Vanguard, a path value under an unset message and an unset
  body field sent as `{}` reach the service as set, empty messages.
- Where the gateway agrees with the fixtures and Vanguard does not: a
  `StringValue` set to `""` and sent as `label=` is accepted, and the
  empty `FieldMask` sent as `update_mask=` reaches the service as an
  empty mask, which the gateway (v2.34.0) does not fill from the body
  as it fills one that is not sent.
- Where the two transcoders differ beyond the fixtures, each known file
  holds the same probes, requests the runtime does not make, with that
  transcoder's answer: an unknown query parameter (Vanguard 400,
  grpc-gateway drops it), a verb a path has no route for (405 against
  501, both `UNIMPLEMENTED` in a `google.rpc.Status` body), and `PATCH`
  without an update mask, which grpc-gateway fills from the body's
  fields (its `allow_patch_feature`, AIP-134's implied mask, applied for
  the service). Neither is wrong in any of them.
- Also seen, not a divergence: the gateway writes every field, an unset
  message as `null` (in an error's details too), which the runtime reads
  as unset, and passes the gRPC response headers on as
  `Grpc-Metadata-*`.

Envoy: `just live-envoy` (part of `just live`, and of CI's `live` job)
runs Envoy 1.40.0's gRPC-JSON transcoder through func-e, which mise
pins, in front of the example server, calling it over gRPC
(`conformance/live/envoy/envoy.yaml`; the walkthrough is
`docs/envoy.md`). Two listeners differ only in `convert_grpc_status`:
the transcode cases of `cases/notes.json`, `cases/transcode.json` and
the route fixtures run against the one that writes a
`google.rpc.Status` body, and `cases/envoy.json` against Envoy's default,
the error in `grpc-status` and `grpc-message` headers with no body,
which the runtime reads as `GrpcHeaders`, without details.

- Envoy reads the rules from a descriptor set buf builds from the
  example's protos, so no binding is served apart:
  `known-divergent-envoy.json` has `servedApart: null`, and `routes.mjs`
  runs every fixture at the root without reading the server's layers.
- Envoy passes a request no method matches, or one with a query
  parameter naming no field, to the server untranscoded, where the
  server's own transcoder would answer; the config sets
  `reject_unknown_method` and `reject_unknown_query_parameters`, so
  Envoy answers them (404 and 400, plain text). The canned answers of
  the cases are reached past Envoy, at the server (`run.mjs --origin`).
- Envoy's default `url_unescape_spec`, `ALL_CHARACTERS_EXCEPT_RESERVED`,
  leaves `%2B` and `%3A` encoded in a multi-segment variable, against
  http.proto; the config sets `ALL_CHARACTERS_EXCEPT_SLASH`, which
  agrees.
- A verb and path registered twice (the two pairs above) are marked
  ambiguous by Envoy's path matcher and served by neither binding, with
  no warning: five fixtures get 404. Envoy is wrong to stay silent; no
  router can serve that rule whole.
- Envoy answers the `HEAD` binding with its JSON body after the
  headers, which Node's HTTP parser refuses, so the runtime reports
  `NetworkError`. Envoy's bug by RFC 9110.
- As under the others, a path value under an unset message reaches the
  service as a set, empty message.
- Where Envoy agrees and another does not: an empty `StringValue` as
  `label=`, the empty `FieldMask` as `update_mask=`, and a `FieldMask`
  in the query in its JSON form.
- Also seen: Envoy writes its own HTTP/1.1 reason phrase, `Unknown` for
  a status it has no name for, which becomes the message of an error
  that states no status; and the header-only form carries no details.

gRPC-Web: `just live-grpcweb` (part of `just live`) runs
`cases/grpcweb.json` against the example server, where connect-go
serves gRPC-Web, and
`just live-envoy` runs the same cases against a third Envoy listener
whose gRPC-Web filter turns each call into gRPC to the server. Both pass
every case, with the same code, message and detail bytes as the
Connect proto-codec cases for the same faults: connect-go answers a
unary error trailers-only (`GrpcHeaders`), Envoy in a trailers frame
(`GrpcTrailers`), and the cases accept either. Vanguard and
grpc-gateway have no gRPC-Web leg: the example server answers a gRPC-Web
call at its procedure path with connect-go before Vanguard's routes, and
grpc-gateway serves REST alone. The Connect conformance suite's gRPC-Web
client cases (`conformance-grpcweb.yaml`: unary, protobuf binary,
HTTP/1.1, no compression) select 85; 73 pass through the halves and 83
through `sendTraced`. Status 0 with no message or two passes, as a
`BadResponse` whose code is `Unimplemented`, and
`known-failing-grpcweb.txt` lists nothing.
`known-failing-grpcweb-halves.txt` lists the twelve cases that
assert trailers, which a gRPC-Web answer carries in its body, where the
halves do not read them and `sendTraced` does (§5.3); `sendTraced`
fails the two cancellation cases of `known-failing-send.txt`, as over
Connect.

What is verified live, against connect-go, Vanguard, grpc-gateway
and Envoy: every method of the example API over Connect and
transcoding, and over gRPC-Web against connect-go and Envoy, from

Node in CI (transcoding under all three transcoders) and by hand from
the example in a browser (under Vanguard); `task`, `send`, `sendTraced`,
retries, timeouts, `withCredentials`, trackers and Connect GET; an
answer's headers and trailers reaching the application through the
halves and the `Trace`; the error reader's four sources with details;
the transcoding request builder on every route fixture, under all three
transcoders; the error reader's header-only form against Envoy; the Connect conformance suite's unary JSON cases, and its gRPC-Web cases;
`taskFromRequest` with a rewritten request; and cancellation, through
the halves and through `send` (§5.2). Not live: `response_body`
(§5.3). The notes example serves verification, which makes it too
much to learn from first; small examples for learning from are on the
roadmap.

## 8. Compatibility and versioning

### 8.1 One version

- The Elm package (`elm.json`) and the three crates (the Cargo
  workspace's version) carry one version number and are released
  together, under one git tag: the bare version, `1.2.3`, without a
  `v`, because the Elm package index requires a release's tag to equal
  its version.
- A release's magnitude is the largest any surface needs (§8.3). Elm
  computes the runtime's magnitude from its API diff and enforces it at
  publish, so the runtime can be no lower than that; when the generator
  alone needs a minor or a major, the runtime's number is pushed up on
  purpose through `Proto.Version` (§8.2), whose new value is an
  addition Elm counts as a minor, and whose removed values are a major.
- Why lockstep: generated code and the runtime are halves of one
  program that reach an application by two channels, and the only
  pairing worth supporting is one the gate has compiled together. One
  number makes that pairing obvious to a user (make them match) and to
  the compiler (§8.2); independent numbers would need a compatibility
  table, and a CI matrix to keep it true.
- Before 1.0.0, both carry the same `0.x` number (`0.2.0` now). Elm
  checks the number only at publish, which requires `1.0.0` for a
  package's first release, so the package and the crates move to
  `1.0.0` together at its first publish. Until then an application
  takes the runtime from this repository at the matching tag.
- The agreement is tested (`crates/elm-connect-gen/tests/lockstep.rs`):
  the workspace's version is `elm.json`'s, and the corpus's header
  placeholder (§8.4) is that release's.

### 8.2 The compatibility sentinel

- The runtime's `Proto.Version` exposes an opaque type, `Generated`,
  and a value of it per released minor it compiles the code of: `v0_2`
  now. Every generated
  module imports it and defines, after its imports,

  ```elm
  {-| The elm-connect release this module was generated for: a compile error here means the runtime package is from another release.
  -}
  elmConnectVersion_ : Proto.Version.Generated
  elmConnectVersion_ =
      Proto.Version.v0_2
  ```

  naming the value of the release that generated it,
  `v{major}_{minor}` of the generator's version
  (`elm_connect_gen::SENTINEL`, derived from `CARGO_PKG_VERSION` at
  build time). This is protobuf-go's `protoimpl.EnforceVersion` and
  swift-protobuf's `ProtobufAPIVersion_N` in Elm: a mismatch is a
  compile error at a line that names the problem, before any codec
  disagrees at run time.
- The trailing underscore marks the name as the generator's own, as it
  does a recursive message's wrapper (`Node_`, §3.2): a derived value
  name drops underscores when casing, and only the reserved-word escape
  adds one, so no proto name derives to `elmConnectVersion_`, and a
  `rename` to a value cannot end in `_` (`options::invalid_rename`,
  §3.7).
- A value is added at every minor release, and every value of a major
  is kept until the next major removes them all. So a runtime newer
  than the generated code, within its major, compiles it; an older
  runtime fails with Elm's own error, "The `Proto.Version` module does
  not expose a `v0_2` variable", and the module's documentation says
  what that means: regenerate with the generator matching the package,
  or install the package version the generated code names. Before 1.0
  a minor may change what generated code looks like, and the runtime
  keeps only the values of minors whose code it compiles: 0.2 changed
  how methods are built and what a call's type carries (§4: its routes,
  then its codec), so it exposes `v0_2` alone, and code generated by
  0.1 fails on its `v0_1` rather than on a type mismatch deeper in. A
  minor's value names the release, not each change in it: changes made
  while 0.2 is unreleased keep `v0_2`, since no generated code of an
  earlier 0.2 shape was ever published. 1.0.0 exposes `v1_0` alone, and from then on a major keeps
  every minor's value.
- The sentinel is strict: generated code names the release that
  generated it, not the oldest runtime it could run against, so the
  ordinary gate, the corpus compiled against the runtime of the same
  commit (§7), proves exactly the pair that ships (decisions.md: One
  version, in lockstep, and a strict sentinel, which records the looser
  variant).
- `crates/elm-connect-gen/tests/lockstep.rs` tests that `Proto.Version`
  exposes the value `SENTINEL` names (from 1.0 on with every earlier
  value of its major) and no other, and that every expected module of
  the corpus names it.

### 8.3 The surfaces and their promises

Within a major version:

- **Generated code to runtime.** Enforced by the sentinel (§8.2): a
  pairing it admits compiles.
- **Generated code to user code.** Regenerating the same protos with
  the same options gives code the same application compiles against:
  the same modules, types, constructors, record fields and values, at
  the same types, plus possibly new definitions.
- **Wire behaviour.** What a call sends and how its answer is read is
  pinned by the route fixtures, the conformance corpus and the live
  suite, the Connect conformance suite among it (§7). A fix that makes
  a wrong encoding right is a patch, though it changes what is sent.
- **The runtime's namespaces are the runtime's.** Any release, a minor
  or a patch one included, may add modules named `Rpc.*` or `Proto.*`.
  A generated module there (`naming::runtime_namespace`, §3.1) is the
  user's risk: a later release's module of the same name makes every
  import of it ambiguous, and that is not a break of this contract.
- **The CLI's and the plugin's options, and diagnostic codes.**
  Additive: options, values and codes are added, and none is removed or
  changes meaning. A diagnostic's text, help and rendering are not a
  contract.
- **The runtime's types: opaque or frozen.** Every type generated code
  builds is opaque, built by functions and read by accessors, so it can
  grow within a major by new modifiers and accessors, and code
  generated by an earlier minor keeps compiling: `Proto.Message.Message`,
  `Proto.Enum.Enum`, `Proto.Method.Method`, and the descriptor trees,
  the `Descriptor` of `Proto.Message`, `Proto.Field`, `Proto.Enum`,
  `Proto.EnumValue` and `Proto.Method` (§3.9), with `Rpc.Call`,
  `Proto.Any.Any`, `Proto.Descriptors.Descriptors` and
  `Proto.Registry.Registry`; so are the types an application builds to
  send or the runtime gives, `Rpc.Protocol.Protocol`,
  `Rpc.Client.Client`, `Rpc.Retry.Retry`, `Rpc.Trace.Trace` and
  `Rpc.Body.Body`. `Proto.Method.Method` and
  `Proto.Message.Message` are aliases of unions in
  `Proto.Internal.Method` and `Proto.Internal.Message`, the descriptor a
  type parameter, so that what another runtime module must read from
  them can be added later without a major: an opaque union of the
  public module turned into an alias is one, so the change came before
  the first publish. The records an application
  builds or reads with record syntax are frozen within a major:
  `Rpc.Request.Request`, `Rpc.Response.Response` (which `Rpc` also
  names `Rpc.Request` and `Rpc.Response`) and `Proto.Error.Binary`.
  A new knob goes where §5.1 routes it: a protocol's on `Protocol`, a
  client's on `Client`, a retry's on `Retry`, a call's on `Call`. The
  codec tags `Rpc.Json` and `Rpc.Binary` have no values and gain none.
  The public unions are
  frozen within a major, since users match on them exhaustively:
  `Proto.Field.Cardinality` (with `CardinalityRequired` reserved for
  proto2), `Kind` (whose `KindEnum` holds the enum's descriptor and
  `KindMessage` the message's full name, §3.9), `Scalar`, `Behavior` (with
  `BehaviorUnknown Int` holding a number this release does not name, so
  that naming it later is a minor), `Proto.Method.Idempotency`,
  `Rpc.Code`, `Proto.Error`'s `Error` (`BadBinary`, `BadJson`,
  `TypeMismatch`, `UnregisteredType`; a new way a message cannot be
  read is a `BadBinary` reason or elm/json's error, and a new way an
  `Any` fails is one of the two it already has) and `Reason`
  (`Truncated`, `LengthOverrun`, `InvalidTag`, `InvalidWireType`,
  `MalformedVarint`, `IntOutOfRange`, `InvalidUtf8`, `Unlocated`, with
  `MissingRequired` reserved for proto2's `required` fields, so that
  reading proto2 can ship as a minor, and `TooDeep`, a message nested
  past the binary decoder's depth limit), and `Rpc.Error`'s `Cause` (`BadCall`, `NetworkError`, `Timeout`,
  `BadStatus`, `BadResponse`: what happened in the HTTP exchange, which
  has no other outcome; a new way a call cannot be made is a `BadCall`'s
  message, and a new way an answer cannot be used is a `BadResponse`'s)
  and `Source` (with `ConnectEndStream` reserved for server streaming,
  which reads a status from there, so that it can ship as a minor;
  `GrpcTrailers`, reserved as well until gRPC-Web read a unary answer's
  trailers frame, is given now). `Rpc.Error.Error` is opaque, so a new
  fact about an error is a new reader, a minor (§5.4).
- **The `elm-connect-gen` crate.** Published so that `cargo install`
  builds the binaries; its API is not covered by this contract and may
  change in any release, as its crate documentation says.

### 8.4 Provenance

- The first line of a generated module names the exact version that
  wrote it: `-- Generated by elm-connect 0.2.0 from notes.proto. Do not
  edit; regenerate instead.` It is provenance for bug reports, as every
  peer generator writes, and nothing checks it; `elmConnectVersion_` is
  what the compiler checks. A file whose name holds a control character,
  which would end the comment early, is `input::file_name`.
- The second line records the options the module was generated with:
  `-- Options: int64=int, module_prefix=Api`, or `-- Options: defaults`
  (`elm_connect_gen::OPTIONS_PREFIX`, `Options::recorded`). Each option
  not at its default is written as the plugin parameter writes it,
  `key=value`, in the order §6 lists the options, a `rename`
  once per entry in proto-name order, joined by `, `. An option at its
  default is left out, so an option added in a later release changes no
  header that does not use it, and a header from before it reads as its
  default. A line of its own, rather than more of the first, leaves the
  first line's `from` list, which `check` and `gen` match stale files
  by, as it was. Neither side of a `rename` nor a `module_prefix` can
  hold `, ` or a newline, so the list splits back unambiguously. `check`
  reads it (§8.5); a module without it was written by a release whose
  header did not record options.
- The conformance corpus's expected modules carry a placeholder on
  that line, the major and minor version with `X` for the patch: `-- Generated by
  elm-connect 0.2.X from ...` (`elm_connect_gen::HEADER_VERSION_PLACEHOLDER`,
  derived beside the sentinel's name), and in their doc comments' links
  into the repository at the release (`.../blob/0.2.X/src/Proto/Any.elm`,
  `elm_connect_gen::placeholder_version`). Their tests put it in place of
  the version before comparing, and `just bless` writes it, so a patch
  release leaves them alone. A minor or major release still re-blesses
  each, for the header's minor and the `elmConnectVersion_` line, which
  is real code the harness compiles. The other committed generated
  trees keep the real version: the notes example's, which is what a
  user sees and whose drift `just live` fails on (and `just check`, for
  the modules of `routes.proto`, which the route test compares with the
  placeholder in place of the version), and the Eliza example's; every
  release regenerates them.
  The live suite's and the protobuf testee's generated Elm is not
  committed: their recipes write it on every run.

### 8.5 The drift check

- `elm-connect check` takes exactly `gen`'s arguments and
  options, generates in memory, and compares with the tree under
  `--out`: a module whose file is missing, a file whose content differs
  (printed as a unified diff, its sides labelled with the real path, `(on
  disk)` and `(generated)`), and a stale file, an `.elm` file under
  `--out` whose first line is the generated-file notice above naming a
  proto file the run generated from, but which generating no longer
  gives. Files without the notice are left alone, since an application
  may keep its own modules in the same directory.
  A generated file whose notice names none of the run's protos is left
  alone too: two `gen` runs may share an `--out` (two APIs, or one
  package under other options), and each run's check would otherwise
  call the other's modules stale. Matching the notice's `from` list is
  smaller than a `--stale=report|ignore` flag and needs no choice from
  the user; its cost is that a module whose protos were all removed
  from the command line is no longer reported, which a regenerate into
  an emptied directory catches. The notice names each proto by its path
  under the include directory, so `check` must be given `gen`'s `-I`
  too, or every module differs on its first line. `gen` deletes nothing;
  after writing it warns on stderr about each stale file by the same
  rule, and says how many modules it wrote.
  `check` tells three cases apart. When a module that differs or is
  stale records other options on its second header line than the run's
  (§8.4), it names each option that differs, as a flag, with its value
  on disk and in the run, and prints the `gen` command with the check's
  files, `-I`, `--out` and `--include-imports` and the options on disk,
  instead of diffs: with other options nearly every line can differ,
  and the diff would hide the cause. A module that records no options is
  not compared by them. Otherwise, when every difference is in the
  header lines or the `elmConnectVersion_` line and names another
  version, it prints one message naming the version that generated the
  tree and its own, and says to regenerate. Otherwise the tree is out of
  date: it prints the diffs and says to regenerate. It exits 0 when the tree is
  current, 1 on drift, and 2 when it cannot tell: bad arguments, an
  error generating, an unreadable directory (`gen` exits 1 on an error).
- The plugin cannot check, since protoc writes its files. With protoc
  or buf, run `elm-connect check` on the same protos and options, or
  regenerate and `git diff --exit-code` the output.

### 8.6 Elm compilers

- Elm 0.19.3 is the development target; 0.19.0, 0.19.1 and 0.19.2 are
  checked in CI. A CI job per earlier release installs the
  official Linux binary (checksum pinned) and runs
  `conformance/compile-with.sh`, which compiles the runtime package (with
  `--docs`) and every case's expected output against a copy of the
  harness set to that release. Nothing the 0.19.3 output needs is refused
  by an earlier release so far. Decoders for messages with more than eight
  fields use the runtime's pipeline helpers rather than `map8` chunking.
- The same job runs the runtime's and the notes example's Elm tests,
  fuzz tests included, with elm-test-rs under that release
  (`conformance/test-with.sh`, `just test-with`), the example from a
  copy of its `elm.json` set to the release. Under 0.19.1 and 0.19.2
  only: elm-test-rs's runner package (`mpizenberg/elm-test-runner` 6)
  requires Elm 0.19.1 or later, so 0.19.0 cannot run the tests, and is
  held to the compile.
- What CI checks, all told: `just check` on Linux and macOS (formatting,
  clippy, the Rust tests with the corpus, the plugin's replay and the
  lockstep test, the runtime's build and Elm tests, the README's
  and the guides' excerpts, zizmor, gitleaks, `cargo deny` and `cargo package`), with
  the toolchain mise pins, which is the crates' `rust-version`; `just
  live` on Linux (§7); and the job above per earlier Elm release.

### 8.7 Releasing

A release is a commit on `main` tagged with its bare version (§8.1),
and what `.github/workflows/release.yml` builds and publishes from that
tag. The maintainer makes the commit and pushes the tag; the workflow
does the rest, and refuses a tag whose commit skipped a step it can
check.

A release cycle has two named commits, and the version lines change
in no other:

1. **`Open <version>`**, the first commit after a release (or, before
   1.0, the first commit that needs a new sentinel), sets `main` to the
   next release's version. `just release-open <version>` sets the
   Cargo workspace's version, its `elm-connect-gen` dependency,
   `Cargo.lock`'s entries for the three crates and `elm.json`'s
   version, and for a minor or major adds the `Proto.Version` value
   (§8.2): before 1.0 and at a major it replaces the previous values,
   from 1.0 on within a major it is added after them. It commits
   nothing, and prints what to run next: `just bless` for a new
   sentinel, `just live-gen` and `just eliza-gen`, whose committed
   Elm names the version in its header, and the gate.
   `tests/lockstep.rs` fails until the numbers agree, in the gate and
   again in the release workflow. The maintainer commits all of it as
   `Open <version>`. When a cycle opened as a patch turns out to need a
   minor, `just release-open` again, committed as **`Reopen as
   <version>`**, does the same visibly; it withdraws the unreleased
   value the cycle's Open added.
2. **`Cut <version>`** holds the release's notes. `just release-cut
   <version>` runs `just changelog-fold <version>`: the fragments under
   `changelog.d/`, one per change since the last release, become a
   `## <version>` section of `CHANGELOG.md` with the date, below
   Unreleased, and are removed. The fragments are raw notes written
   change by change; edit the section into the release's notes, for a
   reader deciding whether to upgrade. When the edit condenses them,
   the section links the commit before the fold, which holds the notes
   verbatim. The commit changes `CHANGELOG.md` and `changelog.d/` alone,
   and lands on `main` by pull request like any other; its merge is
   the commit the tag goes on. The section is published as the GitHub
   Release's text.
3. From 1.1 on, before the tag: check out the last release's tag beside
   this commit, compile its corpus's expected output against this
   commit's `src/` (`conformance/compile-with.sh` with the harness's
   source directories pointed there), and run `elm diff <last tag>`,
   whose magnitude must not exceed the release's (§8.1). Code generated
   by the last minor must compile against this runtime (§8.3). This
   step stays manual; a CI job for it is on the
   [roadmap](roadmap.md).
4. Tag the Cut's merge on `main` with the bare version, `git tag
   1.2.0`, and push the tag.

`main`'s version is therefore always the next release's, set by its
Open, and the cut changes no number. Elm versions cannot carry a
pre-release suffix (§8.1), and the sentinel must differ from the last
release's as soon as a change to the shape of generated code lands
mid-cycle, so the number cannot wait for the cut (decisions.md:
Releases open and cut by commit).

`scripts/release-check.sh` holds a range of commits to this, and CI
runs it on every pull request's commits (`just release-check
<base>..<head>` locally; `just check` runs it on `HEAD`):

- a commit that changes the version line of `Cargo.toml` (the
  workspace's `version` or the `elm-connect-gen` dependency's),
  `elm.json`'s `"version"`, or `src/Proto/Version.elm` is named `Open
  <version>` or `Reopen as <version>`;
- an `Open` or `Reopen as` commit leaves those lines naming its
  version, and `Proto.Version` exposing that version's value;
- a `Cut <version>` commit changes only `CHANGELOG.md` and files under
  `changelog.d/`, adds `CHANGELOG.md`'s `## <version> — ` section, and
  cuts the workspace's version.

A contributor's pull request therefore never touches a version line;
the check says so, naming the commit, if one does.

What the tag runs (`.github/workflows/release.yml`), in order:

5. `verify`: the tag equals the workspace's and `elm.json`'s version,
   the tagged commit is on `main`, `CHANGELOG.md` has the tag's
   section and a commit named `Cut <version>` is among the commits
   since the previous tag (merged ones included, since the Cut reaches
   `main` through a merge), the lockstep test passes, and `cargo
   package --workspace --locked` packages the crates from the tagged
   tree. `build`, beside
   it, builds both binaries for six targets, each on a runner of its
   own platform, `x86_64-unknown-linux-musl`,
   `aarch64-unknown-linux-musl`, `x86_64-apple-darwin`,
   `aarch64-apple-darwin`, `x86_64-pc-windows-msvc` and
   `aarch64-pc-windows-msvc` (musl so the Linux binaries run on any
   distribution), runs each binary once (its `--version`, then `gen`
   and `check` on a small proto), and packs one archive per target,
   `elm-connect-<version>-<target>.tar.gz` (`.zip` on Windows), holding
   the two binaries, `LICENSE-MIT`, `LICENSE-APACHE` and
   `THIRD_PARTY.md`.
6. Once both are green, the maintainer approves `publish` under the
   `release` environment. It writes `SHA256SUMS` over the archives,
   attests the archives and `SHA256SUMS`
   (`actions/attest-build-provenance`, verified with `gh attestation
   verify`), and creates the GitHub Release with them and the CHANGELOG
   section as its notes; a `0.x.y` tag makes a pre-release, and
   produces nothing else. From `1.0.0` on, two more jobs wait behind a
   second approval once the Release exists: `crates` publishes
   `elm-connect-gen`, then `protoc-gen-elm-connect` and `elm-connect`,
   to crates.io, and `elm` runs `elm publish`, which checks that the tag
   on GitHub names the commit being published and that the tree
   matches it, then builds the package's documentation again and
   compares it with the copy the package index serves, failing on any
   difference. The comparison confirms the index stored what the job
   built; it is `elm publish`'s own checks that tie the package to the
   tag. Two approvals rather
   than one, so the Release can be looked at before the registries,
   which have no undo, receive anything.

A `workflow_dispatch` run on any branch rehearses the workflow:
`verify` and `build` run, the archives are kept as the run's artifacts,
and nothing is created. With `rehearse_gate` set, on `main`, one empty
job runs under the `release` environment, so the approval prompt can be
seen working.

What protects a release:

- A tag ruleset covers tags matching `[0-9]*.[0-9]*.[0-9]*`: once
  pushed, such a tag cannot be moved, force-pushed or deleted, and the
  ruleset has no bypass, so it holds for the maintainer too. Creating
  one is not restricted by the ruleset; only the maintainer has push
  access.
- The `release` environment requires the maintainer's review before any
  job under it runs, and accepts only tags matching the same pattern
  and the `main` branch. `main` stays listed after the first
  rehearsal: every change to the workflow is rehearsed from `main`
  before a tag depends on it, and the jobs that publish anything run
  only on a tag push, so a run from `main` can build, keep artifacts
  and ask for approval, and nothing more.
- Every job that reads the source checks out the tag afresh, without
  persisted credentials, and the workflow uses no caches, so nothing an
  earlier run left behind reaches a release. Each job holds only the permissions it
  needs, and only the jobs under the environment can write.
- The binaries are built with exactly the workspace's `rust-version`,
  which the workflow reads from `Cargo.toml`, and with `--locked`, so
  with the dependency versions `Cargo.lock` pins and CI tests.

Releases come from `main`: the work is iterated there until it is
ready, the Cut folds the CHANGELOG, and the tag is pushed. There are no
release branches and no release-candidate tags, and the workflow holds
to that: `verify` refuses a tag whose commit is not on `main`, and the
tag pattern takes no suffix. An Elm package version is a bare
`MAJOR.MINOR.PATCH`, so a `1.0.0-rc.1` could carry binaries and crates
but never the package; the `0.x` line is the candidate line instead,
each `0.x.y` tag a pre-release on the same path `1.0.0` takes. A
candidate build with no version spent is a `workflow_dispatch` run on
`main`: its archives are the run's artifacts. A release branch would
become necessary only if a `1.x` ever needed patches beside a `2.x`
([roadmap](roadmap.md#release-branches)).

When a release fails: a tag is never moved, so a fix goes forward,
under the next patch version, with its own commit and tag. Rerunning
the workflow on the same tag recreates nothing that exists: a GitHub
Release is made once, and `publish` fails rather than replace one.

crates.io: the three crates' first versions, `0.1.0`, are published by
hand once, from the checkout of the `0.1.0` tag, with a short-lived
token scoped to publishing. Trusted Publishing is then configured on
crates.io for each crate, naming this repository, `release.yml` and the
`release` environment, and from `1.0.0` on the `crates` job publishes
with a short-lived token crates.io issues to that workflow run. crates.io has no
unpublish, only yank: a published version stays.

## 9. Open questions, collected

Two questions are open. The settled ones are recorded with their
reasons in [decisions.md](decisions.md).

- **Qualifying elm/core's names in an affected module.** A type or
  constructor named like one of elm/core's that its module uses
  unqualified is `naming::reserved_name` (§3.8); the runtime's types
  are always written qualified. Qualifying the library names in that
  module would generate working code instead, but it makes a module's
  text depend on what its package declares, and a `rename` already gets
  past the clash.
- **Importing the runtime's modules under an alias.** Generated code
  refers to every runtime module qualified in full
  (`Proto.Field.CardinalitySingular`, §3.9). An import alias would make
  the generated source smaller than the builders alone do (decisions.md:
  Descriptor trees built by functions).

## 10. Out of scope but recorded

What 1.0 leaves out, and what may come after it, is in
[roadmap.md](roadmap.md), each item with whether it would be a minor or
a major release.
