module Proto.Value exposing
    ( Value(..)
    , toJson, fromJson, isValid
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

@docs toJson, fromJson, isValid

-}

import Dict exposing (Dict)
import Json.Decode
import Json.Encode
import Proto.Internal.Depth as Depth


{-| One JSON value: JSON's six kinds, and `ValueKindNotSet` for a
`google.protobuf.Value` that holds none of them. A number is a `Float`, as
protobuf holds it.

A number that is not finite can only come from protobuf binary or from the
application. It is kept: protobuf binary writes it back as it came, and JSON,
which has no form for it, refuses it: [`toJson`](#toJson) gives `Nothing` and
a proto3 JSON write fails ([`Proto.Json.Encode.encode`](Proto-Json-Encode#encode)).

`ValueKindNotSet` is a `Value` message whose kind is not set, which only
protobuf binary can carry (as the empty message) or the application build.
Protobuf binary reads and writes it as it is, so it is not `ValueNull`, which
binary writes as an explicit `null`. JSON has no form for it, so it is refused
as a number that is not finite is.

-}
type Value
    = ValueNull
    | ValueBool Bool
    | ValueNumber Float
    | ValueString String
    | ValueStruct (Dict String Value)
    | ValueList (List Value)
    | ValueKindNotSet


{-| The value as elm/json's JSON, for a port or a decoder of the application's
own, or `Nothing` when it is not valid ([`isValid`](#isValid)): JSON has no
form for a number that is NaN or infinite, nor for
[`ValueKindNotSet`](#Value). An object's members come out in key order.

    toJson (ValueList [ ValueNumber 1, ValueString "x" ])
    -- Just <the JSON [1,"x"]>

    toJson (ValueList [ ValueNumber (0 / 0) ])
    -- Nothing

`Nothing` can only come from a value read from protobuf binary or built by the
application. To learn what is wrong with it, write it with
[`Proto.Json.Encode.value`](Proto-Json-Encode#value), whose refusal says.

-}
toJson : Value -> Maybe Json.Encode.Value
toJson value =
    if isValid value then
        Just (write value)

    else
        Nothing


{-| Whether proto3 JSON has a form for the value: every number it holds,
however deeply, is finite, and it holds no `ValueKindNotSet`.
[`toJson`](#toJson) gives `Just` exactly when it is, and a proto3 JSON write
refuses it otherwise.
-}
isValid : Value -> Bool
isValid value =
    case value of
        ValueNumber n ->
            not (isNaN n || isInfinite n)

        ValueStruct members ->
            Dict.foldl (\_ member ok -> ok && isValid member) True members

        ValueList items ->
            List.all isValid items

        ValueKindNotSet ->
            False

        _ ->
            True


{-| The JSON of a value `isValid` holds valid, which holds no
`ValueKindNotSet`.
-}
write : Value -> Json.Encode.Value
write value =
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
            Json.Encode.list write items

        ValueKindNotSet ->
            Json.Encode.null


{-| A JSON object from its members. `Json.Encode.object` assigns each to a
JavaScript object, and assigning `__proto__` sets its prototype instead, so an
object with that key is built as text and parsed, which keeps it.
-}
objectOf : List ( String, Value ) -> Json.Encode.Value
objectOf pairs =
    if List.any (\( key, _ ) -> key == "__proto__") pairs then
        pairs
            |> List.map (\( key, value ) -> Json.Encode.encode 0 (Json.Encode.string key) ++ ":" ++ Json.Encode.encode 0 (write value))
            |> String.join ","
            |> (\body -> "{" ++ body ++ "}")
            |> Json.Decode.decodeString Json.Decode.value
            |> Result.withDefault (Json.Encode.object (List.map (Tuple.mapSecond write) pairs))

    else
        Json.Encode.object (List.map (Tuple.mapSecond write) pairs)


{-| A value from elm/json's JSON, such as a port hands over. `Nothing` for
something that is not JSON (a function, `undefined`) and for arrays and
objects nested more than 100 deep, which is as deeply as protobuf's readers
nest. A number that is not finite, which JSON text cannot hold but a port can
hand over, is kept, and the value is then not valid ([`isValid`](#isValid)).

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
