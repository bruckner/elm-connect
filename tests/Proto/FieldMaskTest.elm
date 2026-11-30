module Proto.FieldMaskTest exposing (suite)

import Expect
import Fuzz exposing (Fuzzer)
import Fuzzers
import Proto.FieldMask as FieldMask
import Test exposing (Test, describe, fuzz, test)


suite : Test
suite =
    describe "Proto.FieldMask"
        [ writing
        , reading
        , bothWays
        ]


writing : Test
writing =
    describe "toString"
        [ test "writes each field name in lowerCamelCase, the paths joined by commas" <|
            \_ ->
                FieldMask.toString [ "display_name", "author.email_address" ]
                    |> Expect.equal (Just "displayName,author.emailAddress")
        , test "writes the empty mask as the empty string" <|
            \_ -> FieldMask.toString [] |> Expect.equal (Just "")
        , test "writes a name starting with _ with a capital, as protobuf does" <|
            \_ -> FieldMask.toString [ "_foo", "a1.b2_c" ] |> Expect.equal (Just "Foo,a1.b2C")
        , test "a path with a comma has no text, so it cannot read back as two paths" <|
            \_ -> FieldMask.toString [ "a,b" ] |> Expect.equal Nothing
        , test "an empty path has no text, so it cannot read back as the empty mask" <|
            \_ -> FieldMask.toString [ "" ] |> Expect.equal Nothing
        , test "an empty path or one with a comma has no text, wherever it stands in the mask" <|
            \_ ->
                [ "", "a,b", ",", "a," ]
                    |> List.map (\path -> FieldMask.toString [ "ok", path ])
                    |> Expect.equal (List.repeat 4 Nothing)
        , test "writes the wildcard for every field" <|
            \_ -> FieldMask.toString [ "*" ] |> Expect.equal (Just "*")
        , test "writes what an API may accept beside field names as it is" <|
            \_ ->
                [ "authors.*.given_name", "labels.env", "reviews.42", "reviews.`john smith`", "1x", "a..b", "a-b", "é" ]
                    |> List.map (\path -> FieldMask.toString [ path ])
                    |> Expect.equal
                        (List.map Just [ "authors.*.givenName", "labels.env", "reviews.42", "reviews.`john smith`", "1x", "a..b", "a-b", "é" ])
        , test "a map key with a capital has no text, since a capital reads back as _ and its small letter" <|
            \_ -> FieldMask.toString [ "reviews.`John Smith`" ] |> Expect.equal Nothing
        , test "a path whose lowerCamelCase form reads back as another has no text" <|
            \_ ->
                [ "address_line_1", "foo__bar", "fooBar", "foo_", "a_.b", "foo_Bar", "b_2c", "_" ]
                    |> List.map (\path -> FieldMask.toString [ path ])
                    |> Expect.equal (List.repeat 8 Nothing)
        ]


reading : Test
reading =
    describe "fromString"
        [ test "reads the paths back with proto field names" <|
            \_ ->
                FieldMask.fromString "displayName,author.emailAddress"
                    |> Expect.equal (Just [ "display_name", "author.email_address" ])
        , test "reads the empty string as the empty mask" <|
            \_ -> FieldMask.fromString "" |> Expect.equal (Just [])
        , test "reads a capital at the start of a name as _ and its small letter, as protobuf does" <|
            \_ -> FieldMask.fromString "Foo,a1.b2C" |> Expect.equal (Just [ "_foo", "a1.b2_c" ])
        , test "an empty path is not read as one" <|
            \_ -> FieldMask.fromString "a,,b" |> Expect.equal Nothing
        , test "text proto3 JSON does not write is refused" <|
            \_ ->
                [ "display_name", "a,", ",", ",a", "a,,b", "_" ]
                    |> List.map FieldMask.fromString
                    |> Expect.equal (List.repeat 6 Nothing)
        , test "reads the wildcard for every field" <|
            \_ -> FieldMask.fromString "*" |> Expect.equal (Just [ "*" ])
        , test "reads what an API may accept beside field names as it is" <|
            \_ ->
                [ "authors.*.givenName", "labels.env", "reviews.42", "reviews.`John Smith`", "1x", "a..b", " a", "a-b", "é" ]
                    |> List.map FieldMask.fromString
                    |> Expect.equal
                        (List.map (List.singleton >> Just) [ "authors.*.given_name", "labels.env", "reviews.42", "reviews.`_john _smith`", "1x", "a..b", " a", "a-b", "é" ])
        ]


bothWays : Test
bothWays =
    describe "toString and fromString agree"
        [ fuzz (Fuzz.listOfLengthBetween 0 3 anyPath) "a mask toString writes reads back as the same paths" <|
            \paths ->
                case FieldMask.toString paths of
                    Just text ->
                        FieldMask.fromString text |> Expect.equal (Just paths)

                    Nothing ->
                        Expect.pass
        , fuzz anyText "text fromString reads is written back as the same text" <|
            \written ->
                case FieldMask.fromString written of
                    Just paths ->
                        FieldMask.toString paths |> Expect.equal (Just written)

                    Nothing ->
                        Expect.pass
        ]


{-| A path, with a JSON form or not: proto field names that have one, or text
of the characters that decide whether a path does.
-}
anyPath : Fuzzer String
anyPath =
    Fuzz.oneOf
        [ Fuzzers.fieldMaskPath
        , Fuzz.map String.fromList (Fuzz.listOfLengthBetween 0 6 (Fuzz.oneOfValues [ 'a', 'b', 'Z', '_', '1', '.', ',', ' ', '*', 'é' ]))
        ]


{-| Text, a mask's or not: a mask's text, or text of the characters that
decide whether it is one.
-}
anyText : Fuzzer String
anyText =
    Fuzz.oneOf
        [ Fuzz.listOfLengthBetween 0 3 Fuzzers.fieldMaskPath
            |> Fuzz.map (FieldMask.toString >> Maybe.withDefault "")
        , Fuzz.map String.fromList (Fuzz.listOfLengthBetween 0 8 (Fuzz.oneOfValues [ 'a', 'b', 'Z', '_', '1', '.', ',', ' ', '*', 'é' ]))
        ]
