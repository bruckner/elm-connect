module Proto.Internal.FieldMask exposing (fromText, toText, whyInvalid)

{-| A `google.protobuf.FieldMask`'s proto3 JSON text, by protobuf's rule: a
path is field names joined by dots, each name an ASCII letter or `_`
followed by ASCII letters, digits or `_`, and the text writes each name in
lowerCamelCase, which must read back as the name.
-}


{-| The text of the paths, if every one has a JSON form.
-}
toText : List String -> Maybe String
toText paths =
    if List.all hasJsonForm paths then
        Just (String.join "," (List.map jsonPath paths))

    else
        Nothing


{-| The paths of the text, if every one is a JSON path: no `_`, and field
names once read back. The empty text is the empty mask.
-}
fromText : String -> Maybe (List String)
fromText text =
    if String.isEmpty text then
        Just []

    else
        let
            paths =
                List.map (mapSegments snakeCase) (String.split "," text)
        in
        if not (String.contains "_" text) && List.all isFieldPath paths then
            Just paths

        else
            Nothing


{-| Why `toText` gives `Nothing` for the paths.
-}
whyInvalid : List String -> String
whyInvalid paths =
    if List.all isFieldPath paths then
        "a path's JSON form does not read back as the same path"

    else
        "a path is not field names joined by dots"


hasJsonForm : String -> Bool
hasJsonForm path =
    isFieldPath path && mapSegments snakeCase (jsonPath path) == path


jsonPath : String -> String
jsonPath =
    mapSegments camelCase


isFieldPath : String -> Bool
isFieldPath path =
    List.all isName (String.split "." path)


{-| Whether `name` is a field name. Read from the start, as `snakeCase` is:
`String.all` reads from the end, takes a low surrogate without its high half
together with the character before it, and on one that follows the first
letter never returns.
-}
isName : String -> Bool
isName name =
    String.foldl
        (\char ( isFirst, isGood ) ->
            ( False, isGood && (isStart char || (not isFirst && Char.isDigit char)) )
        )
        ( True, True )
        name
        == ( False, True )


isStart : Char -> Bool
isStart char =
    Char.isUpper char || Char.isLower char || char == '_'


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
