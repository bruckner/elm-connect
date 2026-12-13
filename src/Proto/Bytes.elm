module Proto.Bytes exposing (fromBase64, toBase64, empty)

{-| Conversions between the base64 text proto3 JSON carries `bytes` fields in
and elm/bytes' `Bytes`.

By default elm-connect holds a `bytes` field as a `String`, the base64 text as
it arrived; these functions turn it into `Bytes` where an application needs the
bytes themselves. Code generated with the `bytes=bytes` option holds the field
as `Bytes` already, and uses these functions to read and write it.

**Elm's `==` does not look inside a `Bytes` value.** Any two `Bytes` compare
equal, whatever they hold:

    Bytes.Encode.encode (Bytes.Encode.unsignedInt8 1)
        == Bytes.Encode.encode (Bytes.Encode.unsignedInt8 2)
    -- True

So two records that differ only in a `Bytes` field compare equal, a test's
`Expect.equal` passes when the bytes differ, and a check for whether a model
changed misses a change to them. Compare the bytes some other way, such as
through `toBase64`:

    toBase64 old.avatar == toBase64 new.avatar

@docs fromBase64, toBase64, empty

-}

import Bitwise
import Bytes exposing (Bytes)
import Bytes.Decode
import Bytes.Encode


{-| The bytes that base64 text holds, or `Nothing` when it is not base64.

It reads what proto3 JSON parsers accept: the standard alphabet (`A`–`Z`,
`a`–`z`, `0`–`9`, `+`, `/`) or the URL-safe one (`-` and `_` in place of `+`
and `/`), not both in one string, with or without `=` padding. Anything else
gives `Nothing`: another character, a length no base64 text has, or padding
that does not fit the length.

    fromBase64 "aGk=" |> Maybe.map Bytes.width -- Just 2

    fromBase64 "aGk" |> Maybe.map Bytes.width -- Just 2

    fromBase64 "a" -- Nothing

-}
fromBase64 : String -> Maybe Bytes
fromBase64 text =
    let
        -- A character outside ASCII, a lone surrogate among them, encodes
        -- as bytes the first of which is 0x80 or more and lies before any
        -- trailing `=`, where `sextet` refuses it.
        ascii =
            Bytes.Encode.encode (Bytes.Encode.string text)

        -- A third `=` from the end is left in the body, where `sextet`
        -- refuses it.
        padding =
            if String.endsWith "==" text then
                2

            else if String.endsWith "=" text then
                1

            else
                0

        length =
            Bytes.width ascii - padding

        partial =
            modBy 4 length
    in
    if
        (partial == 1)
            || (padding /= 0 && padding /= 4 - partial)
            || ((String.contains "+" text || String.contains "/" text)
                    && (String.contains "-" text || String.contains "_" text)
               )
    then
        Nothing

    else
        Bytes.Decode.decode (Bytes.Decode.loop ( length, ( 0, 0 ), [] ) decodeStep) ascii
            |> Maybe.andThen identity
            |> Maybe.map (\done -> Bytes.Encode.encode (Bytes.Encode.sequence (List.reverse done)))


{-| One step of `fromBase64`: the next character's six bits joined to the
bits held, a byte pushed onto `done` (in reverse) once eight are held;
`Nothing` at a character that is not base64. Bits left over at the end are
dropped.
-}
decodeStep : ( Int, ( Int, Int ), List Bytes.Encode.Encoder ) -> Bytes.Decode.Decoder (Bytes.Decode.Step ( Int, ( Int, Int ), List Bytes.Encode.Encoder ) (Maybe (List Bytes.Encode.Encoder)))
decodeStep ( remaining, ( bits, held ), done ) =
    if remaining <= 0 then
        Bytes.Decode.succeed (Bytes.Decode.Done (Just done))

    else
        Bytes.Decode.map
            (\code ->
                let
                    value =
                        sextet code

                    next =
                        Bitwise.or (Bitwise.shiftLeftBy 6 (Bitwise.and 0x03FF bits)) value
                in
                if value < 0 then
                    Bytes.Decode.Done Nothing

                else if held + 6 >= 8 then
                    Bytes.Decode.Loop
                        ( remaining - 1
                        , ( next, held - 2 )
                        , Bytes.Encode.unsignedInt8 (Bitwise.and 0xFF (Bitwise.shiftRightZfBy (held - 2) next)) :: done
                        )

                else
                    Bytes.Decode.Loop ( remaining - 1, ( next, held + 6 ), done )
            )
            Bytes.Decode.unsignedInt8


{-| The value of a base64 character of either alphabet, from its code, or -1.
-}
sextet : Int -> Int
sextet code =
    if code >= 0x61 then
        if code <= 0x7A then
            code - 0x61 + 26

        else
            -1

    else if code >= 0x41 then
        if code <= 0x5A then
            code - 0x41

        else if code == 0x5F then
            63

        else
            -1

    else if code >= 0x30 then
        if code <= 0x39 then
            code - 0x30 + 52

        else
            -1

    else if code == 0x2B || code == 0x2D then
        62

    else if code == 0x2F then
        63

    else
        -1


{-| Bytes as base64 text, as proto3 JSON writes them: the standard alphabet,
padded with `=` to a multiple of four characters.

    toBase64 (Bytes.Encode.encode (Bytes.Encode.string "hi")) -- "aGk="

-}
toBase64 : Bytes -> String
toBase64 bytes =
    let
        width =
            Bytes.width bytes
    in
    Bytes.Decode.decode (Bytes.Decode.loop ( width, [] ) encodeStep) bytes
        |> Maybe.withDefault []
        |> List.reverse
        |> String.fromList


{-| One step of `toBase64`: the next three bytes as four characters, or the
last one or two as four with padding, pushed onto `done` in reverse.
-}
encodeStep : ( Int, List Char ) -> Bytes.Decode.Decoder (Bytes.Decode.Step ( Int, List Char ) (List Char))
encodeStep ( remaining, done ) =
    if remaining >= 3 then
        Bytes.Decode.map3
            (\a b c ->
                let
                    bits =
                        Bitwise.or (Bitwise.shiftLeftBy 16 a) (Bitwise.or (Bitwise.shiftLeftBy 8 b) c)
                in
                Bytes.Decode.Loop
                    ( remaining - 3
                    , character (Bitwise.and 0x3F bits)
                        :: character (Bitwise.and 0x3F (Bitwise.shiftRightZfBy 6 bits))
                        :: character (Bitwise.and 0x3F (Bitwise.shiftRightZfBy 12 bits))
                        :: character (Bitwise.shiftRightZfBy 18 bits)
                        :: done
                    )
            )
            Bytes.Decode.unsignedInt8
            Bytes.Decode.unsignedInt8
            Bytes.Decode.unsignedInt8

    else if remaining == 2 then
        Bytes.Decode.map2
            (\a b ->
                let
                    bits =
                        Bitwise.or (Bitwise.shiftLeftBy 16 a) (Bitwise.shiftLeftBy 8 b)
                in
                Bytes.Decode.Done
                    ('='
                        :: character (Bitwise.and 0x3F (Bitwise.shiftRightZfBy 6 bits))
                        :: character (Bitwise.and 0x3F (Bitwise.shiftRightZfBy 12 bits))
                        :: character (Bitwise.shiftRightZfBy 18 bits)
                        :: done
                    )
            )
            Bytes.Decode.unsignedInt8
            Bytes.Decode.unsignedInt8

    else if remaining == 1 then
        Bytes.Decode.map
            (\a ->
                let
                    bits =
                        Bitwise.shiftLeftBy 16 a
                in
                Bytes.Decode.Done
                    ('='
                        :: '='
                        :: character (Bitwise.and 0x3F (Bitwise.shiftRightZfBy 12 bits))
                        :: character (Bitwise.shiftRightZfBy 18 bits)
                        :: done
                    )
            )
            Bytes.Decode.unsignedInt8

    else
        Bytes.Decode.succeed (Bytes.Decode.Done done)


{-| The standard alphabet's character for a value from 0 to 63.
-}
character : Int -> Char
character value =
    Char.fromCode
        (if value < 26 then
            value + 0x41

         else if value < 52 then
            value - 26 + 0x61

         else if value < 62 then
            value - 52 + 0x30

         else if value == 62 then
            0x2B

         else
            0x2F
        )


{-| No bytes: the zero value of a `bytes` field held as `Bytes`.
-}
empty : Bytes
empty =
    Bytes.Encode.encode (Bytes.Encode.sequence [])
