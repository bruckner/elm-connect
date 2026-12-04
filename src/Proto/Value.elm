module Proto.Value exposing
    ( Value(..)
    , toJson, fromJson, fromJsonToDepth
    )

{-| `google.protobuf.Value`, `Struct` and `ListValue` as Elm data. A
`Struct` field holds a `Dict String Value`, a `ListValue` field a
`List Value`, and a `Value` field a `Maybe Value`, `Nothing` when it is
absent:

    Dict.fromList
        [ ( "name", ValueString "Ada" )
        , ( "tags", ValueList [ ValueString "a", ValueString "b" ] )
        ]

`==` compares two values by what they hold: an object's key order never
matters, `1` and `1.0` are equal, and so are `-0` and `0`.

@docs Value


# JSON

@docs toJson, fromJson, fromJsonToDepth

-}

import Dict exposing (Dict)
import Json.Decode
import Json.Encode
import Proto.Internal.Depth as Depth
import Proto.Internal.Value as InternalValue


{-| One JSON value: JSON's six kinds. A number is a `Float`, as protobuf
holds it.

A number that is not finite can only come from protobuf binary or from the
application. It is kept: protobuf binary writes it back as it came, and a
proto3 JSON write, which has no form for it, refuses it
([`Proto.Json.Encode.encode`](Proto-Json-Encode#encode)); [`toJson`](#toJson) writes `null`.

-}
type Value
    = ValueNull
    | ValueBool Bool
    | ValueNumber Float
    | ValueString String
    | ValueStruct (Dict String Value)
    | ValueList (List Value)


{-| The value as elm/json's JSON, for a port or a decoder of the application's
own. An object's members come out in key order, and a number that is not
finite comes out as `null`, as JavaScript writes it.
-}
toJson : Value -> Json.Encode.Value
toJson value =
    case value of
        ValueNull ->
            Json.Encode.null

        ValueBool b ->
            Json.Encode.bool b

        ValueNumber n ->
            Json.Encode.float n

        ValueString s ->
            Json.Encode.string s

        ValueStruct members ->
            objectOf (Dict.toList members)

        ValueList items ->
            Json.Encode.list toJson items


{-| A JSON object from its members. `Json.Encode.object` assigns each to a
JavaScript object, and assigning `__proto__` sets its prototype instead, so an
object with that key is built as text and parsed, which keeps it.
-}
objectOf : List ( String, Value ) -> Json.Encode.Value
objectOf pairs =
    if List.any (\( key, _ ) -> key == "__proto__") pairs then
        pairs
            |> List.map (\( key, value ) -> Json.Encode.encode 0 (Json.Encode.string key) ++ ":" ++ Json.Encode.encode 0 (toJson value))
            |> String.join ","
            |> (\body -> "{" ++ body ++ "}")
            |> Json.Decode.decodeString Json.Decode.value
            |> Result.withDefault (Json.Encode.object (List.map (Tuple.mapSecond toJson) pairs))

    else
        Json.Encode.object (List.map (Tuple.mapSecond toJson) pairs)


{-| A value from elm/json's JSON, such as a port hands over. `Nothing` for
something that is not JSON (a function, `undefined`) and for arrays and
objects nested more than 100 deep, which is as deeply as protobuf's readers
nest. A number that is not finite is kept, as `toJson` documents.

For the reason a read failed, decode with
[`Proto.Json.Decode.value`](Proto-Json-Decode#value).

-}
fromJson : Json.Decode.Value -> Maybe Value
fromJson =
    InternalValue.value reader Depth.limit


{-| [`fromJson`](#fromJson) with a stricter limit: `Nothing` also when the
value's arrays and objects nest more than `levels` deep.

    fromJsonToDepth 1 (Json.Encode.list Json.Encode.int [ 1, 2 ])
    -- Just (ValueList [ ValueNumber 1, ValueNumber 2 ])

    fromJsonToDepth 1 (Json.Encode.list (Json.Encode.list Json.Encode.int) [ [ 1 ] ])
    -- Nothing

A smaller limit suits input you do not trust: the read stops at the first
array or object deeper than you allow. It also tells whether a value fits a
message: a `Value` field of a message nested `k` deep can nest `100 - k`
levels before a protobuf reader refuses the whole message.

Every array and object is a level, an empty one too: with a limit of 0 only a
string, number, boolean or `null` reads, and below 0 nothing does. A limit
above 100 reads no deeper than `fromJson`.

-}
fromJsonToDepth : Int -> Json.Decode.Value -> Maybe Value
fromJsonToDepth =
    InternalValue.value reader


reader : InternalValue.Reader Value
reader =
    InternalValue.reader
        { null = ValueNull
        , bool = ValueBool
        , number = ValueNumber
        , string = ValueString
        , list = ValueList
        , object = ValueStruct
        }
