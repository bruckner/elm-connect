module Proto.UnknownEnumsTest exposing (suite)

{-| An enum value the client does not know, read from protobuf binary as a
number and from proto3 JSON as a number or a name, in each placement and
under each `unknown_json_fields` value: read as if the field, list element, map entry
or oneof member holding it had not been sent, but for a name under `reject`,
which fails the decode. `codec.proto`'s `Kind` (`KIND_UNSPECIFIED`,
`KIND_TEXT`, `KIND_IMAGE`, `KIND_NEGATIVE = -1`) sits in every placement; its
modules are generated under `codec=both` (`ignore`, the default) and
`unknown_json_fields=reject`.
-}

import Dict
import Expect
import Generated.Codec.Both.Codec.V1 as Ignore
import Generated.Codec.Reject.Codec.V1 as Reject exposing (ChoicePick(..), Kind(..))
import Json.Decode
import Octets exposing (bytesOf)
import Proto.Binary
import Proto.Enum
import Proto.Json.Decode
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "an enum value the client does not know"
        [ withoutPresence
        , optional
        , repeated
        , maps
        , oneofs
        , alone
        , names
        , runtime
        , large
        ]


{-| Whether a JSON decode fails.
-}
jsonFails : Json.Decode.Decoder a -> String -> Expect.Expectation
jsonFails decoder input =
    case Json.Decode.decodeString decoder input of
        Err _ ->
            Expect.pass

        Ok _ ->
            Expect.fail ("decodes: " ++ input)


{-| The path and the text of a JSON decode's failure, or the decoded value.
-}
refusal : Json.Decode.Decoder a -> String -> Result ( List String, String ) a
refusal decoder input =
    let
        go acc error =
            case error of
                Json.Decode.Field key inner ->
                    go (key :: acc) inner

                Json.Decode.Index index inner ->
                    go (String.fromInt index :: acc) inner

                Json.Decode.OneOf _ ->
                    ( List.reverse acc, "oneOf" )

                Json.Decode.Failure text _ ->
                    ( List.reverse acc, text )
    in
    Json.Decode.decodeString decoder input |> Result.mapError (go [])


unknownKind : String
unknownKind =
    "Expecting a value of enum \"Kind\""


json : Json.Decode.Decoder a -> String -> Result String a
json decoder input =
    Json.Decode.decodeString decoder input |> Result.mapError Json.Decode.errorToString


binary : Proto.Binary.Decoder a -> List Int -> Result String a
binary decoder octets =
    Proto.Binary.decode decoder (bytesOf octets) |> Result.mapError (\_ -> "fails")


{-| 7, which `Kind` does not declare, and -5 as a ten-byte varint.
-}
seven : List Int
seven =
    [ 7 ]


minusFive : List Int
minusFive =
    [ 0xFB, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01 ]


minusOne : List Int
minusOne =
    [ 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01 ]


withoutPresence : Test
withoutPresence =
    describe "a field without presence (Scalars.kind = 16) reads as the zero value"
        [ test "a binary number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeScalarsBinary ([ 0x80, 0x01 ] ++ seven) |> Result.map .kind |> Expect.equal (Ok KindUnspecified)
                    , \_ -> binary Ignore.decodeScalarsBinary ([ 0x80, 0x01 ] ++ minusFive) |> Result.map .kind |> Expect.equal (Ok Ignore.KindUnspecified)
                    , \_ -> binary Reject.decodeScalarsBinary ([ 0x80, 0x01 ] ++ minusOne) |> Result.map .kind |> Expect.equal (Ok KindNegative)
                    ]
                    ()
        , test "a JSON number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeScalars """{"kind":7}""" |> Result.map .kind |> Expect.equal (Ok KindUnspecified)
                    , \_ -> json Ignore.decodeScalars """{"kind":7}""" |> Result.map .kind |> Expect.equal (Ok Ignore.KindUnspecified)
                    ]
                    ()
        , test "a JSON name fails under reject, and is the zero value under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeScalars """{"kind":"KIND_LATER"}""" |> Expect.equal (Err ( [ "kind" ], unknownKind ))
                    , \_ -> json Ignore.decodeScalars """{"kind":"KIND_LATER"}""" |> Result.map .kind |> Expect.equal (Ok Ignore.KindUnspecified)
                    ]
                    ()
        ]


optional : Test
optional =
    describe "an optional field (Optionals.kind = 10) stays as it was"
        [ test "a binary number, under either: Nothing, or the value read before it" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeOptionalsBinary (0x50 :: seven) |> Result.map .kind |> Expect.equal (Ok Nothing)
                    , \_ -> binary Ignore.decodeOptionalsBinary (0x50 :: minusFive) |> Result.map .kind |> Expect.equal (Ok Nothing)
                    , \_ -> binary Reject.decodeOptionalsBinary ([ 0x50, 1, 0x50 ] ++ seven) |> Result.map .kind |> Expect.equal (Ok (Just KindText))
                    , \_ -> binary Ignore.decodeOptionalsBinary ([ 0x50, 1, 0x50 ] ++ seven) |> Result.map .kind |> Expect.equal (Ok (Just Ignore.KindText))
                    , \_ -> binary Reject.decodeOptionalsBinary (0x50 :: minusOne) |> Result.map .kind |> Expect.equal (Ok (Just KindNegative))
                    , \_ -> binary Reject.decodeOptionalsBinary [ 0x50, 0 ] |> Result.map .kind |> Expect.equal (Ok (Just KindUnspecified))
                    ]
                    ()
        , test "a JSON number, under either: Nothing" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeOptionals """{"kind":7}""" |> Result.map .kind |> Expect.equal (Ok Nothing)
                    , \_ -> json Ignore.decodeOptionals """{"kind":7}""" |> Result.map .kind |> Expect.equal (Ok Nothing)
                    , \_ -> json Reject.decodeOptionals """{"kind":0}""" |> Result.map .kind |> Expect.equal (Ok (Just KindUnspecified))
                    , \_ -> json Reject.decodeOptionals """{"kind":-1}""" |> Result.map .kind |> Expect.equal (Ok (Just KindNegative))
                    ]
                    ()
        , test "a JSON name fails under reject, and is Nothing under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeOptionals """{"kind":"KIND_LATER"}""" |> Expect.equal (Err ( [ "kind" ], unknownKind ))
                    , \_ -> json Ignore.decodeOptionals """{"kind":"KIND_LATER"}""" |> Result.map .kind |> Expect.equal (Ok Nothing)
                    , \_ -> json Ignore.decodeOptionals """{"kind":"KIND_TEXT"}""" |> Result.map .kind |> Expect.equal (Ok (Just Ignore.KindText))
                    ]
                    ()
        ]


repeated : Test
repeated =
    describe "a repeated field (Repeated.kinds = 10) skips the element"
        [ test "a binary number in a packed run, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeRepeatedBinary [ 0x52, 3, 1, 7, 2 ] |> Result.map .kinds |> Expect.equal (Ok [ KindText, KindImage ])
                    , \_ -> binary Ignore.decodeRepeatedBinary [ 0x52, 3, 1, 7, 2 ] |> Result.map .kinds |> Expect.equal (Ok [ Ignore.KindText, Ignore.KindImage ])
                    , \_ -> binary Reject.decodeRepeatedBinary ([ 0x52, 21, 1 ] ++ minusFive ++ minusOne) |> Result.map .kinds |> Expect.equal (Ok [ KindText, KindNegative ])
                    , \_ -> binary Reject.decodeRepeatedBinary [ 0x52, 1, 7 ] |> Result.map .kinds |> Expect.equal (Ok [])
                    ]
                    ()
        , test "a binary number unpacked, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeRepeatedBinary [ 0x50, 2, 0x50, 7, 0x50, 1 ] |> Result.map .kinds |> Expect.equal (Ok [ KindImage, KindText ])
                    , \_ -> binary Ignore.decodeRepeatedBinary [ 0x50, 2, 0x50, 7, 0x50, 1 ] |> Result.map .kinds |> Expect.equal (Ok [ Ignore.KindImage, Ignore.KindText ])
                    , \_ -> binary Reject.decodeRepeatedBinary [ 0x50, 1, 0x52, 2, 7, 2, 0x50, 7 ] |> Result.map .kinds |> Expect.equal (Ok [ KindText, KindImage ])
                    ]
                    ()
        , test "a JSON number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeRepeated """{"kinds":["KIND_TEXT",7,"KIND_IMAGE"]}""" |> Result.map .kinds |> Expect.equal (Ok [ KindText, KindImage ])
                    , \_ -> json Ignore.decodeRepeated """{"kinds":[7,"KIND_TEXT",-5]}""" |> Result.map .kinds |> Expect.equal (Ok [ Ignore.KindText ])
                    ]
                    ()
        , test "a JSON name fails under reject, and is skipped under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeRepeated """{"kinds":["KIND_TEXT","KIND_LATER"]}""" |> Expect.equal (Err ( [ "kinds", "1" ], unknownKind ))
                    , \_ -> json Ignore.decodeRepeated """{"kinds":["KIND_TEXT","KIND_LATER","KIND_IMAGE"]}""" |> Result.map .kinds |> Expect.equal (Ok [ Ignore.KindText, Ignore.KindImage ])
                    ]
                    ()
        ]


maps : Test
maps =
    describe "a map value (Maps.int32_kind = 2) skips the entry"
        [ test "a binary number, under either: the entry read before it for the key stays" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeMapsBinary [ 0x12, 4, 0x08, 1, 0x10, 1, 0x12, 4, 0x08, 2, 0x10, 7 ] |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, KindText ) ]))
                    , \_ -> binary Ignore.decodeMapsBinary [ 0x12, 4, 0x08, 2, 0x10, 7 ] |> Result.map .int32Kind |> Expect.equal (Ok Dict.empty)
                    , \_ -> binary Reject.decodeMapsBinary [ 0x12, 4, 0x08, 1, 0x10, 2, 0x12, 4, 0x08, 1, 0x10, 7 ] |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, KindImage ) ]))
                    , \_ -> binary Reject.decodeMapsBinary [ 0x12, 2, 0x08, 3 ] |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 3, KindUnspecified ) ]))
                    ]
                    ()
        , test "a JSON number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeMaps """{"int32Kind":{"1":"KIND_TEXT","2":7}}""" |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, KindText ) ]))
                    , \_ -> json Ignore.decodeMaps """{"int32Kind":{"1":7}}""" |> Result.map .int32Kind |> Expect.equal (Ok Dict.empty)
                    ]
                    ()
        , test "a JSON name fails under reject, and is skipped under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeMaps """{"int32Kind":{"1":"KIND_LATER"}}""" |> Expect.equal (Err ( [ "int32Kind", "1" ], unknownKind ))
                    , \_ -> json Ignore.decodeMaps """{"int32Kind":{"1":"KIND_TEXT","2":"KIND_LATER"}}""" |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, Ignore.KindText ) ]))
                    ]
                    ()
        ]


oneofs : Test
oneofs =
    describe "a oneof member (Choice.kind = 7) does not set the oneof"
        [ test "a binary number, under either: the member read before it stays" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeChoiceBinary (0x38 :: seven) |> Result.map .pick |> Expect.equal (Ok ChoicePickNotSet)
                    , \_ -> binary Ignore.decodeChoiceBinary (0x38 :: minusFive) |> Result.map .pick |> Expect.equal (Ok Ignore.ChoicePickNotSet)
                    , \_ -> binary Reject.decodeChoiceBinary ([ 0x12, 1, 0x61, 0x38 ] ++ seven) |> Result.map .pick |> Expect.equal (Ok (ChoicePickText "a"))
                    , \_ -> binary Ignore.decodeChoiceBinary ([ 0x12, 1, 0x61, 0x38 ] ++ seven) |> Result.map .pick |> Expect.equal (Ok (Ignore.ChoicePickText "a"))
                    , \_ -> binary Reject.decodeChoiceBinary [ 0x12, 1, 0x61, 0x38, 2 ] |> Result.map .pick |> Expect.equal (Ok (ChoicePickKind KindImage))
                    ]
                    ()
        , test "a JSON number, under either: not present, so a known member beside it is read" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeChoice """{"kind":7}""" |> Result.map .pick |> Expect.equal (Ok ChoicePickNotSet)
                    , \_ -> json Reject.decodeChoice """{"kind":7,"text":"a"}""" |> Result.map .pick |> Expect.equal (Ok (ChoicePickText "a"))
                    , \_ -> json Ignore.decodeChoice """{"text":"a","kind":-5}""" |> Result.map .pick |> Expect.equal (Ok (Ignore.ChoicePickText "a"))
                    , \_ -> json Reject.decodeChoice """{"kind":"KIND_IMAGE"}""" |> Result.map .pick |> Expect.equal (Ok (ChoicePickKind KindImage))
                    , \_ -> json Reject.decodeChoice """{"kind":0}""" |> Result.map .pick |> Expect.equal (Ok (ChoicePickKind KindUnspecified))
                    ]
                    ()
        , test "a JSON name fails under reject, as two members or as the one, and is not present under ignore" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        case Json.Decode.decodeString Reject.decodeChoice """{"kind":"KIND_LATER","text":"a"}""" of
                            Err (Json.Decode.Failure problem _) ->
                                Expect.equal problem "Expecting at most one member of oneof \"pick\", but got \"text\" and \"kind\""

                            other ->
                                Expect.fail (Debug.toString other)
                    , \_ ->
                        case Json.Decode.decodeString Reject.decodeChoice """{"kind":"KIND_LATER"}""" of
                            Err (Json.Decode.Field "kind" (Json.Decode.Failure problem _)) ->
                                Expect.equal problem "Expecting a value of enum \"Kind\""

                            other ->
                                Expect.fail (Debug.toString other)
                    , \_ -> json Ignore.decodeChoice """{"kind":"KIND_LATER"}""" |> Result.map .pick |> Expect.equal (Ok Ignore.ChoicePickNotSet)
                    , \_ -> json Ignore.decodeChoice """{"kind":"KIND_LATER","text":"a"}""" |> Result.map .pick |> Expect.equal (Ok (Ignore.ChoicePickText "a"))
                    ]
                    ()
        , test "the other members read as they do without an enum member" <|
            \_ ->
                Expect.all
                    [ \_ -> json Ignore.decodeChoice """{"nothing":{}}""" |> Result.map .pick |> Expect.equal (Ok Ignore.ChoicePickNothing)
                    , \_ -> json Ignore.decodeChoice """{"none":null}""" |> Result.map .pick |> Expect.equal (Ok Ignore.ChoicePickNone)
                    , \_ -> json Ignore.decodeChoice """{"twoWords":"b"}""" |> Result.map .pick |> Expect.equal (Ok (Ignore.ChoicePickTwoWords "b"))
                    , \_ -> json Ignore.decodeChoice """{"text":null}""" |> Result.map .pick |> Expect.equal (Ok Ignore.ChoicePickNotSet)
                    , \_ -> jsonFails Ignore.decodeChoice """{"text":"a","flag":true}"""
                    , \_ -> jsonFails Ignore.decodeChoice """{"flag":"yes"}"""
                    ]
                    ()
        ]


alone : Test
alone =
    describe "an enum decoded on its own reads as the zero value"
        [ test "a JSON number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeKind "7" |> Expect.equal (Ok KindUnspecified)
                    , \_ -> json (Proto.Enum.decoder Ignore.enumKind) "7" |> Expect.equal (Ok Ignore.KindUnspecified)
                    ]
                    ()
        , test "a JSON name fails under reject, and is the zero value under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> jsonFails (Proto.Enum.decoder Reject.enumKind) "\"KIND_LATER\""
                    , \_ -> json Ignore.decodeKind "\"KIND_LATER\"" |> Expect.equal (Ok Ignore.KindUnspecified)
                    ]
                    ()
        , test "the conversion from a number, under either" <|
            \_ -> Expect.equal ( Reject.numberToKind 7, Ignore.numberToKind 7 ) ( KindUnspecified, Ignore.KindUnspecified )
        , test "the lookups give Nothing" <|
            \_ ->
                Expect.all
                    [ \_ -> Proto.Enum.fromName Ignore.enumKind "KIND_LATER" |> Expect.equal Nothing
                    , \_ -> Proto.Enum.fromNumber Ignore.enumKind 7 |> Expect.equal Nothing
                    , \_ -> Proto.Enum.fromNumber Reject.enumKind -1 |> Expect.equal (Just KindNegative)
                    ]
                    ()
        ]


names : Test
names =
    describe "names"
        [ test "a known name in the wrong case is an unknown name" <|
            \_ ->
                Expect.all
                    [ \_ -> jsonFails Reject.decodeOptionals """{"kind":"kind_text"}"""
                    , \_ -> json Ignore.decodeOptionals """{"kind":"Kind_Text"}""" |> Result.map .kind |> Expect.equal (Ok Nothing)
                    , \_ -> json Ignore.decodeRepeated """{"kinds":["kind_text"]}""" |> Result.map .kinds |> Expect.equal (Ok [])
                    ]
                    ()
        , test "the other values of a JSON string or number still fail, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> jsonFails Ignore.decodeOptionals """{"kind":1.5}"""
                    , \_ -> jsonFails Ignore.decodeRepeated """{"kinds":[true]}"""
                    , \_ -> jsonFails Reject.decodeMaps """{"int32Kind":{"1":{}}}"""
                    ]
                    ()
        ]


{-| An enum with aliases, as generated code writes its rows.
-}
type Priority
    = PriorityNone
    | PriorityHigh


priorityRows : List ( String, Priority )
priorityRows =
    [ ( "NONE", PriorityNone )
    , ( "UNSET", PriorityNone )
    , ( "HIGH", PriorityHigh )
    , ( "URGENT", PriorityHigh )
    ]


priorityFromNumber : Int -> Priority
priorityFromNumber number =
    if number == 2 then
        PriorityHigh

    else
        PriorityNone


priorityToNumber : Priority -> Int
priorityToNumber priority =
    case priority of
        PriorityNone ->
            0

        PriorityHigh ->
            2


runtime : Test
runtime =
    describe "the runtime's decoders"
        [ test "aliases decode, by name and by number" <|
            \_ ->
                Expect.all
                    [ \_ -> json (Proto.Json.Decode.enumMaybeRejecting "Priority" priorityToNumber priorityFromNumber priorityRows) "\"URGENT\"" |> Expect.equal (Ok (Just PriorityHigh))
                    , \_ -> json (Proto.Json.Decode.enumMaybe "Priority" priorityToNumber priorityFromNumber priorityRows) "\"UNSET\"" |> Expect.equal (Ok (Just PriorityNone))
                    , \_ -> json (Proto.Json.Decode.enumMaybeRejecting "Priority" priorityToNumber priorityFromNumber priorityRows) "2" |> Expect.equal (Ok (Just PriorityHigh))
                    , \_ -> json (Proto.Json.Decode.enumMaybe "Priority" priorityToNumber priorityFromNumber priorityRows) "1" |> Expect.equal (Ok Nothing)
                    ]
                    ()
        , test "enumMaybeRejecting fails on an unknown name with enumRejecting's failure" <|
            \_ ->
                Expect.equal
                    (json (Proto.Json.Decode.enumMaybeRejecting "Priority" priorityToNumber priorityFromNumber priorityRows) "\"LOW\"")
                    (json (Proto.Json.Decode.enumRejecting "Priority" priorityFromNumber priorityRows) "\"LOW\"" |> Result.map Just)
        , test "a bool-keyed map skips an entry whose value is Nothing" <|
            \_ ->
                json (Proto.Json.Decode.filteredBoolMap (Proto.Json.Decode.boolMap (Proto.Json.Decode.enumMaybe "Priority" priorityToNumber priorityFromNumber priorityRows)))
                    """{"true":"HIGH","false":"LOW"}"""
                    |> Expect.equal (Ok [ ( True, PriorityHigh ) ])
        , test "a binary bool-keyed map skips an entry whose value is not declared" <|
            \_ ->
                let
                    toNumber priority =
                        case priority of
                            PriorityNone ->
                                0

                            PriorityHigh ->
                                2

                    fromNumber number =
                        if number == 2 then
                            PriorityHigh

                        else
                            PriorityNone

                    decoder =
                        Proto.Binary.merge "t.Flags"
                            (\number wire value ->
                                case number of
                                    1 ->
                                        Proto.Binary.enumMapEntry Proto.Binary.bool toNumber fromNumber (\k v -> Proto.Binary.insertBool k v value) wire value

                                    _ ->
                                        Proto.Binary.skip wire value
                            )
                            identity
                            []
                in
                binary decoder [ 0x0A, 4, 0x08, 1, 0x10, 2, 0x0A, 4, 0x08, 0, 0x10, 1 ]
                    |> Expect.equal (Ok [ ( True, PriorityHigh ) ])
        ]


large : Test
large =
    describe "100,000 unknown elements in one list read or fail without throwing"
        [ test "JSON numbers, under reject" <|
            \_ ->
                json Reject.decodeRepeated ("""{"kinds":[""" ++ String.join "," (List.repeat 100000 "7") ++ "]}")
                    |> Result.map .kinds
                    |> Expect.equal (Ok [])
        , test "JSON numbers, under ignore" <|
            \_ ->
                json Ignore.decodeRepeated ("""{"kinds":[""" ++ String.join "," (List.repeat 100000 "7") ++ "]}")
                    |> Result.map .kinds
                    |> Expect.equal (Ok [])
        , test "JSON names, under reject: the first fails" <|
            \_ ->
                refusal Reject.decodeRepeated ("""{"kinds":[""" ++ String.join "," (List.repeat 100000 "\"KIND_LATER\"") ++ "]}")
                    |> Result.map .kinds
                    |> Expect.equal (Err ( [ "kinds", "0" ], unknownKind ))
        , test "JSON names, under ignore" <|
            \_ ->
                json Ignore.decodeRepeated ("""{"kinds":[""" ++ String.join "," (List.repeat 100000 "\"KIND_LATER\"") ++ ",\"KIND_TEXT\"]}")
                    |> Result.map .kinds
                    |> Expect.equal (Ok [ Ignore.KindText ])
        , test "a packed binary run" <|
            \_ ->
                binary Reject.decodeRepeatedBinary ([ 0x52, 0xA0, 0x8D, 0x06 ] ++ List.repeat 100000 7)
                    |> Result.map .kinds
                    |> Expect.equal (Ok [])
        , test "unpacked binary elements" <|
            \_ ->
                binary Ignore.decodeRepeatedBinary (List.concat (List.repeat 100000 [ 0x50, 7 ]) ++ [ 0x50, 1 ])
                    |> Result.map .kinds
                    |> Expect.equal (Ok [ Ignore.KindText ])
        , test "a JSON map" <|
            \_ ->
                json Ignore.decodeMaps ("""{"int32Kind":{""" ++ String.join "," (List.map (\i -> "\"" ++ String.fromInt i ++ "\":7") (List.range 1 100000)) ++ "}}")
                    |> Result.map .int32Kind
                    |> Expect.equal (Ok Dict.empty)
        ]
