module Codec.UnknownJsonFieldsTest exposing (suite)

{-| The decoders of `conformance/codec/codec.proto` generated under
`unknown_json_fields=reject` (`Generated.Codec.Reject.*`): which keys they refuse,
how the failure reads, what stays lenient, and that input of any size reads
without throwing.
-}

import Dict
import Expect
import Generated.Codec.Default.Codec.V1 as Default
import Generated.Codec.Reject.Codec.Other.V1 as RejectOther
import Generated.Codec.Reject.Codec.V1 as Reject
import Json.Decode
import Json.Encode
import Proto.Error
import Proto.ErrorDetails as ErrorDetails
import Proto.Json.Decode
import Proto.Message as Message
import Proto.Registry as Registry
import Proto.WellKnown as WellKnown
import Rpc.Error
import Rpc.Internal.Status as Status
import Test exposing (Test, describe, test)


json : String -> Json.Encode.Value
json text =
    Json.Decode.decodeString Json.Decode.value text |> Result.withDefault (Json.Encode.string ("not JSON: " ++ text))


registry : Registry.Registry
registry =
    Registry.unionAll [ Reject.registry, RejectOther.registry, WellKnown.registry, ErrorDetails.registry ]


{-| The rendered failure of reading an `Everything` with
`Proto.Message.decodeJson`, or "ok".
-}
failure : String -> String
failure text =
    case Message.decodeJson registry Reject.messageEverything (json text) of
        Ok _ ->
            "ok"

        Err error ->
            Proto.Error.toString error


{-| The JSON path of a failure, outermost first.
-}
pathOf : Result Json.Decode.Error a -> List String
pathOf result =
    let
        go error acc =
            case error of
                Json.Decode.Field key inner ->
                    go inner (key :: acc)

                Json.Decode.Index index inner ->
                    go inner (String.fromInt index :: acc)

                Json.Decode.OneOf _ ->
                    List.reverse ("oneOf" :: acc)

                Json.Decode.Failure _ _ ->
                    List.reverse acc
    in
    case result of
        Err error ->
            go error []

        Ok _ ->
            [ "ok" ]


failureText : Json.Decode.Error -> String
failureText error =
    case error of
        Json.Decode.Field _ inner ->
            failureText inner

        Json.Decode.Index _ inner ->
            failureText inner

        Json.Decode.OneOf _ ->
            "oneOf"

        Json.Decode.Failure text _ ->
            text


everything : String -> Result Json.Decode.Error Reject.Everything
everything =
    Json.Decode.decodeString (Reject.decodeEverythingWith registry)


ok : Result e a -> Result () ()
ok =
    Result.map (\_ -> ()) >> Result.mapError (\_ -> ())


suite : Test
suite =
    describe "unknown_json_fields=reject"
        [ describe "accepts"
            [ test "every field under its JSON or proto name" <|
                \_ ->
                    [ """{"scalars":{"int32":1,"kind":"KIND_TEXT"},"repeated":{"leaves":[{"name":"a","count":1}]},"choice":{"before":"x","leaf":{"name":"c"},"after":2},"names":{"plain":"p","two_words":"t","overridden":"o","leafy":{"count":3},"memberJson":"m"},"tree":{"label":"root","left":{"label":"l"},"children":[{"next":{"end":"e"}}],"named":{"x":{}}},"wellKnown":{"any":{"@type":"type.googleapis.com/codec.v1.Leaf","name":"in an Any"},"struct":{"anything":{"goes":[1]}},"empty":{},"anys":[{"@type":"type.googleapis.com/google.protobuf.Duration","value":"2s"},{}]},"across":{"remote":{"id":"r","shade":"SHADE_DARK"}},"more":[{"scalars":{}}]}"""
                    , """{"well_known":{"value_map":{},"null_values":[]},"names":{"with_override":"x","big_override":"1","leaf_override":{},"member_override":"y"}}"""
                    , """{"tree":null,"outer":{"inners":[null]},"zzz_is_no_key":null}"""
                    ]
                        |> List.map (everything >> ok)
                        |> Expect.equal [ Ok (), Ok (), Err () ]
            , test "a map's keys, which are values, not names" <|
                \_ ->
                    everything """{"maps":{"stringString":{"zzz":"v"},"stringLeaf":{"zzz":{}}}}""" |> ok |> Expect.equal (Ok ())
            ]
        , describe "refuses, at the key, naming the message"
            [ test "an unknown key at the top level" <|
                \_ ->
                    failure """{"scalars":{},"zzz":1}"""
                        |> Expect.equal "Problem with the value at json.zzz:\n\n    1\n\nExpecting only the fields of codec.v1.Everything"
            , test "an unknown key three messages down" <|
                \_ ->
                    failure """{"tree":{"left":{"left":{"label":"x","zzz":{"deep":true}}}}}"""
                        |> Expect.equal "Problem with the value at json.tree.left.left.zzz:\n\n    {\n        \"deep\": true\n    }\n\nExpecting only the fields of codec.v1.Tree"
            , test "an unknown key inside a list" <|
                \_ ->
                    failure """{"repeated":{"leaves":[{"name":"a"},{"name":"b","zzz":null}]}}"""
                        |> Expect.equal "Problem with the value at json.repeated.leaves[1].zzz:\n\n    null\n\nExpecting only the fields of codec.v1.Leaf"
            , test "an unknown key in a map's value, a oneof member and another package's message" <|
                \_ ->
                    List.map (everything >> pathOf)
                        [ """{"maps":{"stringLeaf":{"k":{"zzz":1}}}}"""
                        , """{"choice":{"leaf":{"zzz":1}}}"""
                        , """{"across":{"remotes":[{"zzz":1}]}}"""
                        ]
                        |> Expect.equal [ [ "maps", "stringLeaf", "k", "zzz" ], [ "choice", "leaf", "zzz" ], [ "across", "remotes", "0", "zzz" ] ]
            , test "a key in an Empty, and in a message without fields" <|
                \_ ->
                    ( List.map failure
                        [ """{"wellKnown":{"empty":{"zzz":1}}}"""
                        , """{"wellKnown":{"empties":[{},{"zzz":1}]}}"""
                        , """{"choice":{"nothing":{"zzz":1}}}"""
                        ]
                    , Json.Decode.decodeString (Proto.Json.Decode.messageRejecting "t.Nothing" [] (Json.Decode.succeed {})) """{"zzz":1}""" |> Result.mapError Json.Decode.errorToString
                    )
                        |> Expect.equal
                            ( [ "Problem with the value at json.wellKnown.empty.zzz:\n\n    1\n\nExpecting only the fields of google.protobuf.Empty"
                              , "Problem with the value at json.wellKnown.empties[1].zzz:\n\n    1\n\nExpecting only the fields of google.protobuf.Empty"
                              , "Problem with the value at json.choice.nothing.zzz:\n\n    1\n\nExpecting only the fields of google.protobuf.Empty"
                              ]
                            , Err "Problem with the value at json.zzz:\n\n    1\n\nExpecting only the fields of t.Nothing"
                            )
            , test "an object's own unknown key before any below it; among fields, the one the decoder reads first, the last declared" <|
                \_ ->
                    List.map (everything >> pathOf)
                        [ """{"tree":{"left":{"zzz":1}},"yyy":2,"xxx":3}"""
                        , """{"tree":{"zzz":1},"scalars":{"yyy":2}}"""
                        ]
                        |> Expect.equal [ [ "yyy" ], [ "tree", "zzz" ] ]
            , test "an array or a scalar where a message goes, as before" <|
                \_ ->
                    [ Json.Decode.decodeString Reject.decodeLeaf "[]", Json.Decode.decodeString Reject.decodeLeaf "1" ]
                        |> List.map (Result.mapError Json.Decode.errorToString)
                        |> Expect.equal
                            [ Err "Problem with the given value:\n\n[]\n\nExpecting an OBJECT"
                            , Err "Problem with the given value:\n\n1\n\nExpecting an OBJECT"
                            ]
            ]
        , describe "an Any"
            [ test "an unknown key in a message the package generated under the option" <|
                \_ ->
                    failure """{"wellKnown":{"any":{"@type":"type.googleapis.com/codec.v1.Leaf","name":"x","zzz":1}}}"""
                        |> Expect.equal "Problem with the value at json.wellKnown.any.zzz:\n\n    1\n\nExpecting only the fields of codec.v1.Leaf"
            , test "a key beside \"@type\" and \"value\" in a well-known type's value form" <|
                \_ ->
                    List.map failure
                        [ """{"wellKnown":{"any":{"@type":"type.googleapis.com/google.protobuf.Duration","value":"1s","zzz":1}}}"""
                        , """{"wellKnown":{"anys":[{},{"zzz":1,"@type":"type.googleapis.com/google.protobuf.Empty","value":{}}]}}"""
                        ]
                        |> Expect.equal
                            [ "Problem with the value at json.wellKnown.any.zzz:\n\n    1\n\nExpecting only \"@type\" and \"value\" in an Any of google.protobuf.Duration"
                            , "Problem with the value at json.wellKnown.anys[1].zzz:\n\n    1\n\nExpecting only \"@type\" and \"value\" in an Any of google.protobuf.Empty"
                            ]
            , test "lenient where the registry's entry is: another generation's, the runtime's well-known types and error details" <|
                \_ ->
                    let
                        lenientLeaf =
                            Registry.unionAll [ Default.registry, WellKnown.registry ]
                    in
                    ( Json.Decode.decodeString (Reject.decodeWellKnownWith lenientLeaf) """{"any":{"@type":"type.googleapis.com/codec.v1.Leaf","name":"x","zzz":1}}""" |> ok
                    , List.map (everything >> ok)
                        [ """{"wellKnown":{"any":{"@type":"type.googleapis.com/google.rpc.BadRequest","fieldViolations":[{"field":"f","zzz":1}],"zzz":1}}}"""
                        , """{"wellKnown":{"any":{"@type":"type.googleapis.com/google.protobuf.Empty","value":{"zzz":1}}}}"""
                        ]
                    )
                        |> Expect.equal ( Ok (), [ Ok (), Ok () ] )
            , test "a decoder generated without the option takes a key beside \"value\"" <|
                \_ ->
                    Json.Decode.decodeString (Default.decodeWellKnownWith registry) """{"any":{"@type":"type.googleapis.com/google.protobuf.Duration","value":"1s","zzz":1}}"""
                        |> ok
                        |> Expect.equal (Ok ())
            , test "the empty Any reads, and an object without \"@type\" fails, as without the option" <|
                \_ ->
                    List.map (everything >> ok)
                        [ """{"wellKnown":{"any":{}}}"""
                        , """{"wellKnown":{"any":{"value":1,"zzz":1}}}"""
                        ]
                        |> Expect.equal [ Ok (), Err () ]
            ]
        , describe "where the generated decoder runs"
            [ test "with elm/json alone, through Proto.Message.decodeJson, and as an Rpc response, with or without response_body" <|
                \_ ->
                    ( Json.Decode.decodeString Reject.decodeLeaf """{"name":"x","zzz":1}""" |> ok
                    , Message.decodeJson Registry.empty Reject.messageLeaf (json """{"name":"x","zzz":1}""") |> ok
                    , -- What the Rpc layer's text reader does with the response
                      -- decoder (Rpc.Internal.Plan.readText): the whole text,
                      -- or the response_body field's value under its key.
                      ( Json.Decode.decodeString Reject.decodeLeaf """{"zzz":1}""" |> pathOf
                      , Json.Decode.decodeValue Reject.decodeRepeated (Json.Encode.object [ ( "leaves", json """[{"name":"a"},{"zzz":1}]""" ) ]) |> pathOf
                      )
                    )
                        |> Expect.equal ( Err (), Err (), ( [ "zzz" ], [ "leaves", "1", "zzz" ] ) )
            , test "the Connect error body and google.rpc.Status stay lenient; a Status detail of a type generated under the option is read strictly, alone" <|
                \_ ->
                    let
                        read status body =
                            Status.failure (Status.everyForm (\_ _ -> Nothing)) { url = "", statusCode = status, statusText = "", headers = Dict.empty } body
                                |> Status.completeDetails registry
                    in
                    ( read 404 """{"code":"not_found","message":"m","zzz":1,"details":[{"type":"codec.v1.Leaf","value":"","debug":{"zzz":1},"zzz":1}]}"""
                        |> (\error -> ( Rpc.Error.message error, List.map ok (Rpc.Error.details error) ))
                    , read 400 """{"code":5,"message":"m","zzz":1,"details":[{"@type":"type.googleapis.com/codec.v1.Leaf","name":"x"},{"@type":"type.googleapis.com/codec.v1.Leaf","name":"x","zzz":1}]}"""
                        |> (\error -> ( Rpc.Error.message error, List.map ok (Rpc.Error.details error) ))
                    )
                        |> Expect.equal ( ( "m", [ Ok () ] ), ( "m", [ Ok (), Err () ] ) )
            ]
        , describe "input of any size"
            [ test "an object of 100,000 unknown keys" <|
                \_ ->
                    Json.Encode.object (List.map (\i -> ( "k" ++ String.fromInt i, Json.Encode.int i )) (List.range 0 99999))
                        |> Json.Decode.decodeValue Reject.decodeLeaf
                        |> pathOf
                        |> Expect.equal [ "k0" ]
            , test "an object of 100,000 keys, the last unknown" <|
                \_ ->
                    Json.Encode.object (List.map (\_ -> ( "name", Json.Encode.string "x" )) (List.range 1 99999) ++ [ ( "zzz", Json.Encode.int 1 ) ])
                        |> Json.Decode.decodeValue Reject.decodeLeaf
                        |> pathOf
                        |> Expect.equal [ "zzz" ]
            , test "a list of 100,000 messages, the last with an unknown key" <|
                \_ ->
                    let
                        leaves last =
                            Json.Encode.object [ ( "leaves", Json.Encode.list identity (List.repeat 99999 (Json.Encode.object [ ( "name", Json.Encode.string "x" ) ]) ++ [ last ]) ) ]
                    in
                    ( Json.Decode.decodeValue Reject.decodeRepeated (leaves (Json.Encode.object [])) |> Result.map (.leaves >> List.length)
                    , Json.Decode.decodeValue Reject.decodeRepeated (leaves (Json.Encode.object [ ( "zzz", Json.Encode.int 1 ) ])) |> pathOf
                    )
                        |> Expect.equal ( Ok 100000, [ "leaves", "99999", "zzz" ] )
            , test "a document nested 100,000 deep, under a known key and under an unknown one" <|
                \_ ->
                    let
                        nest key =
                            List.foldl (\_ inner -> Json.Encode.object [ ( key, inner ) ]) (Json.Encode.object []) (List.range 1 100000)
                    in
                    -- The failures hold the deep JSON: elm/json's errorToString
                    -- would print it, so only the text and path are read.
                    ( Json.Decode.decodeValue Reject.decodeTree (nest "left") |> Result.map .label |> Result.mapError (failureText >> String.endsWith "Expecting messages nested at most 100 deep")
                    , Json.Decode.decodeValue Reject.decodeTree (nest "zzz") |> pathOf
                    , Json.Decode.decodeValue Reject.decodeTree (Json.Encode.object [ ( "left", nest "zzz" ) ]) |> pathOf
                    )
                        |> Expect.equal ( Err True, [ "zzz" ], [ "left", "zzz" ] )
            , test "the same inputs under the default, which skips the unknown keys" <|
                \_ ->
                    let
                        manyKeys =
                            Json.Encode.object (List.map (\i -> ( "k" ++ String.fromInt i, Json.Encode.int i )) (List.range 0 99999))

                        leaves =
                            Json.Encode.object [ ( "leaves", Json.Encode.list identity (List.repeat 99999 (Json.Encode.object [ ( "name", Json.Encode.string "x" ) ]) ++ [ Json.Encode.object [ ( "zzz", Json.Encode.int 1 ) ] ]) ) ]

                        nest key =
                            List.foldl (\_ inner -> Json.Encode.object [ ( key, inner ) ]) (Json.Encode.object []) (List.range 1 100000)
                    in
                    ( ( Json.Decode.decodeValue Default.decodeLeaf manyKeys |> ok
                      , Json.Decode.decodeValue Default.decodeRepeated leaves |> Result.map (.leaves >> List.length)
                      )
                    , ( Json.Decode.decodeValue Default.decodeTree (nest "left") |> Result.map .label |> Result.mapError (failureText >> String.endsWith "Expecting messages nested at most 100 deep")
                      , Json.Decode.decodeValue Default.decodeTree (nest "zzz") |> ok
                      )
                    )
                        |> Expect.equal ( ( Ok (), Ok 100000 ), ( Err True, Ok () ) )
            ]
        ]
