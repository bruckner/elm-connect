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
        , normalizing
        , uniting
        , intersecting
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


normalizing : Test
normalizing =
    describe "normalize"
        [ test "sorts the paths and drops those another covers, a repeated one too" <|
            \_ ->
                FieldMask.normalize [ "title", "author.email_address", "author", "title" ]
                    |> Expect.equal [ "author", "title" ]
        , test "the empty mask stays empty" <|
            \_ -> FieldMask.normalize [] |> Expect.equal []
        , test "a path covers only whole names, and those at any depth" <|
            \_ ->
                FieldMask.normalize [ "author_name", "a.b.c.d", "author", "a.b", "authors.given_name" ]
                    |> Expect.equal [ "a.b", "author", "author_name", "authors.given_name" ]
        , test "sorts name by name, so a path stands directly before those under it" <|
            \_ ->
                [ FieldMask.normalize [ "a-b", "a.b", "a" ]
                , FieldMask.normalize [ "a b.c", "a.z", "a b" ]
                , FieldMask.normalize [ "a-b.c", "a.c", "a-b" ]
                ]
                    |> Expect.equal [ [ "a", "a-b" ], [ "a.z", "a b" ], [ "a.c", "a-b" ] ]
        , test "* is a name like any other" <|
            \_ ->
                [ FieldMask.normalize [ "title", "*" ]
                , FieldMask.normalize [ "authors.*.given_name", "authors.*", "authors.smith" ]
                , FieldMask.normalize [ "*.name", "*" ]
                ]
                    |> Expect.equal [ [ "*", "title" ], [ "authors.*", "authors.smith" ], [ "*" ] ]
        , test "a quoted map key is split at its dots, and so is covered only by a path ending inside it" <|
            \_ ->
                [ FieldMask.normalize [ "labels.`a.b`", "labels.`a.c`" ]
                , FieldMask.normalize [ "labels.`a.b`", "labels.`a" ]
                ]
                    |> Expect.equal [ [ "labels.`a.b`", "labels.`a.c`" ], [ "labels.`a" ] ]
        , test "paths that are no field names are kept as they are" <|
            \_ ->
                FieldMask.normalize [ "b.", "", ".a", "a,b", "b" ]
                    |> Expect.equal [ "", "a,b", "b" ]
        , fuzz mask "gives a mask that is its own normal form" <|
            \paths ->
                FieldMask.normalize (FieldMask.normalize paths) |> Expect.equal (FieldMask.normalize paths)
        , fuzz mask "agrees with dropping every path another covers, and sorting the rest" <|
            \paths ->
                FieldMask.normalize paths |> Expect.equal (plainNormalize paths)
        , fuzz mask "keeps only paths of the mask, and covers every one of them" <|
            \paths ->
                let
                    normal =
                        FieldMask.normalize paths
                in
                ( List.all (\path -> List.member path paths) normal
                , List.all (\path -> List.any (\kept -> plainCovers kept path) normal) paths
                )
                    |> Expect.equal ( True, True )
        , fuzz (Fuzz.pair mask Fuzz.int) "does not depend on the order the paths are given in" <|
            \( paths, turn ) ->
                let
                    at =
                        modBy (List.length paths + 1) turn
                in
                FieldMask.normalize (List.drop at paths ++ List.reverse (List.take at paths))
                    |> Expect.equal (FieldMask.normalize paths)
        ]


uniting : Test
uniting =
    describe "union"
        [ test "holds the paths of both, normalized" <|
            \_ ->
                FieldMask.union [ "title", "author.email_address" ] [ "author" ]
                    |> Expect.equal [ "author", "title" ]
        , test "with the empty mask is the other mask, normalized" <|
            \_ ->
                ( FieldMask.union [] [ "b", "a.c", "a" ], FieldMask.union [ "b", "a.c", "a" ] [] )
                    |> Expect.equal ( [ "a", "b" ], [ "a", "b" ] )
        , fuzz (Fuzz.pair mask mask) "is normalize of the two masks' paths, whichever comes first" <|
            \( one, other ) ->
                ( FieldMask.union one other, FieldMask.union other one )
                    |> Expect.equal ( FieldMask.normalize (one ++ other), FieldMask.normalize (one ++ other) )
        ]


intersecting : Test
intersecting =
    describe "intersect"
        [ test "keeps the deeper path where one covers another" <|
            \_ ->
                [ FieldMask.intersect [ "a" ] [ "a.b", "c" ]
                , FieldMask.intersect [ "author" ] [ "author.email_address", "title" ]
                , FieldMask.intersect [ "a.b", "c.d", "e" ] [ "a", "c.d.f", "c.d.g", "x" ]
                ]
                    |> Expect.equal [ [ "a.b" ], [ "author.email_address" ], [ "a.b", "c.d.f", "c.d.g" ] ]
        , test "is empty when neither mask covers a path of the other" <|
            \_ ->
                [ FieldMask.intersect [ "title" ] [ "author" ]
                , FieldMask.intersect [ "author.name" ] [ "author.email_address" ]
                , FieldMask.intersect [ "author" ] [ "author_name", "authors" ]
                , FieldMask.intersect [] [ "a" ]
                , FieldMask.intersect [ "a" ] []
                ]
                    |> Expect.equal [ [], [], [], [], [] ]
        , test "gives a normalized mask, whatever it is given" <|
            \_ ->
                FieldMask.intersect [ "b.c", "a", "b", "a" ] [ "b.c.d", "a.x", "b.c", "a.x" ]
                    |> Expect.equal [ "a.x", "b.c" ]
        , test "* is a name like any other" <|
            \_ ->
                [ FieldMask.intersect [ "*" ] [ "title" ]
                , FieldMask.intersect [ "authors.*" ] [ "authors.*.given_name", "authors.smith" ]
                ]
                    |> Expect.equal [ [], [ "authors.*.given_name" ] ]
        , test "a mask of many paths and a path of many names are within the stack" <|
            \_ ->
                let
                    many =
                        List.map String.fromInt (List.range 1 100000)

                    long =
                        String.join "." many
                in
                ( List.length (FieldMask.intersect many (List.reverse many))
                , FieldMask.union [ long ++ ".x", long ] [ long ++ ".y" ] == [ long ]
                , FieldMask.intersect [ long ] [ long ++ ".x" ] == [ long ++ ".x" ]
                )
                    |> Expect.equal ( 100000, True, True )
        , fuzz (Fuzz.pair mask mask) "agrees with pairing every path of one with every path of the other" <|
            \( one, other ) ->
                FieldMask.intersect one other |> Expect.equal (plainIntersect one other)
        , fuzz (Fuzz.pair mask mask) "is the same whichever mask comes first, and its own normal form" <|
            \( one, other ) ->
                let
                    both =
                        FieldMask.intersect one other
                in
                ( FieldMask.intersect other one, FieldMask.normalize both ) |> Expect.equal ( both, both )
        , fuzz mask "of a mask with itself is the mask, normalized" <|
            \paths ->
                FieldMask.intersect paths paths |> Expect.equal (FieldMask.normalize paths)
        , fuzz (Fuzz.pair mask mask) "of a mask with its union with another is the mask, normalized" <|
            \( one, other ) ->
                FieldMask.intersect one (FieldMask.union one other) |> Expect.equal (FieldMask.normalize one)
        ]


{-| Whether the first path is the second or leads to it, by its text.
-}
plainCovers : String -> String -> Bool
plainCovers prefix path =
    prefix == path || String.startsWith (prefix ++ ".") path


{-| The paths no other path of the mask covers, each once, sorted by their
names.
-}
plainNormalize : List String -> List String
plainNormalize paths =
    paths
        |> List.filter (\path -> not (List.any (\other -> other /= path && plainCovers other path) paths))
        |> List.foldl
            (\path kept ->
                if List.member path kept then
                    kept

                else
                    path :: kept
            )
            []
        |> List.sortBy (String.split ".")


{-| For every pair of a path of each mask where one covers the other, the
deeper path, normalized.
-}
plainIntersect : List String -> List String -> List String
plainIntersect one other =
    one
        |> List.concatMap
            (\left ->
                List.filterMap
                    (\right ->
                        if plainCovers right left then
                            Just left

                        else if plainCovers left right then
                            Just right

                        else
                            Nothing
                    )
                    other
            )
        |> plainNormalize


{-| A mask of short paths over few names, so that paths often repeat and
cover one another. The names include ones that sort around `.` (`a-b`,
`a b`), `*`, the empty name and a name another starts.
-}
mask : Fuzzer (List String)
mask =
    Fuzz.oneOfValues [ "a", "b", "ab", "a-b", "a b", "*", "", "é" ]
        |> Fuzz.listOfLengthBetween 1 3
        |> Fuzz.map (String.join ".")
        |> Fuzz.listOfLengthBetween 0 6
