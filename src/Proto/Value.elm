module Proto.Value exposing
    ( Value(..)
    , toJson, fromJson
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

@docs toJson, fromJson

-}

import Dict exposing (Dict)
import Json.Decode
import Json.Encode
import Proto.Internal.Depth as Depth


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
    fromJsonAt 0


{-| The value at `depth`, 0 outside any array or object. Each call takes one
node apart and recurses into its members one level down, so the recursion is
as deep as the JSON, at most the limit, however wide it is.
-}
fromJsonAt : Int -> Json.Decode.Value -> Maybe Value
fromJsonAt depth json =
    case Json.Decode.decodeValue scalar json of
        Ok value ->
            Just value

        Err _ ->
            if depth < Depth.limit then
                case Json.Decode.decodeValue elementsOf json of
                    Ok elements ->
                        readItems (depth + 1) elements []

                    Err _ ->
                        case Json.Decode.decodeValue pairsOf json of
                            Ok pairs ->
                                readMembers (depth + 1) pairs Dict.empty

                            Err _ ->
                                Nothing

            else
                Nothing


readItems : Int -> List Json.Decode.Value -> List Value -> Maybe Value
readItems depth items done =
    case items of
        [] ->
            Just (ValueList (List.reverse done))

        item :: rest ->
            case fromJsonAt depth item of
                Just value ->
                    readItems depth rest (value :: done)

                Nothing ->
                    Nothing


readMembers : Int -> List ( String, Json.Decode.Value ) -> Dict String Value -> Maybe Value
readMembers depth members done =
    case members of
        [] ->
            Just (ValueStruct done)

        ( key, member ) :: rest ->
            case fromJsonAt depth member of
                Just value ->
                    readMembers depth rest (Dict.insert key value done)

                Nothing ->
                    Nothing


scalar : Json.Decode.Decoder Value
scalar =
    Json.Decode.oneOf
        [ Json.Decode.map ValueNumber Json.Decode.float
        , Json.Decode.map ValueString Json.Decode.string
        , Json.Decode.map ValueBool Json.Decode.bool
        , Json.Decode.null ValueNull
        ]


elementsOf : Json.Decode.Decoder (List Json.Decode.Value)
elementsOf =
    Json.Decode.list Json.Decode.value


pairsOf : Json.Decode.Decoder (List ( String, Json.Decode.Value ))
pairsOf =
    Json.Decode.keyValuePairs Json.Decode.value
