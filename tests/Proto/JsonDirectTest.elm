module Proto.JsonDirectTest exposing (suite)

import Expect
import Json.Decode
import Json.Encode
import Proto.Json.Decode
import Proto.Json.Encode
import Proto.Timestamp
import Test exposing (Test, describe, test)
import Time


{-| Objects the direct steps and the checking steps must read alike, for
names no object inherits: each name present, absent, `null` or of the wrong
type, both spellings at once, own keys named like inherited properties beside
them, and `__proto__` as a key of the input.
-}
objects : List String
objects =
    [ "{}"
    , """{"title":"a","displayName":"b"}"""
    , """{"title":"a","display_name":"b"}"""
    , """{"displayName":"b","display_name":"c"}"""
    , """{"displayName":"b","display_name":null}"""
    , """{"title":null,"displayName":null,"count":null,"label":null}"""
    , """{"title":5}"""
    , """{"constructor":"c","toString":"t","valueOf":1,"title":"a"}"""
    , """{"__proto__":{"title":"inherited?","displayName":"no"}}"""
    , """{"__proto__":null,"title":"a"}"""
    , """{"hasOwnProperty":"x","display_name":"d"}"""
    , """{"count":1,"the_label":2}"""
    , """{"label":3,"the_label":4}"""
    , """{"text":"t","page_count":2}"""
    , """{"text":"t"}"""
    , """{"pageCount":3,"page_count":4}"""
    , """{"text":null,"pageCount":null}"""
    , """{"note":null}"""
    ]


{-| A oneof read as a description of the member found, so that both
decoders' results compare with `==`.
-}
type alias Read =
    { title : String, displayName : String, count : Maybe (Maybe Int), label : Maybe (Maybe Int), kind : String, note : String }


note : Json.Decode.Decoder String
note =
    Json.Decode.map (\n -> "note " ++ Maybe.withDefault "null" (Maybe.map String.fromInt n)) (Json.Decode.nullable Json.Decode.int)


safe : Json.Decode.Decoder Read
safe =
    Proto.Json.Decode.message
        (Json.Decode.succeed Read
            |> Proto.Json.Decode.field "title" "" Json.Decode.string
            |> Proto.Json.Decode.fieldEither "displayName" "display_name" "" Json.Decode.string
            |> Proto.Json.Decode.nullField "count" (Json.Decode.nullable Json.Decode.int)
            |> Proto.Json.Decode.nullFieldEither "label" "the_label" (Json.Decode.nullable Json.Decode.int)
            |> Proto.Json.Decode.oneof
                (Proto.Json.Decode.members "kind"
                    "unset"
                    [ Proto.Json.Decode.member "text" (Json.Decode.map ((++) "text ") Json.Decode.string)
                    , Proto.Json.Decode.memberEither "pageCount" "page_count" (Json.Decode.map (\n -> "pageCount " ++ String.fromInt n) Json.Decode.int)
                    ]
                )
            |> Proto.Json.Decode.oneof
                (Proto.Json.Decode.members "other"
                    "unset"
                    [ Proto.Json.Decode.nullMember "note" note
                    , Proto.Json.Decode.nullMemberEither "noteToo" "note_too" note
                    ]
                )
        )


direct : Json.Decode.Decoder Read
direct =
    Proto.Json.Decode.message
        (Json.Decode.succeed Read
            |> Proto.Json.Decode.fieldDirect "title" "" Json.Decode.string
            |> Proto.Json.Decode.fieldEitherDirect "displayName" "display_name" "" Json.Decode.string
            |> Proto.Json.Decode.nullFieldDirect "count" (Json.Decode.nullable Json.Decode.int)
            |> Proto.Json.Decode.nullFieldEitherDirect "label" "the_label" (Json.Decode.nullable Json.Decode.int)
            |> Proto.Json.Decode.oneof
                (Proto.Json.Decode.members "kind"
                    "unset"
                    [ Proto.Json.Decode.memberDirect "text" (Json.Decode.map ((++) "text ") Json.Decode.string)
                    , Proto.Json.Decode.memberEitherDirect "pageCount" "page_count" (Json.Decode.map (\n -> "pageCount " ++ String.fromInt n) Json.Decode.int)
                    ]
                )
            |> Proto.Json.Decode.oneof
                (Proto.Json.Decode.members "other"
                    "unset"
                    [ Proto.Json.Decode.nullMemberDirect "note" note
                    , Proto.Json.Decode.nullMemberEitherDirect "noteToo" "note_too" note
                    ]
                )
        )


outcome : Json.Decode.Decoder Read -> String -> Result String Read
outcome decoder json =
    Json.Decode.decodeString decoder json |> Result.mapError Json.Decode.errorToString


stamp : Proto.Timestamp.Timestamp
stamp =
    Proto.Timestamp.fromPosix (Time.millisToPosix 1500)


pairs : List ( String, Maybe Json.Encode.Value )
pairs =
    [ ( "title", Just (Json.Encode.string "a") )
    , ( "absent", Nothing )
    , ( "constructor", Just (Json.Encode.int 1) )
    , ( "toString", Just (Json.Encode.string "t") )
    ]


written : Proto.Json.Encode.Encoder Never -> String
written encoder =
    Json.Encode.encode 0 (Proto.Json.Encode.encodeTotal encoder)


suite : Test
suite =
    describe "steps for names no object inherits"
        [ test "the direct reads give what the checking reads give, on every object" <|
            \_ ->
                List.map (outcome direct) objects
                    |> Expect.equalLists (List.map (outcome safe) objects)
        , test "the direct reads do not find a key inherited through a __proto__ key" <|
            \_ ->
                outcome direct """{"__proto__":{"title":"x"}}"""
                    |> Result.map .title
                    |> Expect.equal (Ok "")
        , test "objectDirect writes what object writes, for keys that are not __proto__" <|
            \_ ->
                written (Proto.Json.Encode.objectDirect pairs)
                    |> Expect.equal (written (Proto.Json.Encode.object pairs))
        , test "checkedObjectDirect writes and refuses as checkedObject does" <|
            \_ ->
                let
                    runs at =
                        [ Proto.Json.Encode.fields pairs
                        , Proto.Json.Encode.checkedFields [ ( "at", Proto.Json.Encode.optional Proto.Json.Encode.timestamp at ) ]
                        , Proto.Json.Encode.fields [ ( "valueOf", Just (Json.Encode.bool True) ) ]
                        ]

                    run encoder =
                        Proto.Json.Encode.encode encoder |> Result.map (Json.Encode.encode 0)

                    times =
                        [ Nothing, Just stamp, Just (Proto.Timestamp.fromPosix (Time.millisToPosix -999999999999999)) ]
                in
                List.map (runs >> Proto.Json.Encode.checkedObjectDirect >> run) times
                    |> Expect.equalLists (List.map (runs >> Proto.Json.Encode.checkedObject >> run) times)
        ]
