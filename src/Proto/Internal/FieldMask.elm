module Proto.Internal.FieldMask exposing (fromText, toText, whyInvalid)

{-| A `google.protobuf.FieldMask`'s proto3 JSON text: each path with its
field names in lowerCamelCase, the paths joined by commas. A mask has that
text when the text reads back as the same paths: no path is empty or holds a
comma, and each path's lowerCamelCase form reads back as the path. Nothing
else about a path is checked, so the forms an API may add to field names
(`*`, `authors.*.given_name`, a map key) are written as they are.
-}


{-| The text of the paths, if every one has a JSON form.
-}
toText : List String -> Maybe String
toText paths =
    if List.all hasJsonForm paths then
        Just (String.join "," (List.map jsonPath paths))

    else
        Nothing


{-| The paths of the text, if it is text `toText` writes: no `_`, and no
empty path. The empty text is the empty mask.
-}
fromText : String -> Maybe (List String)
fromText text =
    if String.isEmpty text then
        Just []

    else if String.contains "_" text then
        Nothing

    else
        let
            jsonPaths =
                String.split "," text
        in
        if List.any String.isEmpty jsonPaths then
            Nothing

        else
            Just (List.map (mapSegments snakeCase) jsonPaths)


{-| Why `toText` gives `Nothing` for the paths.
-}
whyInvalid : List String -> String
whyInvalid paths =
    if List.all separable paths then
        "a path's JSON form does not read back as the same path"

    else
        "a path is empty or holds a comma"


hasJsonForm : String -> Bool
hasJsonForm path =
    separable path && mapSegments snakeCase (jsonPath path) == path


{-| Whether the path stays one path in the text, where commas part the paths
and the empty text is the empty mask.
-}
separable : String -> Bool
separable path =
    not (String.isEmpty path || String.contains "," path)


jsonPath : String -> String
jsonPath =
    mapSegments camelCase


mapSegments : (String -> String) -> String -> String
mapSegments convert path =
    String.split "." path
        |> List.map convert
        |> String.join "."


camelCase : String -> String
camelCase name =
    case String.split "_" name of
        first :: rest ->
            first ++ String.concat (List.map capitalize rest)

        [] ->
            name


capitalize : String -> String
capitalize word =
    String.toUpper (String.left 1 word) ++ String.dropLeft 1 word


{-| Each ASCII capital of `name` as `_` and its small letter. Read from the
start: `String.toList` reads from the end, and on text starting with a low
surrogate without its high half never returns.
-}
snakeCase : String -> String
snakeCase name =
    String.foldl
        (\char written ->
            if Char.isUpper char then
                Char.toLower char :: '_' :: written

            else
                char :: written
        )
        []
        name
        |> List.reverse
        |> String.fromList
