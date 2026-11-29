module Proto.FieldMask exposing (toString, fromString)

{-| `google.protobuf.FieldMask`: the fields a request reads or changes, such
as an update's `update_mask`. Generated code holds a mask as its paths, a
`List String`, each path the proto field names leading to one field, joined
by dots: `[ "display_name", "author.email_address" ]`.

proto3 JSON writes a mask as one string: each field name in lowerCamelCase,
the paths joined by commas (`"displayName,author.emailAddress"`). A route
puts the same text into a URL path or query.

Not every mask has that text. A path must be field names joined by dots,
each name a letter or `_` followed by letters, digits or `_`; and its
lowerCamelCase form must read back as the same path. A field named
`address_line_1` is a real field, but its lowerCamelCase form
`addressLine1` reads back as `address_line1`, so a mask naming it has no
proto3 JSON form: it travels in protobuf binary only, which carries every
path as it is. A proto3 JSON write of such a mask fails with a
`Proto.Error.BadValue`, and [`toString`](#toString) gives `Nothing` for it.

@docs toString, fromString

-}

import Proto.Internal.FieldMask as Internal


{-| Write a mask as proto3 JSON does: each field name in lowerCamelCase, the
paths joined by commas. The empty mask is the empty string.

    toString [ "display_name", "author.email_address" ] == Just "displayName,author.emailAddress"

    toString [] == Just ""

`Nothing` when a path has no proto3 JSON form: it is not field names joined
by dots (`""`, `"a,b"`, `"a..b"`, `"1x"`), or its lowerCamelCase form does
not read back as the same path (`"address_line_1"`, `"foo__bar"`,
`"fooBar"`). Send such a mask over protobuf binary instead, or name the
fields some other way the API offers.

    toString [ "address_line_1" ] == Nothing

-}
toString : List String -> Maybe String
toString =
    Internal.toText


{-| Read a mask as proto3 JSON writes one, giving its paths with proto field
names. The empty string is the empty mask.

    fromString "displayName,author.emailAddress" == Just [ "display_name", "author.email_address" ]

    fromString "" == Just []

`Nothing` when the text is not a mask proto3 JSON writes: a path with an
`_` (`"display_name"`), an empty path (`"a,,b"`), spaces, or a name that does
not start with a letter. A mask that [`toString`](#toString) writes reads
back as the same paths, and every mask this reads is written back as the
same text.

-}
fromString : String -> Maybe (List String)
fromString =
    Internal.fromText
