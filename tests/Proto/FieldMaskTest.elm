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
        , test "a path that is not field names joined by dots has no text" <|
            \_ ->
                [ "", "a,b", "a..b", "1x", ".a", "a.", "a b", "a-b", "é", "a.1b" ]
                    |> List.map (\path -> FieldMask.toString [ "ok", path ])
                    |> Expect.equal (List.repeat 10 Nothing)
        , test "a field path whose lowerCamelCase form reads back as another has no text" <|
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
                [ "display_name", "a,", ",", ",a", " a", "a ", "a, b", "a b", "1x", "a.1b", "a..b", ".a", "a.", "a-b", "é", "\u{DC00}Ab" ]
                    |> List.map FieldMask.fromString
                    |> Expect.equal (List.repeat 16 Nothing)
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


{-| A path, valid or not: proto field names that have a JSON form, or text
of the characters that make a path invalid in each way.
-}
anyPath : Fuzzer String
anyPath =
    Fuzz.oneOf
        [ Fuzzers.fieldMaskPath
        , Fuzz.map String.fromList (Fuzz.listOfLengthBetween 0 6 (Fuzz.oneOfValues [ 'a', 'b', 'Z', '_', '1', '.', ',', ' ' ]))
        ]


{-| Text, a mask's or not: a valid mask's text, or text of the characters
that make one invalid in each way.
-}
anyText : Fuzzer String
anyText =
    Fuzz.oneOf
        [ Fuzz.listOfLengthBetween 0 3 Fuzzers.fieldMaskPath
            |> Fuzz.map (FieldMask.toString >> Maybe.withDefault "")
        , Fuzz.map String.fromList (Fuzz.listOfLengthBetween 0 8 (Fuzz.oneOfValues [ 'a', 'b', 'Z', '_', '1', '.', ',', ' ' ]))
        ]
