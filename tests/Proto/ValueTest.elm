module Proto.ValueTest exposing (suite)

{-| `google.protobuf.Value`, `Struct` and `ListValue` held as `Proto.Value.Value`:
`==` compares what they hold, what is read writes back in both codecs, and
`toJson` and the reads hand values to and from elm/json.
-}

import Bytes
import Bytes.Encode
import Dict
import Expect
import Fuzz exposing (Fuzzer)
import Fuzzers
import Generated.Deep.Cycles.V1 as Deep
import Json.Decode
import Json.Encode
import Proto.Binary
import Proto.Error
import Proto.Json.Decode
import Proto.Value exposing (ListValue, Struct, Value(..))
import Test exposing (Test, describe, fuzz, fuzz2, test)


suite : Test
suite =
    describe "Proto.Value"
        [ equality
        , aliases
        , roundTrips
        , conversions
        , limitedReads
        , readsAgree
        , farReads
        ]


fromText : String -> Result Json.Decode.Error Value
fromText =
    Json.Decode.decodeString Proto.Json.Decode.value


struct : List ( String, Value ) -> Value
struct =
    ValueStruct << Dict.fromList


equality : Test
equality =
    describe "=="
        [ test "an object is not equal to one with a member more, either way round" <|
            \_ ->
                Expect.all
                    [ \_ -> fromText """{"a":1}""" |> Expect.notEqual (fromText """{"a":1,"b":2}""")
                    , \_ -> fromText """{"a":1,"b":2}""" |> Expect.notEqual (fromText """{"a":1}""")
                    , \_ -> struct [ ( "a", ValueNumber 1 ) ] |> Expect.notEqual (struct [ ( "a", ValueNumber 1 ), ( "b", ValueNumber 2 ) ])
                    ]
                    ()
        , test "an array is not equal to a longer one" <|
            \_ -> fromText "[1]" |> Expect.notEqual (fromText "[1,2]")
        , test "a member null is not an absent member" <|
            \_ -> fromText """{"a":null}""" |> Expect.notEqual (fromText "{}")
        , test "an empty object is not an empty array" <|
            \_ -> fromText "{}" |> Expect.notEqual (fromText "[]")
        , test "key order does not matter" <|
            \_ -> fromText """{"a":1,"b":[true,null]}""" |> Expect.equal (fromText """{"b":[true,null],"a":1}""")
        , test "1 and 1.0 are equal, and so are -0 and 0" <|
            \_ ->
                Expect.all
                    [ \_ -> fromText "1" |> Expect.equal (fromText "1.0")
                    , \_ -> fromText "-0" |> Expect.equal (fromText "0")
                    ]
                    ()
        , test "NaN read from binary equals nothing, itself included" <|
            \_ ->
                case ( readNan (), readNan () ) of
                    ( Ok ((ValueNumber n) as one), Ok other ) ->
                        Expect.all
                            [ \_ -> isNaN n |> Expect.equal True
                            , \_ -> (one == other) |> Expect.equal False
                            ]
                            ()

                    _ ->
                        Expect.fail "did not read a number"
        , test "a generated message holding a Struct compares what it holds" <|
            \_ ->
                let
                    holding text =
                        Json.Decode.decodeString (Deep.decodeEnvelopeWith Deep.registry) ("{\"data\":" ++ text ++ "}")
                in
                Expect.all
                    [ \_ -> holding """{"a":1}""" |> Expect.notEqual (holding """{"a":1,"b":2}""")
                    , \_ -> holding """{"a":1,"b":2}""" |> Expect.equal (holding """{"b":2,"a":1}""")
                    ]
                    ()
        ]


{-| A binary `Value` holding the double NaN, read; each read is a new value,
since `==` finds a value equal to itself before comparing what it holds.
-}
readNan : () -> Result Proto.Error.Binary Value
readNan () =
    Proto.Binary.decode (Proto.Binary.messageDecoder Proto.Binary.value) (nanBytes ())


nanBytes : () -> Bytes.Bytes
nanBytes () =
    Bytes.Encode.encode
        (Bytes.Encode.sequence
            [ Bytes.Encode.unsignedInt8 0x11
            , Bytes.Encode.float64 Bytes.LE (0 / 0)
            ]
        )


{-| Values read from JSON, every kind, nested.
-}
samples : List String
samples =
    [ "null"
    , "true"
    , "-2.5e-3"
    , "\"text\""
    , "[]"
    , "{}"
    , """{"a":[1,{"b":null},"c",false],"d":{}}"""
    , """[[[]],{"__proto__":1}]"""
    ]


{-| A `Struct` is a `Dict String Value` and a `ListValue` a `List Value`:
each annotation below gives a value of one where the other is expected,
so the module compiles only if they are the same types.
-}
aliases : Test
aliases =
    let
        members : Struct
        members =
            Dict.fromList [ ( "a", ValueNumber 1 ) ]

        sameMembers : Dict.Dict String Value
        sameMembers =
            members

        elements : ListValue
        elements =
            [ ValueString "x" ]

        sameElements : List Value
        sameElements =
            elements

        read : Maybe (Dict.Dict String Value)
        read =
            Proto.Value.structFromJson (Json.Encode.object [ ( "a", Json.Encode.int 1 ) ])

        readList : Maybe (List Value)
        readList =
            Proto.Value.listFromJson (Json.Encode.list Json.Encode.string [ "x" ])
    in
    describe "Struct and ListValue"
        [ test "a Struct is a Dict String Value, either way round" <|
            \_ ->
                Expect.all
                    [ \_ -> Dict.get "a" sameMembers |> Expect.equal (Just (ValueNumber 1))
                    , \_ -> read |> Expect.equal (Just members)
                    ]
                    ()
        , test "a ListValue is a List Value, either way round" <|
            \_ ->
                Expect.all
                    [ \_ -> List.head sameElements |> Expect.equal (Just (ValueString "x"))
                    , \_ -> readList |> Expect.equal (Just elements)
                    ]
                    ()
        ]


roundTrips : Test
roundTrips =
    describe "what is read writes back"
        (List.map
            (\text ->
                test text <|
                    \_ ->
                        case fromText text of
                            Ok value ->
                                Expect.all
                                    [ \_ -> Proto.Value.toJson value |> Maybe.map (Json.Decode.decodeValue Proto.Json.Decode.value) |> Expect.equal (Just (Ok value))
                                    , \_ -> Proto.Binary.decode (Proto.Binary.messageDecoder Proto.Binary.value) (Proto.Binary.encode (Proto.Binary.messageEncoder Proto.Binary.value) value) |> Expect.equal (Ok value)
                                    ]
                                    ()

                            Err _ ->
                                Expect.fail "did not read"
            )
            samples
        )


conversions : Test
conversions =
    describe "toJson and fromJson"
        [ test "fromJson reads what toJson writes" <|
            \_ ->
                List.filterMap (fromText >> Result.toMaybe) samples
                    |> List.map (\value -> Maybe.andThen Proto.Value.fromJson (Proto.Value.toJson value) == Just value)
                    |> Expect.equal (List.map (\_ -> True) samples)
        , test "an object comes out in key order and keeps a __proto__ key" <|
            \_ ->
                Proto.Value.toJson (struct [ ( "z", ValueNull ), ( "__proto__", ValueBool True ), ( "a", ValueList [] ) ])
                    |> Maybe.map (Json.Encode.encode 0)
                    |> Expect.equal (Just """{"__proto__":true,"a":[],"z":null}""")
        , test "a number that is not finite, at any depth, has no JSON, and binary keeps it" <|
            \_ ->
                Expect.all
                    [ \_ -> Proto.Value.toJson (ValueNumber (1 / 0)) |> Expect.equal Nothing
                    , \_ -> Proto.Value.toJson (ValueNumber (0 / 0)) |> Expect.equal Nothing
                    , \_ -> Proto.Value.toJson (ValueList [ ValueNull, struct [ ( "a", ValueList [ ValueNumber (-1 / 0) ] ) ] ]) |> Expect.equal Nothing
                    , \_ -> Proto.Value.isValid (struct [ ( "a", ValueNumber (0 / 0) ) ]) |> Expect.equal False
                    , \_ ->
                        Proto.Binary.decode (Proto.Binary.messageDecoder Proto.Binary.value) (Proto.Binary.encode (Proto.Binary.messageEncoder Proto.Binary.value) (ValueNumber (-1 / 0)))
                            |> Expect.equal (Ok (ValueNumber (-1 / 0)))
                    ]
                    ()
        , test "a kind not set, at any depth, has no JSON" <|
            \_ ->
                Expect.all
                    [ \_ -> Proto.Value.toJson ValueKindNotSet |> Expect.equal Nothing
                    , \_ -> Proto.Value.toJson (struct [ ( "a", ValueNull ), ( "b", ValueList [ ValueBool True, ValueKindNotSet ] ) ]) |> Expect.equal Nothing
                    , \_ -> Proto.Value.isValid (ValueList [ ValueKindNotSet ]) |> Expect.equal False
                    , \_ -> Proto.Value.isValid (struct [ ( "a", ValueNull ), ( "b", ValueList [ ValueNumber 1 ] ) ]) |> Expect.equal True
                    ]
                    ()
        , test "a part with no JSON first, last or deep inside leaves the whole without JSON" <|
            \_ ->
                let
                    shapes bad =
                        [ ValueList [ bad, ValueNumber 1, ValueString "x" ]
                        , ValueList [ ValueNumber 1, ValueString "x", bad ]
                        , struct [ ( "a", bad ), ( "m", ValueNumber 1 ), ( "z", ValueNull ) ]
                        , struct [ ( "a", ValueNumber 1 ), ( "m", ValueNull ), ( "z", bad ) ]
                        , ValueList [ ValueNumber 1, struct [ ( "a", ValueList [ ValueBool True, bad ] ) ], ValueNumber 2 ]
                        , struct [ ( "a", ValueList [ struct [ ( "b", bad ) ] ] ), ( "c", ValueNumber 3 ) ]
                        ]

                    held =
                        List.concatMap shapes [ ValueNumber (0 / 0), ValueNumber (1 / 0), ValueNumber (-1 / 0), ValueKindNotSet ]
                in
                List.map (\value -> ( Proto.Value.toJson value, Proto.Value.isValid value )) held
                    |> Expect.equal (List.map (\_ -> ( Nothing, False )) held)
        , test "300,000 members or elements write, and are refused when the first or last has no JSON, throwing nothing" <|
            \_ ->
                let
                    items =
                        List.map (\i -> ValueNumber (toFloat i)) (List.range 1 300000)

                    members =
                        Dict.fromList (List.map (\i -> ( String.fromInt i, ValueString "x" )) (List.range 1 300000))

                    size json =
                        Json.Decode.decodeValue
                            (Json.Decode.oneOf
                                [ Json.Decode.map List.length (Json.Decode.list (Json.Decode.succeed ()))
                                , Json.Decode.map List.length (Json.Decode.keyValuePairs (Json.Decode.succeed ()))
                                ]
                            )
                            json
                            |> Result.withDefault -1
                in
                [ Proto.Value.toJson (ValueList items) |> Maybe.map size
                , Proto.Value.toJson (ValueStruct members) |> Maybe.map size
                , Proto.Value.toJson (ValueList (items ++ [ ValueKindNotSet ])) |> Maybe.map size
                , Proto.Value.toJson (ValueStruct (Dict.insert "999999" (ValueNumber (0 / 0)) members)) |> Maybe.map size
                , Proto.Value.toJson (ValueStruct (Dict.insert "0" ValueKindNotSet members)) |> Maybe.map size
                ]
                    |> Expect.equal [ Just 300000, Just 300000, Nothing, Nothing, Nothing ]
        , fuzz (values 3) "isValid holds exactly when toJson gives JSON" <|
            \value ->
                Proto.Value.isValid value |> Expect.equal (Proto.Value.toJson value /= Nothing)
        , fuzz (values 3) "fromJson reads back what toJson writes" <|
            \value ->
                case Proto.Value.toJson value of
                    Just json ->
                        Proto.Value.fromJson json |> Expect.equal (Just value)

                    Nothing ->
                        Expect.pass
        , test "fromJson reads 100 nested arrays or objects and refuses 101" <|
            \_ ->
                let
                    read text =
                        Json.Decode.decodeString Json.Decode.value text
                            |> Result.toMaybe
                            |> Maybe.andThen Proto.Value.fromJson
                            |> Maybe.map (\_ -> ())

                    lists depth =
                        read (String.repeat depth "[" ++ String.repeat depth "]")

                    objects depth =
                        read (String.repeat (depth - 1) "{\"a\":" ++ "{}" ++ String.repeat (depth - 1) "}")
                in
                ( ( lists 100, lists 101 ), ( objects 100, objects 101 ) )
                    |> Expect.equal ( ( Just (), Nothing ), ( Just (), Nothing ) )
        ]


{-| Each read with a limit, against cases of limit, JSON text and whether it
reads: every array and object is a level, an empty one too; a limit below 0
reads nothing and one above 100 no more than the read without one; a
`Struct` or `ListValue` read takes only its own kind.
-}
limitedReads : Test
limitedReads =
    let
        expectReads read cases =
            cases
                |> List.filter (\( levels, text, reads ) -> (read levels (parsed text) /= Nothing) /= reads)
                |> List.map (\( levels, text, _ ) -> ( levels, String.left 40 text ))
                |> Expect.equal []

        objectHolding inner =
            "{\"a\":" ++ inner ++ "}"
    in
    describe "the reads with a limit"
        [ test "fromJsonToDepth" <|
            \_ ->
                expectReads Proto.Value.fromJsonToDepth
                    [ ( -1000000, "\"x\"", False )
                    , ( -1, "\"x\"", False )
                    , ( -1, "null", False )
                    , ( 0, "\"x\"", True )
                    , ( 0, "null", True )
                    , ( 0, "[]", False )
                    , ( 0, "{}", False )
                    , ( 1, "[]", True )
                    , ( 1, "{}", True )
                    , ( 1, "[1,\"a\",true,null]", True )
                    , ( 1, "[[]]", False )
                    , ( 1, objectHolding "{}", False )
                    , ( 2, "[[1]]", True )
                    , ( 99, nestedArrays 99, True )
                    , ( 99, nestedArrays 100, False )
                    , ( 100, nestedArrays 100, True )
                    , ( 100, nestedObjects 100, True )
                    , ( 100, nestedArrays 101, False )
                    , ( 100, nestedObjects 101, False )
                    , ( 101, nestedArrays 100, True )
                    , ( 101, nestedArrays 101, False )
                    , ( 1000000, nestedObjects 100, True )
                    , ( 1000000, nestedObjects 101, False )
                    ]
        , test "structFromJsonToDepth" <|
            \_ ->
                expectReads Proto.Value.structFromJsonToDepth
                    [ ( -1, "{}", False )
                    , ( 0, "{}", False )
                    , ( 1, "{}", True )
                    , ( 1, objectHolding "1", True )
                    , ( 1, objectHolding "[]", False )
                    , ( 2, objectHolding "[]", True )
                    , ( 99, nestedObjects 99, True )
                    , ( 99, nestedObjects 100, False )
                    , ( 100, nestedObjects 100, True )
                    , ( 100, nestedObjects 101, False )
                    , ( 100, objectHolding (nestedArrays 99), True )
                    , ( 100, objectHolding (nestedArrays 100), False )
                    , ( 101, nestedObjects 100, True )
                    , ( 1000000, nestedObjects 101, False )
                    , ( 100, "[]", False )
                    , ( 100, "[1]", False )
                    , ( 100, "\"x\"", False )
                    , ( 100, "null", False )
                    ]
        , test "listFromJsonToDepth" <|
            \_ ->
                expectReads Proto.Value.listFromJsonToDepth
                    [ ( -1, "[]", False )
                    , ( 0, "[]", False )
                    , ( 1, "[]", True )
                    , ( 1, "[1,\"a\",true,null]", True )
                    , ( 1, "[[]]", False )
                    , ( 2, "[{}]", True )
                    , ( 2, "[1,\"a\",[true]]", True )
                    , ( 1, "[1,\"a\",[true]]", False )
                    , ( 99, nestedArrays 99, True )
                    , ( 99, nestedArrays 100, False )
                    , ( 100, nestedArrays 100, True )
                    , ( 100, nestedArrays 101, False )
                    , ( 100, "[" ++ nestedObjects 99 ++ "]", True )
                    , ( 100, "[" ++ nestedObjects 100 ++ "]", False )
                    , ( 101, nestedArrays 100, True )
                    , ( 1000000, nestedArrays 101, False )
                    , ( 100, "{}", False )
                    , ( 100, objectHolding "1", False )
                    , ( 100, "\"x\"", False )
                    , ( 100, "null", False )
                    ]
        , test "the reads without a limit are the reads with 100" <|
            \_ ->
                Expect.all
                    [ \_ -> expectReads (\_ -> Proto.Value.fromJson) [ ( 0, nestedArrays 100, True ), ( 0, nestedArrays 101, False ), ( 0, "\"x\"", True ) ]
                    , \_ -> expectReads (\_ -> Proto.Value.structFromJson) [ ( 0, nestedObjects 100, True ), ( 0, nestedObjects 101, False ), ( 0, "[1]", False ), ( 0, "null", False ) ]
                    , \_ -> expectReads (\_ -> Proto.Value.listFromJson) [ ( 0, nestedArrays 100, True ), ( 0, nestedArrays 101, False ), ( 0, "{}", False ), ( 0, "null", False ) ]
                    , \_ ->
                        Proto.Value.structFromJson (parsed """{"a":[1,{"b":null}],"c":"x"}""")
                            |> Expect.equal (Just (Dict.fromList [ ( "a", ValueList [ ValueNumber 1, struct [ ( "b", ValueNull ) ] ] ), ( "c", ValueString "x" ) ]))
                    , \_ ->
                        Proto.Value.listFromJson (parsed """[1,"x",[true],{}]""")
                            |> Expect.equal (Just [ ValueNumber 1, ValueString "x", ValueList [ ValueBool True ], struct [] ])
                    ]
                    ()
        ]


{-| `Proto.Value`'s reads and `Proto.Json.Decode`'s decoders take the same
values and refuse the same ones, at the top and with a limit, the decoders
at the depth that leaves the same levels.
-}
readsAgree : Test
readsAgree =
    let
        decoded decoder json =
            Json.Decode.decodeValue decoder json |> Result.toMaybe

        atDepth decoder levels json =
            if levels < 0 then
                Nothing

            else
                decoded (decoder (100 - min levels 100)) json
    in
    describe "the reads agree with Proto.Json.Decode"
        [ fuzz anyJson "fromJson and value" <|
            \json -> Proto.Value.fromJson json |> Expect.equal (decoded Proto.Json.Decode.value json)
        , fuzz anyJson "structFromJson and struct" <|
            \json -> Proto.Value.structFromJson json |> Expect.equal (decoded Proto.Json.Decode.struct json)
        , fuzz anyJson "listFromJson and listValue" <|
            \json -> Proto.Value.listFromJson json |> Expect.equal (decoded Proto.Json.Decode.listValue json)
        , fuzz2 (Fuzz.intRange -2 102) anyJson "fromJsonToDepth n and nestedValue (100 - n)" <|
            \levels json -> Proto.Value.fromJsonToDepth levels json |> Expect.equal (atDepth Proto.Json.Decode.nestedValue levels json)
        , fuzz2 (Fuzz.intRange -2 102) anyJson "structFromJsonToDepth n and nestedStruct (100 - n)" <|
            \levels json -> Proto.Value.structFromJsonToDepth levels json |> Expect.equal (atDepth Proto.Json.Decode.nestedStruct levels json)
        , fuzz2 (Fuzz.intRange -2 102) anyJson "listFromJsonToDepth n and nestedListValue (100 - n)" <|
            \levels json -> Proto.Value.listFromJsonToDepth levels json |> Expect.equal (atDepth Proto.Json.Decode.nestedListValue levels json)
        ]


{-| Any JSON: a small value, one at the top of an array or object, or one
nested 0 to 101 deep in arrays or objects, about the limit.
-}
anyJson : Fuzzer Json.Decode.Value
anyJson =
    let
        wrap asArray inner =
            if asArray then
                Json.Encode.list identity [ inner ]

            else
                Json.Encode.object [ ( "a", inner ) ]

        nest levels asArray inner =
            List.foldl (\_ json -> wrap asArray json) inner (List.range 1 levels)
    in
    Fuzz.oneOf
        [ Fuzzers.json 3
        , Fuzz.map (wrap True) (Fuzzers.json 2)
        , Fuzz.map (wrap False) (Fuzzers.json 2)
        , Fuzz.map3 nest (Fuzz.intRange 0 101) Fuzz.bool (Fuzzers.json 1)
        ]


{-| Wide and deep input returns, and throws nothing: 100,000 members read,
100,000 levels are refused.
-}
farReads : Test
farReads =
    let
        wideArray =
            parsed ("[" ++ String.join "," (List.map String.fromInt (List.range 1 100000)) ++ "]")

        wideObject =
            parsed ("{" ++ String.join "," (List.map (\i -> "\"k" ++ String.fromInt i ++ "\":" ++ String.fromInt i) (List.range 1 100000)) ++ "}")

        wideNested =
            parsed ("[" ++ String.join "," (List.repeat 100000 "[{}]") ++ "]")

        deepArrays =
            parsed (nestedArrays 100000)

        deepObjects =
            parsed (nestedObjects 100000)

        size value =
            case value of
                Just (ValueList items) ->
                    List.length items

                Just (ValueStruct members) ->
                    Dict.size members

                _ ->
                    -1
    in
    describe "100,000 members read and 100,000 levels are refused, throwing nothing"
        [ test "fromJson and fromJsonToDepth" <|
            \_ ->
                [ size (Proto.Value.fromJson wideArray)
                , size (Proto.Value.fromJson wideObject)
                , size (Proto.Value.fromJson wideNested)
                , size (Proto.Value.fromJsonToDepth 50 wideObject)
                , size (Proto.Value.fromJson deepArrays)
                , size (Proto.Value.fromJson deepObjects)
                , size (Proto.Value.fromJsonToDepth 1000000 deepArrays)
                ]
                    |> Expect.equal [ 100000, 100000, 100000, 100000, -1, -1, -1 ]
        , test "structFromJson and structFromJsonToDepth" <|
            \_ ->
                [ Proto.Value.structFromJson wideObject |> Maybe.map Dict.size
                , Proto.Value.structFromJsonToDepth 1 wideObject |> Maybe.map Dict.size
                , Proto.Value.structFromJson deepObjects |> Maybe.map Dict.size
                , Proto.Value.structFromJsonToDepth 1000000 deepObjects |> Maybe.map Dict.size
                ]
                    |> Expect.equal [ Just 100000, Just 100000, Nothing, Nothing ]
        , test "listFromJson and listFromJsonToDepth" <|
            \_ ->
                [ Proto.Value.listFromJson wideArray |> Maybe.map List.length
                , Proto.Value.listFromJsonToDepth 1 wideArray |> Maybe.map List.length
                , Proto.Value.listFromJson wideNested |> Maybe.map List.length
                , Proto.Value.listFromJson deepArrays |> Maybe.map List.length
                , Proto.Value.listFromJsonToDepth 1000000 deepArrays |> Maybe.map List.length
                ]
                    |> Expect.equal [ Just 100000, Just 100000, Just 100000, Nothing, Nothing ]
        ]


parsed : String -> Json.Decode.Value
parsed text =
    Json.Decode.decodeString Json.Decode.value text |> Result.withDefault (Json.Encode.string "not JSON")


{-| `levels` arrays nested.
-}
nestedArrays : Int -> String
nestedArrays levels =
    String.repeat levels "[" ++ String.repeat levels "]"


{-| `levels` objects nested, each the member `"a"` of the one around it.
-}
nestedObjects : Int -> String
nestedObjects levels =
    String.repeat (levels - 1) "{\"a\":" ++ "{}" ++ String.repeat (levels - 1) "}"


{-| Any value nested up to `depth` levels, now and then holding one proto3
JSON has no form for: a number that is NaN or infinite, or a kind not set.
-}
values : Int -> Fuzzer Value
values depth =
    let
        leaves =
            [ ( 1, Fuzz.constant ValueNull )
            , ( 1, Fuzz.map ValueBool Fuzz.bool )
            , ( 2, Fuzz.map ValueNumber Fuzz.niceFloat )
            , ( 1, Fuzz.map ValueString Fuzzers.awkwardString )
            , ( 0.2, Fuzz.oneOfValues [ ValueNumber (0 / 0), ValueNumber (1 / 0), ValueNumber (-1 / 0), ValueKindNotSet ] )
            ]
    in
    if depth <= 0 then
        Fuzz.frequency leaves

    else
        Fuzz.frequency
            (leaves
                ++ [ ( 1, Fuzz.map ValueList (Fuzz.listOfLengthBetween 0 3 (values (depth - 1))) )
                   , ( 1, Fuzz.map (ValueStruct << Dict.fromList) (Fuzz.listOfLengthBetween 0 3 (Fuzz.pair Fuzzers.awkwardString (values (depth - 1)))) )
                   ]
            )
