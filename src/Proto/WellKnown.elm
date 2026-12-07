module Proto.WellKnown exposing
    ( empty, timestamp, duration
    , fieldMask, any
    , struct, value, listValue, nullValue
    , doubleValue, floatValue
    , int64Value, int64ValueAsInt
    , uint64Value, uint64ValueAsInt
    , int32Value, uint32Value
    , boolValue, stringValue, bytesValue
    , registry, descriptors
    )

{-| The `google.protobuf` types elm-connect maps, as
[`Message`](Proto-Message#Message) values, each in the Elm form generated code
gives the type, with both its codecs. Pack and unpack an `Any` of one with
them.

@docs empty, timestamp, duration
@docs fieldMask, any


# JSON

@docs struct, value, listValue, nullValue


# Wrappers

A wrapper's Elm form is its scalar; a field of one is a `Maybe` of it. The
64-bit wrappers come in both forms the `int64` option chooses between.

@docs doubleValue, floatValue
@docs int64Value, int64ValueAsInt
@docs uint64Value, uint64ValueAsInt
@docs int32Value, uint32Value
@docs boolValue, stringValue, bytesValue


# Tables

The two tables each generated package gives for its own types, here for
these: an `Any` holding one of them converts between proto3 JSON and
protobuf binary through a [`Proto.Registry`](Proto-Registry) with them in
it, and a [`Proto.Descriptors`](Proto-Descriptors) with them in it finds
their descriptors.

@docs registry, descriptors

-}

import Json.Decode
import Json.Encode
import Proto.Any exposing (Any)
import Proto.Binary
import Proto.Descriptors
import Proto.Duration exposing (Duration)
import Proto.Enum exposing (Enum, enum)
import Proto.FieldMask exposing (FieldMask)
import Proto.Internal.WellKnown as Descriptors
import Proto.Json.Decode
import Proto.Json.Encode
import Proto.Message exposing (Message, init, initNested, initWith)
import Proto.Registry
import Proto.Timestamp exposing (Timestamp)
import Proto.Value exposing (ListValue, Struct)


{-| `google.protobuf.Empty`: `()`, written `{}`.
-}
empty : Message ()
empty =
    init "google.protobuf.Empty" (Proto.Json.Encode.succeed << Proto.Json.Encode.empty) Proto.Json.Decode.empty (Proto.Binary.messageEncoder Proto.Binary.empty) (Proto.Binary.messageDecoder Proto.Binary.empty)


{-| `google.protobuf.Timestamp`, written in RFC 3339 (`"2026-10-10T17:19:45.250Z"`).
-}
timestamp : Message Timestamp
timestamp =
    init "google.protobuf.Timestamp" Proto.Json.Encode.timestamp Proto.Json.Decode.timestamp (Proto.Binary.messageEncoder Proto.Binary.timestamp) (Proto.Binary.messageDecoder Proto.Binary.timestamp)


{-| `google.protobuf.Duration`, written as seconds (`"1.5s"`).
-}
duration : Message Duration
duration =
    init "google.protobuf.Duration" Proto.Json.Encode.duration Proto.Json.Decode.duration (Proto.Binary.messageEncoder Proto.Binary.duration) (Proto.Binary.messageDecoder Proto.Binary.duration)


{-| `google.protobuf.FieldMask`: its paths, written comma-separated.
-}
fieldMask : Message FieldMask
fieldMask =
    init "google.protobuf.FieldMask" Proto.Json.Encode.fieldMask Proto.Json.Decode.fieldMask (Proto.Binary.messageEncoder Proto.Binary.fieldMask) (Proto.Binary.messageDecoder Proto.Binary.fieldMask)


{-| `google.protobuf.Any`, a [`Proto.Any.Any`](Proto-Any#Any).
-}
any : Message Any
any =
    initWith "google.protobuf.Any" Proto.Json.Encode.any Proto.Json.Decode.any (Proto.Binary.messageEncoder Proto.Binary.any) (Proto.Binary.messageDecoder Proto.Binary.any)


{-| `google.protobuf.Struct`: a JSON object, a
[`Proto.Value.Struct`](Proto-Value#Struct).
-}
struct : Message Struct
struct =
    -- Its object is at the depth the message is read at; the
    -- decoder is given the depth of what holds it.
    initNested "google.protobuf.Struct" Proto.Json.Encode.struct (\depth -> Proto.Json.Decode.nestedStruct (depth - 1)) (Proto.Binary.messageEncoder Proto.Binary.struct) (Proto.Binary.messageDecoder Proto.Binary.struct)


{-| `google.protobuf.Value`: any JSON.
-}
value : Message Proto.Value.Value
value =
    -- Its outermost array or object is at the depth the message is read at; the
    -- decoder is given the depth of what holds it.
    initNested "google.protobuf.Value" Proto.Json.Encode.value (\depth -> Proto.Json.Decode.nestedValue (depth - 1)) (Proto.Binary.messageEncoder Proto.Binary.value) (Proto.Binary.messageDecoder Proto.Binary.value)


{-| `google.protobuf.ListValue`: a JSON array, a
[`Proto.Value.ListValue`](Proto-Value#ListValue).
-}
listValue : Message ListValue
listValue =
    -- Its array is at the depth the message is read at; the
    -- decoder is given the depth of what holds it.
    initNested "google.protobuf.ListValue" Proto.Json.Encode.listValue (\depth -> Proto.Json.Decode.nestedListValue (depth - 1)) (Proto.Binary.messageEncoder Proto.Binary.listValue) (Proto.Binary.messageDecoder Proto.Binary.listValue)


{-| `google.protobuf.DoubleValue`.
-}
doubleValue : Message Float
doubleValue =
    init "google.protobuf.DoubleValue" (Proto.Json.Encode.succeed << Proto.Json.Encode.double) Proto.Json.Decode.double (Proto.Binary.messageEncoder Proto.Binary.doubleValue) (Proto.Binary.messageDecoder Proto.Binary.doubleValue)


{-| `google.protobuf.FloatValue`.
-}
floatValue : Message Float
floatValue =
    init "google.protobuf.FloatValue" (Proto.Json.Encode.succeed << Proto.Json.Encode.double) Proto.Json.Decode.float (Proto.Binary.messageEncoder Proto.Binary.floatValue) (Proto.Binary.messageDecoder Proto.Binary.floatValue)


{-| `google.protobuf.Int64Value`, its decimal string.
-}
int64Value : Message String
int64Value =
    init "google.protobuf.Int64Value" (Proto.Json.Encode.succeed << Proto.Json.Encode.int64) Proto.Json.Decode.int64 (Proto.Binary.messageEncoder Proto.Binary.int64Value) (Proto.Binary.messageDecoder Proto.Binary.int64Value)


{-| `google.protobuf.Int64Value` as an `Int`, under the `int64=int` option.
-}
int64ValueAsInt : Message Int
int64ValueAsInt =
    init "google.protobuf.Int64Value" (Proto.Json.Encode.succeed << Proto.Json.Encode.int64AsInt) Proto.Json.Decode.int64AsInt (Proto.Binary.messageEncoder Proto.Binary.int64ValueAsInt) (Proto.Binary.messageDecoder Proto.Binary.int64ValueAsInt)


{-| `google.protobuf.UInt64Value`, its decimal string.
-}
uint64Value : Message String
uint64Value =
    init "google.protobuf.UInt64Value" (Proto.Json.Encode.succeed << Proto.Json.Encode.int64) Proto.Json.Decode.uint64 (Proto.Binary.messageEncoder Proto.Binary.uint64Value) (Proto.Binary.messageDecoder Proto.Binary.uint64Value)


{-| `google.protobuf.UInt64Value` as an `Int`, under the `int64=int` option.
-}
uint64ValueAsInt : Message Int
uint64ValueAsInt =
    init "google.protobuf.UInt64Value" (Proto.Json.Encode.succeed << Proto.Json.Encode.int64AsInt) Proto.Json.Decode.uint64AsInt (Proto.Binary.messageEncoder Proto.Binary.uint64ValueAsInt) (Proto.Binary.messageDecoder Proto.Binary.uint64ValueAsInt)


{-| `google.protobuf.Int32Value`.
-}
int32Value : Message Int
int32Value =
    init "google.protobuf.Int32Value" (Proto.Json.Encode.succeed << Json.Encode.int) Proto.Json.Decode.int32 (Proto.Binary.messageEncoder Proto.Binary.int32Value) (Proto.Binary.messageDecoder Proto.Binary.int32Value)


{-| `google.protobuf.UInt32Value`.
-}
uint32Value : Message Int
uint32Value =
    init "google.protobuf.UInt32Value" (Proto.Json.Encode.succeed << Json.Encode.int) Proto.Json.Decode.uint32 (Proto.Binary.messageEncoder Proto.Binary.uint32Value) (Proto.Binary.messageDecoder Proto.Binary.uint32Value)


{-| `google.protobuf.BoolValue`.
-}
boolValue : Message Bool
boolValue =
    init "google.protobuf.BoolValue" (Proto.Json.Encode.succeed << Json.Encode.bool) Json.Decode.bool (Proto.Binary.messageEncoder Proto.Binary.boolValue) (Proto.Binary.messageDecoder Proto.Binary.boolValue)


{-| `google.protobuf.StringValue`.
-}
stringValue : Message String
stringValue =
    init "google.protobuf.StringValue" (Proto.Json.Encode.succeed << Json.Encode.string) Proto.Json.Decode.string (Proto.Binary.messageEncoder Proto.Binary.stringValue) (Proto.Binary.messageDecoder Proto.Binary.stringValue)


{-| `google.protobuf.BytesValue`, its base64 text.
-}
bytesValue : Message String
bytesValue =
    init "google.protobuf.BytesValue" (Proto.Json.Encode.succeed << Proto.Json.Encode.bytes) Proto.Json.Decode.bytes (Proto.Binary.messageEncoder Proto.Binary.bytesValue) (Proto.Binary.messageDecoder Proto.Binary.bytesValue)


{-| The enum `google.protobuf.NullValue`: `()`, its one value `NULL_VALUE`,
written `null`. Since its encoder writes no string,
[`Proto.Enum.toName`](Proto-Enum#toName) gives `""` for it; `fromName` and
`fromNumber` read `"NULL_VALUE"` and `0`. Generated descriptors of a field of it
name its descriptor through this value.
-}
nullValue : Enum ()
nullValue =
    enum Proto.Json.Encode.nullValue Proto.Json.Decode.nullValue () Descriptors.nullValue


{-| The well-known message types: `google.protobuf.Any`, `Timestamp`,
`Duration`, `FieldMask`, `Empty`, `Struct`, `Value`, `ListValue` and the
wrappers. Generated registries leave them out; add this one beside them
when an `Any` may hold one.
-}
registry : Proto.Registry.Registry
registry =
    Proto.Registry.empty
        |> Proto.Registry.register timestamp
        |> Proto.Registry.register duration
        |> Proto.Registry.register fieldMask
        |> Proto.Registry.register empty
        |> Proto.Registry.register struct
        |> Proto.Registry.register value
        |> Proto.Registry.register listValue
        |> Proto.Registry.register doubleValue
        |> Proto.Registry.register floatValue
        |> Proto.Registry.register int64Value
        |> Proto.Registry.register uint64Value
        |> Proto.Registry.register int32Value
        |> Proto.Registry.register uint32Value
        |> Proto.Registry.register boolValue
        |> Proto.Registry.register stringValue
        |> Proto.Registry.register bytesValue
        |> Proto.Registry.register any


{-| The well-known types' descriptors: those of the messages above and of
the enum `NullValue` that `Value` refers to. Each generated package's
`descriptors` holds them; a program building its own table adds this one.
-}
descriptors : Proto.Descriptors.Descriptors
descriptors =
    Proto.Descriptors.fromDescriptors Descriptors.messages Descriptors.enums
