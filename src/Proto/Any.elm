module Proto.Any exposing
    ( Any, typeUrl, typeName, is
    , pack, packWith
    , unpack, tryUnpack
    , bytes
    , toJson, fromJson
    , describe
    )

{-| `google.protobuf.Any`: a message of any type, with the URL naming its type.

An `Any` holds the message's protobuf binary, whatever the codec its calls
use; its proto3 JSON is a projection through a
[`Proto.Registry`](Proto-Registry). It packs and unpacks with the typed values
generated code gives each message:

    detail : Proto.Any.Any
    detail =
        Proto.Any.pack Notes.V1.messageNote note

    Proto.Any.unpack Notes.V1.messageNote detail
    --> Just note

@docs Any, typeUrl, typeName, is


# Packing and unpacking

@docs pack, packWith
@docs unpack, tryUnpack


# Reading

@docs bytes


# Converting

@docs toJson, fromJson


# Describing

@docs describe

-}

import Bytes exposing (Bytes)
import Bytes.Encode
import Dict
import Json.Decode
import Json.Encode
import Proto.Bytes
import Proto.Descriptors as Descriptors exposing (Descriptors)
import Proto.Error exposing (Error(..))
import Proto.Internal.Any as Internal
import Proto.Internal.Binary
import Proto.Internal.JsonError as JsonError
import Proto.Internal.Message as InternalMessage
import Proto.Internal.Registry as InternalRegistry
import Proto.Json.Decode
import Proto.Json.Encode
import Proto.Message as Message exposing (Message)
import Proto.Registry exposing (Registry)


{-| A packed message's protobuf binary and its type URL. It is opaque: build
one with [`pack`](#pack), or decode one, and read it with the functions here.

`==` compares two by their type URL and content: an `Any` read from proto3
JSON holds the binary its registry converts the JSON to, so it is `==` to the
same message read from binary or packed, and so is any message holding it.

An `Any` of a type the registry lacks, read through a
[lenient](Proto-Registry#lenient) registry, holds its JSON alone, and no
binary ([`bytes`](#bytes)). `==` compares two such `Any`s by their JSON as
values, which is not protobuf's equality (the same message written with and
without its defaults differs), and one never equals an `Any` holding binary.

The package site and compiler errors may show it as `Proto.Internal.Any.Any`,
its name inside the package.

-}
type alias Any =
    Internal.Any


{-| The URL naming the packed message's type, such as
`type.googleapis.com/notes.v1.Note`; `""` for the empty `Any`.
-}
typeUrl : Any -> String
typeUrl (Internal.Any url _) =
    url


{-| The packed message's full name: the type URL after its last `/`, such as
`notes.v1.Note`.
-}
typeName : Any -> String
typeName (Internal.Any url _) =
    Internal.nameOf url


{-| Whether the packed message is of this type, by full name.
-}
is : Message a -> Any -> Bool
is message any =
    typeName any == Message.typeName message



-- PACKING AND UNPACKING


{-| A message as an `Any`, its type URL prefixed `type.googleapis.com/`, as
protobuf's own libraries write it. A message holding an `Any` held as JSON
alone, which a [lenient](Proto-Registry#lenient) registry reads, is packed as
its JSON alone too, since its binary would lose that `Any`.
-}
pack : Message a -> a -> Any
pack message value =
    packWith "type.googleapis.com" message value


{-| [`pack`](#pack) with another prefix: `packWith "example.com/types"
messageNote note` has the type URL `example.com/types/notes.v1.Note`.
-}
packWith : String -> Message a -> a -> Any
packWith prefix ((InternalMessage.Message _ codecs) as message) value =
    let
        binary () =
            Internal.Binary (Proto.Bytes.toBase64 (Bytes.Encode.encode (codecs.encodeBinary value)))
    in
    Internal.Any (prefixed prefix message)
        (if not codecs.holdsAny then
            -- A message that holds no `Any` has no `Any` held as JSON alone
            -- to lose, so its JSON is not written to look for one.
            binary ()

         else
            -- An empty table writes an `Any` held as JSON alone when it is
            -- lenient and refuses it when strict; every other `Any` fails
            -- both ways, so only the lenient write succeeding finds one.
            case codecs.encodeJson (InternalRegistry.Registry InternalRegistry.Strict 0 Dict.empty) value of
                Ok _ ->
                    binary ()

                Err _ ->
                    case codecs.encodeJson (InternalRegistry.Registry InternalRegistry.Lenient 0 Dict.empty) value of
                        Ok json ->
                            -- Only the refusal of an `Any` held as JSON alone
                            -- failed: the binary would lose that `Any`.
                            Internal.Json json

                        Err _ ->
                            binary ()
        )


prefixed : String -> Message a -> String
prefixed prefix message =
    if String.endsWith "/" prefix then
        prefix ++ Message.typeName message

    else
        prefix ++ "/" ++ Message.typeName message


{-| The packed message, if it is of this type and its binary is that message.
-}
unpack : Message a -> Any -> Maybe a
unpack message any =
    Result.toMaybe (tryUnpack message any)


{-| The packed message, or why it cannot be read: `TypeMismatch` when the
`Any` holds another type than the typed value's (both full names: the typed
value's as `expected`, the `Any`'s as `actual`), or `BadBinary` when its binary is not that
message, which the sender's message and yours disagreeing causes and nothing
in the program fixes. Test the type with [`is`](#is) first to tell the two
apart before unpacking.

It is read from the binary. An `Any` held as JSON alone, which a
[lenient](Proto-Registry#lenient) registry reads, is read from its JSON with
the message's JSON decoder, an `Any` inside it read leniently too, and fails
with that JSON's `BadJson`.

-}
tryUnpack : Message a -> Any -> Result Error a
tryUnpack ((InternalMessage.Message _ codecs) as message) ((Internal.Any _ payload) as any) =
    if is message any then
        case payload of
            Internal.Json json ->
                Json.Decode.decodeValue (codecs.decodeJson (InternalRegistry.Registry InternalRegistry.Lenient 0 Dict.empty)) json
                    |> Result.mapError (JsonError.scrub >> BadJson)

            Internal.Binary base64 ->
                Proto.Internal.Binary.runBase64 codecs.decodeBinary base64
                    |> Result.mapError BadBinary

    else
        Err (TypeMismatch { expected = Message.typeName message, actual = typeName any })



-- READING


{-| The packed message's protobuf binary: `Nothing` for an `Any` held as JSON
alone, which a [lenient](Proto-Registry#lenient) registry reads, and which
is written as protobuf binary as its type URL alone. `Just` an empty
`Bytes` is an empty message.
-}
bytes : Any -> Maybe Bytes
bytes (Internal.Any _ payload) =
    Internal.base64Of payload
        |> Maybe.map (Proto.Bytes.fromBase64 >> Maybe.withDefault Proto.Bytes.empty)



-- CONVERTING


{-| The `Any` as proto3 JSON: an object with `"@type"`, the type URL, beside
the packed message's fields, converted from its binary through the registry's
entry for its type; for a well-known type with a JSON form of its own, such
as `google.protobuf.Timestamp`, that form under `"value"`. It is what
[`Proto.Json.Encode.any`](Proto-Json-Encode#any) writes, and
[`fromJson`](#fromJson) reads it back. The empty `Any`, with no type URL,
gives `{}`.

    Proto.Any.toJson Notes.V1.registry (Proto.Any.pack Notes.V1.messageNote note)
    -- Ok <the JSON {"@type":"type.googleapis.com/notes.v1.Note","title":"groceries"}>

It fails with [`UnregisteredType`](Proto-Error#Error) for a type the registry
has no entry for, and with [`BadBinary`](Proto-Error#Error) when the binary
is not that message; an `Any` the message holds, at any depth, fails the same
ways, named by its own type. Register the type: its package's `registry`,
[`Proto.WellKnown.registry`](Proto-WellKnown#registry),
[`Proto.ErrorDetails.registry`](Proto-ErrorDetails#registry), or
[`Proto.Registry.register`](Proto-Registry#register) of its typed value.

An `Any` held as JSON alone, which a [lenient](Proto-Registry#lenient)
registry reads, gives that JSON as it is held, once the registry's entry
for its type has read it as that message: it fails with
[`BadJson`](Proto-Error#Error) when it is not, and with `UnregisteredType`
for an `Any` inside it of a type a strict registry lacks. A registry with
no entry for its type gives the JSON unread when lenient, and fails with
`UnregisteredType` when strict, as for an `Any` holding binary.

-}
toJson : Registry -> Any -> Result Error Json.Encode.Value
toJson registry any =
    Proto.Json.Encode.encodeWith registry (Proto.Json.Encode.any any)


{-| An `Any` read from its proto3 JSON: an object with `"@type"`, holding the
message's fields or, for a well-known type with a JSON form of its own, such
as `google.protobuf.Timestamp`, that form under `"value"`. The registry's
entry for its type converts the JSON to the message's binary, which the
`Any` holds; `{}` is the empty `Any`, with no type URL. It reads what
[`toJson`](#toJson) gives, as
[`Proto.Json.Decode.any`](Proto-Json-Decode#any) does.

    Proto.Any.fromJson Notes.V1.registry json
        |> Result.map (Proto.Any.unpack Notes.V1.messageNote)

It fails with [`UnregisteredType`](Proto-Error#Error), naming the type URL,
for a type the registry has no entry for, its own or that of an `Any` its
message holds, at any depth: register the type, as for `toJson`. A [lenient](Proto-Registry#lenient) registry reads such an
`Any` as its JSON alone instead. It fails with [`BadJson`](Proto-Error#Error)
for anything else that is not an `Any`, lenient or not: JSON that is not an
object, an object without `"@type"` (but for `{}`), a `"@type"` that is not
a type URL, JSON that is not the message its type names (the error's path
leads to the member that is not), and `Any`s nested more than 100 levels
deep, which protobuf's own runtimes refuse too. Nothing in the program fixes
those: the JSON is not an `Any` it can read.

-}
fromJson : Registry -> Json.Decode.Value -> Result Error Any
fromJson registry json =
    case Json.Decode.decodeValue (Proto.Json.Decode.any registry) json of
        Ok any ->
            Ok any

        Err problem ->
            case InternalRegistry.unregistered registry problem of
                Just url ->
                    Err (UnregisteredType url)

                Nothing ->
                    Err (BadJson (JsonError.scrub problem))



-- DESCRIBING


{-| The descriptor of the packed message's type, if the descriptors have it.
-}
describe : Descriptors -> Any -> Maybe Message.Descriptor
describe descriptors any =
    Descriptors.message (typeName any) descriptors
