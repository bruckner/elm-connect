module Proto.JsonTest exposing (suite)

import Dict
import Expect
import Fuzz
import Fuzzers
import Json.Decode exposing (Decoder)
import Json.Encode
import Proto.Duration
import Proto.Error
import Proto.Json.Decode
import Proto.Json.Encode
import Proto.Timestamp
import Proto.Value
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Proto.Json.Decode and Proto.Json.Encode"
        [ fieldTests
        , fieldEitherTests
        , valueFieldTests
        , emptyMessageTests
        , messageTests
        , lookupTests
        , presenceTests
        , encodingTests
        , oneofTests
        , enumRejectingTests
        , enumTests
        , int32DictTests
        , uint32DictTests
        , int64DictTests
        , uint64DictTests
        , boolMapTests
        , protoKeyTests
        , int32Tests
        , int32StringTests
        , uint32Tests
        , int64Tests
        , int64AsIntTests
        , uint64Tests
        , uint64AsIntTests
        , floatTests
        , float32Tests
        , nullValueTests
        , stringTests
        , bytesTests
        , wellKnownTests
        ]


type alias Pair =
    { name : String, count : Int }


decodePair : Decoder Pair
decodePair =
    Proto.Json.Decode.message
        (Json.Decode.succeed Pair
            |> Proto.Json.Decode.field "name" "" Json.Decode.string
            |> Proto.Json.Decode.field "count" 0 Json.Decode.int
        )


decodes : Decoder a -> String -> a -> Expect.Expectation
decodes decoder json expected =
    Json.Decode.decodeString decoder json
        |> Expect.equal (Ok expected)


fails : Decoder a -> String -> Expect.Expectation
fails decoder json =
    case Json.Decode.decodeString decoder json of
        Ok value ->
            Expect.fail ("expected a failure, decoded " ++ Debug.toString value)

        Err _ ->
            Expect.pass


fieldTests : Test
fieldTests =
    describe "field"
        [ test "a present key decodes its value" <|
            \_ -> decodes decodePair """{"name":"a","count":3}""" (Pair "a" 3)
        , test "a missing key gives the default" <|
            \_ -> decodes decodePair """{"name":"a"}""" (Pair "a" 0)
        , test "null gives the default" <|
            \_ -> decodes decodePair """{"name":null,"count":null}""" (Pair "" 0)
        , test "an empty object gives every default" <|
            \_ -> decodes decodePair "{}" (Pair "" 0)
        , test "unknown keys are ignored" <|
            \_ -> decodes decodePair """{"other":true,"count":1}""" (Pair "" 1)
        , test "a value of the wrong type fails" <|
            \_ -> fails decodePair """{"count":"three"}"""
        , test "a value that is not an object fails" <|
            \_ -> fails decodePair "[]"
        ]


type alias Named =
    { displayName : String }


decodeNamed : Decoder Named
decodeNamed =
    Proto.Json.Decode.message
        (Json.Decode.succeed Named
            |> Proto.Json.Decode.fieldEither "displayName" "display_name" "" Json.Decode.string
        )


fieldEitherTests : Test
fieldEitherTests =
    describe "fieldEither"
        [ test "the JSON name" <|
            \_ -> decodes decodeNamed """{"displayName":"a"}""" (Named "a")
        , test "the proto name" <|
            \_ -> decodes decodeNamed """{"display_name":"b"}""" (Named "b")
        , test "both names fail, naming them" <|
            \_ -> failsWith decodeNamed """{"display_name":"b","displayName":"a"}""" "Expecting \"displayName\" or \"display_name\", but got both"
        , test "both names fail even when one is null" <|
            \_ -> fails decodeNamed """{"displayName":null,"display_name":"b"}"""
        , test "equal names are one key" <|
            \_ -> decodes (Proto.Json.Decode.message (Json.Decode.succeed Named |> Proto.Json.Decode.fieldEither "id" "id" "" Json.Decode.string)) """{"id":"a"}""" (Named "a")
        , test "neither gives the default" <|
            \_ -> decodes decodeNamed "{}" (Named "")
        , test "null under the JSON name gives the default" <|
            \_ -> decodes decodeNamed """{"displayName":null}""" (Named "")
        , test "null under the proto name gives the default" <|
            \_ -> decodes decodeNamed """{"display_name":null}""" (Named "")
        , test "a wrong type under the proto name fails" <|
            \_ -> fails decodeNamed """{"display_name":1}"""
        ]


type alias Setting =
    { name : String, value : Maybe Proto.Value.Value }


decodeSetting : Decoder Setting
decodeSetting =
    Proto.Json.Decode.message
        (Json.Decode.succeed Setting
            |> Proto.Json.Decode.field "name" "" Json.Decode.string
            |> Proto.Json.Decode.nullField "value" (Proto.Json.Decode.nestedValue 0)
        )


decodeSettingEither : Decoder Setting
decodeSettingEither =
    Proto.Json.Decode.message
        (Json.Decode.succeed Setting
            |> Proto.Json.Decode.field "name" "" Json.Decode.string
            |> Proto.Json.Decode.nullFieldEither "defaultValue" "default_value" (Proto.Json.Decode.nestedValue 0)
        )


decodeCount : Decoder (Maybe Int)
decodeCount =
    Proto.Json.Decode.message
        (Json.Decode.succeed identity
            |> Proto.Json.Decode.nullField "count" Json.Decode.int
        )


valueFieldTests : Test
valueFieldTests =
    describe "nullField of nestedValue at depth 0"
        [ test "a missing key gives Nothing" <|
            \_ -> decodes decodeSetting """{"name":"a"}""" (Setting "a" Nothing)
        , test "null is set, holding null" <|
            \_ -> decodes decodeSetting """{"value":null}""" (Setting "" (Just Proto.Value.ValueNull))
        , test "any other JSON is held as it is" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes decodeSetting """{"value":5}""" (Setting "" (Just (Proto.Value.ValueNumber 5)))
                    , \_ -> decodes decodeSetting """{"value":"x"}""" (Setting "" (Just (Proto.Value.ValueString "x")))
                    , \_ -> decodes decodeSetting """{"value":[true]}""" (Setting "" (Just (Proto.Value.ValueList [ Proto.Value.ValueBool True ])))
                    ]
                    ()
        , test "a value that is not an object fails" <|
            \_ -> fails decodeSetting "[]"
        , test "either name, null included" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes decodeSettingEither """{"defaultValue":1}""" (Setting "" (Just (Proto.Value.ValueNumber 1)))
                    , \_ -> decodes decodeSettingEither """{"default_value":null}""" (Setting "" (Just Proto.Value.ValueNull))
                    , \_ -> decodes decodeSettingEither "{}" (Setting "" Nothing)
                    ]
                    ()
        , test "both names fail, even when one is null" <|
            \_ -> failsWith decodeSettingEither """{"defaultValue":null,"default_value":1}""" "Expecting \"defaultValue\" or \"default_value\", but got both"
        , test "null is given to the decoder, which may refuse it" <|
            \_ ->
                Expect.all
                    [ \_ -> fails decodeCount """{"count":null}"""
                    , \_ -> decodes decodeCount """{"count":2}""" (Just 2)
                    , \_ -> decodes decodeCount "{}" Nothing
                    ]
                    ()
        , test "Nothing leaves the field out, Just null writes null" <|
            \_ ->
                Expect.all
                    [ \_ -> encodesTo (Proto.Json.Encode.encodeTotal (Proto.Json.Encode.object [ ( "value", Nothing ) ])) "{}"
                    , \_ -> encodesTo (Proto.Json.Encode.encodeTotal (Proto.Json.Encode.object [ ( "value", Just Json.Encode.null ) ])) """{"value":null}"""
                    ]
                    ()
        ]


type alias Inherited =
    { constructor : String, toString : String, proto : Int, hasOwnProperty : Int }


{-| A message whose fields are named after `Object.prototype`'s properties,
which every JavaScript object inherits.
-}
decodeInherited : Decoder Inherited
decodeInherited =
    Proto.Json.Decode.message
        (Json.Decode.succeed Inherited
            |> Proto.Json.Decode.fieldOwn "constructor" "" Json.Decode.string
            |> Proto.Json.Decode.fieldEitherOwn "toString" "to_string" "" Json.Decode.string
            |> Proto.Json.Decode.fieldOwn "__proto__" 0 Json.Decode.int
            |> Proto.Json.Decode.fieldOwn "hasOwnProperty" 0 Json.Decode.int
        )


type alias Sized =
    { length : Int, name : String }


{-| A message with a field an array has too.
-}
decodeSized : Decoder Sized
decodeSized =
    Proto.Json.Decode.message
        (Json.Decode.succeed Sized
            |> Proto.Json.Decode.field "length" 0 Json.Decode.int
            |> Proto.Json.Decode.field "name" "" Json.Decode.string
        )


notObjects : List String
notObjects =
    [ "5", "\"text\"", "true", "null", "[]", "[1,2]" ]


failsOnEach : Decoder a -> List String -> Expect.Expectation
failsOnEach decoder inputs =
    inputs
        |> List.filter (\json -> Result.toMaybe (Json.Decode.decodeString decoder json) /= Nothing)
        |> Expect.equal []


emptyMessageTests : Test
emptyMessageTests =
    describe "emptyMessage"
        [ test "an empty object" <|
            \_ -> decodes Proto.Json.Decode.emptyMessage "{}" {}
        , test "an object with keys, which it ignores" <|
            \_ -> decodes Proto.Json.Decode.emptyMessage """{"a":1,"hasOwnProperty":2}""" {}
        , test "anything but an object fails as a message with fields does" <|
            \_ ->
                [ "5", "\"x\"", "[]", "[{}]", "null", "true" ]
                    |> List.map (\json -> ( json, Json.Decode.decodeString Proto.Json.Decode.emptyMessage json |> Result.mapError Json.Decode.errorToString ))
                    |> List.filter (\( _, result ) -> not (isObjectFailure result))
                    |> Expect.equal []
        ]


{-| A message read through `Proto.Json.Decode.message` and its trusting steps.
-}
type alias Checked =
    { title : String, displayName : String, constructor : String, length : String, value : Maybe String }


checkedOnce : Decoder Checked
checkedOnce =
    Proto.Json.Decode.message
        (Json.Decode.succeed (\title displayName constructor length value -> Checked title displayName constructor length (Maybe.map (Proto.Value.toJson >> Maybe.map (Json.Encode.encode 0) >> Maybe.withDefault "not valid") value))
            |> Proto.Json.Decode.field "title" "" Json.Decode.string
            |> Proto.Json.Decode.fieldEither "displayName" "display_name" "" Json.Decode.string
            |> Proto.Json.Decode.fieldOwn "constructor" "" Json.Decode.string
            |> Proto.Json.Decode.field "length" "" Json.Decode.string
            |> Proto.Json.Decode.nullField "value" (Proto.Json.Decode.nestedValue 0)
        )


messageTests : Test
messageTests =
    let
        isJsonObject text =
            Result.toMaybe (Json.Decode.decodeString (Json.Decode.keyValuePairs Json.Decode.value) text) /= Nothing
    in
    describe "message"
        [ test "reads its fields" <|
            \_ ->
                decodes checkedOnce
                    """{"title":"a","display_name":"b","constructor":"c","length":"d","value":null}"""
                    (Checked "a" "b" "c" "d" (Just "null"))
        , test "anything but an object fails as elm/json words it, an array whose properties a step names included" <|
            \_ ->
                [ "5", "\"x\"", "[]", "[{}]", "null", "true" ]
                    |> List.map (\json -> ( json, Json.Decode.decodeString checkedOnce json |> Result.map (\_ -> {}) |> Result.mapError Json.Decode.errorToString ))
                    |> List.filter (\( _, result ) -> not (isObjectFailure result))
                    |> Expect.equal []
        , test "objects that fail, and absent, null and inherited names" <|
            \_ ->
                [ "{}", """{"title":5}""", """{"displayName":"a","display_name":null}""", """{"constructor":1}""", """{"length":[]}""", """{"__proto__":"x","title":null}""", """{"hasOwnProperty":"x"}""" ]
                    |> List.map (\json -> Json.Decode.decodeString checkedOnce json |> Result.toMaybe)
                    |> Expect.equal
                        [ Just (Checked "" "" "" "" Nothing)
                        , Nothing
                        , Nothing
                        , Nothing
                        , Nothing
                        , Just (Checked "" "" "" "" Nothing)
                        , Just (Checked "" "" "" "" Nothing)
                        ]
        , Test.fuzz (Fuzz.map (Json.Encode.encode 0) (Fuzzers.json 2)) "fails as elm/json words it exactly on JSON text that is not an object" <|
            \text ->
                Json.Decode.decodeString checkedOnce text
                    |> Result.map (\_ -> {})
                    |> Result.mapError Json.Decode.errorToString
                    |> isObjectFailure
                    |> Expect.equal (not (isJsonObject text))
        ]


isObjectFailure : Result String {} -> Bool
isObjectFailure result =
    case result of
        Ok _ ->
            False

        Err problem ->
            String.contains "Expecting an OBJECT" problem


lookupTests : Test
lookupTests =
    describe "field lookup"
        [ test "fields named after Object.prototype's properties read as absent when absent" <|
            \_ -> decodes decodeInherited "{}" (Inherited "" "" 0 0)
        , test "fields named after Object.prototype's properties read when present" <|
            \_ ->
                decodes decodeInherited
                    """{"constructor":"c","to_string":"t","__proto__":1,"hasOwnProperty":2}"""
                    (Inherited "c" "t" 1 2)
        , test "fields named after Object.prototype's properties read null as absent" <|
            \_ -> decodes decodeInherited """{"constructor":null,"toString":null,"__proto__":null}""" (Inherited "" "" 0 0)
        , test "a field named after an Object.prototype property under both its names fails" <|
            \_ -> failsWith decodeInherited """{"toString":"a","to_string":"b"}""" "Expecting \"toString\" or \"to_string\", but got both"
        , test "an unknown hasOwnProperty key is ignored" <|
            \_ -> decodes decodePair """{"hasOwnProperty":1,"name":"a"}""" (Pair "a" 0)
        , test "an unknown hasOwnProperty key is ignored when no field is present" <|
            \_ -> decodes decodePair """{"hasOwnProperty":"x"}""" (Pair "" 0)
        , test "an unknown hasOwnProperty key is ignored by a oneof" <|
            \_ -> decodes decodeEvent """{"hasOwnProperty":1,"text":"t"}""" (Event "" (EventKindText "t"))
        , test "an unknown hasOwnProperty key is ignored by Empty" <|
            \_ -> decodes Proto.Json.Decode.empty """{"hasOwnProperty":1}""" ()
        , test "unknown keys named after Object.prototype's properties are ignored" <|
            \_ -> decodes decodePair """{"constructor":"c","toString":1,"__proto__":{},"valueOf":null}""" (Pair "" 0)
        , test "a field an array has reads from an object" <|
            \_ -> decodes decodeSized """{"length":3}""" (Sized 3 "")
        , test "a message fails on every JSON value that is not an object" <|
            \_ -> failsOnEach decodePair notObjects
        , test "a message whose field an array has fails on an array" <|
            \_ -> failsOnEach decodeSized notObjects
        , test "a message with fields named after Object.prototype's properties fails on a non-object" <|
            \_ -> failsOnEach decodeInherited notObjects
        , test "a oneof fails on every JSON value that is not an object" <|
            \_ -> failsOnEach decodeEvent notObjects
        , test "Empty fails on every JSON value that is not an object" <|
            \_ -> failsOnEach Proto.Json.Decode.empty notObjects
        , test "a non-object fails as elm/json words it" <|
            \_ -> failsWith decodePair "42" "Expecting an OBJECT"
        , test "an empty object gives every default" <|
            \_ -> decodes decodeSized "{}" (Sized 0 "")
        , test "a field present as null reads as absent, absent and null alike" <|
            \_ ->
                ( Json.Decode.decodeString decodePair """{"name":null}"""
                , Json.Decode.decodeString decodePair "{}"
                )
                    |> Expect.equal ( Ok (Pair "" 0), Ok (Pair "" 0) )
        , test "every field of a wide message decodes" <|
            \_ ->
                let
                    names =
                        List.map (\k -> "field" ++ String.fromInt k) (List.range 0 255)

                    wide =
                        List.foldl
                            (\name acc -> Proto.Json.Decode.field name "" Json.Decode.string (Json.Decode.map (\xs x -> x :: xs) acc))
                            (Json.Decode.succeed [])
                            names
                            |> Proto.Json.Decode.message
                in
                Json.Encode.object (List.map (\name -> ( name, Json.Encode.string name )) names)
                    |> Json.Decode.decodeValue wide
                    |> Result.map List.reverse
                    |> Expect.equal (Ok names)
        ]


type alias Shapes =
    { count : Maybe Int, tags : List String }


decodeShapes : Decoder Shapes
decodeShapes =
    Proto.Json.Decode.message
        (Json.Decode.succeed Shapes
            |> Proto.Json.Decode.field "count" Nothing (Json.Decode.map Just Proto.Json.Decode.int32)
            |> Proto.Json.Decode.field "tags" [] (Json.Decode.list Json.Decode.string)
        )


presenceTests : Test
presenceTests =
    describe "presence and repetition"
        [ test "present values" <|
            \_ -> decodes decodeShapes """{"count":0,"tags":["a","b"]}""" (Shapes (Just 0) [ "a", "b" ])
        , test "missing keys give Nothing and []" <|
            \_ -> decodes decodeShapes "{}" (Shapes Nothing [])
        , test "null gives Nothing and []" <|
            \_ -> decodes decodeShapes """{"count":null,"tags":null}""" (Shapes Nothing [])
        , test "a null element of a list fails" <|
            \_ -> fails decodeShapes """{"tags":[null]}"""
        ]


encodingTests : Test
encodingTests =
    let
        object fields =
            Proto.Json.Encode.encodeTotal (Proto.Json.Encode.object [ ( "f", fields ) ])
    in
    describe "encoding fields"
        [ test "object leaves out the fields given Nothing, in order otherwise" <|
            \_ ->
                encodesTo
                    (Proto.Json.Encode.encodeTotal
                        (Proto.Json.Encode.object
                            [ ( "a", Just (Json.Encode.int 1) )
                            , ( "b", Nothing )
                            , ( "c", Just Json.Encode.null )
                            ]
                        )
                    )
                    """{"a":1,"c":null}"""
        , test "implicit leaves out the default" <|
            \_ ->
                Expect.all
                    [ \_ -> encodesTo (object (Proto.Json.Encode.implicit "" Json.Encode.string "")) "{}"
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicit 0 Json.Encode.int 0)) "{}"
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicit "0" Proto.Json.Encode.int64 "0")) "{}"
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicit False Json.Encode.bool False)) "{}"
                    ]
                    ()
        , test "implicit writes any other value" <|
            \_ ->
                Expect.all
                    [ \_ -> encodesTo (object (Proto.Json.Encode.implicit "" Json.Encode.string " ")) """{"f":" "}"""
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicit 0 Json.Encode.int -1)) """{"f":-1}"""
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicit "0" Proto.Json.Encode.int64 "9007199254740993")) """{"f":"9007199254740993"}"""
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicit False Json.Encode.bool True)) """{"f":true}"""
                    ]
                    ()
        , test "implicitDouble leaves out only 0" <|
            \_ ->
                Expect.all
                    [ \_ -> encodesTo (object (Proto.Json.Encode.implicitDouble 0)) "{}"
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicitDouble 1.5)) """{"f":1.5}"""
                    , \_ -> Expect.notEqual Nothing (Proto.Json.Encode.implicitDouble (0 * -1))
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicitDouble (0 / 0))) """{"f":"NaN"}"""
                    , \_ -> encodesTo (object (Proto.Json.Encode.implicitDouble (-1 / 0))) """{"f":"-Infinity"}"""
                    ]
                    ()
        , test "repeated, dict and boolMap leave out the empty" <|
            \_ ->
                Expect.all
                    [ \_ -> encodesTo (object (Proto.Json.Encode.repeated Json.Encode.int [])) "{}"
                    , \_ -> encodesTo (object (Proto.Json.Encode.repeated Json.Encode.int [ 0 ])) """{"f":[0]}"""
                    , \_ -> encodesTo (object (Proto.Json.Encode.dict String.fromInt Json.Encode.int Dict.empty)) "{}"
                    , \_ -> encodesTo (object (Proto.Json.Encode.dict String.fromInt Json.Encode.int (Dict.singleton 1 0))) """{"f":{"1":0}}"""
                    , \_ -> encodesTo (object (Proto.Json.Encode.boolMap Json.Encode.int [])) "{}"
                    , \_ -> encodesTo (object (Proto.Json.Encode.boolMap Json.Encode.int [ ( True, 0 ) ])) """{"f":{"true":0}}"""
                    ]
                    ()
        ]


type alias Event =
    { id : String, kind : EventKind }


type EventKind
    = EventKindNotSet
    | EventKindText String
    | EventKindTitleChanged String
    | EventKindCleared
    | EventKindPayload Proto.Value.Value
    | EventKindNothing


decodeEvent : Decoder Event
decodeEvent =
    Proto.Json.Decode.message
        (Json.Decode.succeed Event
            |> Proto.Json.Decode.field "id" "" Json.Decode.string
            |> Proto.Json.Decode.oneof decodeEventKind
        )


decodeEventKind : Decoder EventKind
decodeEventKind =
    Proto.Json.Decode.members "kind"
        EventKindNotSet
        [ Proto.Json.Decode.member "text" (Json.Decode.map EventKindText Json.Decode.string)
        , Proto.Json.Decode.memberEither "titleChanged" "title_changed" (Json.Decode.map EventKindTitleChanged Json.Decode.string)
        , Proto.Json.Decode.memberEither "clearedAll" "cleared_all" (Json.Decode.map (\() -> EventKindCleared) Proto.Json.Decode.empty)
        , Proto.Json.Decode.nullMember "payload" (Json.Decode.map EventKindPayload (Proto.Json.Decode.nestedValue 0))
        , Proto.Json.Decode.nullMemberEither "nothingAtAll" "nothing_at_all" (Json.Decode.map (\() -> EventKindNothing) Proto.Json.Decode.nullValue)
        ]


failsWith : Decoder a -> String -> String -> Expect.Expectation
failsWith decoder json problem =
    case Json.Decode.decodeString decoder json of
        Ok value ->
            Expect.fail ("expected a failure, decoded " ++ Debug.toString value)

        Err error ->
            Json.Decode.errorToString error
                |> String.contains problem
                |> Expect.equal True
                |> Expect.onFail (Json.Decode.errorToString error ++ "\ndoes not contain\n" ++ problem)


oneofTests : Test
oneofTests =
    describe "oneof and members"
        [ test "a member" <|
            \_ -> decodes decodeEvent """{"id":"a","text":"t"}""" (Event "a" (EventKindText "t"))
        , test "a member under its proto name" <|
            \_ -> decodes decodeEvent """{"title_changed":"x"}""" (Event "" (EventKindTitleChanged "x"))
        , test "no member is unset" <|
            \_ -> decodes decodeEvent """{"id":"a"}""" (Event "a" EventKindNotSet)
        , test "a member present as null is unset" <|
            \_ -> decodes decodeEvent """{"text":null}""" (Event "" EventKindNotSet)
        , test "a null member does not count against another" <|
            \_ -> decodes decodeEvent """{"text":null,"titleChanged":"x"}""" (Event "" (EventKindTitleChanged "x"))
        , test "a malformed member fails the message" <|
            \_ -> fails decodeEvent """{"text":1}"""
        , test "a malformed member under its proto name fails the message" <|
            \_ -> fails decodeEvent """{"title_changed":false}"""
        , test "two members fail, naming the keys" <|
            \_ ->
                failsWith decodeEvent
                    """{"titleChanged":"x","text":"t"}"""
                    "Expecting at most one member of oneof \"kind\", but got \"text\" and \"titleChanged\""
        , test "three members fail, naming every key" <|
            \_ ->
                failsWith decodeEvent
                    """{"title_changed":"x","text":"t","cleared_all":{}}"""
                    "Expecting at most one member of oneof \"kind\", but got \"text\", \"title_changed\" and \"cleared_all\""
        , test "a member under both its names fails, naming them" <|
            \_ ->
                failsWith decodeEvent
                    """{"titleChanged":"x","title_changed":"x"}"""
                    "Expecting \"titleChanged\" or \"title_changed\", but got both"
        , test "a member under both its names fails even when one is null" <|
            \_ -> fails decodeEvent """{"titleChanged":"x","title_changed":null}"""
        , test "an Empty member reads {}" <|
            \_ -> decodes decodeEvent """{"cleared_all":{}}""" (Event "" EventKindCleared)
        , test "an Empty member reads null as unset" <|
            \_ -> decodes decodeEvent """{"clearedAll":null}""" (Event "" EventKindNotSet)
        , test "an Empty member fails on a value that is not an object" <|
            \_ -> fails decodeEvent """{"clearedAll":1}"""
        , test "a Value nullMember holds any JSON" <|
            \_ -> decodes decodeEvent """{"payload":[1]}""" (Event "" (EventKindPayload (Proto.Value.ValueList [ Proto.Value.ValueNumber 1 ])))
        , test "a Value nullMember reads null as set, holding null" <|
            \_ -> decodes decodeEvent """{"payload":null}""" (Event "" (EventKindPayload Proto.Value.ValueNull))
        , test "a null Value nullMember counts against another member" <|
            \_ ->
                failsWith decodeEvent
                    """{"payload":null,"text":"t"}"""
                    "Expecting at most one member of oneof \"kind\", but got \"text\" and \"payload\""
        , test "a NullValue nullMember reads null, the name and the number as set" <|
            \_ ->
                [ """{"nothingAtAll":null}""", """{"nothing_at_all":"NULL_VALUE"}""", """{"nothingAtAll":0}""" ]
                    |> List.map (Json.Decode.decodeString decodeEvent)
                    |> Expect.equal (List.repeat 3 (Ok (Event "" EventKindNothing)))
        , test "a NullValue nullMember fails on another value" <|
            \_ -> failsOnEach decodeEvent [ """{"nothingAtAll":"NOTHING"}""", """{"nothingAtAll":{}}""" ]
        , test "a null NullValue nullMember counts against another member" <|
            \_ ->
                failsWith decodeEvent
                    """{"nothingAtAll":null,"text":"t"}"""
                    "Expecting at most one member of oneof \"kind\", but got \"text\" and \"nothingAtAll\""
        , test "a oneof that is not an object fails" <|
            \_ -> fails decodeEventKind "[]"
        ]


type Status
    = StatusUnspecified
    | StatusActive


statusFromNumber : Int -> Status
statusFromNumber number =
    case number of
        1 ->
            StatusActive

        _ ->
            StatusUnspecified


decodeStatusRejecting : Decoder Status
decodeStatusRejecting =
    Proto.Json.Decode.enumRejecting "Status"
        statusFromNumber
        [ ( "STATUS_UNSPECIFIED", StatusUnspecified )
        , ( "STATUS_ACTIVE", StatusActive )
        , ( "STATUS_STARTED", StatusActive )
        ]


enumRejectingTests : Test
enumRejectingTests =
    describe "enumRejecting"
        [ test "a name" <|
            \_ -> decodes decodeStatusRejecting "\"STATUS_ACTIVE\"" StatusActive
        , test "a number" <|
            \_ -> decodes decodeStatusRejecting "1" StatusActive
        , test "zero by number" <|
            \_ -> decodes decodeStatusRejecting "0" StatusUnspecified
        , test "an alias by name is its number's constructor" <|
            \_ -> decodes decodeStatusRejecting "\"STATUS_STARTED\"" StatusActive
        , test "an unknown name fails" <|
            \_ ->
                failsWith decodeStatusRejecting
                    "\"STATUS_ARCHIVED\""
                    "Expecting a value of enum \"Status\""
        , test "an unknown number is the zero value" <|
            \_ -> decodes decodeStatusRejecting "7" StatusUnspecified
        , test "a name is matched exactly" <|
            \_ -> fails decodeStatusRejecting "\"status_active\""
        , test "a fractional number fails" <|
            \_ -> fails decodeStatusRejecting "1.5"
        , test "a boolean fails" <|
            \_ -> fails decodeStatusRejecting "true"
        , test "a field holding an enum reads absence as the zero value" <|
            \_ ->
                decodes
                    (Proto.Json.Decode.message
                        (Json.Decode.succeed identity
                            |> Proto.Json.Decode.field "status" StatusUnspecified decodeStatusRejecting
                        )
                    )
                    """{"status":null}"""
                    StatusUnspecified
        ]


decodeStatus : Decoder Status
decodeStatus =
    Proto.Json.Decode.enum "Status"
        statusFromNumber
        [ ( "STATUS_UNSPECIFIED", StatusUnspecified )
        , ( "STATUS_ACTIVE", StatusActive )
        , ( "STATUS_STARTED", StatusActive )
        ]


enumTests : Test
enumTests =
    describe "enum"
        [ test "a name" <|
            \_ -> decodes decodeStatus "\"STATUS_ACTIVE\"" StatusActive
        , test "an alias by name is its number's constructor" <|
            \_ -> decodes decodeStatus "\"STATUS_STARTED\"" StatusActive
        , test "a number" <|
            \_ -> decodes decodeStatus "1" StatusActive
        , test "zero by name" <|
            \_ -> decodes decodeStatus "\"STATUS_UNSPECIFIED\"" StatusUnspecified
        , test "an unknown name is the zero value" <|
            \_ -> decodes decodeStatus "\"STATUS_ARCHIVED\"" StatusUnspecified
        , test "a name not matched exactly is the zero value" <|
            \_ -> decodes decodeStatus "\"status_active\"" StatusUnspecified
        , test "an unknown number is the zero value" <|
            \_ -> decodes decodeStatus "7" StatusUnspecified
        , test "a fractional number fails" <|
            \_ -> fails decodeStatus "1.5"
        , test "a boolean fails" <|
            \_ -> fails decodeStatus "true"
        , test "an object fails" <|
            \_ -> fails decodeStatus "{}"
        , test "a field holding an enum reads an unknown name as the zero value" <|
            \_ ->
                decodes
                    (Proto.Json.Decode.message
                        (Json.Decode.succeed identity
                            |> Proto.Json.Decode.field "status" StatusActive decodeStatus
                        )
                    )
                    """{"status":"STATUS_ARCHIVED"}"""
                    StatusUnspecified
        ]


{-| Those of `keys` that `decoder` accepts, each the only key of an object.
-}
acceptedKeys : Decoder a -> List String -> List String
acceptedKeys decoder keys =
    List.filter
        (\key ->
            Json.Encode.object [ ( key, Json.Encode.string "x" ) ]
                |> Json.Decode.decodeValue decoder
                |> Result.toMaybe
                |> (/=) Nothing
        )
        keys


{-| Keys no integer key decoder accepts.
-}
notIntegerKeys : List String
notIntegerKeys =
    [ "abc", "1.5", "+5", " 7", "7 ", "0x10", "", "-", "1e", "e2", "1.5e0", "Infinity", "NaN" ]


int32DictTests : Test
int32DictTests =
    describe "int32Dict"
        [ test "decimal keys" <|
            \_ ->
                decodes (Proto.Json.Decode.int32Dict Json.Decode.string)
                    """{"1":"a","-2":"b","0":"c"}"""
                    (Dict.fromList [ ( 1, "a" ), ( -2, "b" ), ( 0, "c" ) ])
        , test "an empty object" <|
            \_ -> decodes (Proto.Json.Decode.int32Dict Json.Decode.string) "{}" Dict.empty
        , test "keys an int64 string may be: leading zeros, -0, exponent notation" <|
            \_ ->
                decodes (Proto.Json.Decode.int32Dict Json.Decode.string)
                    """{"07":"a","-0":"b","1e2":"c","-1.5e1":"d"}"""
                    (Dict.fromList [ ( 7, "a" ), ( 0, "b" ), ( 100, "c" ), ( -15, "d" ) ])
        , test "a key that is not an integer fails" <|
            \_ -> acceptedKeys (Proto.Json.Decode.int32Dict Json.Decode.string) notIntegerKeys |> Expect.equal []
        , test "the int32 bounds are keys" <|
            \_ ->
                decodes (Proto.Json.Decode.int32Dict Json.Decode.string)
                    """{"-2147483648":"a","2147483647":"b"}"""
                    (Dict.fromList [ ( -2147483648, "a" ), ( 2147483647, "b" ) ])
        , test "a key past the int32 bounds fails, naming it" <|
            \_ ->
                Expect.all
                    [ \_ -> failsWith (Proto.Json.Decode.int32Dict Json.Decode.string) """{"2147483648":"x"}""" "Expecting an int32 map key (-2147483648 to 2147483647)"
                    , \_ -> fails (Proto.Json.Decode.int32Dict Json.Decode.string) """{"-2147483649":"x"}"""
                    , \_ -> fails (Proto.Json.Decode.int32Dict Json.Decode.string) """{"4294967295":"x"}"""
                    ]
                    ()
        , test "two keys that name one integer fail, naming both" <|
            \_ -> failsWith (Proto.Json.Decode.int32Dict Json.Decode.string) """{"7":"a","07":"b"}""" "Expecting distinct map keys"
        , test "-0 and 0 are the same key" <|
            \_ -> fails (Proto.Json.Decode.int32Dict Json.Decode.string) """{"0":"a","-0":"b"}"""
        , test "a value of the wrong type fails" <|
            \_ -> fails (Proto.Json.Decode.int32Dict Json.Decode.string) """{"1":2}"""
        , test "round-trips through Json.Encode.dict String.fromInt" <|
            \_ ->
                let
                    dict =
                        Dict.fromList [ ( 3, "c" ), ( -1, "a" ), ( -2147483648, "m" ) ]
                in
                Json.Encode.dict String.fromInt Json.Encode.string dict
                    |> Json.Decode.decodeValue (Proto.Json.Decode.int32Dict Json.Decode.string)
                    |> Expect.equal (Ok dict)
        ]


uint32DictTests : Test
uint32DictTests =
    describe "uint32Dict"
        [ test "the uint32 bounds are keys" <|
            \_ ->
                decodes (Proto.Json.Decode.uint32Dict Json.Decode.string)
                    """{"0":"a","4294967295":"b","007":"c"}"""
                    (Dict.fromList [ ( 0, "a" ), ( 4294967295, "b" ), ( 7, "c" ) ])
        , test "a key past the uint32 bounds fails, naming it" <|
            \_ ->
                Expect.all
                    [ \_ -> failsWith (Proto.Json.Decode.uint32Dict Json.Decode.string) """{"-1":"x"}""" "Expecting a uint32 map key (0 to 4294967295)"
                    , \_ -> fails (Proto.Json.Decode.uint32Dict Json.Decode.string) """{"4294967296":"x"}"""
                    ]
                    ()
        , test "-0 is the key 0" <|
            \_ -> decodes (Proto.Json.Decode.uint32Dict Json.Decode.string) """{"-0":"x"}""" (Dict.fromList [ ( 0, "x" ) ])
        , test "a key that is not an integer fails" <|
            \_ -> acceptedKeys (Proto.Json.Decode.uint32Dict Json.Decode.string) notIntegerKeys |> Expect.equal []
        , test "two keys that name one integer fail, naming both" <|
            \_ -> failsWith (Proto.Json.Decode.uint32Dict Json.Decode.string) """{"10":"a","1e1":"b"}""" "Expecting distinct map keys"
        , test "round-trips through Json.Encode.dict String.fromInt" <|
            \_ ->
                let
                    dict =
                        Dict.fromList [ ( 0, "z" ), ( 4294967295, "m" ) ]
                in
                Json.Encode.dict String.fromInt Json.Encode.string dict
                    |> Json.Decode.decodeValue (Proto.Json.Decode.uint32Dict Json.Decode.string)
                    |> Expect.equal (Ok dict)
        ]


int64DictTests : Test
int64DictTests =
    describe "int64Dict"
        [ test "keys are held in canonical decimal form" <|
            \_ ->
                decodes (Proto.Json.Decode.int64Dict Json.Decode.string)
                    """{"007":"a","-2":"b","-0":"c","1e3":"d"}"""
                    (Dict.fromList [ ( "7", "a" ), ( "-2", "b" ), ( "0", "c" ), ( "1000", "d" ) ])
        , test "the int64 bounds are keys, every digit kept" <|
            \_ ->
                decodes (Proto.Json.Decode.int64Dict Json.Decode.string)
                    """{"-9223372036854775808":"a","9223372036854775807":"b"}"""
                    (Dict.fromList [ ( "-9223372036854775808", "a" ), ( "9223372036854775807", "b" ) ])
        , test "a key that is not an integer fails, naming it" <|
            \_ ->
                Expect.all
                    [ \_ -> acceptedKeys (Proto.Json.Decode.int64Dict Json.Decode.string) notIntegerKeys |> Expect.equal []
                    , \_ -> failsWith (Proto.Json.Decode.int64Dict Json.Decode.string) """{"abc":"x"}""" "Expecting an int64 map key (-9223372036854775808 to 9223372036854775807)"
                    ]
                    ()
        , test "a key of more than 20 digits fails" <|
            \_ -> fails (Proto.Json.Decode.int64Dict Json.Decode.string) """{"123456789012345678901":"x"}"""
        , test "a key past the int64 bounds fails, naming it" <|
            \_ ->
                Expect.all
                    [ \_ -> failsWith (Proto.Json.Decode.int64Dict Json.Decode.string) """{"9223372036854775808":"x"}""" "Expecting an int64 map key (-9223372036854775808 to 9223372036854775807)"
                    , \_ -> fails (Proto.Json.Decode.int64Dict Json.Decode.string) """{"-9223372036854775809":"x"}"""
                    , \_ -> fails (Proto.Json.Decode.int64Dict Json.Decode.string) """{"18446744073709551615":"x"}"""
                    , \_ -> fails (Proto.Json.Decode.int64Dict Json.Decode.string) """{"1e19":"x"}"""
                    ]
                    ()
        , test "two keys that name one integer fail, naming both" <|
            \_ -> failsWith (Proto.Json.Decode.int64Dict Json.Decode.string) """{"7":"a","007":"b"}""" "Expecting distinct map keys"
        , test "a canonical key encodes as held and round-trips" <|
            \_ ->
                let
                    dict =
                        Dict.fromList [ ( "-9223372036854775808", "a" ), ( "0", "z" ), ( "7", "b" ) ]
                in
                Json.Encode.dict identity Json.Encode.string dict
                    |> Json.Decode.decodeValue (Proto.Json.Decode.int64Dict Json.Decode.string)
                    |> Expect.equal (Ok dict)
        ]


uint64DictTests : Test
uint64DictTests =
    describe "uint64Dict"
        [ test "keys are held in canonical decimal form, up to the uint64 bound" <|
            \_ ->
                decodes (Proto.Json.Decode.uint64Dict Json.Decode.string)
                    """{"007":"a","18446744073709551615":"b","-0":"c"}"""
                    (Dict.fromList [ ( "7", "a" ), ( "18446744073709551615", "b" ), ( "0", "c" ) ])
        , test "a key past the uint64 bound fails, naming it" <|
            \_ ->
                Expect.all
                    [ \_ -> failsWith (Proto.Json.Decode.uint64Dict Json.Decode.string) """{"18446744073709551616":"x"}""" "Expecting a uint64 map key (0 to 18446744073709551615)"
                    , \_ -> fails (Proto.Json.Decode.uint64Dict Json.Decode.string) """{"99999999999999999999":"x"}"""
                    , \_ -> fails (Proto.Json.Decode.uint64Dict Json.Decode.string) """{"2e19":"x"}"""
                    ]
                    ()
        , test "a negative key fails, naming it" <|
            \_ -> failsWith (Proto.Json.Decode.uint64Dict Json.Decode.string) """{"-1":"x"}""" "Expecting a uint64 map key (0 to 18446744073709551615)"
        , test "a key that is not an integer fails" <|
            \_ -> acceptedKeys (Proto.Json.Decode.uint64Dict Json.Decode.string) notIntegerKeys |> Expect.equal []
        , test "two keys that name one integer fail, naming both" <|
            \_ -> failsWith (Proto.Json.Decode.uint64Dict Json.Decode.string) """{"100":"a","1e2":"b"}""" "Expecting distinct map keys"
        , test "a canonical key encodes as held and round-trips" <|
            \_ ->
                let
                    dict =
                        Dict.fromList [ ( "18446744073709551615", "a" ), ( "1", "b" ) ]
                in
                Json.Encode.dict identity Json.Encode.string dict
                    |> Json.Decode.decodeValue (Proto.Json.Decode.uint64Dict Json.Decode.string)
                    |> Expect.equal (Ok dict)
        ]


boolMapTests : Test
boolMapTests =
    describe "boolMap"
        [ test "both keys, in the object's order" <|
            \_ ->
                decodes (Proto.Json.Decode.boolMap Json.Decode.string)
                    """{"true":"on","false":"off"}"""
                    [ ( True, "on" ), ( False, "off" ) ]
        , test "the other order" <|
            \_ ->
                decodes (Proto.Json.Decode.boolMap Json.Decode.string)
                    """{"false":"off","true":"on"}"""
                    [ ( False, "off" ), ( True, "on" ) ]
        , test "an empty object" <|
            \_ -> decodes (Proto.Json.Decode.boolMap Json.Decode.string) "{}" []
        , test "a key other than true or false fails, naming it" <|
            \_ ->
                failsWith (Proto.Json.Decode.boolMap Json.Decode.string)
                    """{"True":"x"}"""
                    "Expecting a bool map key (\"true\" or \"false\")"
        , test "a numeric key fails" <|
            \_ -> fails (Proto.Json.Decode.boolMap Json.Decode.string) """{"1":"x"}"""
        , test "a key spelled otherwise fails" <|
            \_ ->
                [ "TRUE", "False", "true ", "0", "" ]
                    |> List.map (\key -> Json.Encode.object [ ( key, Json.Encode.string "x" ) ])
                    |> List.filter (\json -> Result.toMaybe (Json.Decode.decodeValue (Proto.Json.Decode.boolMap Json.Decode.string) json) /= Nothing)
                    |> List.map (Json.Encode.encode 0)
                    |> Expect.equal []
        , test "a value of the wrong type fails" <|
            \_ -> fails (Proto.Json.Decode.boolMap Json.Decode.string) """{"true":2}"""
        , test "encodes keys as true and false" <|
            \_ ->
                Proto.Json.Encode.boolMap Json.Encode.int [ ( True, 1 ), ( False, 0 ) ]
                    |> Maybe.map (Json.Encode.encode 0)
                    |> Expect.equal (Just """{"true":1,"false":0}""")
        , test "round-trips" <|
            \_ ->
                Proto.Json.Encode.boolMap Json.Encode.string [ ( False, "b" ), ( True, "a" ) ]
                    |> Maybe.map (Json.Decode.decodeValue (Proto.Json.Decode.boolMap Json.Decode.string))
                    |> Expect.equal (Just (Ok [ ( False, "b" ), ( True, "a" ) ]))
        ]


int32Tests : Test
int32Tests =
    describe "int32"
        [ test "a number" <|
            \_ -> decodes Proto.Json.Decode.int32 "42" 42
        , test "a negative number" <|
            \_ -> decodes Proto.Json.Decode.int32 "-7" -7
        , test "an integral number written with a fraction" <|
            \_ -> decodes Proto.Json.Decode.int32 "4.0" 4
        , test "a number in exponent notation" <|
            \_ -> decodes Proto.Json.Decode.int32 "1e2" 100
        , test "a string" <|
            \_ -> decodes Proto.Json.Decode.int32 "\"42\"" 42
        , test "a negative string" <|
            \_ -> decodes Proto.Json.Decode.int32 "\"-42\"" -42
        , test "a string in exponent notation" <|
            \_ -> decodes Proto.Json.Decode.int32 "\"1e2\"" 100
        , test "a fractional number fails" <|
            \_ -> fails Proto.Json.Decode.int32 "4.5"
        , test "a fractional string fails" <|
            \_ -> fails Proto.Json.Decode.int32 "\"4.5\""
        , test "an empty string fails" <|
            \_ -> fails Proto.Json.Decode.int32 "\"\""
        , test "\"Infinity\" fails" <|
            \_ -> fails Proto.Json.Decode.int32 "\"Infinity\""
        , test "a boolean fails" <|
            \_ -> fails Proto.Json.Decode.int32 "true"
        , test "the bounds decode" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int32 "2147483647" 2147483647
                    , \_ -> decodes Proto.Json.Decode.int32 "-2147483648" -2147483648
                    , \_ -> decodes Proto.Json.Decode.int32 "\"-2147483648\"" -2147483648
                    ]
                    ()
        , test "past the upper bound fails" <|
            \_ -> fails Proto.Json.Decode.int32 "2147483648"
        , test "past the lower bound fails" <|
            \_ -> fails Proto.Json.Decode.int32 "\"-2147483649\""
        , test "a huge number fails" <|
            \_ -> fails Proto.Json.Decode.int32 "1e30"
        , test "says why it fails" <|
            \_ ->
                Json.Decode.decodeString Proto.Json.Decode.int32 "2147483648"
                    |> Result.mapError Json.Decode.errorToString
                    |> Result.mapError (String.contains "Expecting an int32 (-2147483648 to 2147483647)")
                    |> Expect.equal (Err True)
        ]


{-| The strings of 32-bit values that int32 reads as int64 reads them, and
what each reads as.
-}
int32Strings : List ( String, Int )
int32Strings =
    [ ( "42", 42 )
    , ( "-42", -42 )
    , ( "007", 7 )
    , ( "-0", 0 )
    , ( "1e2", 100 )
    , ( "1.5e3", 1500 )
    , ( "15E+1", 150 )
    , ( "1500e-2", 15 )
    , ( "0.0025e4", 25 )
    , ( "4.0", 4 )
    , ( "0e999", 0 )
    , ( "2147483647", 2147483647 )
    , ( "-2147483648", -2147483648 )
    , ( "2.147483647e9", 2147483647 )
    , ( "-0002147483648", -2147483648 )
    ]


{-| Strings int32 and uint32 reject, as int64 rejects them or for their range.
-}
notInt32Strings : List String
notInt32Strings =
    [ "+5", " 12", "12 ", "0x10", "1.5e0", "15e-2", "4.2", "", "-", "1e", "e3", "1.e3", ".5e1", "1e+", "1e3e1", "--1", "Infinity", "-Infinity", "NaN", "2147483648", "-2147483649", "1e10", "1e999999999999" ]


int32StringTests : Test
int32StringTests =
    describe "int32 and uint32 strings"
        [ test "a string reads as int64 reads one" <|
            \_ ->
                int32Strings
                    |> List.filter (\( text, int ) -> Json.Decode.decodeValue Proto.Json.Decode.int32 (Json.Encode.string text) /= Ok int)
                    |> Expect.equal []
        , test "a string int64 rejects, or past the range, fails" <|
            \_ ->
                notInt32Strings
                    |> List.filter (\text -> Result.toMaybe (Json.Decode.decodeValue Proto.Json.Decode.int32 (Json.Encode.string text)) /= Nothing)
                    |> Expect.equal []
        , test "a leading + fails, naming the string" <|
            \_ -> failsWith Proto.Json.Decode.int32 "\"+5\"" "Expecting an integer"
        , test "a string past the range fails, naming the range" <|
            \_ -> failsWith Proto.Json.Decode.int32 "\"2147483648\"" "Expecting an int32 (-2147483648 to 2147483647)"
        , test "uint32 reads the same forms within its range" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.uint32 "\"4294967295\"" 4294967295
                    , \_ -> decodes Proto.Json.Decode.uint32 "\"004294967295\"" 4294967295
                    , \_ -> decodes Proto.Json.Decode.uint32 "\"4.294967295e9\"" 4294967295
                    , \_ -> decodes Proto.Json.Decode.uint32 "\"-0\"" 0
                    , \_ -> decodes Proto.Json.Decode.uint32 "\"1e2\"" 100
                    , \_ -> failsWith Proto.Json.Decode.uint32 "\"4294967296\"" "Expecting a uint32 (0 to 4294967295)"
                    , \_ -> fails Proto.Json.Decode.uint32 "\"-1\""
                    , \_ -> fails Proto.Json.Decode.uint32 "\"+5\""
                    , \_ -> fails Proto.Json.Decode.uint32 "\" 12\""
                    , \_ -> fails Proto.Json.Decode.uint32 "\"0x10\""
                    ]
                    ()
        ]


uint32Tests : Test
uint32Tests =
    describe "uint32"
        [ test "a number" <|
            \_ -> decodes Proto.Json.Decode.uint32 "42" 42
        , test "a string" <|
            \_ -> decodes Proto.Json.Decode.uint32 "\"42\"" 42
        , test "the bounds decode" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.uint32 "0" 0
                    , \_ -> decodes Proto.Json.Decode.uint32 "4294967295" 4294967295
                    , \_ -> decodes Proto.Json.Decode.uint32 "\"4294967295\"" 4294967295
                    ]
                    ()
        , test "a negative number fails" <|
            \_ -> fails Proto.Json.Decode.uint32 "-1"
        , test "past the upper bound fails" <|
            \_ -> fails Proto.Json.Decode.uint32 "4294967296"
        , test "a fractional number fails" <|
            \_ -> fails Proto.Json.Decode.uint32 "1.5"
        ]


int64Tests : Test
int64Tests =
    describe "int64"
        [ test "a string" <|
            \_ -> decodes Proto.Json.Decode.int64 "\"9007199254740993\"" "9007199254740993"
        , test "a negative string" <|
            \_ -> decodes Proto.Json.Decode.int64 "\"-42\"" "-42"
        , test "a number" <|
            \_ -> decodes Proto.Json.Decode.int64 "42" "42"
        , test "a negative number" <|
            \_ -> decodes Proto.Json.Decode.int64 "-7" "-7"
        , test "a string that is not an integer fails" <|
            \_ -> fails Proto.Json.Decode.int64 "\"4.2\""
        , test "a string in exponent notation" <|
            \_ -> decodes Proto.Json.Decode.int64 "\"1e3\"" "1000"
        , test "a string with a fraction and an exponent" <|
            \_ -> decodes Proto.Json.Decode.int64 "\"1.5e3\"" "1500"
        , test "a number in exponent notation" <|
            \_ -> decodes Proto.Json.Decode.int64 "1E2" "100"
        , test "a negative string with a zero exponent" <|
            \_ -> decodes Proto.Json.Decode.int64 "\"-2e0\"" "-2"
        , test "a signed exponent" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64 "\"15E+1\"" "150"
                    , \_ -> decodes Proto.Json.Decode.int64 "\"1500e-2\"" "15"
                    , \_ -> decodes Proto.Json.Decode.int64 "\"0.0025e4\"" "25"
                    ]
                    ()
        , test "exponent notation keeps every digit past 2^53" <|
            \_ -> decodes Proto.Json.Decode.int64 "\"9.223372036854775807e18\"" "9223372036854775807"
        , test "an integral decimal fraction" <|
            \_ -> decodes Proto.Json.Decode.int64 "\"4.0\"" "4"
        , test "leading zeros and negative zero are made canonical" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64 "\"007\"" "7"
                    , \_ -> decodes Proto.Json.Decode.int64 "\"-0\"" "0"
                    , \_ -> decodes Proto.Json.Decode.int64 "\"0e999\"" "0"
                    ]
                    ()
        , test "exponent notation that leaves a fraction fails" <|
            \_ ->
                failsWith Proto.Json.Decode.int64 "\"1.5e0\"" "Expecting an integer"
        , test "a negative exponent that leaves a fraction fails" <|
            \_ -> fails Proto.Json.Decode.int64 "\"15e-2\""
        , test "more than 20 digits fails" <|
            \_ ->
                Expect.all
                    [ \_ -> failsWith Proto.Json.Decode.int64 "\"1e21\"" "Expecting an int64 (-9223372036854775808 to 9223372036854775807)"
                    , \_ -> fails Proto.Json.Decode.int64 "\"1e999999999999\""
                    , \_ -> fails Proto.Json.Decode.int64 "1e21"
                    ]
                    ()
        , test "the bounds decode as strings, every digit kept" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64 "\"9223372036854775807\"" "9223372036854775807"
                    , \_ -> decodes Proto.Json.Decode.int64 "\"-9223372036854775808\"" "-9223372036854775808"
                    , \_ -> decodes Proto.Json.Decode.int64 "\"0009223372036854775807\"" "9223372036854775807"
                    , \_ -> decodes Proto.Json.Decode.int64 "\"-9.223372036854775808e18\"" "-9223372036854775808"
                    ]
                    ()
        , test "one past each bound fails as a string, naming the range" <|
            \_ ->
                Expect.all
                    [ \_ -> failsWith Proto.Json.Decode.int64 "\"9223372036854775808\"" "Expecting an int64 (-9223372036854775808 to 9223372036854775807)"
                    , \_ -> failsWith Proto.Json.Decode.int64 "\"-9223372036854775809\"" "Expecting an int64 (-9223372036854775808 to 9223372036854775807)"
                    , \_ -> fails Proto.Json.Decode.int64 "\"18446744073709551615\""
                    , \_ -> fails Proto.Json.Decode.int64 "\"99999999999999999999\""
                    , \_ -> fails Proto.Json.Decode.int64 "\"1e19\""
                    , \_ -> fails Proto.Json.Decode.int64 "\"-1e19\""
                    ]
                    ()
        , test "a number reads as the exact value of its double" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64 "1e18" "1000000000000000000"
                    , \_ -> decodes Proto.Json.Decode.int64 "-1e18" "-1000000000000000000"
                    , \_ -> failsWith Proto.Json.Decode.int64 "1e19" "Expecting an int64 (-9223372036854775808 to 9223372036854775807)"

                    -- JavaScript writes these as 9223372036854775000 and
                    -- -9223372036854776000.
                    , \_ -> decodes Proto.Json.Decode.int64 "9223372036854774784" "9223372036854774784"
                    , \_ -> decodes Proto.Json.Decode.int64 "-9223372036854775808" "-9223372036854775808"
                    , \_ -> decodes Proto.Json.Decode.int64 "-9223372036854774784" "-9223372036854774784"
                    ]
                    ()
        , test "a number on either side of 2^53" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64 "9007199254740991" "9007199254740991"
                    , \_ -> decodes Proto.Json.Decode.int64 "9007199254740992" "9007199254740992"
                    , \_ -> decodes Proto.Json.Decode.int64 "9007199254740994" "9007199254740994"
                    , \_ -> decodes Proto.Json.Decode.int64 "-9007199254740994" "-9007199254740994"

                    -- 2^60 + 2^8, which JavaScript writes as 1152921504606847000.
                    , \_ -> decodes Proto.Json.Decode.int64 "1152921504606847232" "1152921504606847232"
                    ]
                    ()
        , test "a number no double holds reads as the double the parser made" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64 "9007199254740993" "9007199254740992"

                    -- Both round to 2^63, one past the bound.
                    , \_ -> failsWith Proto.Json.Decode.int64 "9223372036854775807" "Expecting an int64 (-9223372036854775808 to 9223372036854775807)"
                    , \_ -> fails Proto.Json.Decode.int64 "9223372036854775808"

                    -- Rounds to -2^63, the bound itself.
                    , \_ -> decodes Proto.Json.Decode.int64 "-9223372036854775809" "-9223372036854775808"
                    ]
                    ()
        , test "zero and small numbers read as before" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64 "0" "0"
                    , \_ -> decodes Proto.Json.Decode.int64 "-0" "0"
                    , \_ -> decodes Proto.Json.Decode.int64 "1" "1"
                    , \_ -> decodes Proto.Json.Decode.int64 "-1" "-1"
                    , \_ -> decodes Proto.Json.Decode.int64 "4294967296" "4294967296"
                    , \_ -> decodes Proto.Json.Decode.int64 "1.0" "1"
                    ]
                    ()
        , test "a number with a fraction fails" <|
            \_ ->
                Expect.all
                    [ \_ -> fails Proto.Json.Decode.int64 "4503599627370495.5"
                    , \_ -> fails Proto.Json.Decode.int64 "-0.5"
                    , \_ -> fails Proto.Json.Decode.int64 "1.5e0"
                    ]
                    ()
        , test "malformed exponent notation fails" <|
            \_ ->
                Expect.all
                    [ \_ -> fails Proto.Json.Decode.int64 "\"1e\""
                    , \_ -> fails Proto.Json.Decode.int64 "\"e3\""
                    , \_ -> fails Proto.Json.Decode.int64 "\"1.e3\""
                    , \_ -> fails Proto.Json.Decode.int64 "\".5e1\""
                    , \_ -> fails Proto.Json.Decode.int64 "\"1e+\""
                    , \_ -> fails Proto.Json.Decode.int64 "\"1e3e1\""
                    , \_ -> fails Proto.Json.Decode.int64 "\"--1\""
                    ]
                    ()
        , test "an empty string fails" <|
            \_ -> fails Proto.Json.Decode.int64 "\"\""
        , test "a fractional number fails" <|
            \_ -> fails Proto.Json.Decode.int64 "4.2"
        , test "a boolean fails" <|
            \_ -> fails Proto.Json.Decode.int64 "true"
        , test "encodes as a string" <|
            \_ ->
                Proto.Json.Encode.int64 "9007199254740993"
                    |> Json.Encode.encode 0
                    |> Expect.equal "\"9007199254740993\""
        ]


int64AsIntTests : Test
int64AsIntTests =
    describe "int64AsInt"
        [ test "a number" <|
            \_ -> decodes Proto.Json.Decode.int64AsInt "42" 42
        , test "a string" <|
            \_ -> decodes Proto.Json.Decode.int64AsInt "\"-42\"" -42
        , test "the largest exact Int, as a string and a number" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64AsInt "\"9007199254740991\"" 9007199254740991
                    , \_ -> decodes Proto.Json.Decode.int64AsInt "9007199254740991" 9007199254740991
                    , \_ -> decodes Proto.Json.Decode.int64AsInt "\"-9007199254740991\"" -9007199254740991
                    , \_ -> decodes Proto.Json.Decode.int64AsInt "-9007199254740991" -9007199254740991
                    ]
                    ()
        , test "2^53 as a string fails" <|
            \_ -> fails Proto.Json.Decode.int64AsInt "\"9007199254740992\""
        , test "2^53 as a number fails" <|
            \_ -> fails Proto.Json.Decode.int64AsInt "9007199254740992"
        , test "-2^53 fails" <|
            \_ -> fails Proto.Json.Decode.int64AsInt "\"-9007199254740992\""
        , test "a fractional number fails" <|
            \_ -> fails Proto.Json.Decode.int64AsInt "4.5"
        , test "a string in exponent notation" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.int64AsInt "\"1e3\"" 1000
                    , \_ -> decodes Proto.Json.Decode.int64AsInt "\"-4.2e1\"" -42
                    , \_ -> decodes Proto.Json.Decode.int64AsInt "1.5E3" 1500
                    , \_ -> decodes Proto.Json.Decode.int64AsInt "\"9.007199254740991e15\"" 9007199254740991
                    ]
                    ()
        , test "exponent notation out of range fails" <|
            \_ -> fails Proto.Json.Decode.int64AsInt "\"9.007199254740992e15\""
        , test "exponent notation that leaves a fraction fails" <|
            \_ -> fails Proto.Json.Decode.int64AsInt "\"1.5e0\""
        , test "an empty string fails" <|
            \_ -> fails Proto.Json.Decode.int64AsInt "\"\""
        , test "a boolean fails" <|
            \_ -> fails Proto.Json.Decode.int64AsInt "true"
        , test "says why it fails" <|
            \_ ->
                Json.Decode.decodeString Proto.Json.Decode.int64AsInt "\"9007199254740992\""
                    |> Result.mapError Json.Decode.errorToString
                    |> Result.mapError (String.contains "Expecting an integer from -9007199254740991 to 9007199254740991, the 64-bit integers an Elm Int holds exactly")
                    |> Expect.equal (Err True)
        , test "encodes as a decimal string" <|
            \_ ->
                Proto.Json.Encode.int64AsInt -9007199254740991
                    |> Json.Encode.encode 0
                    |> Expect.equal "\"-9007199254740991\""
        ]


floatTests : Test
floatTests =
    describe "double"
        [ test "a number" <|
            \_ -> decodes Proto.Json.Decode.double "1.5" 1.5
        , test "an integral number" <|
            \_ -> decodes Proto.Json.Decode.double "2" 2
        , test "a numeric string" <|
            \_ -> decodes Proto.Json.Decode.double "\"1.5\"" 1.5
        , test "\"NaN\"" <|
            \_ ->
                Json.Decode.decodeString Proto.Json.Decode.double "\"NaN\""
                    |> Result.map isNaN
                    |> Expect.equal (Ok True)
        , test "\"Infinity\"" <|
            \_ -> decodes Proto.Json.Decode.double "\"Infinity\"" (1 / 0)
        , test "\"-Infinity\"" <|
            \_ -> decodes Proto.Json.Decode.double "\"-Infinity\"" -(1 / 0)
        , test "another string fails" <|
            \_ -> fails Proto.Json.Decode.double "\"infinity\""
        , test "a boolean fails" <|
            \_ -> fails Proto.Json.Decode.double "false"
        , test "a number past a double's range fails" <|
            \_ -> failsOnEach Proto.Json.Decode.double [ "1.89769e+308", "-1.89769e+308", "1e999", "\"1e999\"" ]
        , test "the largest double decodes" <|
            \_ -> decodes Proto.Json.Decode.double "1.7976931348623157e308" 1.7976931348623157e308
        , test "encodes a finite value as a number" <|
            \_ -> encodesTo (Proto.Json.Encode.double 1.5) "1.5"
        , test "encodes NaN as a string" <|
            \_ -> encodesTo (Proto.Json.Encode.double (0 / 0)) "\"NaN\""
        , test "encodes infinity as a string" <|
            \_ -> encodesTo (Proto.Json.Encode.double (1 / 0)) "\"Infinity\""
        , test "encodes negative infinity as a string" <|
            \_ -> encodesTo (Proto.Json.Encode.double -(1 / 0)) "\"-Infinity\""
        ]


stringTests : Test
stringTests =
    describe "string"
        [ test "text, a surrogate pair included" <|
            \_ ->
                [ "\"\"", "\"note\"", "\"\\ud83d\\ude00\"", "\"a😀b\"", "\"\\ud800\\udc00\"", "\"\\udbff\\udfff\"" ]
                    |> List.map (Json.Decode.decodeString Proto.Json.Decode.string)
                    |> Expect.equal [ Ok "", Ok "note", Ok "😀", Ok "a😀b", Ok "𐀀", Ok "\u{10FFFF}" ]
        , test "a surrogate without its pair fails, wherever it is" <|
            \_ ->
                failsOnEach Proto.Json.Decode.string
                    [ "\"\\udc00\""
                    , "\"\\ud800\""
                    , "\"\\ude01\\ud83d\""
                    , "\"a\\udc00\""
                    , "\"\\udc00a\""
                    , "\"a\\ud800b\""
                    , "\"\\udc00\\udc00\""
                    , "\"😀\\udc00\""
                    , "\"\\ud800😀\""
                    ]
        , test "long text is held to the same rule, a backslash before \"ud\" included" <|
            \_ ->
                let
                    long inner =
                        "\"" ++ String.repeat 40 "x" ++ inner ++ String.repeat 40 "y" ++ "\""
                in
                Expect.all
                    [ \_ -> failsOnEach Proto.Json.Decode.string (List.map long [ "\\udc00", "\\ud800", "\\ude01\\ud83d", "😀\\udc00" ])
                    , \_ ->
                        [ "\\ud83d\\ude00", "\\\\ud800", "\\\\\\ud83d\\ude00" ]
                            |> List.map (long >> Json.Decode.decodeString Proto.Json.Decode.string >> Result.map (String.slice 40 -40))
                            |> Expect.equal [ Ok "😀", Ok "\\ud800", Ok "\\😀" ]
                    ]
                    ()
        , Test.fuzz Fuzz.string "every string of Unicode text decodes as it is" <|
            \text ->
                Json.Decode.decodeString Proto.Json.Decode.string (Json.Encode.encode 0 (Json.Encode.string text))
                    |> Expect.equal (Ok text)
        , test "a map key with a surrogate without its pair fails" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Json.Decode.decodeString (Proto.Json.Decode.stringDict Json.Decode.int) "{\"a\":1,\"😀\":2}"
                            |> Expect.equal (Ok (Dict.fromList [ ( "a", 1 ), ( "😀", 2 ) ]))
                    , \_ -> failsOnEach (Proto.Json.Decode.stringDict Json.Decode.int) [ "{\"\\udc00\":1}", "{\"a\":1,\"b\\ud800\":2}" ]
                    ]
                    ()
        ]


nullValueTests : Test
nullValueTests =
    describe "nullValue"
        [ test "reads null, the name and the number" <|
            \_ ->
                [ "null", "\"NULL_VALUE\"", "0" ]
                    |> List.map (Json.Decode.decodeString Proto.Json.Decode.nullValue)
                    |> Expect.equal [ Ok (), Ok (), Ok () ]
        , test "fails on another name, a string or an object" <|
            \_ -> failsOnEach Proto.Json.Decode.nullValue [ "\"NULL\"", "\"\"", "{}", "false" ]
        , test "encodes as null" <|
            \_ -> encodesTo (Proto.Json.Encode.nullValue ()) "null"
        , test "a list and a map of it hold nulls" <|
            \_ ->
                ( Json.Decode.decodeString (Json.Decode.list Proto.Json.Decode.nullValue) "[null,\"NULL_VALUE\"]"
                , Json.Decode.decodeString (Json.Decode.dict Proto.Json.Decode.nullValue) "{\"a\":null}"
                )
                    |> Expect.equal ( Ok [ (), () ], Ok (Dict.fromList [ ( "a", () ) ]) )
        ]


float32Tests : Test
float32Tests =
    describe "float"
        [ test "a number" <|
            \_ -> decodes Proto.Json.Decode.float "1.5" 1.5
        , test "the names of the values a number cannot write" <|
            \_ ->
                [ "\"NaN\"", "\"Infinity\"", "\"-Infinity\"" ]
                    |> List.map (Json.Decode.decodeString Proto.Json.Decode.float >> Result.map (\n -> isNaN n || isInfinite n))
                    |> Expect.equal [ Ok True, Ok True, Ok True ]
        , test "the largest float, as a number and as a string" <|
            \_ ->
                [ "3.4028234663852886e38", "-3.4028234663852886e38", "\"3.4028234663852886e38\"" ]
                    |> List.map (Json.Decode.decodeString Proto.Json.Decode.float)
                    |> Expect.equal [ Ok 3.4028234663852886e38, Ok -3.4028234663852886e38, Ok 3.4028234663852886e38 ]
        , test "a number past a float's range fails" <|
            \_ -> failsOnEach Proto.Json.Decode.float [ "3.502823e+38", "-3.502823e+38", "\"3.502823e+38\"", "1e999" ]
        , test "a finite value within range is kept, not rounded to a float" <|
            \_ -> decodes Proto.Json.Decode.float "0.1" 0.1
        , Test.fuzz float32Value "every finite float decodes, as written" <|
            \value ->
                Json.Decode.decodeString Proto.Json.Decode.float (Json.Encode.encode 0 (Json.Encode.float value))
                    |> Expect.equal (Ok value)
        ]


{-| A finite `float`, built from its sign, exponent and fraction bits, so every
one is exactly a float32: subnormals, the smallest and the largest included.
-}
float32Value : Fuzz.Fuzzer Float
float32Value =
    Fuzz.map3
        (\negative exponent fraction ->
            let
                magnitude =
                    if exponent == 0 then
                        toFloat fraction * 2 ^ -149

                    else
                        (1 + toFloat fraction / 2 ^ 23) * 2 ^ toFloat (exponent - 127)
            in
            if negative then
                -magnitude

            else
                magnitude
        )
        Fuzz.bool
        (Fuzz.oneOf [ Fuzz.intRange 0 254, Fuzz.constant 254, Fuzz.constant 0 ])
        (Fuzz.oneOf [ Fuzz.intRange 0 (2 ^ 23 - 1), Fuzz.constant (2 ^ 23 - 1), Fuzz.constant 1 ])


bytesTests : Test
bytesTests =
    let
        accepts text =
            test ("accepts \"" ++ text ++ "\"") <|
                \_ -> decodes Proto.Json.Decode.bytes ("\"" ++ text ++ "\"") text

        rejects text =
            test ("rejects \"" ++ text ++ "\"") <|
                \_ -> fails Proto.Json.Decode.bytes ("\"" ++ text ++ "\"")
    in
    describe "bytes"
        [ accepts ""
        , accepts "aGk="
        , accepts "aGk"
        , accepts "aA=="
        , accepts "aA"
        , accepts "aGVsbG8h"
        , accepts "+/+/"
        , accepts "-_-_"
        , accepts "-_8="
        , accepts "+/8"
        , rejects "a"
        , rejects "aGVsbG8hA"
        , rejects "a==="
        , rejects "aGk=="
        , rejects "aA="
        , rejects "aGVs="
        , rejects "aGVsbG8h===="
        , rejects "=="
        , rejects "aG=k"
        , rejects "aG k"
        , rejects "aGk!"
        , rejects "+/-_"
        , rejects "aGkß"
        , rejects "\\udc00aGk="
        , rejects "aGk\\ud800="
        , Test.fuzz Fuzzers.base64Like "accepts exactly the text a character-by-character check accepts" <|
            \text ->
                Json.Decode.decodeValue Proto.Json.Decode.bytes (Json.Encode.string text)
                    |> Result.map (\_ -> True)
                    |> Result.withDefault False
                    |> Expect.equal (Fuzzers.canonicalBase64 text /= Nothing)
        , test "keeps the string as received" <|
            \_ -> decodes Proto.Json.Decode.bytes "\"-_8\"" "-_8"
        , test "a number fails" <|
            \_ -> fails Proto.Json.Decode.bytes "1"
        , test "says why it fails" <|
            \_ ->
                Json.Decode.decodeString Proto.Json.Decode.bytes "\"a\""
                    |> Result.mapError (Json.Decode.errorToString >> String.contains "Expecting base64 (standard or URL-safe, padding optional)")
                    |> Expect.equal (Err True)
        , test "encodes as a string" <|
            \_ -> encodesTo (Proto.Json.Encode.bytes "aGk=") "\"aGk=\""
        ]


encodesTo : Json.Encode.Value -> String -> Expect.Expectation
encodesTo value json =
    Json.Encode.encode 0 value
        |> Expect.equal json


wellKnownTests : Test
wellKnownTests =
    describe "well-known types"
        [ test "struct reads an object" <|
            \_ ->
                Json.Decode.decodeString Proto.Json.Decode.struct """{"a":1,"b":null}"""
                    |> Result.map (Dict.map (\_ -> Proto.Value.toJson >> Maybe.map (Json.Encode.encode 0) >> Maybe.withDefault "not valid") >> Dict.toList)
                    |> Expect.equal (Ok [ ( "a", "1" ), ( "b", "null" ) ])
        , test "struct fails on an array" <|
            \_ -> fails Proto.Json.Decode.struct "[1]"
        , test "struct fails on null" <|
            \_ -> fails Proto.Json.Decode.struct "null"
        , test "encodeStruct writes an object" <|
            \_ ->
                encodesTo
                    (encodeStruct (Dict.fromList [ ( "a", Proto.Value.ValueNumber 1 ) ]))
                    """{"a":1}"""
        , test "listValue reads an array" <|
            \_ ->
                Json.Decode.decodeString Proto.Json.Decode.listValue """[1,"x",null]"""
                    |> Result.map (List.map (Proto.Value.toJson >> Maybe.map (Json.Encode.encode 0) >> Maybe.withDefault "not valid"))
                    |> Expect.equal (Ok [ "1", "\"x\"", "null" ])
        , test "listValue fails on an object" <|
            \_ -> fails Proto.Json.Decode.listValue """{"a":1}"""
        , test "encodeListValue writes an array" <|
            \_ ->
                encodesTo
                    (encodeListValue [ Proto.Value.ValueNumber 1, Proto.Value.ValueNull ])
                    "[1,null]"
        , test "a timestamp" <|
            \_ -> decodes Proto.Json.Decode.timestamp "\"1970-01-01T00:00:01.5Z\"" (Proto.Timestamp.fromPosix (Time.millisToPosix 1500))
        , test "a timestamp keeps every nanosecond" <|
            \_ ->
                Json.Decode.decodeString Proto.Json.Decode.timestamp "\"1970-01-01T00:00:01.000000001Z\""
                    |> Result.map Proto.Timestamp.toSecondsAndNanos
                    |> Expect.equal (Ok { seconds = 1, nanos = 1 })
        , test "a malformed timestamp fails" <|
            \_ -> fails Proto.Json.Decode.timestamp "\"yesterday\""
        , test "a timestamp as a number fails" <|
            \_ -> fails Proto.Json.Decode.timestamp "1500"
        , test "encodes a timestamp" <|
            \_ -> encodesTo (encodeTimestamp (Proto.Timestamp.fromPosix (Time.millisToPosix 1500))) "\"1970-01-01T00:00:01.500Z\""
        , test "a duration" <|
            \_ -> decodes Proto.Json.Decode.duration "\"-1.5s\"" (Proto.Duration.fromSeconds -1.5)
        , test "a malformed duration fails" <|
            \_ -> fails Proto.Json.Decode.duration "\"1.5\""
        , test "encodes a duration" <|
            \_ -> encodesTo (encodeDuration (Proto.Duration.fromSeconds 1.5)) "\"1.500s\""
        , test "a field mask comes back with proto field names" <|
            \_ ->
                decodes Proto.Json.Decode.fieldMask
                    "\"displayName,author.emailAddress,id\""
                    [ "display_name", "author.email_address", "id" ]
        , test "the empty field mask" <|
            \_ -> decodes Proto.Json.Decode.fieldMask "\"\"" []
        , test "a field mask path with an underscore fails" <|
            \_ -> failsOnEach Proto.Json.Decode.fieldMask [ "\"foo,bar_bar\"", "\"display_name\"", "\"author.email_address\"", "\"_\"" ]
        , test "a field mask with an empty path fails" <|
            \_ -> failsOnEach Proto.Json.Decode.fieldMask [ "\"a,,b\"", "\"a,\"", "\",\"", "\",a\"" ]
        , test "a field mask's wildcard, and what an API may accept beside field names, read as they are" <|
            \_ ->
                [ "\"*\"", "\"authors.*.givenName,reviews.42\"", "\"labels.`a-b`\"" ]
                    |> List.map (Json.Decode.decodeString Proto.Json.Decode.fieldMask >> Result.toMaybe)
                    |> Expect.equal [ Just [ "*" ], Just [ "authors.*.given_name", "reviews.42" ], Just [ "labels.`a-b`" ] ]
        , test "encodes a field mask in lowerCamelCase" <|
            \_ ->
                encodesTo (encodeFieldMask [ "display_name", "author.email_address" ])
                    "\"displayName,author.emailAddress\""
        , test "encodes the empty field mask" <|
            \_ -> encodesTo (encodeFieldMask []) "\"\""
        , test "Empty is any object" <|
            \_ -> decodes Proto.Json.Decode.empty """{"ignored":1}""" ()
        , test "Empty is not an array" <|
            \_ -> fails Proto.Json.Decode.empty "[]"
        , test "encodes Empty as {}" <|
            \_ -> encodesTo (Proto.Json.Encode.empty ()) "{}"
        ]


uint64Tests : Test
uint64Tests =
    describe "uint64"
        [ test "the forms int64 takes, up to the uint64 bound" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.uint64 "\"18446744073709551615\"" "18446744073709551615"
                    , \_ -> decodes Proto.Json.Decode.uint64 "42" "42"
                    , \_ -> decodes Proto.Json.Decode.uint64 "\"1e3\"" "1000"
                    , \_ -> decodes Proto.Json.Decode.uint64 "\"-0\"" "0"
                    ]
                    ()
        , test "a negative value fails" <|
            \_ -> failsWith Proto.Json.Decode.uint64 "\"-1\"" "Expecting a uint64 (0 to 18446744073709551615)"
        , test "one past the bound fails, naming the range" <|
            \_ ->
                Expect.all
                    [ \_ -> failsWith Proto.Json.Decode.uint64 "\"18446744073709551616\"" "Expecting a uint64 (0 to 18446744073709551615)"
                    , \_ -> fails Proto.Json.Decode.uint64 "\"99999999999999999999\""
                    , \_ -> fails Proto.Json.Decode.uint64 "\"1e20\""
                    ]
                    ()
        , test "a number reads as the exact value of its double" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.uint64 "1e19" "10000000000000000000"
                    , \_ -> fails Proto.Json.Decode.uint64 "2e19"

                    -- The largest double below 2^64, which JavaScript writes
                    -- as 18446744073709550000.
                    , \_ -> decodes Proto.Json.Decode.uint64 "18446744073709549568" "18446744073709549568"
                    , \_ -> decodes Proto.Json.Decode.uint64 "9223372036854775808" "9223372036854775808"
                    , \_ -> decodes Proto.Json.Decode.uint64 "9007199254740994" "9007199254740994"

                    -- Rounds to 2^64, one past the bound.
                    , \_ -> failsWith Proto.Json.Decode.uint64 "18446744073709551615" "Expecting a uint64 (0 to 18446744073709551615)"
                    , \_ -> fails Proto.Json.Decode.uint64 "18446744073709551616"
                    ]
                    ()
        , test "quoted values keep every digit, as before" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.uint64 "\"18446744073709549568\"" "18446744073709549568"
                    , \_ -> decodes Proto.Json.Decode.uint64 "\"9007199254740993\"" "9007199254740993"
                    , \_ -> decodes Proto.Json.Decode.uint64 "\"0\"" "0"
                    ]
                    ()
        , test "a negative number fails" <|
            \_ -> fails Proto.Json.Decode.uint64 "-42"
        ]


uint64AsIntTests : Test
uint64AsIntTests =
    describe "uint64AsInt"
        [ test "the forms int64AsInt takes, zero or more" <|
            \_ ->
                Expect.all
                    [ \_ -> decodes Proto.Json.Decode.uint64AsInt "\"9007199254740991\"" 9007199254740991
                    , \_ -> decodes Proto.Json.Decode.uint64AsInt "0" 0
                    , \_ -> decodes Proto.Json.Decode.uint64AsInt "\"4.2e1\"" 42
                    ]
                    ()
        , test "a negative value fails" <|
            \_ -> fails Proto.Json.Decode.uint64AsInt "\"-1\""
        , test "a negative number fails" <|
            \_ -> fails Proto.Json.Decode.uint64AsInt "-42"
        , test "2^53 fails" <|
            \_ -> fails Proto.Json.Decode.uint64AsInt "\"9007199254740992\""
        ]


protoKeyTests : Test
protoKeyTests =
    let
        written : Maybe Json.Encode.Value -> Maybe String
        written =
            Maybe.map (Json.Encode.encode 0)

        pairs : Dict.Dict String String
        pairs =
            Dict.fromList [ ( "__proto__", "x" ), ( "a", "b" ) ]
    in
    describe "a __proto__ key"
        [ test "is written by dict" <|
            \_ ->
                Proto.Json.Encode.dict identity Json.Encode.string pairs
                    |> written
                    |> Expect.equal (Just "{\"__proto__\":\"x\",\"a\":\"b\"}")
        , test "is written by encodeStruct" <|
            \_ ->
                Dict.map (\_ -> Proto.Value.ValueString) pairs
                    |> encodeStruct
                    |> Json.Encode.encode 0
                    |> Expect.equal "{\"__proto__\":\"x\",\"a\":\"b\"}"
        , test "is written by object" <|
            \_ ->
                Proto.Json.Encode.objectWithProto [ ( "__proto__", Just (Json.Encode.string "x") ), ( "a", Nothing ) ]
                    |> Proto.Json.Encode.encodeTotal
                    |> Json.Encode.encode 0
                    |> Expect.equal "{\"__proto__\":\"x\"}"
        , test "round-trips through dict" <|
            \_ ->
                Proto.Json.Encode.dict identity Json.Encode.string pairs
                    |> Maybe.andThen (Json.Decode.decodeValue (Json.Decode.dict Json.Decode.string) >> Result.toMaybe)
                    |> Expect.equal (Just pairs)
        ]


{-| The JSON a checked write gives a valid value, `null` for one it refuses.
-}
writes : Proto.Json.Encode.Encoder Proto.Error.Error -> Json.Encode.Value
writes encoder =
    Proto.Json.Encode.encode encoder |> Result.withDefault Json.Encode.null


encodeStruct : Proto.Value.Struct -> Json.Encode.Value
encodeStruct =
    writes << Proto.Json.Encode.struct


encodeListValue : Proto.Value.ListValue -> Json.Encode.Value
encodeListValue =
    writes << Proto.Json.Encode.listValue


encodeTimestamp : Proto.Timestamp.Timestamp -> Json.Encode.Value
encodeTimestamp =
    writes << Proto.Json.Encode.timestamp


encodeDuration : Proto.Duration.Duration -> Json.Encode.Value
encodeDuration =
    writes << Proto.Json.Encode.duration


encodeFieldMask : List String -> Json.Encode.Value
encodeFieldMask =
    writes << Proto.Json.Encode.fieldMask
