# HTTP transcoding

Over `Rpc.Protocol.transcode`, a call is sent as the REST request its
method's `google.api.http` rule describes, for a server behind
grpc-gateway, Envoy's gRPC-JSON transcoder or Vanguard. This page says
what the runtime sends, what it reads back, which server options it
works with, and where the transcoders it is tested against differ.
The `google.api.http` grammar and the other documents involved are
listed in [specs.md](specs.md).

What the live suite checks, it says so; the rest comes from the
transcoders' documentation and source, cited by option name so it can be
looked up. The live suite runs connect-go v2.0.2 behind Vanguard v0.5.0
and grpc-gateway v2.34.0, both with their default options, and behind
Envoy 1.40.0's gRPC-JSON transcoder with the config
[envoy.md](envoy.md) walks through
([`conformance/README.md`](../conformance/README.md)).

## What a call sends

A call goes over its rule's binding: the rule's own, or with
`Rpc.Call.viaBinding n` one of its `additional_bindings`. The request
is the binding's verb; the path filled from the request's fields; the
query from the fields outside the path and the body; and the body as
the binding says (`body: "*"`, one field, or none). Values are written
as proto3 JSON writes them, unquoted: enums by name, 64-bit integers in
decimal, timestamps in RFC 3339. An enum value holding a number its proto
does not declare, under `unknown_enums=keep`, is written as that number in
decimal digits, as proto3 JSON writes it ([below](#where-the-transcoders-differ)
says what each server makes of the digits). The query holds only the fields that
are set: a field with presence when it is present, any other field when
it differs from its default.

A path value must match its variable's template as `google/api/http.proto`
defines it, and one that cannot, an empty one or `notes/a/b` for
`{name=notes/*}`, is not sent; nor is one holding a surrogate without
its pair, which no URL can carry: the call fails with
a `BadCall` whose message names the field and the template, and
`Rpc.toRequest` gives the same error.

Before any of that, the request is written as proto3 JSON, as a call
over Connect writes it, and a request with no JSON is not sent: one
holding a value proto3 JSON has no form for (a `Timestamp` outside years
1 to 9999, a `FieldMask` path with no proto3 JSON form, a number in a
`Value` that is not finite, a `Value` whose kind is not set) fails with
`Rpc.Error.badValue`, and one
holding an `Any` the client's registry cannot write with
`Rpc.Error.badAny` ([calling.md](calling.md#writing-json-yourself)). A
path and a query write a value in its JSON form, so the check covers
them as it covers the body, whichever binding the call takes. Its cost
is one JSON encode of the request per call, which a `GET` did not need
before: preparing the notes example's `GetNote`, one string, took 0.1 µs
longer (0.44 to 0.54 µs in node), and `ListNotes` with four query fields
0.2 µs longer (2.16 to 2.37 µs), against the milliseconds of the request
itself.

The two kinds of body leave the path's fields in or out. `body: "*"`
sends the request without the fields the path holds, since
`google/api/http.proto` maps to it every field the path does not:
the notes example's `ArchiveNote`, `post: "/v1/{name=notes/*}:archive"`,
sends `{}` to `/v1/notes/n1:archive`. `body: "<field>"` sends that
field's value whole, a field the path holds included: `UpdateNote`,
`patch: "/v1/{note.name=notes/*}"` with `body: "note"`, sends
`{"name":"notes/n1","title":"x"}` to `/v1/notes/n1`, as
[AIP-134](https://google.aip.dev/134)'s update sends its resource.
`Rpc.toRequest` shows either ([calling.md](calling.md#the-pure-halves)).

A query parameter is named by the field's proto name, and a nested
field by the dotted path of proto names, as `google/api/http.proto`
says: `ListNotes` with `{ pageSize = 10, pageToken = "abc" }` sends
`?page_size=10&page_token=abc`, and a field `filter.visibility` sends
`filter.visibility=…`. A `google.protobuf.FieldMask` is a value like
any other, so it goes out in its proto3 JSON form, the paths in
lowerCamelCase joined by commas (`Proto.FieldMask.toString`):
`readMask = Just [ "create_time" ]` sends `read_mask=createTime`. A
mask with no such form (a path `"address_line_1"`) is refused before
the call is sent, as any value proto3 JSON has no form for is. The parameter's name and its value are
then spelled differently: `UpdateNote` with
`updateMask = Just [ "title", "create_time" ]` sends
`?update_mask=title%2CcreateTime`, the name by proto name and the value
in JSON form, its comma percent-encoded. A server must read the value
as a mask's JSON form, turning each path back into proto names; some do
not (grpc-gateway, [below](#where-the-transcoders-differ)).

The empty mask is sent too, and is not the unset one:
`updateMask = Just []` sends `update_mask=`, and `updateMask = Nothing`
sends no parameter. [AIP-134](https://google.aip.dev/134) has a service
read the first as an update that changes nothing and the second as one
that changes the fields the request populates; Vanguard v0.5.0 rejects
the empty parameter ([below](#where-the-transcoders-differ)).

A success is any 2xx, an empty body reading as `{}`, and the response
decoded from the field `response_body` names when the rule names one.

Transcoding is JSON: `transcode` is a `Protocol Rpc.Json`, the
implicit route included, and protobuf binary goes over Connect alone
(`Rpc.Protocol.connectBinary`). A method generated with binary codecs
alone (`codec=binary`) has no JSON to send and no routes, and its call,
an `Rpc.Call Rpc.Binary`, does not compile with a `transcode` client
([calling.md](calling.md#choosing-the-codec)).

## How the request is built

The generator writes each binding of a method's rule as a function of
the typed request, which the method holds
(`Proto.Method.withRoutes`), so building a request reads the request's
fields directly; nothing is encoded to JSON and looked up again:

```elm examples/notes/elm/generated/Notes/V1/NotesService.elm excerpt
routeListNotes0 : Notes.V1.ListNotesRequest -> Proto.Route.Route
routeListNotes0 request_ =
    { method = "GET"
    , path = "v1/notes"
    , query = Notes.V1.queryOfListNotesRequest request_
    , body = Nothing
    , invalid = Nothing
    }
```

A `Proto.Route.Route` is the binding's verb, its path percent-encoded
without a leading slash, its query pairs, its body, and the first path
value its template cannot match (`invalid`), which sending refuses. The
query comes from the request message's query encoder in its package's
module, shared by every binding that takes the message, less the fields
the binding's path and body hold. A route is fixed in generated code: a
fix to how one is built reaches an application when it regenerates.

A binding's `response_body` is not in its route. The method holds it,
given after the routes by binding number, so reading an answer builds
no route:

```elm conformance/cases/services/expected/Notes/V1/NotesService.elm excerpt
            |> Proto.Method.withRoutes [ routeListNotes0 ]
            |> Proto.Method.withResponseBody 0 "notes"
```

Every binding the generator accepts becomes a route function. A route
prints its path and query values from the typed request, unchecked:
the send has already written the request's JSON and refused a request
without one ([above](#what-a-call-sends)), and the text forms are the
JSON's. A method with a binding whose body holds a value a JSON write
can refuse (a `google.protobuf.Any`, which only the client's registry
can write, a `Timestamp`, `Duration`, `FieldMask`, `Struct`, `ListValue`
or `Value`, or a message holding one) gets route functions of the
request and that JSON, `routeCreateNote0 : Notes.V1.CreateNoteRequest ->
Json.Encode.Value -> Proto.Route.Route`, given to
`Proto.Method.withJsonRoutes`: the body is read from the JSON the send
wrote, since only that write can give it, and the path and query come
from the typed request. Every other route takes the request alone: a
route without a body, and one whose body nothing in it can refuse,
which its generated encoder writes (so a call over it writes that body
twice, once whole for the check). A `Value` body holding a
`NullValue` is sent as `null`, read by `Proto.Route.jsonValueField`;
another message body left unset is `{}`.

A `bytes` field held as `Bytes` (`bytes=bytes`) goes into a path or a
query as base64 in the URL-safe alphabet, padded (`-_8=`), which
Vanguard, grpc-gateway and Envoy all read. Standard base64's `/` would
be escaped as `%2F` in a single-segment variable, which grpc-gateway's
default mux splits on and answers 404. A `bytes` field held as a
`String` is sent as it holds it.

A method written by hand gives `Proto.Method.withRoutes` (or
`withJsonRoutes`) route functions of its own, of the same form.

## Methods without an HTTP rule

A method without a `google.api.http` rule is generated like the rest.
Over Connect nothing changes. Over transcoding it is sent on the
implicit route, `POST /<package>.<Service>/<Method>` with the request as
its JSON body, which is the request Connect sends. In the notes
example, `Ping` is `POST /notes.v1.NotesService/Ping`. Servers serve
that route as follows:

| Server | Implicit route |
|---|---|
| grpc-gateway | with `generate_unbound_methods=true` (live) |
| Envoy gRPC-JSON transcoder | with `auto_mapping: true` (live) |
| Vanguard | not by itself: v0.5 serves rules only, and answers the route with 404 `NOT_FOUND` (by hand, with the example server's Connect handler removed); a Connect handler mounted beside it serves the route (live) |
| A Connect handler (connect-go, connect-es, …) | always: it is the Connect request |

For a server that serves rules alone, generate with
`unbound_methods=error`, and a method without a rule is a diagnostic
rather than a call that fails at run time
([generator.md](generator.md#options)). The option takes targets, so a
setting may cover one method, a service or a package: for an API served
in part by a server that serves rules alone, give `error` for its
services alone, or `implicit` to the one method its server serves on the
implicit route (`unbound_methods=error,unbound_methods=notes.v1.NotesService.Ping:implicit`).

## Responses: server options the client reads

The decoders are lenient where proto3 JSON allows a choice, so these
server options need nothing on the client (from the decoders and the
runtime's unit tests; the live suite runs each transcoder with its
defaults):

| Server option | grpc-gateway (`protojson.MarshalOptions` in `runtime.JSONPb`) | Envoy (`print_options`) | The client |
|---|---|---|---|
| fields by proto name | `UseProtoNames` | `preserve_proto_field_names` | accepts either name; an object holding both fails |
| enums as numbers | `UseEnumNumbers` | `always_print_enums_as_ints` | accepts names and numbers |
| defaults written out | `EmitUnpopulated` | `always_print_primitive_fields` | reads them as the defaults they are |
| indentation | `Indent` | `add_whitespace` | no effect |

A server that wraps responses in an envelope of its own (grpc-gateway's
`runtime.WithForwardResponseRewriter`) sends something that is no
longer the response message: the client cannot read it, and the call
fails with a `BadResponse` cause. Read such an answer through the pure halves
([calling.md](calling.md#the-pure-halves)), or unwrap it on the server.

## Errors

grpc-gateway and Vanguard, and Envoy with `convert_grpc_status: true`,
answer an error with a `google.rpc.Status` body, `{"code": 5, "message":
…, "details": […]}`, and the HTTP status of its code. The runtime reads
it as a stated status, source `StatusBody` (live, under all three). Its
details are proto3 JSON, read through the client's registry
(`Rpc.Client.withRegistry`; `Proto.ErrorDetails.registry` for
`google.rpc`'s own): without one, each reads as `UnregisteredType` with its
type URL.

That body and the headers below are transcoding's own error forms. A
Connect error body, `{"code": "not_found", …}`, is not: over
`Rpc.Protocol.transcode` it states no status, and the code comes from the
HTTP status, unless the protocol is given
`Rpc.Protocol.withForeignErrors`, which reads every form.

### Errors in headers

Envoy's transcoder, unless `convert_grpc_status: true`, answers an error
with an HTTP status and the `grpc-status` and `grpc-message` headers,
and no body. The runtime reads those headers as a stated status, source
`GrpcHeaders`, the message percent-decoded (live, against Envoy and
against the example server's `/grpc-status/<code>/…` route). Envoy
forwards no error details this way. With `convert_grpc_status: true`,
Envoy sends a `google.rpc.Status` body with the details instead, which
reads as above ([envoy.md](envoy.md#errors) compares the two).

A browser shows a cross-origin answer's headers to the page only when
the server lists them in `Access-Control-Expose-Headers`. Without
`grpc-status` there, the error has no status to read: its `source` is
`Nothing` and its code is inferred from the HTTP status.
[envoy.md](envoy.md#a-page-on-another-origin) configures Envoy's CORS
filter so.

## Request headers and metadata

The runtime sends the client's and the call's headers as they are,
over both protocols. Which of them reach the service is the
transcoder's choice. grpc-gateway's default (`runtime.DefaultHeaderMatcher`)
forwards the standard HTTP headers, such as `Authorization` and
`Cookie`, as metadata prefixed `grpcgateway-`, and a header named
`Grpc-Metadata-<key>` as the metadata `<key>`; any other header is
dropped. Name a custom header `Grpc-Metadata-<key>` for grpc-gateway, or
set `runtime.WithIncomingHeaderMatcher` on the server. In the other
direction grpc-gateway sends the service's response metadata as
`Grpc-Metadata-<key>` headers and its trailers as `Grpc-Trailer-<key>`
headers, which the runtime leaves among the answer's headers
(`Rpc.Trace.headers`). From grpc-gateway's source, not the live suite.
Envoy forwards every header as metadata by its own name, and the
service's metadata back as headers (live).

## Path escaping

The runtime percent-encodes a path value's every byte but RFC 3986's
unreserved characters. In a single-segment variable, such as
`{message_id}`, that includes `/`; in a variable whose template has
several segments, such as `{name=notes/*}`, `/` stays. That is what
`google/api/http.proto` asks, and Vanguard serves it (live). Two server
settings decide whether a `/` inside a single-segment value survives:

- grpc-gateway's default unescaping mode, `UnescapingModeLegacy`,
  decodes the whole path before matching, so `%2F` becomes a separator
  and the call is a 404 (live). `runtime.WithUnescapingMode(runtime.UnescapingModeAllExceptReserved)`
  follows `http.proto` and serves it.
- Envoy's `url_unescape_spec` defaults to
  `ALL_CHARACTERS_EXCEPT_RESERVED`, which leaves every reserved
  character in a multi-segment variable encoded, `%2B` and `%3A` as
  well as `%2F` (live). `ALL_CHARACTERS_EXCEPT_SLASH` follows
  `http.proto` and serves them ([envoy.md](envoy.md#the-config)).

## Where the transcoders differ

The live suite runs every route fixture against Vanguard, grpc-gateway
and Envoy in front of the same service. Where a transcoder answered
other than `google/api/http.proto` and proto3 JSON say:

- grpc-gateway v2.34.0 forwards a `google.protobuf.FieldMask` query
  value's paths as written, so a mask sent in the query in its JSON form
  (`mask=displayName`) reaches the service as a path no field has, and
  the call fails. A mask in the body arrives whole, since grpc-gateway
  reads a body with protojson, which turns `displayName` into
  `display_name` (checked by hand against v2.32.0, not by the live
  suite): for a
  grpc-gateway server, give a method with a mask a rule that sends it
  in the body, `body: "*"`, or keep the mask out of a request sent with
  a body field or no body. A `GET` has no body, so a mask on a `GET`
  reaches grpc-gateway intact only as a path that is the same in both
  forms (`name`, not `display_name`).
- grpc-gateway v2.34.0, under its default unescaping mode, answers 404
  for a single-segment path variable holding `%2F` (above).
- Vanguard v0.5.0 rejects an empty `google.protobuf.StringValue` sent as
  `label=` with 400 `INVALID_ARGUMENT`, and the empty
  `google.protobuf.FieldMask` sent as `update_mask=` the same way, so an
  update with the empty mask cannot reach a Vanguard server in the
  query. The fix for both,
  [connectrpc/vanguard-go#208](https://github.com/connectrpc/vanguard-go/pull/208),
  is merged, but not in a release as of 2026-12-02.
- Envoy 1.40.0 serves neither of two bindings with one verb and path
  shape, without a warning (the generator warns of such pairs,
  `route::ambiguous_binding`), and answers a `HEAD` binding with a body
  ([envoy.md](envoy.md#where-envoy-and-the-fixtures-part)).

Where neither side is wrong, the transcoders still answer differently:

- an unknown query parameter: Vanguard rejects it, grpc-gateway drops
  it, Envoy passes the request on untranscoded unless
  `reject_unknown_query_parameters` has it answer 400;
- a verb the path has no route for: Vanguard and grpc-gateway answer
  `UNIMPLEMENTED`, with HTTP 405 and 501; Envoy passes the request on
  unless `reject_unknown_method` has it answer 404 in plain text;
- a `PATCH` without an update mask: grpc-gateway fills `update_mask`
  with the fields the body sets (its `allow_patch_feature`, on by
  default), Vanguard and Envoy pass the request as sent. The empty mask
  sent as `update_mask=` reaches the service as an empty mask under
  grpc-gateway v2.34.0, which fills only a mask that is not sent, and
  under Envoy;
- an enum number in a path variable or a query parameter, as code
  generated under `unknown_enums=keep` writes a held number: the digits of
  a number the server's enum declares (`/v1/typed/3/true/1/9/4?kinds=2`,
  where `KIND_TEXT = 1` and `KIND_IMAGE = 2`) are read as that value by
  all three, Vanguard v0.5.0, grpc-gateway v2.34.0 and Envoy 1.40.0, so a
  client older than its server can send back a number it holds and the
  server knows. A number the server does not declare either (`kind=7`,
  `kind=-5`) Vanguard holds, as protobuf-go holds an open enum's number,
  and echoes back as the JSON integer; grpc-gateway refuses with 400
  `INVALID_ARGUMENT` (`"7" is not a valid value`) and Envoy with 400 in
  plain text (`invalid value "7"`), in a path and in a query alike. Such
  a number reaches a server only from a client newer than it, and the
  client writes the digits whatever the server does with them.
  Measured 2026-12-09 with raw HTTP requests against the live suite's
  servers.

The full readings are in
[`conformance/live/known-divergent-gateway.json`](../conformance/live/known-divergent-gateway.json),
[`conformance/live/known-divergent-vanguard.json`](../conformance/live/known-divergent-vanguard.json)
and [`conformance/live/known-divergent-envoy.json`](../conformance/live/known-divergent-envoy.json).
