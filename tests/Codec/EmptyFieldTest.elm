module Codec.EmptyFieldTest exposing (suite)

{-| A `google.protobuf.Empty` in each place it can be held. A singular field
(`WellKnown.empty`) is a `Maybe ()`, written only when `Just`; a oneof member
(`Choice`'s `nothing`) and a list (`WellKnown.empties`) hold it bare, through
the codecs generated from `conformance/codec/codec.proto`. A map value is held
bare too: the corpus case `well_known` pins the generated codecs of one, and
the runtime's map helpers it calls are checked here.
-}

import Dict
import Expect
import Generated.Codec.Both.Codec.V1 as V1 exposing (ChoicePick(..))
import Json.Decode
import Json.Encode
import Octets exposing (fromHex, toHex)
import Proto.Binary
import Proto.Json.Decode
import Proto.Json.Encode
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "a google.protobuf.Empty"
        [ describe "as a singular field"
            [ test "is Nothing by default" <|
                \_ -> wellKnown.empty |> Expect.equal Nothing
            , test "Nothing is not written, in JSON or binary" <|
                \_ -> ( json wellKnown, binary wellKnown ) |> Expect.equal ( Ok "{}", "" )
            , test "Just () is written: {} in JSON, the field with an empty payload in binary" <|
                \_ -> ( json withEmpty, binary withEmpty ) |> Expect.equal ( Ok """{"empty":{}}""", "4200" )
            , test "an absent key or null reads as Nothing, an object as Just ()" <|
                \_ ->
                    Expect.all
                        [ \_ -> readJson "{}" |> Expect.equal (Ok Nothing)
                        , \_ -> readJson """{"empty":null}""" |> Expect.equal (Ok Nothing)
                        , \_ -> readJson """{"empty":{}}""" |> Expect.equal (Ok (Just ()))
                        , \_ -> readJson """{"empty":[]}""" |> Expect.err
                        ]
                        ()
            , test "an absent binary field reads as Nothing, a present one as Just ()" <|
                \_ ->
                    Expect.all
                        [ \_ -> readBinary "" |> Expect.equal (Ok Nothing)
                        , \_ -> readBinary "4200" |> Expect.equal (Ok (Just ()))
                        ]
                        ()
            , test "a binary read and write leaves out a field the message did not hold, and keeps one it did" <|
                \_ ->
                    Expect.all
                        [ \_ -> rewritten "" |> Expect.equal (Ok "")
                        , \_ -> rewritten "7200" |> Expect.equal (Ok "7200")
                        , \_ -> rewritten "4200" |> Expect.equal (Ok "4200")
                        , \_ -> rewritten "42007200" |> Expect.equal (Ok "42007200")
                        ]
                        ()
            ]
        , test "as a oneof member, the case is its presence" <|
            \_ ->
                let
                    set =
                        { choice | pick = ChoicePickNothing }
                in
                Expect.all
                    [ \_ -> Proto.Json.Encode.encode (V1.encodeChoice set) |> Result.map (Json.Encode.encode 0) |> Expect.equal (Ok """{"nothing":{}}""")
                    , \_ -> toHex (Proto.Binary.encode V1.encodeChoiceBinary set) |> Expect.equal "4a00"
                    , \_ -> Json.Decode.decodeString V1.decodeChoice """{"nothing":{}}""" |> Result.map .pick |> Expect.equal (Ok ChoicePickNothing)
                    , \_ -> Json.Decode.decodeString V1.decodeChoice """{"nothing":null}""" |> Result.map .pick |> Expect.equal (Ok V1.ChoicePickNotSet)
                    , \_ -> Proto.Binary.decode V1.decodeChoiceBinary (fromHex "4a00") |> Result.map .pick |> Expect.equal (Ok ChoicePickNothing)
                    ]
                    ()
        , test "in a list, each element is ()" <|
            \_ ->
                let
                    two =
                        { wellKnown | empties = [ (), () ] }
                in
                Expect.all
                    [ \_ -> ( json two, binary two ) |> Expect.equal ( Ok """{"empties":[{},{}]}""", "72007200" )
                    , \_ -> Json.Decode.decodeString (V1.decodeWellKnownWith V1.registry) """{"empties":[{},{}]}""" |> Expect.equal (Ok two)
                    , \_ -> Proto.Binary.decode V1.decodeWellKnownBinary (fromHex "72007200") |> Expect.equal (Ok two)
                    ]
                    ()
        , test "as a map value, each value is ()" <|
            \_ ->
                let
                    one =
                        Dict.fromList [ ( "a", () ) ]

                    encodeMap =
                        Proto.Binary.dict Proto.Binary.string Proto.Binary.empty 1

                    decodeMap =
                        Proto.Binary.merge "test.Map"
                            (\_ wire held -> Proto.Binary.mapEntry Proto.Binary.string Proto.Binary.empty (\k v -> Dict.insert k v held) wire held)
                            identity
                            Dict.empty
                in
                Expect.all
                    [ \_ -> Proto.Json.Encode.dict identity Proto.Json.Encode.empty one |> Maybe.map (Json.Encode.encode 0) |> Expect.equal (Just """{"a":{}}""")
                    , \_ -> Json.Decode.decodeString (Proto.Json.Decode.stringDict Proto.Json.Decode.empty) """{"a":{}}""" |> Expect.equal (Ok one)
                    , \_ -> Proto.Binary.decode decodeMap (Proto.Binary.encode encodeMap one) |> Expect.equal (Ok one)
                    ]
                    ()
        ]


wellKnown : V1.WellKnown
wellKnown =
    V1.defaultWellKnown


choice : V1.Choice
choice =
    V1.defaultChoice


withEmpty : V1.WellKnown
withEmpty =
    { wellKnown | empty = Just () }


json : V1.WellKnown -> Result String String
json value =
    Proto.Json.Encode.encode (V1.encodeWellKnown value)
        |> Result.map (Json.Encode.encode 0)
        |> Result.mapError (\_ -> "refused")


binary : V1.WellKnown -> String
binary value =
    toHex (Proto.Binary.encode V1.encodeWellKnownBinary value)


readJson : String -> Result Json.Decode.Error (Maybe ())
readJson text =
    Json.Decode.decodeString (V1.decodeWellKnownWith V1.registry) text
        |> Result.map .empty


readBinary : String -> Result String (Maybe ())
readBinary hex =
    decodeBinary hex
        |> Result.map .empty


rewritten : String -> Result String String
rewritten hex =
    decodeBinary hex
        |> Result.map binary


decodeBinary : String -> Result String V1.WellKnown
decodeBinary hex =
    Proto.Binary.decode V1.decodeWellKnownBinary (fromHex hex)
        |> Result.mapError (\_ -> "does not decode")
