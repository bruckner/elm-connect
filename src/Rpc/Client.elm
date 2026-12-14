module Rpc.Client exposing
    ( Client, client
    , withHeaders, withTimeout, withCredentials, withRetry, withRegistry
    , protocol, baseUrl, headers, timeout, credentials, retry, registry
    , toJson
    )

{-| Where and how to send calls: a [protocol](Rpc-Protocol), the server's
base URL, the headers, timeout, credentials and retry policy every call
takes, and the registry its calls convert a `google.protobuf.Any` through.

    client : Rpc.Client Rpc.Json
    client =
        Rpc.client Rpc.Protocol.connect "https://api.example.com"
            |> Rpc.Client.withTimeout 10000

A client holds its protocol's functions, so it belongs in code: a top-level
value, one built in `init`, or one a wrapper builds per call from the
application's state. Clients built alike are `==` when their registry is a
top-level value, and clients that differ in anything else compare unequal.
Two otherwise alike, each with a registry built where the client is, hold
different functions, and `==` throws on them. A client never belongs in a
message.
[`toJson`](#toJson) gives it as data, for logs and tests.

@docs Client, client


# Options

@docs withHeaders, withTimeout, withCredentials, withRetry, withRegistry


# Reading

@docs protocol, baseUrl, headers, timeout, credentials, retry, registry
@docs toJson

-}

import Json.Encode exposing (Value)
import Proto.Internal.Registry
import Proto.Registry exposing (Registry)
import Rpc.Internal.Client as Internal
import Rpc.Internal.Status as Status
import Rpc.Protocol exposing (Protocol)
import Rpc.Retry exposing (Retry)


{-| A client sending calls whose codec is `codec`. It is opaque: built by
[`client`](#client) and the functions below. The package site and compiler
errors may show it as `Rpc.Internal.Client.Client`, its name inside the
package.
-}
type alias Client codec =
    Internal.Client codec


{-| A client of a server over a protocol: no extra headers, no timeout, no
credentials cross-origin and no retries.

The base URL is the server with any routing prefix
(`https://api.example.com`, `/api`); a trailing `/` is dropped. A call's path
is appended to it, so it can hold no query or fragment: a call sent with one
holding `?` or `#` is not sent, and fails as a [`BadCall`](Rpc-Error#Cause), as
does one to a URL the browser refuses.

-}
client : Protocol codec -> String -> Client codec
client over url =
    Internal.Client
        { baseUrl = url, headers = [], timeout = Nothing, withCredentials = False, registered = False }
        over
        Nothing
        Proto.Registry.empty
        Status.unregisteredDetails


{-| Headers sent with every call, after any given before, such as
`( "Authorization", "Bearer …" )`. A name must be an HTTP token (letters,
digits and `` !#$%&'*+-.^_`|~ ``), and a value can hold no NUL, CR or LF
and no character above U+00FF, which a browser refuses. A call with such a
header is not sent, and fails as a [`BadCall`](Rpc-Error#Cause) naming it.
-}
withHeaders : List ( String, String ) -> Client codec -> Client codec
withHeaders extra (Internal.Client c over policy table details) =
    Internal.Client { c | headers = c.headers ++ extra } over policy table details


{-| A timeout for every call, in milliseconds; a call's own
([`Rpc.Call.withTimeout`](Rpc-Call#withTimeout)) takes its place. Connect and
gRPC-Web also tell the server. One that is not a positive number means none.
-}
withTimeout : Float -> Client codec -> Client codec
withTimeout ms (Internal.Client c over policy table details) =
    Internal.Client { c | timeout = Just ms } over policy table details


{-| Send cookies and other credentials cross-origin (`Http.riskyRequest`).
-}
withCredentials : Client codec -> Client codec
withCredentials (Internal.Client c over policy table details) =
    Internal.Client { c | withCredentials = True } over policy table details


{-| Try a failed call again as the policy says ([`Rpc.Retry`](Rpc-Retry)). A
call can take another policy ([`Rpc.Call.withRetry`](Rpc-Call#withRetry)) or
none ([`Rpc.Call.withoutRetry`](Rpc-Call#withoutRetry)) in its place.
-}
withRetry : Retry -> Client codec -> Client codec
withRetry policy (Internal.Client c over _ table details) =
    Internal.Client c over (Just policy) table details


{-| The registry the client's calls convert a `google.protobuf.Any` through
between proto3 JSON and protobuf binary: the one table a program has, the
empty one until this sets it. A method holds none.

    Rpc.client Rpc.Protocol.connect "https://api.example.com"
        |> Rpc.Client.withRegistry
            (Proto.Registry.unionAll
                [ Notes.V1.registry
                , Proto.WellKnown.registry
                , Proto.ErrorDetails.registry
                ]
            )

A program whose calls speak JSON and whose messages hold an `Any` sets one,
as protobuf's own JSON codecs require: over JSON, a call whose request holds
an `Any` the registry cannot write is not sent (it fails with
a [`BadCall`](Rpc-Error#Cause)), and a response
holding one of a type it lacks fails to decode. Over protobuf binary an `Any`
needs no registry.

Setting a registry also turns on reading the details of a failure's
`google.rpc.Status` body (transcoding's error form), which arrive as proto3
JSON: each is converted through the registry, and one of a type it lacks
reads as [`UnregisteredType`](Proto-Error#Error), the error kept. A
[lenient](Proto-Registry#lenient) registry reads such an `Any`, and such a
detail, as its JSON alone instead, which unpacks with its typed value.
Without a registry each such detail reads as `UnregisteredType` with its
type URL (one that is malformed, as its `BadJson`), and the program carries none of the
conversion. For `google.rpc`'s own details, such as `ErrorInfo` or
`BadRequest`, set [`Proto.ErrorDetails.registry`](Proto-ErrorDetails#registry).

-}
withRegistry : Registry -> Client codec -> Client codec
withRegistry table (Internal.Client c over policy _ _) =
    if Proto.Internal.Registry.isEmptyStrict table then
        -- The empty strict table reads a status detail as the client's
        -- own reader does, so it installs nothing, and the client is `==`
        -- to one never given a registry.
        Internal.Client { c | registered = False } over policy table Status.unregisteredDetails

    else
        Internal.Client { c | registered = True } over policy table Status.completeDetails


{-| The client's protocol.
-}
protocol : Client codec -> Protocol codec
protocol (Internal.Client _ over _ _ _) =
    over


{-| The client's base URL, as given.
-}
baseUrl : Client codec -> String
baseUrl (Internal.Client c _ _ _ _) =
    c.baseUrl


{-| The client's headers, in order.
-}
headers : Client codec -> List ( String, String )
headers (Internal.Client c _ _ _ _) =
    c.headers


{-| The client's timeout, as given.
-}
timeout : Client codec -> Maybe Float
timeout (Internal.Client c _ _ _ _) =
    c.timeout


{-| Whether credentials go cross-origin.
-}
credentials : Client codec -> Bool
credentials (Internal.Client c _ _ _ _) =
    c.withCredentials


{-| The client's retry policy.
-}
retry : Client codec -> Maybe Retry
retry (Internal.Client _ _ policy _ _) =
    policy


{-| The registry the client's calls convert a `google.protobuf.Any` through,
`Proto.Registry.empty` until [`withRegistry`](#withRegistry) sets one.
-}
registry : Client codec -> Registry
registry (Internal.Client _ _ _ table _) =
    table


{-| The client as JSON, for logs and tests: its protocol
([`Rpc.Protocol.toJson`](Rpc-Protocol#toJson)), base URL, headers (values
included, as [`Rpc.Trace.toJson`](Rpc-Trace#toJson) gives them), timeout,
credentials and whether it has a retry policy.
-}
toJson : Client codec -> Value
toJson (Internal.Client c over policy _ _) =
    Json.Encode.object
        [ ( "protocol", Rpc.Protocol.toJson over )
        , ( "baseUrl", Json.Encode.string c.baseUrl )
        , ( "headers", Json.Encode.list (\( k, v ) -> Json.Encode.list Json.Encode.string [ k, v ]) c.headers )
        , ( "timeout", Maybe.map Json.Encode.float c.timeout |> Maybe.withDefault Json.Encode.null )
        , ( "withCredentials", Json.Encode.bool c.withCredentials )
        , ( "retry"
          , Json.Encode.bool
                (case policy of
                    Just _ ->
                        True

                    Nothing ->
                        False
                )
          )
        ]
