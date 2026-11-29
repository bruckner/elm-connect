module Proto.Internal.ValueJson exposing (Kinds, Reader, list, object, reader, value)

{-| How a `google.protobuf.Value` is read from JSON, shared by `Proto.Value`
and `Proto.Json.Decode`. Each hands over the constructors as `Kinds`:
`Proto.Json.Decode` imports `Proto.Value`, so `Proto.Value` cannot use its
reader, and the constructors cannot come from here.

The reader recurses one level per array or object, so it goes at most as deep
as the limit and fails past it, however deeply the JSON nests; each node is
taken apart with a shallow decoder, its members left as raw JSON.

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


{-| The constructors with the decoder of a scalar built from them, built once
by [`reader`](#reader) and kept at the top level of the module that uses it.
-}
type Reader v
    = Reader (Kinds v) (Json.Decode.Decoder v)


reader : Kinds v -> Reader v
reader kinds =
    Reader kinds
        (Json.Decode.oneOf
            [ Json.Decode.map kinds.number Json.Decode.float
            , Json.Decode.map kinds.string Json.Decode.string
            , Json.Decode.map kinds.bool Json.Decode.bool
            , Json.Decode.null kinds.null
            ]
        )


{-| The value at `depth`, 0 outside any array or object: `Nothing` for
something that is not JSON, for an array or object at the limit or inside one
past it, and for a depth outside 0 to the limit.
-}
value : Reader v -> Int -> Json.Decode.Value -> Maybe v
value ((Reader kinds scalar) as r) depth json =
    if depth < 0 || depth > Depth.limit then
        Nothing

    else
        case Json.Decode.decodeValue scalar json of
            Ok v ->
                Just v

            Err _ ->
                if depth < Depth.limit then
                    case Json.Decode.decodeValue elementsOf json of
                        Ok elements ->
                            Maybe.map kinds.list (items r (depth + 1) elements [])

                        Err _ ->
                            case Json.Decode.decodeValue pairsOf json of
                                Ok pairs ->
                                    Maybe.map kinds.object (members r (depth + 1) pairs Dict.empty)

                                Err _ ->
                                    Nothing

                else
                    Nothing


{-| An array at `depth`, its elements a level down: `Nothing` for JSON that is
not an array, at the limit, or holding a value [`value`](#value) refuses.
-}
list : Reader v -> Int -> Json.Decode.Value -> Maybe (List v)
list r depth json =
    if depth < Depth.limit then
        case Json.Decode.decodeValue elementsOf json of
            Ok elements ->
                items r (depth + 1) elements []

            Err _ ->
                Nothing

    else
        Nothing


{-| An object at `depth`, as [`list`](#list) reads an array.
-}
object : Reader v -> Int -> Json.Decode.Value -> Maybe (Dict String v)
object r depth json =
    if depth < Depth.limit then
        case Json.Decode.decodeValue pairsOf json of
            Ok pairs ->
                members r (depth + 1) pairs Dict.empty

            Err _ ->
                Nothing

    else
        Nothing


items : Reader v -> Int -> List Json.Decode.Value -> List v -> Maybe (List v)
items r depth elements done =
    case elements of
        [] ->
            Just (List.reverse done)

        element :: rest ->
            case value r depth element of
                Just v ->
                    items r depth rest (v :: done)

                Nothing ->
                    Nothing


{-| A JSON object has no two members of one key, so inserting each in turn
builds what `Dict.fromList` of its pairs would.
-}
members : Reader v -> Int -> List ( String, Json.Decode.Value ) -> Dict String v -> Maybe (Dict String v)
members r depth pairs done =
    case pairs of
        [] ->
            Just done

        ( key, member ) :: rest ->
            case value r depth member of
                Just v ->
                    members r depth rest (Dict.insert key v done)

                Nothing ->
                    Nothing


elementsOf : Json.Decode.Decoder (List Json.Decode.Value)
elementsOf =
    Json.Decode.list Json.Decode.value


pairsOf : Json.Decode.Decoder (List ( String, Json.Decode.Value ))
pairsOf =
    Json.Decode.keyValuePairs Json.Decode.value
