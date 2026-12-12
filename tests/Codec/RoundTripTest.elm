module Codec.RoundTripTest exposing (suite)

{-| The generated codecs of `conformance/codec/codec.proto`, under each option
set, run on the JSON prost-reflect wrote for every sample
(`crates/elm-connect-gen/tests/codec.rs`): each form decodes and re-encodes as
expected. The few differences the design allows between what the encoders
write and what prost-reflect writes are applied to the expectation there,
each listed with its section (`allowed_differences`). Then what the option
sets change, by hand.
-}

import Codec.RoundTrip exposing (Codec, codec, roundTrip)
import Dict
import Expect
import Generated.Codec.BytesBytes.Codec.V1 as BytesBytes
import Generated.Codec.Codecs
import Generated.Codec.Data
import Generated.Codec.DataInt64Int
import Generated.Codec.Default.Codec.V1 as Default
import Generated.Codec.Int64Int.Codec.V1 as Int64Int
import Generated.Codec.Mixed.Codec.V1 as Mixed
import Generated.Codec.MixedBytes.Codec.V1 as MixedBytes
import Generated.Codec.Reject.Codec.V1 as Reject
import Json.Decode
import Json.Encode
import Proto.Json.Encode
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the generated codecs against prost-reflect"
        [ Codec.RoundTrip.suite "default options" Generated.Codec.Codecs.default Generated.Codec.Data.samples
        , Codec.RoundTrip.suite "int64=int" Generated.Codec.Codecs.int64Int Generated.Codec.DataInt64Int.samples
        , Codec.RoundTrip.suite "int64=int with targets" Generated.Codec.Codecs.mixed Generated.Codec.DataInt64Int.samples
        , Codec.RoundTrip.suite "bytes=bytes" Generated.Codec.Codecs.bytesBytes Generated.Codec.Data.samples
        , Codec.RoundTrip.suite "bytes=bytes with targets" Generated.Codec.Codecs.mixedBytes Generated.Codec.Data.samples
        , Codec.RoundTrip.suite "unknown_fields=keep" Generated.Codec.Codecs.keep Generated.Codec.Data.samples
        , Codec.RoundTrip.suite "unknown_fields=keep with targets" Generated.Codec.Codecs.mixedKeep Generated.Codec.Data.samples
        , Codec.RoundTrip.rejectingSuite "unknown_json_fields=reject" Generated.Codec.Codecs.reject Generated.Codec.Data.samples
        , Codec.RoundTrip.suite "unknown_enums=keep" Generated.Codec.Codecs.enumKeep Generated.Codec.Data.samples
        , Codec.RoundTrip.rejectingSuite "unknown_enums=keep, unknown_json_fields=reject" Generated.Codec.Codecs.enumKeepReject Generated.Codec.Data.samples
        , options
        ]


scalars : { default : Codec, int64Int : Codec, mixed : Codec, reject : Codec, bytesBytes : Codec }
scalars =
    { default = codec Default.decodeScalars (Proto.Json.Encode.encodeTotal << Default.encodeScalars)
    , int64Int = codec Int64Int.decodeScalars (Proto.Json.Encode.encodeTotal << Int64Int.encodeScalars)
    , mixed = codec Mixed.decodeScalars (Proto.Json.Encode.encodeTotal << Mixed.encodeScalars)
    , reject = codec Reject.decodeScalars (Proto.Json.Encode.encodeTotal << Reject.encodeScalars)
    , bytesBytes = codec BytesBytes.decodeScalars (Proto.Json.Encode.encodeTotal << BytesBytes.encodeScalars)
    }


fails : Codec -> String -> Expect.Expectation
fails run input =
    case run input of
        Err _ ->
            Expect.pass

        Ok value ->
            Expect.fail ("decodes, and re-encodes as " ++ Json.Encode.encode 0 value)


options : Test
options =
    describe "what the options change"
        [ describe "unknown_json_fields"
            [ test "an unknown key is skipped by default, and fails under reject" <|
                \_ ->
                    Expect.all
                        [ \_ -> roundTrip scalars.default """{"int32":1,"later":2}""" """{"int32":1}"""
                        , \_ -> fails scalars.reject """{"int32":1,"later":2}"""
                        ]
                        ()
            , test "an unknown name fails under reject" <|
                \_ -> fails scalars.reject """{"kind":"KIND_LATER"}"""
            , test "the default reads an unknown name in a field without presence as the zero value" <|
                \_ -> roundTrip scalars.default """{"kind":"KIND_LATER"}""" "{}"
            , test "the default skips an unknown name in a list" <|
                \_ ->
                    roundTrip (codec Default.decodeRepeated (Proto.Json.Encode.encodeTotal << Default.encodeRepeated))
                        """{"kinds":["KIND_TEXT","KIND_LATER"]}"""
                        """{"kinds":["KIND_TEXT"]}"""
            , test "an unknown number reads as the zero value in a field without presence under either" <|
                \_ ->
                    Expect.all
                        [ \_ -> roundTrip scalars.default """{"kind":7}""" "{}"
                        , \_ -> roundTrip scalars.reject """{"kind":7}""" "{}"
                        ]
                        ()
            , test "an unknown number in a list is skipped under either" <|
                \_ ->
                    Expect.all
                        [ \_ -> roundTrip (codec Default.decodeRepeated (Proto.Json.Encode.encodeTotal << Default.encodeRepeated)) """{"kinds":[7,"KIND_TEXT"]}""" """{"kinds":["KIND_TEXT"]}"""
                        , \_ -> roundTrip (codec Reject.decodeRepeated (Proto.Json.Encode.encodeTotal << Reject.encodeRepeated)) """{"kinds":[7,"KIND_TEXT"]}""" """{"kinds":["KIND_TEXT"]}"""
                        ]
                        ()
            ]
        , describe "int64=int"
            [ test "reads a number, a string and exponent notation" <|
                \_ ->
                    Expect.all
                        [ \_ -> roundTrip scalars.int64Int """{"int64":42}""" """{"int64":"42"}"""
                        , \_ -> roundTrip scalars.int64Int """{"int64":"42"}""" """{"int64":"42"}"""
                        , \_ -> roundTrip scalars.int64Int """{"sint64":"-1e3"}""" """{"sint64":"-1000"}"""
                        , \_ -> roundTrip scalars.int64Int """{"uint64":9007199254740991}""" """{"uint64":"9007199254740991"}"""
                        ]
                        ()
            , test "refuses a value an Int does not hold exactly, which the default keeps" <|
                \_ ->
                    Expect.all
                        [ \_ -> fails scalars.int64Int """{"int64":"9007199254740992"}"""
                        , \_ -> roundTrip scalars.default """{"int64":"9007199254740992"}""" """{"int64":"9007199254740992"}"""
                        ]
                        ()
            ]
        , describe "int64 targets"
            [ test "hold one field of a record as a String and another as an Int" <|
                \_ ->
                    Json.Decode.decodeString Mixed.decodeScalars """{"int64":"9007199254740993","uint64":"42"}"""
                        |> Result.map (\value -> ( value.int64, value.uint64 ))
                        |> Expect.equal (Ok ( "9007199254740993", 42 ))
            , test "keep a value an Int does not hold where the target says String, and refuse it where the value for everything says Int" <|
                \_ ->
                    Expect.all
                        [ \_ -> roundTrip scalars.mixed """{"int64":"9007199254740993"}""" """{"int64":"9007199254740993"}"""
                        , \_ -> fails scalars.mixed """{"sint64":"9007199254740993"}"""
                        ]
                        ()
            ]
        , describe "bytes=bytes"
            [ test "writes the standard alphabet with padding, where the default keeps the text received" <|
                \_ ->
                    Expect.all
                        [ \_ -> roundTrip scalars.bytesBytes """{"bytes":"-_8"}""" """{"bytes":"+/8="}"""
                        , \_ -> roundTrip scalars.default """{"bytes":"-_8"}""" """{"bytes":"-_8"}"""
                        ]
                        ()
            , test "refuses what is not base64 under either" <|
                \_ ->
                    Expect.all
                        [ \_ -> fails scalars.bytesBytes """{"bytes":"a"}"""
                        , \_ -> fails scalars.default """{"bytes":"a"}"""
                        ]
                        ()
            ]
        , describe "bytes targets"
            [ test "hold one field of a record as a String and another as Bytes" <|
                \_ ->
                    Json.Decode.decodeString MixedBytes.decodeWrappers """{"bytes":"-_8","bytesMap":{"a":"-_8"}}"""
                        |> Result.map (\value -> ( value.bytes, Dict.keys value.bytesMap ))
                        |> Expect.equal (Ok ( Just "-_8", [ "a" ] ))
            , test "keep the text received where the target says String, and write the standard alphabet where the value for everything says Bytes" <|
                \_ ->
                    roundTrip wrappersMixedBytes
                        """{"bytes":"-_8","bytesMap":{"a":"-_8"}}"""
                        """{"bytes":"-_8","bytesMap":{"a":"+/8="}}"""
            ]
        ]


wrappersMixedBytes : Codec
wrappersMixedBytes =
    codec MixedBytes.decodeWrappers (Proto.Json.Encode.encodeTotal << MixedBytes.encodeWrappers)
