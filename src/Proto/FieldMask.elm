module Proto.FieldMask exposing
    ( FieldMask
    , toString, fromString
    , normalize, union, intersect
    )

{-| `google.protobuf.FieldMask`: the fields a request reads or changes, such
as an update's `update_mask`. Generated code holds a mask as a
[`FieldMask`](#FieldMask), its paths, each path the proto field names leading
to one field, joined by dots: `[ "display_name", "author.email_address" ]`.

A mask field of a generated record is a `Maybe`, and no mask is not the empty
mask. [AIP-134](https://google.aip.dev/134) has a service read an update with
no mask (`Nothing`) as changing the fields the request populates, and one with
an empty mask (`Just []`) as changing nothing. Both are sent as they are: the
empty mask is `""` in proto3 JSON and `update_mask=` in a transcoded call's
query, and an unset one is left out.

@docs FieldMask


# proto3 JSON

proto3 JSON writes a mask as one string: each field name in lowerCamelCase,
the paths joined by commas (`"displayName,author.emailAddress"`). A route
puts the same text into a URL path or query.

Not every mask has that text: it must read back as the same paths. So no
path may be empty or hold a comma, and each path's lowerCamelCase form must
read back as the path. A field named `address_line_1` is a real field, but
its lowerCamelCase form `addressLine1` reads back as `address_line1`, so a
mask naming it has no proto3 JSON form: it travels in protobuf binary only,
which carries every path as it is. A proto3 JSON write of such a mask fails
with a `Proto.Error.BadValue`, and [`toString`](#toString) gives `Nothing`
for it.

Nothing else about a path is checked. The forms an API may accept beside
field names are written as they are: `*` for every field, a wildcard inside a
path (`authors.*.given_name`), a map key (`labels.env`, `reviews.42`). Whether
a server takes them is the server's to say.

@docs toString, fromString


# Combining masks

These compare paths as text, name by name, and know nothing of the message a
mask is for. A path covers itself and every path under it: `"author"` covers
`"author.email_address"`. `*` is a name like any other, so `"authors.*"`
covers `"authors.*.given_name"` and not `"authors.smith"`. A map key quoted in
backticks that holds a dot (`` labels.`a.b` ``) is split at that dot too, which
changes a result only beside a path that ends inside the key
(`` labels.`a ``).

@docs normalize, union, intersect

-}

import Proto.Internal.FieldMask as Internal


{-| A mask: its paths. It is a plain list, so a mask is written as a list
and every `List` function works on one.
-}
type alias FieldMask =
    List String


{-| Write a mask as proto3 JSON does: each field name in lowerCamelCase, the
paths joined by commas. The empty mask is the empty string.

    toString [ "display_name", "author.email_address" ] == Just "displayName,author.emailAddress"

    toString [] == Just ""

    toString [ "*" ] == Just "*"

`Nothing` when the text would not read back as the same paths: a path is
empty or holds a comma (`""`, `"a,b"`), or its lowerCamelCase form does not
read back as the same path (`"address_line_1"`, `"foo__bar"`, `"fooBar"`).
Send such a mask over protobuf binary instead, or name the fields some other
way the API offers.

    toString [ "address_line_1" ] == Nothing

-}
toString : FieldMask -> Maybe String
toString =
    Internal.toText


{-| Read a mask as proto3 JSON writes one, giving its paths with proto field
names. The empty string is the empty mask.

    fromString "displayName,author.emailAddress" == Just [ "display_name", "author.email_address" ]

    fromString "" == Just []

`Nothing` when the text is not a mask proto3 JSON writes: a path with an
`_` (`"display_name"`) or an empty path (`"a,,b"`). A mask that
[`toString`](#toString) writes reads back as the same paths, and every mask
this reads is written back as the same text.

-}
fromString : String -> Maybe FieldMask
fromString =
    Internal.fromText


{-| A mask's one canonical form: its paths sorted, without any path that
another covers, a repeated path kept once.

    normalize [ "title", "author.email_address", "author", "title" ] == [ "author", "title" ]

The paths are sorted name by name: `"a.b"` stands before `"a-b"`, as `"a"`
stands before `"a-b"`. Two masks with the same normal form select the same
fields.

-}
normalize : FieldMask -> FieldMask
normalize mask =
    List.map (String.join ".") (canonical mask)


{-| The fields of either mask, in [`normalize`](#normalize)'s form: `union a
b` is `normalize (a ++ b)`.

    union [ "title", "author.email_address" ] [ "author" ] == [ "author", "title" ]

-}
union : FieldMask -> FieldMask -> FieldMask
union one other =
    normalize (one ++ other)


{-| The fields of both masks, in [`normalize`](#normalize)'s form: wherever a
path of one covers a path of the other, the deeper of the two.

    intersect [ "author" ] [ "author.email_address", "title" ] == [ "author.email_address" ]

    intersect [ "title" ] [ "author" ] == []

-}
intersect : FieldMask -> FieldMask -> FieldMask
intersect one other =
    List.map (String.join ".") (shared [] (canonical one) (canonical other))


{-| A mask's paths as their names, sorted, without those another covers.
Sorted by names, a path stands directly before the paths it covers, so each
path is checked against the last one kept.
-}
canonical : FieldMask -> List (List String)
canonical mask =
    uncovered [] (List.sort (List.map (String.split ".") mask))


uncovered : List (List String) -> List (List String) -> List (List String)
uncovered kept sorted =
    case sorted of
        [] ->
            List.reverse kept

        path :: rest ->
            case kept of
                last :: _ ->
                    if covers last path then
                        uncovered kept rest

                    else
                        uncovered (path :: kept) rest

                [] ->
                    uncovered [ path ] rest


{-| The paths two canonical masks both cover, onto `found`, which holds them
last first. Each mask is sorted and holds no path that another of its own
covers, so the paths found come out sorted, and none covers another.
-}
shared : List (List String) -> List (List String) -> List (List String) -> List (List String)
shared found left right =
    case left of
        [] ->
            List.reverse found

        l :: ls ->
            case right of
                [] ->
                    List.reverse found

                r :: rs ->
                    if covers r l then
                        shared (l :: found) ls right

                    else if covers l r then
                        shared (r :: found) left rs

                    else if l < r then
                        shared found ls right

                    else
                        shared found left rs


{-| Whether the first path is the second or leads to it.
-}
covers : List String -> List String -> Bool
covers prefix path =
    case prefix of
        [] ->
            True

        name :: names ->
            case path of
                [] ->
                    False

                first :: others ->
                    if name == first then
                        covers names others

                    else
                        False
