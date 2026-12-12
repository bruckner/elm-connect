module Codec.UnknownEnumsTargetsTest exposing (suite)

{-| A message holding a kept and a dropped enum in every placement
(`Generated.EnumTargets.*`, the corpus case `unknown_enums_targets_default`:
`Visibility` targeted `keep` against the default `drop`, `Priority` left at
`drop`), read from protobuf binary and from proto3 JSON carrying 7, which
neither enum declares, in each placement, and written back: `Visibility`
holds the number and writes it back, `Priority` drops it as it does without
the option.
-}

import Dict
import Expect
import Generated.EnumTargets.UnknownEnumsTargetsDefault.V1 as V1 exposing (NotePick(..), Priority(..), Visibility(..))
import Json.Decode
import Json.Encode
import Octets exposing (fromHex, toHex)
import Proto.Binary
import Proto.Enum
import Proto.Error
import Proto.Json.Encode
import Test exposing (Test, describe, test)


{-| A `Note` with 7 in every placement but the oneof: each field's key and
value, a `Visibility` field then its `Priority` twin. The repeated fields are
packed, and each map has the one key `"a"`.
-}
everyPlacement : { visibility : String, priority : String }
everyPlacement =
    { visibility = "0807" ++ "1807" ++ "2a0107" ++ "3a050a01611007"
    , priority = "1007" ++ "2007" ++ "320107" ++ "42050a01611007"
    }


everyPlacementJson : String
everyPlacementJson =
    """{"visibility":7,"priority":7,"lastVisibility":7,"lastPriority":7,"visibilities":[7],"priorities":[7],"visibilityByOwner":{"a":7},"priorityByOwner":{"a":7}}"""


binary : String -> Result Proto.Error.Binary V1.Note
binary hex =
    Proto.Binary.decode V1.decodeNoteBinary (fromHex hex)


json : String -> Result String V1.Note
json input =
    Json.Decode.decodeString V1.decodeNote input |> Result.mapError Json.Decode.errorToString


binaryOut : V1.Note -> String
binaryOut note =
    toHex (Proto.Binary.encode V1.encodeNoteBinary note)


jsonOut : V1.Note -> String
jsonOut note =
    case Proto.Json.Encode.encode (V1.encodeNote note) of
        Ok written ->
            Json.Encode.encode 0 written

        Err _ ->
            "refused"


{-| The number a `Visibility` holds when it is one the enum does not declare.
-}
held : Visibility -> Maybe Int
held visibility =
    case visibility of
        VisibilityUnrecognized unrecognized ->
            Just (Proto.Enum.number unrecognized)

        _ ->
            Nothing


{-| What the placements of a `Note` hold, `Visibility`'s numbers and
`Priority`'s values.
-}
placements :
    V1.Note
    ->
        { visibility : Maybe Int
        , lastVisibility : Maybe (Maybe Int)
        , visibilities : List (Maybe Int)
        , visibilityByOwner : List ( String, Maybe Int )
        , priority : Priority
        , lastPriority : Maybe Priority
        , priorities : List Priority
        , priorityByOwner : List ( String, Priority )
        }
placements note =
    { visibility = held note.visibility
    , lastVisibility = Maybe.map held note.lastVisibility
    , visibilities = List.map held note.visibilities
    , visibilityByOwner = Dict.toList (Dict.map (\_ -> held) note.visibilityByOwner)
    , priority = note.priority
    , lastPriority = note.lastPriority
    , priorities = note.priorities
    , priorityByOwner = Dict.toList note.priorityByOwner
    }


{-| A kept number in every placement, and the dropped ones gone.
-}
expected :
    { visibility : Maybe Int
    , lastVisibility : Maybe (Maybe Int)
    , visibilities : List (Maybe Int)
    , visibilityByOwner : List ( String, Maybe Int )
    , priority : Priority
    , lastPriority : Maybe Priority
    , priorities : List Priority
    , priorityByOwner : List ( String, Priority )
    }
expected =
    { visibility = Just 7
    , lastVisibility = Just (Just 7)
    , visibilities = [ Just 7 ]
    , visibilityByOwner = [ ( "a", Just 7 ) ]
    , priority = PriorityUnspecified
    , lastPriority = Nothing
    , priorities = []
    , priorityByOwner = []
    }


suite : Test
suite =
    describe "unknown_enums targets"
        [ test "from binary, the kept enum holds the number in every placement and the dropped one drops it" <|
            \_ ->
                binary (everyPlacement.visibility ++ everyPlacement.priority)
                    |> Result.map placements
                    |> Expect.equal (Ok expected)
        , test "from JSON, the same" <|
            \_ ->
                json everyPlacementJson
                    |> Result.map placements
                    |> Expect.equal (Ok expected)
        , test "written back to binary: the kept enum's numbers come back, the dropped enum's do not" <|
            \_ ->
                binary (everyPlacement.visibility ++ everyPlacement.priority)
                    |> Result.map binaryOut
                    |> Expect.equal (Ok everyPlacement.visibility)
        , test "written back to JSON: the same" <|
            \_ ->
                json everyPlacementJson
                    |> Result.map jsonOut
                    |> Expect.equal (Ok """{"visibility":7,"lastVisibility":7,"visibilities":[7],"visibilityByOwner":{"a":7}}""")
        , test "a oneof member: the kept enum's number sets it, the dropped enum's leaves it unset" <|
            \_ ->
                Expect.all
                    [ \_ -> binary "4807" |> Result.map binaryOut |> Expect.equal (Ok "4807")
                    , \_ -> binary "5007" |> Result.map .pick |> Expect.equal (Ok NotePickNotSet)
                    , \_ -> json """{"pickedVisibility":7}""" |> Result.map jsonOut |> Expect.equal (Ok """{"pickedVisibility":7}""")
                    , \_ -> json """{"pickedPriority":7}""" |> Result.map .pick |> Expect.equal (Ok NotePickNotSet)
                    ]
                    ()
        , test "a number either enum declares reads as its constructor" <|
            \_ ->
                binary ("0801" ++ "1001")
                    |> Result.map (\note -> ( note.visibility, note.priority ))
                    |> Expect.equal (Ok ( VisibilityPublic, PriorityHigh ))
        , test "the kept enum's conversion holds any number; the dropped enum's gives the zero value" <|
            \_ ->
                ( V1.numberOfVisibility (V1.numberToVisibility 7), V1.numberToPriority 7 )
                    |> Expect.equal ( 7, PriorityUnspecified )
        ]
