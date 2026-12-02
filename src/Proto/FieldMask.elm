module Proto.FieldMask exposing
    ( FieldMask
    , toString, fromString
    )

{-| `google.protobuf.FieldMask`: the fields a request reads or changes, such
as an update's `update_mask`. Generated code holds a mask as its paths, a
`List String`, each path the proto field names leading to one field, joined
by dots: `[ "display_name", "author.email_address" ]`.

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
