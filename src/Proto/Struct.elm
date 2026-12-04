module Proto.Struct exposing
    ( Struct
    , toJson, fromJson, fromJsonToDepth
    )

{-| `google.protobuf.Struct`: a JSON object, its members by key. A message's
`Struct` field holds one, and each member is a
[`Proto.Value.Value`](Proto-Value#Value):

    Dict.fromList
        [ ( "name", ValueString "Ada" )
        , ( "tags", ValueList [ ValueString "a", ValueString "b" ] )
        ]

@docs Struct


# JSON

@docs toJson, fromJson, fromJsonToDepth

-}

import Dict exposing (Dict)
import Json.Decode
import Json.Encode
import Proto.Internal.Depth as Depth
import Proto.Internal.Value as InternalValue
import Proto.Value exposing (Value)


{-| The members of a JSON object by key. Two structs are `==` when they hold
the same members, in any order.
-}
type alias Struct =
    Dict String Value


{-| The struct as a JSON object of elm/json's, written as
[`Proto.Value.toJson`](Proto-Value#toJson) writes a `ValueStruct`.
-}
toJson : Struct -> Json.Encode.Value
toJson struct =
    Proto.Value.toJson (Proto.Value.ValueStruct struct)


{-| A struct from elm/json's JSON, such as a port hands over. `Nothing` for
JSON that is not an object, for something in it that is not JSON (a
function, `undefined`), and for arrays and objects nested more than 100 deep,
the object itself counting as one, which is as deeply as protobuf's readers
nest.

    fromJson (Json.Encode.object [ ( "a", Json.Encode.int 1 ) ])
    -- Just (Dict.fromList [ ( "a", ValueNumber 1 ) ])

    fromJson (Json.Encode.list Json.Encode.int [ 1 ])
    -- Nothing

For the reason a read failed, decode with
[`Proto.Json.Decode.struct`](Proto-Json-Decode#struct).

-}
fromJson : Json.Decode.Value -> Maybe Struct
fromJson =
    InternalValue.object reader Depth.limit


{-| [`fromJson`](#fromJson) with a stricter limit: `Nothing` also when the
struct's arrays and objects, the struct itself among them, nest more than
`levels` deep.

    fromJsonToDepth 1 (Json.Encode.object [ ( "a", Json.Encode.int 1 ) ])
    -- Just (Dict.fromList [ ( "a", ValueNumber 1 ) ])

    fromJsonToDepth 1 (Json.Encode.object [ ( "a", Json.Encode.list Json.Encode.int [] ) ])
    -- Nothing

A smaller limit suits input you do not trust, as
[`Proto.Value.fromJsonToDepth`](Proto-Value#fromJsonToDepth) says. The struct
is a level, so a limit of 0 or below reads nothing, and a limit above 100
reads no deeper than `fromJson`.

-}
fromJsonToDepth : Int -> Json.Decode.Value -> Maybe Struct
fromJsonToDepth =
    InternalValue.object reader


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
