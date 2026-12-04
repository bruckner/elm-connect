module Proto.Value exposing
    ( Value(..)
    , toJson, fromJson, fromJsonToDepth
    , structFromJsonToDepth, listFromJsonToDepth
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


# A `Struct` or `ListValue` alone

[`Proto.Struct`](Proto-Struct) and [`Proto.ListValue`](Proto-ListValue) read
these with their own `fromJson`; the two below are what they call, for code
that has only this module at hand.

@docs structFromJsonToDepth, listFromJsonToDepth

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
fromJsonToDepth levels json =
    if levels < 0 then
        Nothing

    else
        fromJsonAt (startingDepth levels) json


{-| A JSON object's members, as [`Proto.Struct.fromJsonToDepth`](Proto-Struct#fromJsonToDepth)
reads them: `Nothing` for JSON that is not an object, and for one whose
arrays and objects, itself among them, nest more than `levels` deep.

    structFromJsonToDepth 1 (Json.Encode.object [ ( "a", Json.Encode.int 1 ) ])
    -- Just (Dict.fromList [ ( "a", ValueNumber 1 ) ])

    structFromJsonToDepth 1 (Json.Encode.list Json.Encode.int [ 1 ])
    -- Nothing

It gives `Just members` exactly when [`fromJsonToDepth`](#fromJsonToDepth)
gives `Just (ValueStruct members)`, without trying the other kinds first.

-}
structFromJsonToDepth : Int -> Json.Decode.Value -> Maybe (Dict String Value)
structFromJsonToDepth levels json =
    if levels < 0 then
        Nothing

    else
        objectAt (startingDepth levels) json


{-| A JSON array's elements, as [`Proto.ListValue.fromJsonToDepth`](Proto-ListValue#fromJsonToDepth)
reads them: `Nothing` for JSON that is not an array, and for one whose arrays
and objects, itself among them, nest more than `levels` deep.

It gives `Just elements` exactly when [`fromJsonToDepth`](#fromJsonToDepth)
gives `Just (ValueList elements)`, without trying the other kinds first.

-}
listFromJsonToDepth : Int -> Json.Decode.Value -> Maybe (List Value)
listFromJsonToDepth levels json =
    if levels < 0 then
        Nothing

    else
        arrayAt (startingDepth levels) json


{-| The depth a read with `levels` to go starts at: the reader counts up from
0 to the limit, as every reader of the package does.
-}
startingDepth : Int -> Int
startingDepth levels =
    Depth.limit - min levels Depth.limit


{-| The value at `depth`, 0 outside any array or object.
-}
fromJsonAt : Int -> Json.Decode.Value -> Maybe Value
fromJsonAt depth json =
    case Json.Decode.decodeValue scalar json of
        Ok value ->
            Just value

        Err _ ->
            containerAt depth json


{-| An array or object at `depth`, read in one run that takes each scalar
member as its value and leaves each other member as raw JSON; only those are
read again, a level down. `Nothing` for JSON that is neither, at the limit, or
holding a member that does not read.
-}
containerAt : Int -> Json.Decode.Value -> Maybe Value
containerAt depth json =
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


{-| An object at `depth`, as `containerAt` reads one, its members unwrapped.
-}
objectAt : Int -> Json.Decode.Value -> Maybe (Dict String Value)
objectAt depth json =
    if depth < Depth.limit then
        case Json.Decode.decodeValue pairsOf json of
            Ok pairs ->
                case readMembers (depth + 1) pairs Dict.empty of
                    Just (ValueStruct members) ->
                        Just members

                    _ ->
                        Nothing

            Err _ ->
                Nothing

    else
        Nothing


{-| An array at `depth`, as `objectAt` reads an object.
-}
arrayAt : Int -> Json.Decode.Value -> Maybe (List Value)
arrayAt depth json =
    if depth < Depth.limit then
        case Json.Decode.decodeValue elementsOf json of
            Ok elements ->
                case readItems (depth + 1) elements [] of
                    Just (ValueList items) ->
                        Just items

                    _ ->
                        Nothing

            Err _ ->
                Nothing

    else
        Nothing


readItems : Int -> List Member -> List Value -> Maybe Value
readItems depth items done =
    case items of
        [] ->
            Just (ValueList (List.reverse done))

        (Leaf value) :: rest ->
            readItems depth rest (value :: done)

        (Nested json) :: rest ->
            case containerAt depth json of
                Just value ->
                    readItems depth rest (value :: done)

                Nothing ->
                    Nothing


{-| A JSON object has no two members of one key, so inserting each in turn
builds what `Dict.fromList` of its pairs would.
-}
readMembers : Int -> List ( String, Member ) -> Dict String Value -> Maybe Value
readMembers depth members done =
    case members of
        [] ->
            Just (ValueStruct done)

        ( key, Leaf value ) :: rest ->
            readMembers depth rest (Dict.insert key value done)

        ( key, Nested json ) :: rest ->
            case containerAt depth json of
                Just value ->
                    readMembers depth rest (Dict.insert key value done)

                Nothing ->
                    Nothing


{-| A member of an array or object: a scalar, read, or anything else, left as
raw JSON for `containerAt`.
-}
type Member
    = Leaf Value
    | Nested Json.Decode.Value


member : Json.Decode.Decoder Member
member =
    Json.Decode.oneOf
        [ Json.Decode.map (\n -> Leaf (ValueNumber n)) Json.Decode.float
        , Json.Decode.map (\s -> Leaf (ValueString s)) Json.Decode.string
        , Json.Decode.map (\b -> Leaf (ValueBool b)) Json.Decode.bool
        , Json.Decode.null (Leaf ValueNull)
        , Json.Decode.map Nested Json.Decode.value
        ]


scalar : Json.Decode.Decoder Value
scalar =
    Json.Decode.oneOf
        [ Json.Decode.map ValueNumber Json.Decode.float
        , Json.Decode.map ValueString Json.Decode.string
        , Json.Decode.map ValueBool Json.Decode.bool
        , Json.Decode.null ValueNull
        ]


elementsOf : Json.Decode.Decoder (List Member)
elementsOf =
    Json.Decode.list member


pairsOf : Json.Decode.Decoder (List ( String, Member ))
pairsOf =
    Json.Decode.keyValuePairs member
