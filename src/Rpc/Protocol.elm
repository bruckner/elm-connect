module Rpc.Protocol exposing
    ( Protocol
    , connect, connectBinary, transcode, grpcWeb
    , withConnectGet, withMaxGetUrl, withReadMaxBytes, withWriteMaxBytes, withForeignErrors
    , name, codec, toJson
    )

{-| The protocol calls are sent over, and the codec its messages travel in:
what a [`Client`](Rpc-Client#Client) speaks.

    Rpc.client Rpc.Protocol.connect "https://api.example.com"

A protocol's type says its codec: `Protocol Rpc.Json` for proto3 JSON,
`Protocol Rpc.Binary` for protobuf binary (the [`Proto.Codec`](Proto-Codec)
tags, which `Rpc` re-exports). A client of one only sends calls whose
generated code has that codec (`codec=json`, `codec=binary` or `codec=both`),
and the compiler says so where it does not.

Protocols built alike are `==`.

@docs Protocol
@docs connect, connectBinary, transcode, grpcWeb


# Options

@docs withConnectGet, withMaxGetUrl, withReadMaxBytes, withWriteMaxBytes, withForeignErrors


# Reading

@docs name, codec, toJson

-}

import Json.Encode exposing (Value)
import Proto.Codec exposing (Binary, Json)
import Rpc.Internal.Connect as Connect
import Rpc.Internal.Envelope as Envelope
import Rpc.Internal.GrpcWeb as GrpcWeb
import Rpc.Internal.Limit as Limit
import Rpc.Internal.Protocol as Internal exposing (Functions(..), Options)
import Rpc.Internal.Status as Status
import Rpc.Internal.Transcode as Transcode


{-| A protocol speaking `codec`. It is opaque: pick one of the values below.
The package site and compiler errors may show it as
`Rpc.Internal.Protocol.Protocol`, its name inside the package.
-}
type alias Protocol codec =
    Internal.Protocol codec



-- A protocol is `Internal.Protocol data functions`: its data first, its
-- functions second. elm/core's `==` compares a constructor's arguments in order, stops at
-- the first that differ, and throws on two functions that are not the same one
-- (how its code works, not a guarantee of the language: `Rpc.Internal.Protocol`
-- says more). A modifier that installs a function
-- (`withConnectGet`, `withReadMaxBytes`, `withWriteMaxBytes`, `withForeignErrors`) also writes a
-- field of the options, so two protocols, or two clients, that differ in a
-- modifier compare unequal at the data before reaching the function it
-- installed; built alike, they hold the same top-level functions, which `==`
-- takes as equal by reference. A limit modifier given a value below 1 puts
-- back `Nothing` and the constructor's own unlimited function, so the protocol
-- is `==` to one never given a limit. The order of a record's fields does not
-- serve: the compiler chooses it, and releases have chosen differently.
-- `Rpc.Retry.on` keeps the same rule: a policy is its knobs, then its math.
--
-- A binary function a modifier installs (the GET builder, the limit checks)
-- reaches elm/bytes only through the `Bytes` functions it is installed in: it
-- runs an encoder with their `encode` and measures with their `encodedWidth`
-- and `width`, never naming elm/bytes itself. A modifier names both kinds'
-- functions, so a JSON program naming it carries the binary one; only a
-- binary protocol's constructor names `encode`, `encodedWidth` and `width`,
-- so that program still carries nothing of elm/bytes, whose kernel comes
-- whole.
-- `just json-only-check` holds them to it.


noOptions : Options
noOptions =
    { get = False, maxGetUrl = Nothing, readMaxBytes = Nothing, writeMaxBytes = Nothing, foreignErrors = False }


{-| The [Connect protocol](https://connectrpc.com/docs/protocol/) over proto3
JSON, every call POSTed, as connect-es does by default.
-}
connect : Protocol Json
connect =
    Internal.Protocol
        { name = "connect", codec = "json", routed = False, options = noOptions }
        (Text
            { build = Connect.connectPost
            , message = Connect.connectMessage
            , tooLarge = Limit.textUnlimited
            , overRead = Limit.textUnlimited
            , forms = Status.ownForms
            , timeoutHeader = Connect.connectTimeout
            }
        )


{-| Connect over protobuf binary (`application/proto`). A successful answer is
read as protobuf binary, and must come as `application/proto` or with no
content type; an error answer is JSON, as the protocol sends it.
-}
connectBinary : Protocol Binary
connectBinary =
    Internal.Protocol
        { name = "connect", codec = "proto", routed = False, options = noOptions }
        (Bytes
            { build = Connect.connectPostBinary
            , message = Connect.connectBinaryMessage
            , tooLarge = Limit.bytesUnlimited
            , overRead = Limit.bytesUnlimited
            , forms = Status.ownForms
            , timeoutHeader = Connect.connectTimeout False
            , base64 = Envelope.base64
            , encode = Envelope.encode
            , encodedWidth = Limit.encodedWidth
            , width = Limit.width
            }
        )


{-| HTTP transcoding, by the method's `google.api.http` rule. A method without
one is called over the implicit route `POST /<service>/<method>`, which
grpc-gateway (`generate_unbound_methods`), Envoy (`auto_mapping`) and Vanguard
serve: the request Connect would POST.
-}
transcode : Protocol Json
transcode =
    Internal.Protocol
        { name = "transcode", codec = "json", routed = True, options = noOptions }
        (Text
            { build = Transcode.transcode
            , message = Transcode.transcodeMessage
            , tooLarge = Limit.textUnlimited
            , overRead = Limit.textUnlimited
            , forms = Status.ownForms
            , timeoutHeader = Transcode.transcodeTimeout
            }
        )


{-| [gRPC-Web](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-WEB.md),
unary calls, as connect-go, Envoy's gRPC-Web filter and grpcwebproxy serve
it: every call POSTed to `baseUrl/service/method` as
`application/grpc-web+proto`, its request's protobuf binary in one framed
message, a timeout as `grpc-timeout`. The answer's status comes from the
`grpc-status` trailer in its body, or from its headers when the server sent
no message; an error's details from `grpc-status-details-bin`.

Messages travel as protobuf binary only, so it sends the calls of methods
generated with `codec=binary` or `codec=both`. A browser reads `grpc-status`
from the headers of a cross-origin answer only when the server exposes it
(`Access-Control-Expose-Headers`); trailers in the body need nothing. A traced
call ([`Rpc.sendTraced`](Rpc#sendTraced)) gives the body's trailers in
[`Rpc.Trace.trailers`](Rpc-Trace#trailers).

-}
grpcWeb : Protocol Binary
grpcWeb =
    Internal.Protocol
        { name = "grpc-web", codec = "proto", routed = False, options = noOptions }
        (Bytes
            { build = GrpcWeb.grpcWeb
            , message = GrpcWeb.grpcWebMessage
            , tooLarge = Limit.bytesUnlimited
            , overRead = Limit.bytesUnlimited
            , forms = Status.ownForms
            , timeoutHeader = GrpcWeb.grpcWebTimeout
            , base64 = Envelope.base64
            , encode = Envelope.encode
            , encodedWidth = Limit.encodedWidth
            , width = Limit.width
            }
        )


{-| Over Connect, send a call of a method without side effects
(`IdempotencyNoSideEffects`) as a GET with the request in the query, which
caches can serve; any other call is POSTed. Other protocols are unchanged.

The request then appears in URLs, so in browser history and in server and
proxy logs. Servers and proxies cap URL length too;
[`withMaxGetUrl`](#withMaxGetUrl) POSTs a call whose URL would be longer.

-}
withConnectGet : Protocol codec -> Protocol codec
withConnectGet (Internal.Protocol p functions) =
    if p.name == "connect" then
        let
            options =
                p.options
        in
        Internal.Protocol { p | options = { options | get = True } }
            (case functions of
                Text text ->
                    Text { text | build = Connect.connectGet }

                Bytes bytes ->
                    Bytes { bytes | build = Connect.connectGetBinary }
            )

    else
        Internal.Protocol p functions


{-| POST a call whose GET URL, the whole of it with its query, would be longer
than this many characters, for servers and proxies that cap URL length (2048
is a common safe value). Only Connect with
[`withConnectGet`](#withConnectGet) sends a GET, so others are unchanged.
-}
withMaxGetUrl : Int -> Protocol codec -> Protocol codec
withMaxGetUrl limit (Internal.Protocol p functions) =
    if p.name == "connect" then
        let
            options =
                p.options
        in
        Internal.Protocol { p | options = { options | maxGetUrl = Just limit } } functions

    else
        Internal.Protocol p functions


{-| Refuse a successful answer whose body (over gRPC-Web, its response
message) is longer than this many bytes, before decoding it: the call fails
with a [`BadResponse`](Rpc-Error#Cause) whose code is `ResourceExhausted`,
keeping the answer's status and headers without its body. A protocol starts
with no limit.

A value below 1 means no limit: it removes one set earlier, and leaves the
protocol as it would be had no limit ever been set.

-}
withReadMaxBytes : Int -> Protocol codec -> Protocol codec
withReadMaxBytes limit (Internal.Protocol p functions) =
    let
        options =
            p.options

        on =
            limit >= 1
    in
    Internal.Protocol
        { p
            | options =
                { options
                    | readMaxBytes =
                        if on then
                            Just limit

                        else
                            Nothing
                }
        }
        (case functions of
            Text text ->
                Text
                    { text
                        | overRead =
                            if on then
                                Limit.textOverRead

                            else
                                Limit.textUnlimited
                    }

            Bytes bytes ->
                Bytes
                    { bytes
                        | overRead =
                            if on then
                                Limit.bytesOverRead

                            else
                                Limit.bytesUnlimited
                    }
        )


{-| Refuse to send a call whose request message is longer than this many
bytes, as its JSON in UTF-8 or its protobuf binary: the call fails with
a [`BadCall`](Rpc-Error#Cause) whose code is `ResourceExhausted`, and nothing
is sent. A protocol starts with no limit.

A value below 1 means no limit: it removes one set earlier, and leaves the
protocol as it would be had no limit ever been set.

-}
withWriteMaxBytes : Int -> Protocol codec -> Protocol codec
withWriteMaxBytes limit (Internal.Protocol p functions) =
    let
        options =
            p.options

        on =
            limit >= 1
    in
    Internal.Protocol
        { p
            | options =
                { options
                    | writeMaxBytes =
                        if on then
                            Just limit

                        else
                            Nothing
                }
        }
        (case functions of
            Text text ->
                Text
                    { text
                        | tooLarge =
                            if on then
                                Limit.jsonTooLarge

                            else
                                Limit.textUnlimited
                    }

            Bytes bytes ->
                Bytes
                    { bytes
                        | tooLarge =
                            if on then
                                Limit.bytesTooLarge

                            else
                                Limit.bytesUnlimited
                    }
        )


{-| Read a failed answer's status in every form a status can be stated in,
not only the protocol's own: for a server with something in front of it (a
gateway, a proxy, a load balancer) that answers some calls in another
protocol's form.

Each protocol reads its own form: Connect a Connect error body
(`{"code": "not_found", …}`); [`transcode`](#transcode) a `google.rpc.Status`
body (`{"code": 5, …}`) or the `grpc-status` and `grpc-message` headers, both
of which transcoders send; [`grpcWeb`](#grpcWeb) the `grpc-status` trailers or
headers. With this, each reads all three, as a Connect error body, a
`google.rpc.Status` body and `grpc-status` headers. A `google.rpc.Status`
body's details are still read only through a registry
([`Rpc.Client.withRegistry`](Rpc-Client#withRegistry)).

Without it, an answer in another form states no status to the client: its
[`Rpc.Error.code`](Rpc-Error#code) comes from the HTTP status
([`Rpc.Code.fromHttpStatus`](Rpc-Code#fromHttpStatus)), as the Connect protocol
says, its [`source`](Rpc-Error#source) is `Nothing` and the answer is kept in
its [`cause`](Rpc-Error#cause). A retry policy judges that code too, so a 429
whose body states `resource_exhausted` in a `google.rpc.Status` is retried as
`Unavailable` unless this is set.

-}
withForeignErrors : Protocol codec -> Protocol codec
withForeignErrors (Internal.Protocol p functions) =
    let
        options =
            p.options
    in
    Internal.Protocol { p | options = { options | foreignErrors = True } }
        (case functions of
            Text text ->
                Text { text | forms = Status.everyForm }

            Bytes bytes ->
                Bytes { bytes | forms = Status.everyForm }
        )


{-| The protocol's name, for traces and logs: `"connect"`, `"transcode"` or
`"grpc-web"`.
-}
name : Protocol codec -> String
name (Internal.Protocol p _) =
    p.name


{-| The codec's name in Connect's terms, as its content types spell it:
`"json"` for [`Rpc.Json`](Rpc#Json), `"proto"` for [`Rpc.Binary`](Rpc#Binary)
(Connect's name for the protobuf binary codec, as in `application/proto`).
-}
codec : Protocol codec -> String
codec (Internal.Protocol p _) =
    p.codec


{-| The protocol as JSON, for logs and tests: its name, codec (as
[`codec`](#codec) gives it) and options.
-}
toJson : Protocol codec -> Value
toJson (Internal.Protocol p _) =
    let
        maybeInt =
            Maybe.map Json.Encode.int >> Maybe.withDefault Json.Encode.null
    in
    Json.Encode.object
        [ ( "name", Json.Encode.string p.name )
        , ( "codec", Json.Encode.string p.codec )
        , ( "get", Json.Encode.bool p.options.get )
        , ( "maxGetUrl", maybeInt p.options.maxGetUrl )
        , ( "readMaxBytes", maybeInt p.options.readMaxBytes )
        , ( "writeMaxBytes", maybeInt p.options.writeMaxBytes )
        , ( "foreignErrors", Json.Encode.bool p.options.foreignErrors )
        ]
