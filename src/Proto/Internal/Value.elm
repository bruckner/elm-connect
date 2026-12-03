module Proto.Internal.Value exposing (Kinds, Reader, reader, value, list, object)

{-| How a `google.protobuf.Value` is read from JSON, shared by `Proto.Value`
and `Proto.Json.Decode`. `Proto.Value` defines the type and
`Proto.Json.Decode` imports it, so neither can hold the reader for the other,
and this module cannot name the constructors: each user hands them over as
`Kinds` and keeps the [`Reader`](#Reader) built from them at its top level.

Each array or object is read in one run that takes each scalar member as its
value and leaves each other member as raw JSON; only those are read again, a
level down, so the reader goes at most as deep as the limit however deeply
the JSON nests.

@docs Kinds, Reader, reader, value, list, object

-}

import Dict exposing (Dict)
import Json.Decode
import Proto.Internal.Depth as Depth


{-| The constructors of JSON's six kinds.
-}
type alias Kinds v =
    { null : v
    , bool : Bool -> v
    , number : Float -> v
    , string : String -> v
    , list : List v -> v
    , object : Dict String v -> v
    }


{-| The constructors with the decoders built from them: of a scalar, and of
an array's and an object's members.
-}
type Reader v
    = Reader (Kinds v) (Json.Decode.Decoder v) (Json.Decode.Decoder (List (Member v))) (Json.Decode.Decoder (List ( String, Member v )))


{-| A member of an array or object: a scalar, read, or anything else, left as
raw JSON for the next level.
-}
type Member v
    = Leaf v
    | Nested Json.Decode.Value


{-| The reader of these constructors, built once by each user.
-}
reader : Kinds v -> Reader v
reader kinds =
    let
        member =
            Json.Decode.oneOf
                [ Json.Decode.map (\n -> Leaf (kinds.number n)) Json.Decode.float
                , Json.Decode.map (\s -> Leaf (kinds.string s)) Json.Decode.string
                , Json.Decode.map (\b -> Leaf (kinds.bool b)) Json.Decode.bool
                , Json.Decode.null (Leaf kinds.null)
                , Json.Decode.map Nested Json.Decode.value
                ]
    in
    Reader kinds
        (Json.Decode.oneOf
            [ Json.Decode.map kinds.number Json.Decode.float
            , Json.Decode.map kinds.string Json.Decode.string
            , Json.Decode.map kinds.bool Json.Decode.bool
            , Json.Decode.null kinds.null
            ]
        )
        (Json.Decode.list member)
        (Json.Decode.keyValuePairs member)


{-| The value at `depth`, 0 outside any array or object: `Nothing` for
something that is not JSON, for an array or object at the limit or inside one
past it, and for a depth outside 0 to the limit.
-}
value : Reader v -> Int -> Json.Decode.Value -> Maybe v
value ((Reader _ scalar _ _) as r) depth json =
    if depth < 0 || depth > Depth.limit then
        Nothing

    else
        case Json.Decode.decodeValue scalar json of
            Ok v ->
                Just v

            Err _ ->
                containerAt r depth json


{-| An array at `depth`, its elements a level down: `Nothing` for JSON that is
not an array, at the limit, or holding a member that does not read. A member
below depth 0 never reads, as `value` says; only an entry can ask for one, so
that is checked here rather than per member.
-}
list : Reader v -> Int -> Json.Decode.Value -> Maybe (List v)
list ((Reader _ _ elementsOf _) as r) depth json =
    if depth < Depth.limit then
        case Json.Decode.decodeValue elementsOf json of
            Ok elements ->
                if depth < -1 && not (List.isEmpty elements) then
                    Nothing

                else
                    items r identity (depth + 1) elements []

            Err _ ->
                Nothing

    else
        Nothing


{-| An object at `depth`, as `list` reads an array.
-}
object : Reader v -> Int -> Json.Decode.Value -> Maybe (Dict String v)
object ((Reader _ _ _ pairsOf) as r) depth json =
    if depth < Depth.limit then
        case Json.Decode.decodeValue pairsOf json of
            Ok pairs ->
                if depth < -1 && not (List.isEmpty pairs) then
                    Nothing

                else
                    members r identity (depth + 1) pairs Dict.empty

            Err _ ->
                Nothing

    else
        Nothing


{-| An array or object at `depth`, as a value.
-}
containerAt : Reader v -> Int -> Json.Decode.Value -> Maybe v
containerAt ((Reader kinds _ elementsOf pairsOf) as r) depth json =
    if depth < Depth.limit then
        case Json.Decode.decodeValue elementsOf json of
            Ok elements ->
                items r kinds.list (depth + 1) elements []

            Err _ ->
                case Json.Decode.decodeValue pairsOf json of
                    Ok pairs ->
                        members r kinds.object (depth + 1) pairs Dict.empty

                    Err _ ->
                        Nothing

    else
        Nothing


{-| An array's members at `depth`, handed to `finish` once all are read: the
array's constructor for a member, nothing for an entry that wants the list
itself. So each array is wrapped once, and a long one is read in a loop.
-}
items : Reader v -> (List v -> r) -> Int -> List (Member v) -> List v -> Maybe r
items r finish depth elements done =
    case elements of
        [] ->
            Just (finish (List.reverse done))

        (Leaf v) :: rest ->
            items r finish depth rest (v :: done)

        (Nested json) :: rest ->
            case containerAt r depth json of
                Just v ->
                    items r finish depth rest (v :: done)

                Nothing ->
                    Nothing


{-| An object's members, as `items` reads an array's. A JSON object has no
two members of one key, so inserting each in turn builds what `Dict.fromList`
of its pairs would.
-}
members : Reader v -> (Dict String v -> r) -> Int -> List ( String, Member v ) -> Dict String v -> Maybe r
members r finish depth pairs done =
    case pairs of
        [] ->
            Just (finish done)

        ( key, Leaf v ) :: rest ->
            members r finish depth rest (Dict.insert key v done)

        ( key, Nested json ) :: rest ->
            case containerAt r depth json of
                Just v ->
                    members r finish depth rest (Dict.insert key v done)

                Nothing ->
                    Nothing
