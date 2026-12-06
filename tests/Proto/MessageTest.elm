module Proto.MessageTest exposing (suite)

import Bytes.Encode
import Expect
import Generated.Codec.Both.Codec.V1 as V1
import Json.Encode
import Proto.Any
import Proto.Binary
import Proto.Bytes
import Proto.Duration
import Proto.Enum as Enum
import Proto.EnumValue as EnumValue
import Proto.Error exposing (Error(..), Reason(..))
import Proto.Field as Field exposing (Behavior(..), Cardinality(..), Kind(..), Scalar(..))
import Proto.Json.Encode
import Proto.Message as Message
import Proto.Registry
import Proto.Value
import Proto.WellKnown
import Test exposing (Test, describe, test)


level : Enum.Descriptor
level =
    Enum.descriptor "t.v1.Level" [ EnumValue.descriptor "LEVEL_UNSPECIFIED" 0 ]


{-| A message as generated code builds one: a oneof whose members are apart,
another after it, and a field with every modifier.
-}
event : Message.Descriptor
event =
    Message.descriptor "t.v1.Event"
        [ Field.descriptor "name" "name" 1 CardinalitySingular (KindScalar ScalarString) |> Field.withBehavior [ BehaviorIdentifier ]
        , Field.descriptor "text" "text" 2 CardinalitySingular (KindScalar ScalarString) |> Field.inOneof "body"
        , Field.descriptor "level" "level" 3 CardinalityOptional (KindEnum level) |> Field.inOneof "source"
        , Field.descriptor "link" "link" 4 CardinalitySingular (KindScalar ScalarString) |> Field.inOneof "body"
        , Field.descriptor "create_time" "createTime" 5 CardinalitySingular (KindMessage "google.protobuf.Timestamp")
            |> Field.withBehavior [ BehaviorOutputOnly ]
            |> Field.withBehavior [ BehaviorImmutable ]
            |> Field.withDeprecated
        ]


suite : Test
suite =
    describe "Proto.Message"
        [ test "a message's oneofs are the ones its fields name, in order of first appearance" <|
            \_ ->
                ( Message.fullName event, Message.oneofs event, List.map Field.oneof (Message.fields event) )
                    |> Expect.equal ( "t.v1.Event", [ "body", "source" ], [ Nothing, Just "body", Just "source", Just "body", Nothing ] )
        , test "a field reads back what built it, and nothing more until a modifier says so" <|
            \_ ->
                List.map
                    (\f -> ( ( Field.name f, Field.jsonName f, Field.number f ), ( Field.cardinality f, Field.kind f ), ( Field.behavior f, Field.deprecated f ) ))
                    (Message.fields event)
                    |> Expect.equal
                        [ ( ( "name", "name", 1 ), ( CardinalitySingular, KindScalar ScalarString ), ( [ BehaviorIdentifier ], False ) )
                        , ( ( "text", "text", 2 ), ( CardinalitySingular, KindScalar ScalarString ), ( [], False ) )
                        , ( ( "level", "level", 3 ), ( CardinalityOptional, KindEnum level ), ( [], False ) )
                        , ( ( "link", "link", 4 ), ( CardinalitySingular, KindScalar ScalarString ), ( [], False ) )
                        , ( ( "create_time", "createTime", 5 ), ( CardinalitySingular, KindMessage "google.protobuf.Timestamp" ), ( [ BehaviorOutputOnly, BehaviorImmutable ], True ) )
                        ]
        , reading
        , writing
        ]


durationAny : Json.Encode.Value
durationAny =
    Json.Encode.object
        [ ( "@type", Json.Encode.string "type.googleapis.com/google.protobuf.Duration" )
        , ( "value", Json.Encode.string "2s" )
        ]


bytesOf : List Int -> Bytes.Encode.Encoder
bytesOf =
    List.map Bytes.Encode.unsignedInt8 >> Bytes.Encode.sequence


reading : Test
reading =
    describe "reading a message"
        [ test "decodeJson reads a message's proto3 JSON" <|
            \_ ->
                Message.decodeJson Proto.Registry.empty Proto.WellKnown.duration (Json.Encode.string "2.5s")
                    |> Result.map Proto.Duration.toMillis
                    |> Expect.equal (Ok 2500)
        , test "decodeJson converts an Any through the registry, and names a type it lacks" <|
            \_ ->
                ( Message.decodeJson Proto.WellKnown.registry Proto.WellKnown.any durationAny
                    |> Result.map Proto.Any.typeName
                , Message.decodeJson Proto.Registry.empty Proto.WellKnown.any durationAny
                , Message.decodeJson (Proto.Registry.lenient Proto.Registry.empty) Proto.WellKnown.any durationAny
                    |> Result.map Proto.Any.typeName
                )
                    |> Expect.equal
                        ( Ok "google.protobuf.Duration"
                        , Err (UnregisteredType "type.googleapis.com/google.protobuf.Duration")
                        , Ok "google.protobuf.Duration"
                        )
        , test "decodeJson gives elm/json's error for anything else, a registered Any's bad JSON included" <|
            \_ ->
                [ Message.decodeJson Proto.Registry.empty Proto.WellKnown.duration (Json.Encode.int 3)
                , Message.decodeJson Proto.WellKnown.registry
                    Proto.WellKnown.duration
                    (Json.Encode.object [ ( "@type", Json.Encode.string "type.googleapis.com/google.protobuf.Duration" ), ( "value", Json.Encode.int 2 ) ])
                , Message.decodeJson Proto.WellKnown.registry
                    Proto.WellKnown.any
                    (Json.Encode.object [ ( "@type", Json.Encode.string "type.googleapis.com/google.protobuf.Duration" ), ( "value", Json.Encode.int 2 ) ])
                    |> Result.map (\_ -> Proto.Duration.fromMillis 0)
                ]
                    |> List.map
                        (\result ->
                            case result of
                                Err (BadJson _) ->
                                    True

                                _ ->
                                    False
                        )
                    |> Expect.equal [ True, True, True ]
        , test "decodeBinary reads a message's protobuf binary" <|
            \_ ->
                Message.decodeBinary Proto.WellKnown.stringValue (Bytes.Encode.encode (bytesOf [ 0x0A, 0x02, 0x68, 0x69 ]))
                    |> Expect.equal (Ok "hi")
        , test "decodeBinary gives the binary report of a failure" <|
            \_ ->
                Message.decodeBinary Proto.WellKnown.stringValue (Bytes.Encode.encode (bytesOf [ 0x0A, 0x05, 0x68 ]))
                    |> Expect.equal (Err { typeName = "google.protobuf.StringValue", reason = Truncated, path = [ ( "google.protobuf.StringValue", 1 ) ], offset = 1 })
        ]


{-| A message built by `init`, holding no `Any`.
-}
scalars : V1.Scalars
scalars =
    let
        base =
            V1.defaultScalars
    in
    { base | double = 1.5, int64 = "-7", string = "hi", kind = V1.KindText }


{-| A message built by `initWith`, holding an `Any` of a `Leaf` and, beside
it, the value given.
-}
wellKnown : Maybe Proto.Value.Value -> V1.WellKnown
wellKnown held =
    let
        base =
            V1.defaultWellKnown
    in
    { base | any = Just (Proto.Any.pack V1.messageLeaf { name = "leaf", count = 3 }), value = held }


{-| What `encodeJson` gives and what the generated encoder run with
`encodeWith` gives, the JSON as text so that results compare by `==`.
-}
bothWrites : (a -> Proto.Json.Encode.Encoder Proto.Error.Error) -> Proto.Registry.Registry -> Message.Message a -> a -> ( Result Proto.Error.Error String, Result Proto.Error.Error String )
bothWrites encoder registry message value =
    ( Message.encodeJson registry message value |> Result.map (Json.Encode.encode 0)
    , Proto.Json.Encode.encodeWith registry (encoder value) |> Result.map (Json.Encode.encode 0)
    )


writing : Test
writing =
    describe "writing a message"
        [ test "encodeJson writes what the generated encoder writes, for a message built by init" <|
            \_ ->
                let
                    ( written, expected ) =
                        bothWrites V1.encodeScalars V1.registry V1.messageScalars scalars
                in
                Expect.all
                    [ \_ -> written |> Expect.equal expected
                    , \_ -> expected |> Expect.equal (Ok """{"double":1.5,"int64":"-7","string":"hi","kind":"KIND_TEXT"}""")
                    ]
                    ()
        , test "encodeJson writes what the generated encoder writes, for a message built by initWith" <|
            \_ ->
                let
                    ( written, expected ) =
                        bothWrites V1.encodeWellKnown V1.registry V1.messageWellKnown (wellKnown Nothing)
                in
                Expect.all
                    [ \_ -> written |> Expect.equal expected
                    , \_ -> expected |> Expect.equal (Ok """{"any":{"@type":"type.googleapis.com/codec.v1.Leaf","name":"leaf","count":3}}""")
                    ]
                    ()
        , test "decodeJson reads back what encodeJson writes" <|
            \_ ->
                ( Message.encodeJson V1.registry V1.messageScalars scalars
                    |> Result.andThen (Message.decodeJson V1.registry V1.messageScalars)
                , Message.encodeJson V1.registry V1.messageWellKnown (wellKnown Nothing)
                    |> Result.andThen (Message.decodeJson V1.registry V1.messageWellKnown)
                )
                    |> Expect.equal ( Ok scalars, Ok (wellKnown Nothing) )
        , test "encodeJson refuses an Any of a type a strict registry lacks as encodeWith does" <|
            \_ ->
                let
                    ( written, expected ) =
                        bothWrites V1.encodeWellKnown Proto.WellKnown.registry V1.messageWellKnown (wellKnown Nothing)
                in
                Expect.all
                    [ \_ -> written |> Expect.equal expected
                    , \_ -> expected |> Expect.equal (Err (UnregisteredType "type.googleapis.com/codec.v1.Leaf"))
                    ]
                    ()
        , test "encodeJson refuses a number JSON has no form for as encodeWith does" <|
            \_ ->
                let
                    ( written, expected ) =
                        bothWrites V1.encodeWellKnown V1.registry V1.messageWellKnown (wellKnown (Just (Proto.Value.ValueNumber (0 / 0))))
                in
                Expect.all
                    [ \_ -> written |> Expect.equal expected
                    , \_ ->
                        case expected of
                            Err (BadValue refusal) ->
                                ( refusal.typeName, refusal.path ) |> Expect.equal ( "google.protobuf.Value", [ "value" ] )

                            _ ->
                                Expect.fail ("expected a BadValue, got " ++ Debug.toString expected)
                    ]
                    ()
        , test "encodeBinary writes what the generated encoder writes, for both" <|
            \_ ->
                ( Message.encodeBinary V1.messageScalars scalars |> Proto.Bytes.toBase64
                , Message.encodeBinary V1.messageWellKnown (wellKnown Nothing) |> Proto.Bytes.toBase64
                )
                    |> Expect.equal
                        ( Proto.Binary.encode V1.encodeScalarsBinary scalars |> Proto.Bytes.toBase64
                        , Proto.Binary.encode V1.encodeWellKnownBinary (wellKnown Nothing) |> Proto.Bytes.toBase64
                        )
        , test "decodeBinary reads back what encodeBinary writes" <|
            \_ ->
                ( Message.encodeBinary V1.messageScalars scalars
                    |> Message.decodeBinary V1.messageScalars
                , Message.encodeBinary V1.messageWellKnown (wellKnown Nothing)
                    |> Message.decodeBinary V1.messageWellKnown
                )
                    |> Expect.equal ( Ok scalars, Ok (wellKnown Nothing) )
        ]
