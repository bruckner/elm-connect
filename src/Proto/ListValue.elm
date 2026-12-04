module Proto.ListValue exposing
    ( ListValue
    , toJson, fromJson, fromJsonToDepth
    )

{-| `google.protobuf.ListValue`: a JSON array. A message's `ListValue` field
holds one, and each element is a [`Proto.Value.Value`](Proto-Value#Value):

    [ ValueNumber 1, ValueString "two", ValueNull ]

@docs ListValue


# JSON

@docs toJson, fromJson, fromJsonToDepth

-}

import Json.Decode
import Json.Encode
import Proto.Internal.Depth as Depth
import Proto.Internal.Value as InternalValue
import Proto.Value exposing (Value)


{-| The elements of a JSON array, in order.
-}
type alias ListValue =
    List Value


{-| The list as a JSON array of elm/json's, written as
[`Proto.Value.toJson`](Proto-Value#toJson) writes a `ValueList`.
-}
toJson : ListValue -> Json.Encode.Value
toJson list =
    Proto.Value.toJson (Proto.Value.ValueList list)


{-| A list from elm/json's JSON, such as a port hands over. `Nothing` for
JSON that is not an array, for something in it that is not JSON (a function,
`undefined`), and for arrays and objects nested more than 100 deep, the array
itself counting as one, which is as deeply as protobuf's readers nest.

    fromJson (Json.Encode.list Json.Encode.int [ 1, 2 ])
    -- Just [ ValueNumber 1, ValueNumber 2 ]

    fromJson (Json.Encode.object [])
    -- Nothing

For the reason a read failed, decode with
[`Proto.Json.Decode.listValue`](Proto-Json-Decode#listValue).

-}
fromJson : Json.Decode.Value -> Maybe ListValue
fromJson =
    InternalValue.list reader Depth.limit


{-| [`fromJson`](#fromJson) with a stricter limit: `Nothing` also when the
list's arrays and objects, the list itself among them, nest more than
`levels` deep.

    fromJsonToDepth 1 (Json.Encode.list Json.Encode.int [ 1, 2 ])
    -- Just [ ValueNumber 1, ValueNumber 2 ]

    fromJsonToDepth 1 (Json.Encode.list (Json.Encode.list Json.Encode.int) [ [] ])
    -- Nothing

A smaller limit suits input you do not trust, as
[`Proto.Value.fromJsonToDepth`](Proto-Value#fromJsonToDepth) says. The list
is a level, so a limit of 0 or below reads nothing, and a limit above 100
reads no deeper than `fromJson`.

-}
fromJsonToDepth : Int -> Json.Decode.Value -> Maybe ListValue
fromJsonToDepth =
    InternalValue.list reader


{-| The reader of `Value`'s constructors, built once.
-}
reader : InternalValue.Reader Value
reader =
    InternalValue.reader
        { null = Proto.Value.ValueNull
        , bool = Proto.Value.ValueBool
        , number = Proto.Value.ValueNumber
        , string = Proto.Value.ValueString
        , list = Proto.Value.ValueList
        , object = Proto.Value.ValueStruct
        }
