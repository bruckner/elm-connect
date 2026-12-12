module Proto.Enum exposing
    ( Enum, enum
    , encode, decoder, default, toDescriptor
    , toName, fromName, toNumber, fromNumber
    , Unrecognized, number, orUnrecognized
    , Descriptor, descriptor
    , fullName, values
    )

{-| An enum type: its typed value, which holds its proto3 JSON codecs, its
zero value and its descriptor together, and its descriptor, what the proto
says about it as data. Generated code gives one of each per enum: the typed
value in the package's module (`Notes.V1.enumVisibility : Enum Visibility`),
the descriptor in a module of the enum's own
(`Notes.V1.Visibility.descriptor : Descriptor`).

@docs Enum, enum


# Reading a typed value

@docs encode, decoder, default, toDescriptor


# Names and numbers

@docs toName, fromName, toNumber, fromNumber


# Numbers the client does not know

An enum that keeps unknown numbers, as the generator option `unknown_enums`
decides for each enum, has a last constructor holding the number of a value its
proto does not declare, such as one the server's proto added after this client
was generated:

    type Visibility
        = VisibilityUnspecified
        | VisibilityPrivate
        | VisibilityPublic
        | VisibilityUnrecognized (Proto.Enum.Unrecognized Visibility)

A value read so is written back as its number.

@docs Unrecognized, number, orUnrecognized


# Descriptors

@docs Descriptor, descriptor


# Reading a descriptor

@docs fullName, values

-}

import Bitwise
import Json.Decode
import Json.Encode
import Proto.EnumValue as EnumValue


{-| An enum type whose Elm values are `a`. It is opaque: built by
[`enum`](#enum) and read by the functions below.

The names and numbers below come from the descriptor and the codecs, which
read every declared name and number, aliases (`allow_alias`) included.

-}
type Enum a
    = Enum
        { encode : a -> Json.Encode.Value
        , decoder : Json.Decode.Decoder a
        , default : a
        , descriptor : Descriptor
        }


{-| An enum type from its proto3 JSON encoder and decoder, its zero value
(which an absent field reads as) and its descriptor. Generated code writes:

    enumVisibility : Proto.Enum.Enum Visibility
    enumVisibility =
        Proto.Enum.enum encodeVisibility decodeVisibility VisibilityUnspecified Notes.V1.Visibility.descriptor

-}
enum : (a -> Json.Encode.Value) -> Json.Decode.Decoder a -> a -> Descriptor -> Enum a
enum encodeJson jsonDecoder zero enumDescriptor =
    Enum
        { encode = encodeJson
        , decoder = jsonDecoder
        , default = zero
        , descriptor = enumDescriptor
        }


{-| A value as proto3 JSON.
-}
encode : Enum a -> a -> Json.Encode.Value
encode (Enum e) =
    e.encode


{-| The proto3 JSON decoder.
-}
decoder : Enum a -> Json.Decode.Decoder a
decoder (Enum e) =
    e.decoder


{-| The zero value.
-}
default : Enum a -> a
default (Enum e) =
    e.default


{-| What the proto says about the enum, read by the functions below.
-}
toDescriptor : Enum a -> Descriptor
toDescriptor (Enum e) =
    e.descriptor


declared : Enum a -> List ( String, Int )
declared (Enum e) =
    List.map (\v -> ( EnumValue.name v, EnumValue.number v )) (values e.descriptor)


{-| The proto name of a value, such as `"VISIBILITY_PUBLIC"`: the one its
encoder writes, which for an aliased number is the first name declared for
it.

A value has a name only when its encoder writes a JSON string. One it writes
otherwise gives `""`: a value holding a number the proto does not declare
([`Unrecognized`](#Unrecognized)), which is written as that number.

-}
toName : Enum a -> a -> String
toName (Enum e) value =
    Json.Decode.decodeValue Json.Decode.string (e.encode value)
        |> Result.withDefault ""


{-| The value a proto name stands for, aliases included, or `Nothing` for a
name the descriptor does not declare. Names are matched exactly. This is a
lookup, not a decode: it gives `Nothing` for an unknown name even when the JSON
decoder reads one as the zero value (`unknown_json_fields=ignore`, the default).
-}
fromName : Enum a -> String -> Maybe a
fromName enum_ name =
    if List.any (\( declaredName, _ ) -> declaredName == name) (declared enum_) then
        Json.Decode.decodeValue (decoder enum_) (Json.Encode.string name)
            |> Result.toMaybe

    else
        Nothing


{-| The number of a value: the one declared for its name, or, for a value
holding a number the proto does not declare ([`Unrecognized`](#Unrecognized)),
that number, which its encoder writes.

    toNumber Notes.V1.enumVisibility Notes.V1.VisibilityPublic
    --> 2

-}
toNumber : Enum a -> a -> Int
toNumber (Enum e) value =
    case Json.Decode.decodeValue nameOrNumber (e.encode value) of
        Ok (Ok name) ->
            find (\( declaredName, _ ) -> declaredName == name) (declared (Enum e))
                |> Maybe.map Tuple.second
                |> Maybe.withDefault 0

        Ok (Err written) ->
            written

        Err _ ->
            0


nameOrNumber : Json.Decode.Decoder (Result Int String)
nameOrNumber =
    Json.Decode.oneOf
        [ Json.Decode.map Ok Json.Decode.string
        , Json.Decode.map Err Json.Decode.int
        ]


{-| The value a number stands for, or `Nothing` for a number the descriptor
does not declare. This is a lookup, not a conversion: the generated
conversion from a number, such as `Notes.V1.numberToVisibility : Int ->
Visibility`, gives a value for every number, the zero value or, under
`unknown_enums=keep`, an [`Unrecognized`](#Unrecognized) one for a number the
proto does not declare.
-}
fromNumber : Enum a -> Int -> Maybe a
fromNumber enum_ wanted =
    if List.any (\( _, declaredNumber ) -> declaredNumber == wanted) (declared enum_) then
        Json.Decode.decodeValue (decoder enum_) (Json.Encode.int wanted)
            |> Result.toMaybe

    else
        Nothing


find : (a -> Bool) -> List a -> Maybe a
find matches list =
    case list of
        [] ->
            Nothing

        first :: rest ->
            if matches first then
                Just first

            else
                find matches rest


{-| The number of a value of the enum `enum` that the client does not know: one
its proto does not declare. It is opaque, made only by
[`orUnrecognized`](#orUnrecognized) for a number the enum's declared values do
not hold, so a declared number has one spelling, its constructor; 0, which
every proto3 enum declares, is never held. The type parameter keeps a value
taken from one enum's constructor out of another's. `==` compares the numbers
held.
-}
type Unrecognized enum
    = Unrecognized Int


{-| The number held.

    case visibility of
        Notes.V1.VisibilityUnrecognized held ->
            "unknown visibility " ++ String.fromInt (Proto.Enum.number held)

        _ ->
            Proto.Enum.toName Notes.V1.enumVisibility visibility

-}
number : Unrecognized enum -> Int
number (Unrecognized held) =
    held


{-| The value a number stands for, from the enum's declared values (`Nothing`
for a number the proto does not declare) and its last constructor, which holds
such a number. The number is read as an `int32`, as protobuf reads an enum's
number. Generated code writes an enum's conversion from a number with it:

    numberToVisibility : Int -> Visibility
    numberToVisibility =
        Proto.Enum.orUnrecognized
            (\n ->
                case n of
                    0 ->
                        Just VisibilityUnspecified

                    1 ->
                        Just VisibilityPrivate

                    2 ->
                        Just VisibilityPublic

                    _ ->
                        Nothing
            )
            VisibilityUnrecognized

-}
orUnrecognized : (Int -> Maybe enum) -> (Unrecognized enum -> enum) -> Int -> enum
orUnrecognized known unrecognized n =
    let
        int32 =
            Bitwise.or 0 n
    in
    case known int32 of
        Just declaredValue ->
            declaredValue

        Nothing ->
            unrecognized (Unrecognized int32)


{-| An enum type's descriptor: its full name and its values. It is opaque,
built by [`descriptor`](#descriptor) and read by the functions below.
-}
type Descriptor
    = Descriptor
        { fullName : String
        , values : List EnumValue.Descriptor
        }


{-| An enum of this full name, such as `notes.v1.Visibility`, with these values
in declaration order
([`Proto.EnumValue.descriptor`](Proto-EnumValue#descriptor)). An alias
(`allow_alias`) is a value of its own, with the number of the value it
aliases.
-}
descriptor : String -> List EnumValue.Descriptor -> Descriptor
descriptor name enumValues =
    Descriptor { fullName = name, values = enumValues }


{-| The enum's full name, such as `notes.v1.Visibility`.
-}
fullName : Descriptor -> String
fullName (Descriptor e) =
    e.fullName


{-| Every value in declaration order. An alias (`allow_alias`) is a value of
its own, with the number of the value it aliases.
-}
values : Descriptor -> List EnumValue.Descriptor
values (Descriptor e) =
    e.values
