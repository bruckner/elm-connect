module Proto.EnumKeepTest exposing (suite)

{-| An enum value the client does not know, under `unknown_enums=keep`: its
number, read from protobuf binary or as a proto3 JSON integer, is held in the
enum's last constructor in every placement and written back as the number; an
unknown name, which carries no number, is `unknown_json_fields`'s to decide, as it is
without the option. `codec.proto`'s `Kind` (`KIND_UNSPECIFIED`, `KIND_TEXT`,
`KIND_IMAGE`, `KIND_NEGATIVE = -1`) sits in every placement; its modules are
generated under `codec=both,unknown_enums=keep` (`ignore`, the default) and
`unknown_enums=keep,unknown_json_fields=reject`.
-}

import Bytes.Encode
import Dict
import Expect
import Generated.Codec.EnumKeep.Codec.V1 as Keep
import Generated.Codec.EnumKeepReject.Codec.V1 as Reject exposing (ChoicePick(..), Kind(..))
import Json.Decode
import Json.Encode
import Octets exposing (bytesOf, toHex)
import Proto.Binary
import Proto.Enum
import Proto.Error
import Proto.Json.Decode
import Proto.Json.Encode
import Proto.Query
import Proto.Route
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "unknown_enums=keep"
        [ withoutPresence
        , optional
        , repeated
        , maps
        , oneofs
        , conversion
        , outsideInt32
        , runtime
        , typedValue
        , routes
        , large
        ]


unknownKind : String
unknownKind =
    "Expecting a value of enum \"Kind\""


json : Json.Decode.Decoder a -> String -> Result String a
json decoder input =
    Json.Decode.decodeString decoder input |> Result.mapError Json.Decode.errorToString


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


binary : Proto.Binary.Decoder a -> List Int -> Result String a
binary decoder octets =
    Proto.Binary.decode decoder (bytesOf octets) |> Result.mapError (\_ -> "fails")


{-| What a JSON encoder writes, as text.
-}
jsonOut : (a -> Proto.Json.Encode.Encoder Proto.Error.Error) -> a -> String
jsonOut encoder value =
    case Proto.Json.Encode.encode (encoder value) of
        Ok written ->
            Json.Encode.encode 0 written

        Err _ ->
            "refused"


{-| What a binary encoder writes, as hex.
-}
binaryOut : (a -> Bytes.Encode.Encoder) -> a -> String
binaryOut encoder value =
    toHex (Proto.Binary.encode encoder value)


hex : List Int -> String
hex octets =
    toHex (bytesOf octets)


{-| Read with the decoder, then written with the encoder.
-}
jsonTrip : Json.Decode.Decoder a -> (a -> Proto.Json.Encode.Encoder Proto.Error.Error) -> String -> Result String String
jsonTrip decoder encoder input =
    json decoder input |> Result.map (jsonOut encoder)


binaryTrip : Proto.Binary.Decoder a -> (a -> Bytes.Encode.Encoder) -> List Int -> Result String String
binaryTrip decoder encoder octets =
    binary decoder octets |> Result.map (binaryOut encoder)


{-| 7, which `Kind` does not declare; -5 and -1 as ten-byte varints, -1 being
`KIND_NEGATIVE`.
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


{-| The value holding a number, as the generated conversion makes it.
-}
held : Int -> Kind
held =
    Reject.numberToKind


heldNumber : Kind -> Maybe Int
heldNumber kind =
    case kind of
        KindUnrecognized unrecognized ->
            Just (Proto.Enum.number unrecognized)

        _ ->
            Nothing


keepHeld : Int -> Keep.Kind
keepHeld =
    Keep.numberToKind


withoutPresence : Test
withoutPresence =
    describe "a field without presence (Scalars.kind = 16) holds the number"
        [ test "a binary number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeScalarsBinary ([ 0x80, 0x01 ] ++ seven) |> Result.map (.kind >> heldNumber) |> Expect.equal (Ok (Just 7))
                    , \_ -> binary Keep.decodeScalarsBinary ([ 0x80, 0x01 ] ++ minusFive) |> Result.map .kind |> Expect.equal (Ok (keepHeld -5))
                    , \_ -> binary Reject.decodeScalarsBinary ([ 0x80, 0x01 ] ++ minusOne) |> Result.map .kind |> Expect.equal (Ok KindNegative)
                    ]
                    ()
        , test "a JSON number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeScalars """{"kind":7}""" |> Result.map .kind |> Expect.equal (Ok (held 7))
                    , \_ -> json Keep.decodeScalars """{"kind":-5}""" |> Result.map .kind |> Expect.equal (Ok (keepHeld -5))
                    , \_ -> json Keep.decodeScalars """{"kind":2}""" |> Result.map .kind |> Expect.equal (Ok Keep.KindImage)
                    ]
                    ()
        , test "a JSON name fails under reject, and is the zero value under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeScalars """{"kind":"KIND_LATER"}""" |> Expect.equal (Err ( [ "kind" ], unknownKind ))
                    , \_ -> json Keep.decodeScalars """{"kind":"KIND_LATER"}""" |> Result.map .kind |> Expect.equal (Ok Keep.KindUnspecified)
                    ]
                    ()
        , test "written back as the number: binary to binary, JSON to JSON, and across" <|
            \_ ->
                Expect.all
                    [ \_ -> binaryTrip Reject.decodeScalarsBinary Reject.encodeScalarsBinary ([ 0x80, 0x01 ] ++ seven) |> Expect.equal (Ok (hex ([ 0x80, 0x01 ] ++ seven)))
                    , \_ -> binaryTrip Keep.decodeScalarsBinary Keep.encodeScalarsBinary ([ 0x80, 0x01 ] ++ minusFive) |> Expect.equal (Ok (hex ([ 0x80, 0x01 ] ++ minusFive)))
                    , \_ -> jsonTrip Reject.decodeScalars Reject.encodeScalars """{"kind":7}""" |> Expect.equal (Ok """{"kind":7}""")
                    , \_ -> jsonTrip Keep.decodeScalars Keep.encodeScalars """{"kind":-5}""" |> Expect.equal (Ok """{"kind":-5}""")
                    , \_ -> binary Keep.decodeScalarsBinary ([ 0x80, 0x01 ] ++ minusFive) |> Result.map (jsonOut Keep.encodeScalars) |> Expect.equal (Ok """{"kind":-5}""")
                    , \_ -> json Reject.decodeScalars """{"kind":7}""" |> Result.map (binaryOut Reject.encodeScalarsBinary) |> Expect.equal (Ok (hex ([ 0x80, 0x01 ] ++ seven)))
                    ]
                    ()
        ]


optional : Test
optional =
    describe "an optional field (Optionals.kind = 10) is Just the number"
        [ test "a binary number, under either, over the value read before it" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeOptionalsBinary (0x50 :: seven) |> Result.map .kind |> Expect.equal (Ok (Just (held 7)))
                    , \_ -> binary Keep.decodeOptionalsBinary ([ 0x50, 1, 0x50 ] ++ minusFive) |> Result.map .kind |> Expect.equal (Ok (Just (keepHeld -5)))
                    , \_ -> binary Reject.decodeOptionalsBinary (0x50 :: minusOne) |> Result.map .kind |> Expect.equal (Ok (Just KindNegative))
                    ]
                    ()
        , test "a JSON number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeOptionals """{"kind":7}""" |> Result.map .kind |> Expect.equal (Ok (Just (held 7)))
                    , \_ -> json Keep.decodeOptionals """{"kind":7}""" |> Result.map .kind |> Expect.equal (Ok (Just (keepHeld 7)))
                    , \_ -> json Keep.decodeOptionals """{"kind":0}""" |> Result.map .kind |> Expect.equal (Ok (Just Keep.KindUnspecified))
                    ]
                    ()
        , test "a JSON name fails under reject, and is Nothing under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeOptionals """{"kind":"KIND_LATER"}""" |> Expect.equal (Err ( [ "kind" ], unknownKind ))
                    , \_ -> json Keep.decodeOptionals """{"kind":"KIND_LATER"}""" |> Result.map .kind |> Expect.equal (Ok Nothing)
                    ]
                    ()
        , test "written back as the number" <|
            \_ ->
                Expect.all
                    [ \_ -> binaryTrip Reject.decodeOptionalsBinary Reject.encodeOptionalsBinary (0x50 :: seven) |> Expect.equal (Ok (hex (0x50 :: seven)))
                    , \_ -> jsonTrip Keep.decodeOptionals Keep.encodeOptionals """{"kind":-5}""" |> Expect.equal (Ok """{"kind":-5}""")
                    , \_ -> binary Keep.decodeOptionalsBinary (0x50 :: seven) |> Result.map (jsonOut Keep.encodeOptionals) |> Expect.equal (Ok """{"kind":7}""")
                    , \_ -> json Reject.decodeOptionals """{"kind":7}""" |> Result.map (binaryOut Reject.encodeOptionalsBinary) |> Expect.equal (Ok (hex (0x50 :: seven)))
                    ]
                    ()
        ]


repeated : Test
repeated =
    describe "a repeated field (Repeated.kinds = 10) keeps the element in its place"
        [ test "a binary number in a packed run, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeRepeatedBinary [ 0x52, 3, 1, 7, 2 ] |> Result.map .kinds |> Expect.equal (Ok [ KindText, held 7, KindImage ])
                    , \_ -> binary Keep.decodeRepeatedBinary ([ 0x52, 21, 1 ] ++ minusFive ++ minusOne) |> Result.map .kinds |> Expect.equal (Ok [ Keep.KindText, keepHeld -5, Keep.KindNegative ])
                    ]
                    ()
        , test "a binary number unpacked, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeRepeatedBinary [ 0x50, 2, 0x50, 7, 0x50, 1 ] |> Result.map .kinds |> Expect.equal (Ok [ KindImage, held 7, KindText ])
                    , \_ -> binary Keep.decodeRepeatedBinary [ 0x50, 1, 0x52, 2, 7, 2, 0x50, 7 ] |> Result.map .kinds |> Expect.equal (Ok [ Keep.KindText, keepHeld 7, Keep.KindImage, keepHeld 7 ])
                    ]
                    ()
        , test "a JSON number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeRepeated """{"kinds":["KIND_TEXT",7,"KIND_IMAGE"]}""" |> Result.map .kinds |> Expect.equal (Ok [ KindText, held 7, KindImage ])
                    , \_ -> json Keep.decodeRepeated """{"kinds":[7,"KIND_TEXT",-5]}""" |> Result.map .kinds |> Expect.equal (Ok [ keepHeld 7, Keep.KindText, keepHeld -5 ])
                    ]
                    ()
        , test "a JSON name fails under reject, and is skipped under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeRepeated """{"kinds":[7,"KIND_LATER"]}""" |> Expect.equal (Err ( [ "kinds", "1" ], unknownKind ))
                    , \_ -> json Keep.decodeRepeated """{"kinds":["KIND_TEXT","KIND_LATER",7]}""" |> Result.map .kinds |> Expect.equal (Ok [ Keep.KindText, keepHeld 7 ])
                    ]
                    ()
        , test "written back as the numbers, packed, in their places" <|
            \_ ->
                Expect.all
                    [ \_ -> binaryTrip Reject.decodeRepeatedBinary Reject.encodeRepeatedBinary [ 0x52, 3, 1, 7, 2 ] |> Expect.equal (Ok (hex [ 0x52, 3, 1, 7, 2 ]))
                    , \_ -> binaryTrip Keep.decodeRepeatedBinary Keep.encodeRepeatedBinary [ 0x50, 7, 0x50, 1 ] |> Expect.equal (Ok (hex [ 0x52, 2, 7, 1 ]))
                    , \_ -> jsonTrip Keep.decodeRepeated Keep.encodeRepeated """{"kinds":[7,"KIND_TEXT",-5]}""" |> Expect.equal (Ok """{"kinds":[7,"KIND_TEXT",-5]}""")
                    , \_ -> binary Reject.decodeRepeatedBinary [ 0x52, 3, 1, 7, 2 ] |> Result.map (jsonOut Reject.encodeRepeated) |> Expect.equal (Ok """{"kinds":["KIND_TEXT",7,"KIND_IMAGE"]}""")
                    , \_ -> json Keep.decodeRepeated """{"kinds":[1,7]}""" |> Result.map (binaryOut Keep.encodeRepeatedBinary) |> Expect.equal (Ok (hex [ 0x52, 2, 1, 7 ]))
                    ]
                    ()
        ]


maps : Test
maps =
    describe "a map value (Maps.int32_kind = 2) keeps the entry"
        [ test "a binary number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeMapsBinary [ 0x12, 4, 0x08, 1, 0x10, 1, 0x12, 4, 0x08, 2, 0x10, 7 ] |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, KindText ), ( 2, held 7 ) ]))
                    , \_ -> binary Keep.decodeMapsBinary ([ 0x12, 13, 0x08, 2, 0x10 ] ++ minusFive) |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 2, keepHeld -5 ) ]))
                    , \_ -> binary Reject.decodeMapsBinary [ 0x12, 4, 0x08, 1, 0x10, 2, 0x12, 4, 0x08, 1, 0x10, 7 ] |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, held 7 ) ]))
                    ]
                    ()
        , test "a JSON number, under either" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeMaps """{"int32Kind":{"1":"KIND_TEXT","2":7}}""" |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, KindText ), ( 2, held 7 ) ]))
                    , \_ -> json Keep.decodeMaps """{"int32Kind":{"1":7}}""" |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, keepHeld 7 ) ]))
                    ]
                    ()
        , test "a JSON name fails under reject, and is skipped under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeMaps """{"int32Kind":{"1":"KIND_LATER"}}""" |> Expect.equal (Err ( [ "int32Kind", "1" ], unknownKind ))
                    , \_ -> json Keep.decodeMaps """{"int32Kind":{"1":7,"2":"KIND_LATER"}}""" |> Result.map .int32Kind |> Expect.equal (Ok (Dict.fromList [ ( 1, keepHeld 7 ) ]))
                    ]
                    ()
        , test "written back as the number" <|
            \_ ->
                Expect.all
                    [ \_ -> binaryTrip Reject.decodeMapsBinary Reject.encodeMapsBinary [ 0x12, 4, 0x08, 2, 0x10, 7 ] |> Expect.equal (Ok (hex [ 0x12, 4, 0x08, 2, 0x10, 7 ]))
                    , \_ -> jsonTrip Keep.decodeMaps Keep.encodeMaps """{"int32Kind":{"1":7}}""" |> Expect.equal (Ok """{"int32Kind":{"1":7}}""")
                    , \_ -> binary Keep.decodeMapsBinary [ 0x12, 4, 0x08, 2, 0x10, 7 ] |> Result.map (jsonOut Keep.encodeMaps) |> Expect.equal (Ok """{"int32Kind":{"2":7}}""")
                    , \_ -> json Reject.decodeMaps """{"int32Kind":{"2":7}}""" |> Result.map (binaryOut Reject.encodeMapsBinary) |> Expect.equal (Ok (hex [ 0x12, 4, 0x08, 2, 0x10, 7 ]))
                    ]
                    ()
        ]


oneofs : Test
oneofs =
    describe "a oneof member (Choice.kind = 7) sets the oneof"
        [ test "a binary number, under either, over the member read before it" <|
            \_ ->
                Expect.all
                    [ \_ -> binary Reject.decodeChoiceBinary (0x38 :: seven) |> Result.map .pick |> Expect.equal (Ok (ChoicePickKind (held 7)))
                    , \_ -> binary Keep.decodeChoiceBinary ([ 0x12, 1, 0x61, 0x38 ] ++ minusFive) |> Result.map .pick |> Expect.equal (Ok (Keep.ChoicePickKind (keepHeld -5)))
                    ]
                    ()
        , test "a JSON number, under either, counted as a member" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeChoice """{"kind":7}""" |> Result.map .pick |> Expect.equal (Ok (ChoicePickKind (held 7)))
                    , \_ -> json Keep.decodeChoice """{"kind":7}""" |> Result.map .pick |> Expect.equal (Ok (Keep.ChoicePickKind (keepHeld 7)))
                    , \_ -> refusal Keep.decodeChoice """{"kind":7,"text":"a"}""" |> Result.map .pick |> Expect.equal (Err ( [], "Expecting at most one member of oneof \"pick\", but got \"text\" and \"kind\"" ))
                    ]
                    ()
        , test "a JSON name fails under reject, and is not present under ignore" <|
            \_ ->
                Expect.all
                    [ \_ -> refusal Reject.decodeChoice """{"kind":"KIND_LATER"}""" |> Result.map .pick |> Expect.equal (Err ( [ "kind" ], unknownKind ))
                    , \_ -> json Keep.decodeChoice """{"kind":"KIND_LATER","text":"a"}""" |> Result.map .pick |> Expect.equal (Ok (Keep.ChoicePickText "a"))
                    ]
                    ()
        , test "written back as the number" <|
            \_ ->
                Expect.all
                    [ \_ -> binaryTrip Reject.decodeChoiceBinary Reject.encodeChoiceBinary (0x38 :: seven) |> Expect.equal (Ok (hex (0x38 :: seven)))
                    , \_ -> jsonTrip Keep.decodeChoice Keep.encodeChoice """{"kind":-5}""" |> Expect.equal (Ok """{"kind":-5}""")
                    , \_ -> binary Keep.decodeChoiceBinary (0x38 :: seven) |> Result.map (jsonOut Keep.encodeChoice) |> Expect.equal (Ok """{"kind":7}""")
                    , \_ -> json Reject.decodeChoice """{"kind":7}""" |> Result.map (binaryOut Reject.encodeChoiceBinary) |> Expect.equal (Ok (hex (0x38 :: seven)))
                    ]
                    ()
        ]


conversion : Test
conversion =
    describe "the generated conversion from a number"
        [ test "gives the declared constructor for every declared number" <|
            \_ ->
                List.map held [ 0, 1, 2, -1 ]
                    |> Expect.equal [ KindUnspecified, KindText, KindImage, KindNegative ]
        , test "holds any other number, read as an int32, and gives it back" <|
            \_ ->
                Expect.all
                    [ \_ -> List.map (held >> heldNumber) [ 7, -5, 2147483647, -2147483648 ] |> Expect.equal [ Just 7, Just -5, Just 2147483647, Just -2147483648 ]
                    , \_ -> heldNumber (held (7 + 4294967296)) |> Expect.equal (Just 7)
                    , \_ -> held 4294967296 |> Expect.equal KindUnspecified
                    , \_ -> List.map (held >> Reject.numberOfKind) [ 7, -5, 1 ] |> Expect.equal [ 7, -5, 1 ]
                    ]
                    ()
        , test "== compares the numbers held" <|
            \_ ->
                Expect.all
                    [ \_ -> held 7 |> Expect.equal (held 7)
                    , \_ -> held 7 |> Expect.notEqual (held 8)
                    , \_ -> held 7 |> Expect.notEqual KindUnspecified
                    ]
                    ()
        , test "a held value is never the default, so a field without presence writes it" <|
            \_ ->
                jsonOut Reject.encodeScalars { defaultScalars | kind = held 7 }
                    |> Expect.equal """{"kind":7}"""
        ]


defaultScalars : Reject.Scalars
defaultScalars =
    Reject.defaultScalars


outsideInt32 : Test
outsideInt32 =
    describe "a JSON integer outside int32, which no enum value has, reads as without the option"
        [ test "a field without presence reads the zero value" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeScalars """{"kind":2147483648}""" |> Result.map .kind |> Expect.equal (Ok KindUnspecified)
                    , \_ -> json Keep.decodeScalars """{"kind":-2147483649}""" |> Result.map .kind |> Expect.equal (Ok Keep.KindUnspecified)
                    ]
                    ()
        , test "the other placements drop it" <|
            \_ ->
                Expect.all
                    [ \_ -> json Reject.decodeOptionals """{"kind":4294967303}""" |> Result.map .kind |> Expect.equal (Ok Nothing)
                    , \_ -> json Keep.decodeRepeated """{"kinds":[1,4294967303,2]}""" |> Result.map .kinds |> Expect.equal (Ok [ Keep.KindText, Keep.KindImage ])
                    , \_ -> json Reject.decodeMaps """{"int32Kind":{"1":2147483648}}""" |> Result.map .int32Kind |> Expect.equal (Ok Dict.empty)
                    , \_ -> json Keep.decodeChoice """{"kind":2147483648,"text":"a"}""" |> Result.map .pick |> Expect.equal (Ok (Keep.ChoicePickText "a"))
                    ]
                    ()
        , test "a fraction still fails" <|
            \_ -> json Keep.decodeOptionals """{"kind":1.5}""" |> Result.toMaybe |> Expect.equal Nothing
        ]


{-| An enum with aliases, as generated code writes it under
`unknown_enums=keep`.
-}
type Priority
    = PriorityNone
    | PriorityHigh
    | PriorityUnrecognized (Proto.Enum.Unrecognized Priority)


priorityRows : List ( String, Priority )
priorityRows =
    [ ( "NONE", PriorityNone )
    , ( "UNSET", PriorityNone )
    , ( "HIGH", PriorityHigh )
    , ( "URGENT", PriorityHigh )
    ]


priorityFromNumber : Int -> Priority
priorityFromNumber =
    Proto.Enum.orUnrecognized
        (\n ->
            case n of
                0 ->
                    Just PriorityNone

                2 ->
                    Just PriorityHigh

                _ ->
                    Nothing
        )
        PriorityUnrecognized


priorityToNumber : Priority -> Int
priorityToNumber priority =
    case priority of
        PriorityNone ->
            0

        PriorityHigh ->
            2

        PriorityUnrecognized unrecognized ->
            Proto.Enum.number unrecognized


runtime : Test
runtime =
    describe "the runtime's decoders, given a conversion that holds every number"
        [ test "an aliased number reads as its one constructor, and every alias name decodes" <|
            \_ ->
                Expect.all
                    [ \_ -> json (Proto.Json.Decode.enum "Priority" priorityFromNumber priorityRows) "2" |> Expect.equal (Ok PriorityHigh)
                    , \_ -> json (Proto.Json.Decode.enumRejecting "Priority" priorityFromNumber priorityRows) "\"URGENT\"" |> Expect.equal (Ok PriorityHigh)
                    , \_ -> json (Proto.Json.Decode.enumMaybeRejecting "Priority" priorityToNumber priorityFromNumber priorityRows) "\"UNSET\"" |> Expect.equal (Ok (Just PriorityNone))
                    , \_ -> json (Proto.Json.Decode.enumMaybe "Priority" priorityToNumber priorityFromNumber priorityRows) "2" |> Expect.equal (Ok (Just PriorityHigh))
                    , \_ -> priorityFromNumber 2 |> Expect.equal PriorityHigh
                    ]
                    ()
        , test "an unknown number is held by each" <|
            \_ ->
                Expect.all
                    [ \_ -> json (Proto.Json.Decode.enumRejecting "Priority" priorityFromNumber priorityRows) "1" |> Expect.equal (Ok (priorityFromNumber 1))
                    , \_ -> json (Proto.Json.Decode.enum "Priority" priorityFromNumber priorityRows) "1" |> Result.map priorityToNumber |> Expect.equal (Ok 1)
                    , \_ -> json (Proto.Json.Decode.enumMaybeRejecting "Priority" priorityToNumber priorityFromNumber priorityRows) "1" |> Expect.equal (Ok (Just (priorityFromNumber 1)))
                    , \_ -> json (Proto.Json.Decode.enumMaybe "Priority" priorityToNumber priorityFromNumber priorityRows) "-3" |> Result.map (Maybe.map priorityToNumber) |> Expect.equal (Ok (Just -3))
                    ]
                    ()
        , test "an unknown name fails with enum's failure, or reads as without the option" <|
            \_ ->
                Expect.all
                    [ \_ -> json (Proto.Json.Decode.enumRejecting "Priority" priorityFromNumber priorityRows) "\"LOW\"" |> Expect.equal (json (Proto.Json.Decode.enumRejecting "Priority" (\_ -> PriorityNone) priorityRows) "\"LOW\"")
                    , \_ -> json (Proto.Json.Decode.enumMaybeRejecting "Priority" priorityToNumber priorityFromNumber priorityRows) "\"LOW\"" |> Expect.equal (json (Proto.Json.Decode.enumMaybeRejecting "Priority" priorityToNumber (\_ -> PriorityNone) priorityRows) "\"LOW\"")
                    , \_ -> json (Proto.Json.Decode.enum "Priority" priorityFromNumber priorityRows) "\"LOW\"" |> Expect.equal (Ok PriorityNone)
                    , \_ -> json (Proto.Json.Decode.enumMaybe "Priority" priorityToNumber priorityFromNumber priorityRows) "\"LOW\"" |> Expect.equal (Ok Nothing)
                    ]
                    ()
        , test "a bool-keyed map keeps an entry holding a number, from JSON and from binary" <|
            \_ ->
                let
                    decoder =
                        Proto.Binary.merge "t.Flags"
                            (\number wire value ->
                                case number of
                                    1 ->
                                        Proto.Binary.mapEntry Proto.Binary.bool (Proto.Binary.enum priorityToNumber priorityFromNumber) (\k v -> Proto.Binary.insertBool k v value) wire value

                                    _ ->
                                        Proto.Binary.skip wire value
                            )
                            identity
                            []
                in
                Expect.all
                    [ \_ ->
                        json (Proto.Json.Decode.filteredBoolMap (Proto.Json.Decode.boolMap (Proto.Json.Decode.enumMaybe "Priority" priorityToNumber priorityFromNumber priorityRows)))
                            """{"true":"HIGH","false":5}"""
                            |> Expect.equal (Ok [ ( True, PriorityHigh ), ( False, priorityFromNumber 5 ) ])
                    , \_ ->
                        binary decoder [ 0x0A, 4, 0x08, 1, 0x10, 2, 0x0A, 4, 0x08, 0, 0x10, 5 ]
                            |> Expect.equal (Ok [ ( False, priorityFromNumber 5 ), ( True, PriorityHigh ) ])
                    ]
                    ()
        ]


typedValue : Test
typedValue =
    describe "Proto.Enum's typed value"
        [ test "toNumber gives a declared value's number and a held value's" <|
            \_ ->
                Expect.all
                    [ \_ -> Proto.Enum.toNumber Reject.enumKind KindImage |> Expect.equal 2
                    , \_ -> Proto.Enum.toNumber Reject.enumKind KindNegative |> Expect.equal -1
                    , \_ -> Proto.Enum.toNumber Reject.enumKind (held 7) |> Expect.equal 7
                    , \_ -> Proto.Enum.toNumber Keep.enumKind (keepHeld -5) |> Expect.equal -5
                    ]
                    ()
        , test "toName gives a declared value's name, and \"\" for a held value" <|
            \_ ->
                Expect.all
                    [ \_ -> Proto.Enum.toName Reject.enumKind KindText |> Expect.equal "KIND_TEXT"
                    , \_ -> Proto.Enum.toName Reject.enumKind (held 7) |> Expect.equal ""
                    ]
                    ()
        , test "fromNumber and fromName stay lookups of declared values" <|
            \_ ->
                Expect.all
                    [ \_ -> Proto.Enum.fromNumber Reject.enumKind 7 |> Expect.equal Nothing
                    , \_ -> Proto.Enum.fromNumber Reject.enumKind -1 |> Expect.equal (Just KindNegative)
                    , \_ -> Proto.Enum.fromName Keep.enumKind "KIND_LATER" |> Expect.equal Nothing
                    , \_ -> Proto.Enum.fromName Keep.enumKind "KIND_TEXT" |> Expect.equal (Just Keep.KindText)
                    ]
                    ()
        , test "the typed value's codecs read and write a held number" <|
            \_ ->
                Expect.all
                    [ \_ -> json (Proto.Enum.decoder Keep.enumKind) "7" |> Expect.equal (Ok (keepHeld 7))
                    , \_ -> Json.Encode.encode 0 (Proto.Enum.encode Keep.enumKind (keepHeld 7)) |> Expect.equal "7"
                    ]
                    ()
        ]


routes : Test
routes =
    describe "a held value in a URL is its number in decimal digits"
        [ test "in a path, as a route function writes it" <|
            \_ ->
                Expect.all
                    [ \_ -> Proto.Route.viaJson Reject.encodeKind (held 7) |> Expect.equal "7"
                    , \_ -> Proto.Route.viaJson Reject.encodeKind (held -5) |> Expect.equal "-5"
                    , \_ -> Proto.Route.viaJson Reject.encodeKind KindText |> Expect.equal "KIND_TEXT"
                    ]
                    ()
        , test "in a query" <|
            \_ ->
                Expect.all
                    [ \_ -> Proto.Query.enum "kind" KindUnspecified Reject.encodeKind (held 7) |> Expect.equal [ ( "kind", "7" ) ]
                    , \_ -> Proto.Query.repeated "kinds" (List.map (Proto.Route.viaJson Reject.encodeKind) [ KindText, held 9 ]) |> Expect.equal [ ( "kinds", "KIND_TEXT" ), ( "kinds", "9" ) ]
                    , \_ -> Proto.Query.optional "kind" (Maybe.map (Proto.Route.viaJson Reject.encodeKind) (Just (held -5))) |> Expect.equal [ ( "kind", "-5" ) ]
                    ]
                    ()
        ]


large : Test
large =
    describe "100,000 unknown elements in one list are held without throwing"
        [ test "JSON numbers, under reject" <|
            \_ ->
                json Reject.decodeRepeated ("""{"kinds":[""" ++ String.join "," (List.repeat 100000 "7") ++ "]}")
                    |> Result.map (\r -> ( List.length r.kinds, List.head r.kinds ))
                    |> Expect.equal (Ok ( 100000, Just (held 7) ))
        , test "JSON numbers, under ignore" <|
            \_ ->
                json Keep.decodeRepeated ("""{"kinds":[""" ++ String.join "," (List.repeat 100000 "-5") ++ "]}")
                    |> Result.map (\r -> ( List.length r.kinds, List.head r.kinds ))
                    |> Expect.equal (Ok ( 100000, Just (keepHeld -5) ))
        , test "a packed binary run, read and written back" <|
            \_ ->
                let
                    input =
                        [ 0x52, 0xA0, 0x8D, 0x06 ] ++ List.repeat 100000 7
                in
                binaryTrip Reject.decodeRepeatedBinary Reject.encodeRepeatedBinary input
                    |> Expect.equal (Ok (hex input))
        , test "unpacked binary elements" <|
            \_ ->
                binary Keep.decodeRepeatedBinary (List.concat (List.repeat 100000 [ 0x50, 7 ]))
                    |> Result.map (\r -> ( List.length r.kinds, List.head r.kinds ))
                    |> Expect.equal (Ok ( 100000, Just (keepHeld 7) ))
        ]
