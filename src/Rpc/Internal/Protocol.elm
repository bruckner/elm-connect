module Rpc.Internal.Protocol exposing (BytesFunctions, BytesMessage, Data, Forms, Functions(..), GoodBytes, GoodText, Options, Protocol(..), Settings, Stated, TextFunctions)

{-| The protocol calls are sent over. Not exposed: `Rpc.Protocol` builds one
and aliases the type, and `Rpc` sends a call through what it holds.

A protocol is one value holding its data half (its name, the codec it
speaks, whether it reads routes, its options) and its function half (how it
builds a request and reads an answer). Every function in it is a top-level
function, chosen by the constructor or installed by a modifier, which takes
the options as an argument rather than closing over them: two protocols
built alike hold the same functions and equal data, so `==` holds between
them (elm/core compares by reference first), and a program that never names
a constructor or a modifier carries none of its code.

The data half is the constructor's first argument and the function half its
second, because elm/core's `==` compares a constructor's arguments in order,
stops at the first that differ, and throws on two functions that are not the
same one. Every modifier that installs a function also writes the options,
so two protocols that differ in a modifier are unequal at the data before
`==` could reach a function. The order of a record's fields is not used for
this: the compiler chooses it, and releases have chosen differently. The
order of a constructor's arguments is part of the language. How `==` walks
them is elm/core's code: far steadier than a field order, but not something
the language guarantees, so the tests CI runs under the supported compilers
are what would catch a change.

The functions are monomorphic in the request and response types (Elm has no
rank-2 types, so a record field cannot hold a function polymorphic in
them): they build from and read to JSON values or bytes, and the method's
codecs, which the call holds, do the rest.

This module holds the types only. A protocol's module
(`Rpc.Internal.Connect`, `Rpc.Internal.Transcode`, `Rpc.Internal.GrpcWeb`)
holds every function `Rpc.Protocol` installs for it; `Rpc.Internal.Status`
reads a failure's status whatever the protocol; `Rpc.Internal.Envelope` holds
what the protocols share around a message, `Rpc.Internal.Limit` the read and
write limits, and `Rpc.Internal.Http` what elm/http accepts; and
`Rpc.Internal.Plan` is the one place a method's codecs meet the protocol's
functions.

-}

import Bytes exposing (Bytes)
import Bytes.Encode
import Http
import Json.Encode exposing (Value)
import Proto.Error
import Proto.Method exposing (Idempotency)
import Proto.Route exposing (Route)
import Rpc.Error exposing (Error)
import Rpc.Request exposing (Request)


type Protocol codec
    = Protocol Data Functions


{-| The data half: the protocol's name, the codec it speaks, whether it
reads a method's routes (`routed`, so that a call builds its route only
where it is read), and its options. It holds no function.
-}
type alias Data =
    { name : String
    , codec : String
    , routed : Bool
    , options : Options
    }


{-| The options, as data: whether Connect sends a method without side effects
as a GET (`get`, which `withConnectGet` sets beside installing the GET
builder), the longest GET URL, the read and write limits, and whether a
failure is read in every form a status can be stated in (`foreignErrors`,
which `withForeignErrors` sets beside installing that reading).
-}
type alias Options =
    { get : Bool
    , maxGetUrl : Maybe Int
    , readMaxBytes : Maybe Int
    , writeMaxBytes : Maybe Int
    , foreignErrors : Bool
    }


{-| The error a failed answer states, from its metadata and its body as
text, or `Nothing` when it states none in the form read.
-}
type alias Stated =
    Http.Metadata -> String -> Maybe Error


{-| The forms a failure is read in, given the protocol's own reading of
them: its own alone, or every form (`Rpc.Internal.Status`).
-}
type alias Forms =
    Stated -> Stated


{-| What a request is built with, from the client and the call: the base
URL, the call's procedure path (`/service/method`) and its method's
idempotency, the client's headers then the call's, the timeout in effect (a
usable one: a positive number of milliseconds) and whether credentials go
cross-origin.
-}
type alias Settings =
    { baseUrl : String
    , procedure : String
    , idempotency : Idempotency
    , headers : List ( String, String )
    , timeout : Maybe Float
    , withCredentials : Bool
    }


{-| The function half, by the kind of body the protocol's messages travel
in, as `Rpc.Body` names them: text (proto3 JSON) or bytes (protobuf binary).
-}
type Functions
    = Text TextFunctions
    | Bytes BytesFunctions


{-| A protocol speaking JSON:

  - `build`: the request, from the options, the settings, the call's
    route (when the protocol is `routed`) and the request's JSON,
    encoded only by a builder that sends it whole (over a route, the
    route holds the body).
  - `message`: what a successful answer holds to decode, or the error the
    answer stands for; given `forms`, so that a failure is read in the
    forms a modifier installed, `overRead`, so that the read limit is
    checked by whatever function a modifier installed, and the field of the
    response the route's `response_body` names, when it names one.
  - `tooLarge`: the message of a call whose request's JSON is over the
    write limit; installed by `withWriteMaxBytes`, else a function that
    says no. It is given the JSON to encode, so that the message is encoded
    to be measured only when there is a limit.
  - `overRead`: the error of a successful answer whose body is over the read
    limit, given the answer's metadata; installed by `withReadMaxBytes`.
  - `forms`: the forms a failure is read in, its protocol's own unless
    `withForeignErrors` installed every form.
  - `timeoutHeader`: the header the protocol carries a timeout in, given
    whether the call goes over a route, and how it writes one, for a retry
    deadline that shortens it.

The two limit checks word their own errors, so that the wording is linked
only into a program that sets a limit.

-}
type alias TextFunctions =
    { build : Options -> Settings -> Maybe Route -> (() -> Value) -> Request
    , message : Forms -> (Options -> String -> Maybe (Http.Metadata -> Error)) -> Options -> Maybe String -> Http.Response String -> Result Error GoodText
    , tooLarge : Options -> (() -> Value) -> Maybe String
    , overRead : Options -> String -> Maybe (Http.Metadata -> Error)
    , forms : Forms
    , timeoutHeader : Bool -> Maybe ( String, Float -> String )
    }


{-| A successful text answer: its metadata, its body as it came, the text to
decode (`{}` for an empty transcoding body) and the field of the response
it holds, when a binding's `response_body` names one.
-}
type alias GoodText =
    { metadata : Http.Metadata
    , raw : String
    , text : String
    , field : Maybe String
    }


{-| A protocol speaking protobuf binary, as `TextFunctions` but over bytes; `build`
takes the protocol's own encoder runner and base64 writer, for a GET's
query, and the request's encoder, which only these functions run; `message`
takes the call's `service/method`, for the error of a body that is not its
response, and gives the answer's metadata beside its result; `base64`
writes a request's binary for a trace.

What a modifier installs reaches elm/bytes only through this record:
`build` runs an encoder with the protocol's `encode`, the write limit
measures one with its `encodedWidth`, and the read limit measures bytes
with its `width`. A modifier names both kinds' functions, so a JSON program
naming one carries the binary function too, but only a binary protocol's
constructor names these three, so that program still carries none of
elm/bytes, whose kernel comes whole.

-}
type alias BytesFunctions =
    { build : (Bytes.Encode.Encoder -> Bytes) -> (Bytes -> String) -> Options -> Settings -> Bytes.Encode.Encoder -> Request
    , message : Forms -> (Options -> Bytes -> Maybe (Http.Metadata -> Error)) -> Options -> String -> Http.Response Bytes -> ( Maybe Http.Metadata, Result Error BytesMessage )
    , tooLarge : (Bytes.Encode.Encoder -> Int) -> Options -> (() -> Bytes.Encode.Encoder) -> Maybe String
    , overRead : (Bytes -> Int) -> Options -> Bytes -> Maybe (Http.Metadata -> Error)
    , forms : Forms
    , encode : Bytes.Encode.Encoder -> Bytes
    , encodedWidth : Bytes.Encode.Encoder -> Int
    , width : Bytes -> Int
    , timeoutHeader : Maybe ( String, Float -> String )
    , base64 : Bytes -> String
    }


{-| A successful binary answer's message, and the error it stands for when
the method's decoder does not read it, given why.
-}
type alias BytesMessage =
    { bytes : Bytes
    , bad : Proto.Error.Error -> Error
    }


{-| A successful binary answer: its metadata, its body as it came, and the
response message's bytes.
-}
type alias GoodBytes =
    { metadata : Http.Metadata
    , raw : Bytes
    , message : Bytes
    }
