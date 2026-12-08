module Proto.Value exposing
    ( Value(..), Struct, ListValue
    , toJson, fromJson, fromJsonToDepth, isValid
    , structFromJson, structFromJsonToDepth, listFromJson, listFromJsonToDepth
    )

{-| `google.protobuf.Value`, `Struct` and `ListValue` as Elm data. A
`Value` field holds a `Maybe Value`, `Nothing` when it is absent, a `Struct`
field a [`Struct`](#Struct), and a `ListValue` field a
[`ListValue`](#ListValue). A struct is a `Dict`:

    Dict.fromList
        [ ( "name", ValueString "Ada" )
        , ( "tags", ValueList [ ValueString "a", ValueString "b" ] )
        ]

`==` compares two values by what they hold: an object's key order never
matters, `1` and `1.0` are equal, and so are `-0` and `0`.

@docs Value, Struct, ListValue


# JSON

The reads give `Nothing` past 100 levels of arrays and objects, as protobuf's
readers do; their `…ToDepth` forms take a stricter limit, for input you do not
trust.

@docs toJson, fromJson, fromJsonToDepth, isValid


# A `Struct` or `ListValue` alone

These read a [`Struct`](#Struct) or a [`ListValue`](#ListValue) straight from
JSON, trying no other kind first.

@docs structFromJson, structFromJsonToDepth, listFromJson, listFromJsonToDepth

-}

import Dict exposing (Dict)
import Json.Decode
import Json.Encode
import Proto.Internal.Depth as Depth


{-| One JSON value: `ValueKindNotSet` for a `google.protobuf.Value` that holds
no kind, then JSON's six kinds. A number is a `Float`, as protobuf holds it.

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
    = ValueKindNotSet
    | ValueNull
    | ValueBool Bool
    | ValueNumber Float
    | ValueString String
    | ValueStruct (Dict String Value)
    | ValueList (List Value)


{-| `google.protobuf.Struct`: a JSON object, its members by key. It is a plain
`Dict`, so a struct is written as one and every `Dict` function works on one.
-}
type alias Struct =
    Dict String Value


{-| `google.protobuf.ListValue`: a JSON array, its elements in order. It is a
plain list, so a list value is written as a list and every `List` function
works on one.
-}
type alias ListValue =
    List Value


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
    case value of
        ValueNull ->
            Just Json.Encode.null

        ValueBool b ->
            Just (Json.Encode.bool b)

        ValueNumber n ->
            if isNaN n || isInfinite n then
                Nothing

            else
                Just (Json.Encode.float n)

        ValueString s ->
            Just (Json.Encode.string s)

        ValueStruct members ->
            case Dict.foldr memberJson (Just []) members of
                Just pairs ->
                    Just (objectOf (Dict.member "__proto__" members) pairs)

                Nothing ->
                    Nothing

        ValueList items ->
            itemsJson items []

        ValueKindNotSet ->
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


{-| A list's JSON, or `Nothing` from the first element that has none: one
walk that checks each element as it builds it, so a valid list is not walked
twice. A number is written here rather than through `toJson`, which would
wrap it in a `Just` only for this loop to unwrap; without that, a list of
numbers costs more than a check and a build did. The loop calls itself only
in tail position, which the compiler turns into a loop, so a long list takes
no stack.
-}
itemsJson : List Value -> List Json.Encode.Value -> Maybe Json.Encode.Value
itemsJson items done =
    case items of
        [] ->
            Just (Json.Encode.list (\json -> json) (List.reverse done))

        item :: rest ->
            case item of
                ValueNumber n ->
                    if isNaN n || isInfinite n then
                        Nothing

                    else
                        itemsJson rest (Json.Encode.float n :: done)

                _ ->
                    case toJson item of
                        Just json ->
                            itemsJson rest (json :: done)

                        Nothing ->
                            Nothing


{-| One step of the fold that builds a struct's members' JSON: the member's
JSON added to those built so far, or `Nothing` from the first member that has
none, which the rest of the fold passes on without building anything.
`Dict.foldr` visits the keys from the last, so the pairs come out in key order
with nothing to reverse.
-}
memberJson : String -> Value -> Maybe (List ( String, Json.Encode.Value )) -> Maybe (List ( String, Json.Encode.Value ))
memberJson key member acc =
    case acc of
        Just pairs ->
            case toJson member of
                Just json ->
                    Just (( key, json ) :: pairs)

                Nothing ->
                    Nothing

        Nothing ->
            Nothing


{-| A JSON object from its members' JSON. `Json.Encode.object` assigns each to
a JavaScript object, and assigning `__proto__` sets its prototype instead, so
an object with that key is built as text and parsed, which keeps it.
-}
objectOf : Bool -> List ( String, Json.Encode.Value ) -> Json.Encode.Value
objectOf hasProto pairs =
    if hasProto then
        pairs
            |> List.map (\( key, json ) -> Json.Encode.encode 0 (Json.Encode.string key) ++ ":" ++ Json.Encode.encode 0 json)
            |> String.join ","
            |> (\body -> "{" ++ body ++ "}")
            |> Json.Decode.decodeString Json.Decode.value
            |> Result.withDefault (Json.Encode.object pairs)

    else
        Json.Encode.object pairs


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


{-| [`fromJson`](#fromJson) with a stricter limit: `Nothing` also when the
value's arrays and objects nest more than `levels` deep.

    fromJsonToDepth 1 (Json.Encode.list Json.Encode.int [ 1, 2 ])
    -- Just (ValueList [ ValueNumber 1, ValueNumber 2 ])

    fromJsonToDepth 1 (Json.Encode.list (Json.Encode.list Json.Encode.int) [ [ 1 ] ])
    -- Nothing

The read stops at the first array or object deeper than you allow. The limit
also tells whether a value fits a message: a `Value` field of a message
nested `k` deep, the outermost message counting as 1, can nest `100 - k`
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


{-| A `google.protobuf.Struct` from elm/json's JSON: the members of a JSON
object. `Nothing` for JSON that is not an object, and otherwise as
[`fromJson`](#fromJson) says, the object itself counting as one of the 100
levels.

    structFromJson (Json.Encode.object [ ( "a", Json.Encode.int 1 ) ])
    -- Just (Dict.fromList [ ( "a", ValueNumber 1 ) ])

    structFromJson (Json.Encode.list Json.Encode.int [ 1 ])
    -- Nothing

It gives `Just members` exactly when `fromJson` gives
`Just (ValueStruct members)`. For the reason a read failed, decode with
[`Proto.Json.Decode.struct`](Proto-Json-Decode#struct).

-}
structFromJson : Json.Decode.Value -> Maybe Struct
structFromJson =
    objectAt 0


{-| [`structFromJson`](#structFromJson) with a stricter limit, as
[`fromJsonToDepth`](#fromJsonToDepth) is `fromJson`'s: `Nothing` also when
the object's arrays and objects, the object itself among them, nest more than
`levels` deep. The object is a level, so a limit of 0 or below reads nothing,
and a limit above 100 reads no deeper than `structFromJson`.

    structFromJsonToDepth 1 (Json.Encode.object [ ( "a", Json.Encode.int 1 ) ])
    -- Just (Dict.fromList [ ( "a", ValueNumber 1 ) ])

    structFromJsonToDepth 1 (Json.Encode.object [ ( "a", Json.Encode.list Json.Encode.int [] ) ])
    -- Nothing

-}
structFromJsonToDepth : Int -> Json.Decode.Value -> Maybe Struct
structFromJsonToDepth levels json =
    if levels < 0 then
        Nothing

    else
        objectAt (startingDepth levels) json


{-| A `google.protobuf.ListValue` from elm/json's JSON: the elements of a JSON
array. `Nothing` for JSON that is not an array, and otherwise as
[`fromJson`](#fromJson) says, the array itself counting as one of the 100
levels.

    listFromJson (Json.Encode.list Json.Encode.int [ 1, 2 ])
    -- Just [ ValueNumber 1, ValueNumber 2 ]

    listFromJson (Json.Encode.object [ ( "a", Json.Encode.int 1 ) ])
    -- Nothing

It gives `Just elements` exactly when `fromJson` gives
`Just (ValueList elements)`. For the reason a read failed, decode with
[`Proto.Json.Decode.listValue`](Proto-Json-Decode#listValue).

-}
listFromJson : Json.Decode.Value -> Maybe ListValue
listFromJson =
    arrayAt 0


{-| [`listFromJson`](#listFromJson) with a stricter limit, as
[`structFromJsonToDepth`](#structFromJsonToDepth) is `structFromJson`'s: the
array is a level, so a limit of 0 or below reads nothing, and a limit above
100 reads no deeper than `listFromJson`.

    listFromJsonToDepth 1 (Json.Encode.list (Json.Encode.list Json.Encode.int) [ [] ])
    -- Nothing

-}
listFromJsonToDepth : Int -> Json.Decode.Value -> Maybe ListValue
listFromJsonToDepth levels json =
    if levels < 0 then
        Nothing

    else
        arrayAt (startingDepth levels) json


{-| The depth a read allowed `levels` more levels starts at: the reader counts
up from 0 towards the limit, as every reader of the package does.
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
holding a member that does not read. The recursion is as deep as the JSON,
at most the limit. The member loops call themselves only in tail position,
which the compiler turns into a loop, so a wide container takes no stack.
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
objectAt : Int -> Json.Decode.Value -> Maybe Struct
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


{-| An array at `depth`, as `objectAt` reads an object, but first tried as an
array of scalars alone, which reads in one run with nothing to unwrap. That
run fails at the top (`Failure`) for JSON that is not an array, which is then
refused, and at an element (`Index`) for an array holding a container, which
is then read member by member.
-}
arrayAt : Int -> Json.Decode.Value -> Maybe ListValue
arrayAt depth json =
    if depth < Depth.limit then
        case Json.Decode.decodeValue scalars json of
            Ok items ->
                Just items

            Err (Json.Decode.Index _ _) ->
                case Json.Decode.decodeValue elementsOf json of
                    Ok elements ->
                        case readItems (depth + 1) elements [] of
                            Just (ValueList items) ->
                                Just items

                            _ ->
                                Nothing

                    Err _ ->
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


leafOrNested : Json.Decode.Decoder Member
leafOrNested =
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


scalars : Json.Decode.Decoder (List Value)
scalars =
    Json.Decode.list scalar


elementsOf : Json.Decode.Decoder (List Member)
elementsOf =
    Json.Decode.list leafOrNested


pairsOf : Json.Decode.Decoder (List ( String, Member ))
pairsOf =
    Json.Decode.keyValuePairs leafOrNested
