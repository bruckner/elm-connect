module Proto.Binary exposing
    ( decode, encode, Decoder, map
    , Codec
    , merge, Field, field, fieldInto, repeated, mapEntry, insertBool, skip
    , enumField, enumRepeated, enumMapEntry
    , implicit, optional, present, list, listUnpacked, dict, boolMap
    , mergeKeep, unknown
    , double, float
    , int32, sint32, sfixed32, uint32, fixed32
    , int64, sint64, sfixed64, uint64, fixed64
    , int64AsInt, sint64AsInt, sfixed64AsInt, uint64AsInt, fixed64AsInt
    , bool, string, bytes, bytesAsBytes, enum
    , embedded, recursive, memo, messageEncoder, messageDecoder
    , timestamp, duration, fieldMask, empty, struct, listValue, value, any
    , nestedStruct, nestedListValue, nestedValue
    , doubleValue, floatValue, int64Value, int64ValueAsInt, uint64Value, uint64ValueAsInt
    , int32Value, uint32Value, boolValue, stringValue, bytesValue, bytesValueAsBytes
    )

{-| The protobuf binary wire format, over elm/bytes: the helpers generated
binary codecs (`encodeNoteBinary`, `decodeNoteBinary`) are written with.

A message's [`Decoder`](#Decoder) reads it from a whole input with
[`decode`](#decode), or into a value already read, as protobuf merges a
message that arrives twice.

    Proto.Binary.decode Notes.V1.decodeNoteBinary body
    --> Ok note

Encoders write fields in field-number order, leave out a field without
presence at its default, and write a map's entries in the order of its
`Dict` (a `bool`-keyed map's `False` entry first), so the same value always
gives the same bytes. Decoders read fields in any order, the last of a
repeated singular field winning and a message field merged into the one
read before it, read a repeated scalar packed or not, and skip a field they
do not know, or one of a wire type its declaration does not take, by its
wire type (code generated under `unknown_fields=keep` keeps it instead, in
the message's [unknown fields](Proto-Unknown)); a group, a length past the end, a varint longer than ten bytes
and a `string` that is not UTF-8 fail, with a
[`Proto.Error.Binary`](Proto-Error#Binary) saying why and where.

64-bit integers are held as the generated code holds them: a decimal
`String`, exact, or an `Int` (the `AsInt` codecs) that fails to decode
outside ±(2^53 − 1).

@docs decode, encode, Decoder, map


# Codecs

@docs Codec


# Decoding a message

@docs merge, Field, field, fieldInto, repeated, mapEntry, insertBool, skip


# Decoding an enum that can be dropped

A number an enum does not declare, such as one the server's proto added after
this client was generated, is read as if the value holding it had not been
sent. A field without presence reads it as the zero value, through
[`field`](#field) and [`enum`](#enum); the field builders here serve the other
placements, which leave the value as it was before the number arrived. Code
generated with `unknown_enums=keep` gives them a conversion from a number that
holds every number ([`Proto.Enum.Unrecognized`](Proto-Enum#Unrecognized)), so
they drop none.

@docs enumField, enumRepeated, enumMapEntry


# Encoding a message

@docs implicit, optional, present, list, listUnpacked, dict, boolMap


# Keeping unknown fields

Code generated with `unknown_fields=keep` reads and writes a message's
[unknown fields](Proto-Unknown) with these.

@docs mergeKeep, unknown


# Scalars

@docs double, float
@docs int32, sint32, sfixed32, uint32, fixed32
@docs int64, sint64, sfixed64, uint64, fixed64
@docs int64AsInt, sint64AsInt, sfixed64AsInt, uint64AsInt, fixed64AsInt
@docs bool, string, bytes, bytesAsBytes, enum


# Messages

@docs embedded, recursive, memo, messageEncoder, messageDecoder


# Well-known types

@docs timestamp, duration, fieldMask, empty, struct, listValue, value, any
@docs nestedStruct, nestedListValue, nestedValue
@docs doubleValue, floatValue, int64Value, int64ValueAsInt, uint64Value, uint64ValueAsInt
@docs int32Value, uint32Value, boolValue, stringValue, bytesValue, bytesValueAsBytes

-}

import Array
import Bitwise
import Bytes exposing (Bytes, Endianness(..))
import Bytes.Decode as D exposing (Step(..))
import Bytes.Encode as E exposing (Encoder)
import Dict exposing (Dict)
import Proto.Bytes
import Proto.Duration exposing (Duration)
import Proto.Error exposing (Reason(..))
import Proto.FieldMask exposing (FieldMask)
import Proto.Internal.Any as InternalAny exposing (Any)
import Proto.Internal.Binary as Internal exposing (Failure)
import Proto.Internal.Binary.Wire as Wire exposing (U64(..))
import Proto.Internal.Depth as Depth
import Proto.Internal.Duration as InternalDuration
import Proto.Internal.Timestamp as InternalTimestamp
import Proto.Internal.Unknown as InternalUnknown
import Proto.Timestamp exposing (Timestamp)
import Proto.Unknown
import Proto.Value exposing (ListValue, Struct, Value(..))



-- RUNNING


{-| Decode a whole input as one message, with its generated decoder
(`decodeNoteBinary`), or say why the bytes are not that message: the
[`Reason`](Proto-Error#Reason), the fields it is in and the offset of the
first byte that could not be read.

    Proto.Binary.decode Notes.V1.decodeNoteBinary truncated
    --> Err { typeName = "notes.v1.Note", reason = Proto.Error.Truncated, path = [ ( "notes.v1.Note", 2 ) ], offset = 9 }

-}
decode : Decoder a -> Bytes -> Result Proto.Error.Binary a
decode =
    Internal.run


{-| How a message is read from protobuf binary: generated code gives one per
message, `decodeNoteBinary : Decoder Note`, and one reading into a value
already read, `mergeNoteBinary : Note -> Decoder Note`. Run one with
[`decode`](#decode). The package site and compiler errors may show it as
`Proto.Internal.Binary.Decoder`, its name inside the package.
-}
type alias Decoder a =
    Internal.Decoder a


{-| A decoder whose value is changed by a function, as generated code wraps
a message that closes a cycle.
-}
map : (a -> b) -> Decoder a -> Decoder b
map f (Internal.Decoder d) =
    Internal.make d.name (\width -> D.map (Result.map f) (d.located width))


run : Decoder a -> Int -> D.Decoder (Result Failure a)
run (Internal.Decoder d) =
    d.located


{-| Encode a message with its generated encoder (`encodeNoteBinary`).
-}
encode : (a -> Encoder) -> a -> Bytes
encode encoder input =
    E.encode (encoder input)



-- CODECS


{-| How one value of a field is read and written: its wire type, its
decoder and encoder, its default, and whether a repeated field of it is
packed. Each scalar and well-known type has one here; a generated message
has one by [`embedded`](#embedded).
-}
type Codec a
    = Codec
        -- Its readers (`read`, `readBody`, `readInto`) are given the bytes
        -- left in the region they read in, never read past them, and say why
        -- they failed. A scalar's raw reader (`raw`) gives a negative width
        -- for a failure instead (see `leaf`), so a field reads a scalar
        -- through one map and one value.
        { wire : Int
        , read : Int -> Read a
        , raw : Maybe (Int -> D.Decoder ( Int, a ))
        , write : a -> Encoder
        , isDefault : a -> Bool
        , zero : a
        , packable : Bool
        , writeBody : a -> Encoder
        , readBody : Int -> D.Decoder (Result Failure a)
        , readInto : a -> Int -> Read a

        -- A message's full name, for a decoder of the whole message; asked
        -- for only then, since an embedded codec is built at every use and
        -- finding the name builds the message's decoder.
        , name : () -> String
        }


{-| A value read and its width, or why it could not be.
-}
type alias Read a =
    D.Decoder (Got a)


{-| A value read and its width (`Got`), or why it could not be read: one
value where `Result Failure ( Int, a )` would allocate two.
-}
type Got a
    = Got Int a
    | Failed Failure


{-| A scalar's codec from its raw reader given the bytes left, which gives
a negative width for a failure (see [`leaf`](#leaf)). `widest` is the most
bytes it reads: with that many left it reads from one decoder built once.
-}
scalar : Int -> Int -> (Int -> D.Decoder ( Int, a )) -> (a -> Encoder) -> (a -> Bool) -> a -> Codec a
scalar wire widest raw write isDefault zero =
    let
        free =
            raw widest
    in
    rawCodec wire
        (\bound ->
            if bound >= widest then
                free

            else
                raw bound
        )
        write
        isDefault
        zero


{-| A length-delimited scalar's codec, whose raw reader checks its length
against the bytes left.
-}
delimitedScalar : (Int -> D.Decoder ( Int, a )) -> (a -> Encoder) -> (a -> Bool) -> a -> Codec a
delimitedScalar raw write isDefault zero =
    rawCodec 2 raw write isDefault zero


rawCodec : Int -> (Int -> D.Decoder ( Int, a )) -> (a -> Encoder) -> (a -> Bool) -> a -> Codec a
rawCodec wire raw write isDefault zero =
    let
        read bound =
            D.map (setRaw identity) (raw bound)
    in
    Codec
        { wire = wire
        , read = read
        , raw = Just raw
        , write = write
        , isDefault = isDefault
        , zero = zero
        , packable = wire /= 2
        , writeBody = write
        , readBody = \width -> D.map toResult (read width)
        , readInto = \_ -> read
        , name = \_ -> ""
        }


{-| A raw read set with the function given, or its failure.
-}
setRaw : (v -> a) -> ( Int, v ) -> Got a
setRaw set ( width, v ) =
    if width < 0 then
        Failed (leaf width)

    else
        Got width (set v)


toResult : Got a -> Result Failure a
toResult got =
    case got of
        Got _ v ->
            Ok v

        Failed failure ->
            Err failure


{-| The failure a raw reader's negative width stands for: -1 a varint longer
than ten bytes, -3 a value out of range, -4 a string whose bytes are not
UTF-8, any other a read past the end of the region.
-}
leaf : Int -> Failure
leaf code =
    { reason =
        if code == -1 then
            MalformedVarint

        else if code == -3 then
            IntOutOfRange

        else if code == -4 then
            InvalidUtf8

        else
            Truncated
    , path = []
    , offset = 0
    }


pastEnd : Failure
pastEnd =
    leaf -2



-- DECODING A MESSAGE


{-| One field read into the value so far, as a message's step gives it
to [`merge`](#merge): built by [`field`](#field), [`fieldInto`](#fieldInto),
[`repeated`](#repeated), [`mapEntry`](#mapEntry) or [`skip`](#skip).
-}
type Field a
    = -- Its reader, given the bytes left in the region it reads in.
      Field (Int -> Read a)


{-| A message decoder reading into `start`: from the message's full name, a
step that reads one field into the value so far given the field's number
and wire type, and a function applied once every field is read. Generated
code reverses its lists there, which is why `merge` applies it to `start`
too: a finished value's lists turned back the way the step builds them, so
repeated fields read into a value add to its elements.

    mergeLeafBinary : Leaf -> Proto.Binary.Decoder Leaf
    mergeLeafBinary =
        Proto.Binary.merge "pkg.Leaf"
            (\number wire value ->
                case number of
                    1 ->
                        Proto.Binary.field Proto.Binary.string (\v -> { name = v }) wire value

                    _ ->
                        Proto.Binary.skip wire value
            )
            identity

    decodeLeafBinary : Proto.Binary.Decoder Leaf
    decodeLeafBinary =
        mergeLeafBinary defaultLeaf

-}
merge : String -> (Int -> Int -> a -> Field a) -> (a -> a) -> a -> Decoder a
merge name step finish start =
    let
        first =
            finish start
    in
    Internal.make name (message name first step finish)


message : String -> a -> (Int -> Int -> a -> Field a) -> (a -> a) -> Int -> D.Decoder (Result Failure a)
message name start step finish width =
    D.loop ( width, start ) (messageStep name width step finish)


{-| Wire types 3, 4, 6 and 7, as bits of a byte.
-}
invalidWire : Int -> Bool
invalidWire wire =
    Bitwise.and 1 (Bitwise.shiftRightZfBy wire 0xD8) == 1


messageStep : String -> Int -> (Int -> Int -> a -> Field a) -> (a -> a) -> ( Int, a ) -> D.Decoder (Step ( Int, a ) (Result Failure a))
messageStep name width step finish ( remaining, acc ) =
    if remaining == 0 then
        D.succeed (Done (Ok (finish acc)))

    else
        Wire.varint32 remaining
            |> D.andThen
                (\( keyWidth, tag ) ->
                    let
                        start =
                            width - remaining
                    in
                    if keyWidth < 0 then
                        D.succeed (Done (Err { reason = (leaf keyWidth).reason, path = [], offset = start }))

                    else
                        let
                            number =
                                Bitwise.shiftRightZfBy 3 tag

                            wire =
                                Bitwise.and 7 tag
                        in
                        if number == 0 then
                            D.succeed (Done (Err { reason = InvalidTag, path = [ ( name, 0 ) ], offset = start }))

                        else if invalidWire wire then
                            D.succeed (Done (Err { reason = InvalidWireType wire, path = [ ( name, number ) ], offset = start }))

                        else
                            case step number wire acc of
                                Field read ->
                                    read (remaining - keyWidth)
                                        |> D.map
                                            (\got ->
                                                case got of
                                                    Got fieldWidth next ->
                                                        Loop ( remaining - keyWidth - fieldWidth, next )

                                                    Failed failure ->
                                                        Done (Err { reason = failure.reason, path = ( name, number ) :: failure.path, offset = failure.offset + start + keyWidth })
                                            )
                )


{-| Read a singular field, or a oneof member, of wire type `wire` and set
it with the function given; a field of another wire type is skipped,
leaving `current` as it is, as protobuf reads it: an unknown field.
-}
field : Codec v -> (v -> a) -> Int -> a -> Field a
field (Codec c) set wire current =
    if wire == c.wire then
        Field (readSet c.raw c.read set)

    else
        skip wire current


{-| A value's reader set with the function given: a scalar's through its raw
reader, in one map.
-}
readSet : Maybe (Int -> D.Decoder ( Int, v )) -> (Int -> Read v) -> (v -> a) -> Int -> Read a
readSet raw read set =
    case raw of
        Just rawRead ->
            \bound -> D.map (setRaw set) (rawRead bound)

        Nothing ->
            \bound -> D.map (setWith set) (read bound)


setWith : (v -> a) -> Got v -> Got a
setWith set got =
    case got of
        Got width v ->
            Got width (set v)

        Failed failure ->
            Failed failure


{-| Read a singular message field, or a oneof's message member, into the
message read before it (`existing`, `Nothing` when none was), as protobuf
merges a message that arrives twice, and set it with the function given.
-}
fieldInto : Codec v -> Maybe v -> (v -> a) -> Int -> a -> Field a
fieldInto (Codec c) existing set wire current =
    if wire == c.wire then
        case existing of
            Just before ->
                Field (\bound -> D.map (setWith set) (c.readInto before bound))

            Nothing ->
                Field (\bound -> D.map (setWith set) (c.read bound))

    else
        skip wire current


{-| Read an element of a repeated field, or all of a packed run of them,
onto the front of the elements read so far (`existing`); the message's
finishing function reverses the list. A field of another wire type is
skipped, leaving `current` as it is.
-}
repeated : Codec v -> (List v -> a) -> List v -> Int -> a -> Field a
repeated (Codec c) set existing wire current =
    if wire == c.wire then
        Field (readSet c.raw c.read (\v -> set (v :: existing)))

    else
        case c.raw of
            Just raw ->
                if c.packable && wire == 2 then
                    Field (packed raw set existing)

                else
                    skip wire current

            Nothing ->
                skip wire current


{-| A packed run of scalars, read with their raw reader.
-}
packed : (Int -> D.Decoder ( Int, v )) -> (List v -> a) -> List v -> Int -> Read a
packed raw set existing bound =
    Wire.varint32 bound
        |> D.andThen
            (\( lengthWidth, length ) ->
                if lengthWidth < 0 then
                    D.succeed (Failed (leaf lengthWidth))

                else if length > bound - lengthWidth then
                    D.succeed (Failed pastEnd)

                else
                    D.loop ( length, existing ) (packedStep raw length)
                        |> D.map
                            (\result ->
                                case result of
                                    Ok vs ->
                                        Got (lengthWidth + length) (set vs)

                                    Err failure ->
                                        Failed (Internal.crossed lengthWidth failure)
                            )
            )


packedStep : (Int -> D.Decoder ( Int, v )) -> Int -> ( Int, List v ) -> D.Decoder (Step ( Int, List v ) (Result Failure (List v)))
packedStep raw length ( remaining, acc ) =
    if remaining == 0 then
        D.succeed (Done (Ok acc))

    else
        D.map
            (\( width, v ) ->
                if width < 0 then
                    Done (Err { reason = (leaf width).reason, path = [], offset = length - remaining })

                else
                    Loop ( remaining - width, v :: acc )
            )
            (raw remaining)


{-| Read one entry of a map field, its key and value defaulting to their
codecs' defaults when left out, and insert it with the function given; an
entry for a key read before replaces it. A field of another wire type is
skipped, leaving `current` as it is.
-}
mapEntry : Codec k -> Codec v -> (k -> v -> a) -> Int -> a -> Field a
mapEntry (Codec k) (Codec v) insert wire current =
    if wire /= 2 then
        skip wire current

    else
        Field (\bound -> locatedEntry k.wire k.read k.zero v.wire v.read v.zero insert bound)


locatedEntry : Int -> (Int -> Read k) -> k -> Int -> (Int -> Read v) -> v -> (k -> v -> a) -> Int -> Read a
locatedEntry keyWire readKey keyZero valueWire readItem valueZero insert bound =
    Wire.varint32 bound
        |> D.andThen
            (\( lengthWidth, length ) ->
                if lengthWidth < 0 then
                    D.succeed (Failed (leaf lengthWidth))

                else if length > bound - lengthWidth then
                    D.succeed (Failed pastEnd)

                else
                    D.loop ( length, ( keyZero, valueZero ) ) (entryStep length keyWire readKey valueWire readItem)
                        |> D.map
                            (\result ->
                                case result of
                                    Ok ( key_, item ) ->
                                        Got (lengthWidth + length) (insert key_ item)

                                    Err failure ->
                                        Failed (Internal.crossed lengthWidth failure)
                            )
            )


{-| A `bool`-keyed map's entry, put in place of any for the same key.
-}
insertBool : Bool -> v -> List ( Bool, v ) -> List ( Bool, v )
insertBool key item entries =
    ( key, item ) :: List.filter (\( k, _ ) -> k /= key) entries


entryStep : Int -> Int -> (Int -> Read k) -> Int -> (Int -> Read v) -> ( Int, ( k, v ) ) -> D.Decoder (Step ( Int, ( k, v ) ) (Result Failure ( k, v )))
entryStep length keyWire readKey valueWire readItem ( remaining, ( key_, item ) as current ) =
    if remaining == 0 then
        D.succeed (Done (Ok current))

    else
        Wire.varint32 remaining
            |> D.andThen
                (\( tagWidth, tag ) ->
                    let
                        start =
                            length - remaining

                        number =
                            Bitwise.shiftRightZfBy 3 tag

                        wire =
                            Bitwise.and 7 tag

                        after got rebuild =
                            case got of
                                Got width next ->
                                    Loop ( remaining - tagWidth - width, rebuild next )

                                Failed failure ->
                                    Done (Err { failure | offset = failure.offset + start + tagWidth })
                    in
                    if tagWidth < 0 then
                        D.succeed (Done (Err { reason = (leaf tagWidth).reason, path = [], offset = start }))

                    else if number == 1 && wire == keyWire then
                        D.map (\got -> after got (\next -> ( next, item ))) (readKey (remaining - tagWidth))

                    else if number == 2 && wire == valueWire then
                        D.map (\got -> after got (\next -> ( key_, next ))) (readItem (remaining - tagWidth))

                    else if number == 0 then
                        D.succeed (Done (Err { reason = InvalidTag, path = [], offset = start }))

                    else if invalidWire wire then
                        D.succeed (Done (Err { reason = InvalidWireType wire, path = [], offset = start }))

                    else
                        D.map (\width -> after (skipped width current) identity) (Wire.skipValue wire (remaining - tagWidth))
                )


skipped : Int -> a -> Got a
skipped width unchanged =
    if width < 0 then
        Failed (leaf width)

    else
        Got width unchanged


{-| Skip a field the message does not know, by its wire type, leaving the
value as it is. A group (wire types 3 and 4) fails at the field's key,
which the message reads before it asks for the field.
-}
skip : Int -> a -> Field a
skip wire unchanged =
    Field (\bound -> D.map (\width -> skipped width unchanged) (Wire.skipValue wire bound))



-- DECODING AN ENUM THAT CAN BE DROPPED


{-| Read an `optional` enum field, or a oneof's enum member, from the enum's
generated number conversions, and set it with the function given. A number
the enum does not declare leaves `current` as it is, as if the field had not
been sent: an `optional` field read so stays `Nothing`, and a oneof keeps the
member read before it.

    2 ->
        Proto.Binary.enumField numberOfPriority numberToPriority (\v -> { value | priority = Just v }) wire value

-}
enumField : (a -> Int) -> (Int -> a) -> (a -> r) -> Int -> r -> Field r
enumField toNumber fromNumber set wire current =
    field (declared toNumber fromNumber) (setDeclared set current) wire current


{-| Read an element of a repeated enum field, or all of a packed run of them,
onto the front of the elements read so far (`existing`), as
[`repeated`](#repeated) does. An element whose number the enum does not
declare is skipped; the others keep their order.
-}
enumRepeated : (a -> Int) -> (Int -> a) -> (List a -> r) -> List a -> Int -> r -> Field r
enumRepeated toNumber fromNumber set existing wire current =
    if wire == 0 then
        enumField toNumber fromNumber (\v -> set (v :: existing)) wire current

    else if wire == 2 then
        case declared toNumber fromNumber of
            Codec { raw } ->
                case raw of
                    Just rawRead ->
                        Field (packed rawRead (\read -> set (prependDeclared read existing)) [])

                    Nothing ->
                        skip wire current

    else
        skip wire current


{-| Read one entry of a map field whose values are an enum, as
[`mapEntry`](#mapEntry) does. An entry whose value's number the enum does not
declare is skipped, leaving `current` as it is; a value left out of the entry
is the zero value, which the enum declares.
-}
enumMapEntry : Codec k -> (a -> Int) -> (Int -> a) -> (k -> a -> r) -> Int -> r -> Field r
enumMapEntry key_ toNumber fromNumber insert wire current =
    mapEntry key_
        (declared toNumber fromNumber)
        (\k read ->
            case read of
                Just v ->
                    insert k v

                Nothing ->
                    current
        )
        wire
        current


{-| An enum's codec for reading alone: `Just` the value of a number the enum
declares, `Nothing` for any other. A number is declared when the value it
reads as is written as that number again, since a number the enum does not
declare reads as the zero value, which is written as 0.
-}
declared : (a -> Int) -> (Int -> a) -> Codec (Maybe a)
declared toNumber fromNumber =
    let
        recognise n =
            let
                number =
                    Wire.signed32 n

                v =
                    fromNumber number
            in
            if toNumber v == number then
                Just v

            else
                Nothing
    in
    scalar 0
        10
        (Wire.fromVarint32 recognise Nothing)
        (\_ -> nothing)
        (\_ -> False)
        (Just (fromNumber 0))


setDeclared : (a -> r) -> r -> Maybe a -> r
setDeclared set current read =
    case read of
        Just v ->
            set v

        Nothing ->
            current


{-| The values read from a packed run, newest first, that are declared, put
in front of `existing`, newest first too.
-}
prependDeclared : List (Maybe a) -> List a -> List a
prependDeclared read existing =
    List.foldl
        (\maybe acc ->
            case maybe of
                Just v ->
                    v :: acc

                Nothing ->
                    acc
        )
        existing
        (List.reverse read)



-- KEEPING UNKNOWN FIELDS
--
-- This section builds on `merge`, `field`, `skip`, `present` and `scalar`
-- and writes no record of its own. Elm's optimized output names record
-- fields by how often every module a program loads uses them, so a new use
-- here would rename fields in every program's bundle, whether or not it
-- keeps unknown fields.


{-| [`merge`](#merge) for a message generated under `unknown_fields=keep`: a
field whose number the message does not declare, or whose wire type its
declaration does not take, is kept in the message's
[unknown fields](Proto-Unknown) rather than skipped, after any it held
already. `wires` gives the wire types a field number takes, as bits (`4` for
a length-delimited field, wire type 2), `0` for a number the message does
not declare; `get` and `set` reach the message's unknown fields.

    mergeLeafBinary : Leaf -> Proto.Binary.Decoder Leaf
    mergeLeafBinary =
        Proto.Binary.mergeKeep "pkg.Leaf"
            (\number ->
                case number of
                    1 ->
                        4

                    _ ->
                        0
            )
            (\value -> value.unknownFields_)
            (\v value -> { name = value.name, unknownFields_ = v })
            (\number wire value ->
                case number of
                    1 ->
                        Proto.Binary.field Proto.Binary.string (\v -> { name = v, unknownFields_ = value.unknownFields_ }) wire value

                    _ ->
                        Proto.Binary.skip wire value
            )
            identity

-}
mergeKeep : String -> (Int -> Int) -> (a -> Proto.Unknown.Fields) -> (Proto.Unknown.Fields -> a -> a) -> (Int -> Int -> a -> Field a) -> (a -> a) -> a -> Decoder a
mergeKeep name wires get set step finish =
    merge name
        (\number wire acc ->
            if Bitwise.and (wires number) (Bitwise.shiftLeftBy wire 1) == 0 then
                keepUnknown get set number wire acc

            else
                step number wire acc
        )
        (\acc -> settleUnknown get set (finish acc))


{-| An unknown field read into the value's unknown fields, newest first; a
group fails, as [`skip`](#skip) fails one.
-}
keepUnknown : (a -> Proto.Unknown.Fields) -> (Proto.Unknown.Fields -> a -> a) -> Int -> Int -> a -> Field a
keepUnknown get set number wire acc =
    let
        add v =
            case get acc of
                InternalUnknown.Fields held ->
                    set (InternalUnknown.Fields (( number, v ) :: held)) acc
    in
    case wire of
        0 ->
            field unknownVarint (\(U64 high low) -> add (Proto.Unknown.Varint high low)) wire acc

        1 ->
            field unknownFixed64 (\(U64 high low) -> add (Proto.Unknown.Fixed64 high low)) wire acc

        2 ->
            field bytes (\text -> add (Proto.Unknown.Delimited text)) wire acc

        5 ->
            field fixed32 (\bits -> add (Proto.Unknown.Fixed32 bits)) wire acc

        _ ->
            skip wire acc


settleUnknown : (a -> Proto.Unknown.Fields) -> (Proto.Unknown.Fields -> a -> a) -> a -> a
settleUnknown get set value_ =
    case get value_ of
        InternalUnknown.Fields [] ->
            value_

        held ->
            set (InternalUnknown.settle held) value_


unknownVarint : Codec U64
unknownVarint =
    scalar 0 10 Wire.varint64 Wire.writeVarint64 (\_ -> False) (U64 0 0)


unknownFixed64 : Codec U64
unknownFixed64 =
    scalar 1 8 Wire.fixed64Read Wire.fixed64Write (\_ -> False) (U64 0 0)


{-| A message's [unknown fields](Proto-Unknown), written after its known ones
in the order they are held: by field number, and in arrival order within one
number.
-}
unknown : Proto.Unknown.Fields -> Encoder
unknown fields =
    case Proto.Unknown.toList fields of
        [] ->
            nothing

        held ->
            E.sequence (List.map writeUnknown held)


writeUnknown : ( Int, Proto.Unknown.Value ) -> Encoder
writeUnknown ( number, v ) =
    case v of
        Proto.Unknown.Varint high low ->
            present unknownVarint number (U64 high low)

        Proto.Unknown.Fixed64 high low ->
            present unknownFixed64 number (U64 high low)

        Proto.Unknown.Fixed32 bits ->
            present fixed32 number bits

        Proto.Unknown.Delimited text ->
            present bytes number text



-- ENCODING A MESSAGE


nothing : Encoder
nothing =
    E.sequence []


{-| A field without presence: left out at its default.
-}
implicit : Codec v -> Int -> v -> Encoder
implicit (Codec c) number v =
    if c.isDefault v then
        nothing

    else
        E.sequence [ Wire.fieldKey number c.wire, c.write v ]


{-| A field with presence: left out when `Nothing`.
-}
optional : Codec v -> Int -> Maybe v -> Encoder
optional codec number maybe =
    case maybe of
        Just v ->
            present codec number v

        Nothing ->
            nothing


{-| A field written whatever its value: a set oneof member.
-}
present : Codec v -> Int -> v -> Encoder
present (Codec c) number v =
    E.sequence [ Wire.fieldKey number c.wire, c.write v ]


{-| A repeated field: packed when its elements are scalars, as proto3
writes them; left out when empty.
-}
list : Codec v -> Int -> List v -> Encoder
list ((Codec c) as codec) number vs =
    case vs of
        [] ->
            nothing

        _ ->
            if c.packable then
                E.sequence [ Wire.fieldKey number 2, Wire.delimited (E.sequence (List.map c.write vs)) ]

            else
                E.sequence (List.map (present codec number) vs)


{-| A repeated scalar field declared `[packed = false]`: one field key per
element; left out when empty.
-}
listUnpacked : Codec v -> Int -> List v -> Encoder
listUnpacked codec number vs =
    E.sequence (List.map (present codec number) vs)


{-| A map field, its entries in the `Dict`'s order, each entry leaving out a
key or value at its default.
-}
dict : Codec k -> Codec v -> Int -> Dict k v -> Encoder
dict k v number entries =
    E.sequence (Dict.foldr (\key_ item acc -> entry k v number key_ item :: acc) [] entries)


{-| A map field with `bool` keys, its `False` entry first.
-}
boolMap : Codec v -> Int -> List ( Bool, v ) -> Encoder
boolMap v number entries =
    let
        ( trues, falses ) =
            List.partition Tuple.first entries
    in
    E.sequence (List.map (\( key_, item ) -> entry bool v number key_ item) (falses ++ trues))


entry : Codec k -> Codec v -> Int -> k -> v -> Encoder
entry k v number key_ item =
    E.sequence [ Wire.fieldKey number 2, Wire.delimited (E.sequence [ implicit k 1 key_, implicit v 2 item ]) ]



-- SCALARS


{-| A 64-bit codec from how the bits are read, given the bytes left, and
written and how they are held; a value the holding cannot hold reads as -3.
-}
wide : Int -> (Int -> D.Decoder ( Int, U64 )) -> (U64 -> Encoder) -> (U64 -> Maybe a) -> (a -> U64) -> a -> Codec a
wide wire read write hold unhold zero =
    scalar wire
        (if wire == 0 then
            10

         else
            8
        )
        (\bound ->
            read bound
                |> D.map
                    (\( width, u ) ->
                        if width < 0 then
                            ( width, zero )

                        else
                            case hold u of
                                Just v ->
                                    ( width, v )

                                Nothing ->
                                    ( -3, zero )
                    )
        )
        (write << unhold)
        ((==) zero)
        zero


{-| `double`. NaN and the infinities travel as their bits; `-0` is left out
as a default, as `0` is.
-}
double : Codec Float
double =
    scalar 1 8 (Wire.fixed 8 0 (D.map (\x -> ( 8, x )) (D.float64 LE))) (E.float64 LE) isZero 0


{-| `float`.
-}
float : Codec Float
float =
    scalar 5 4 (Wire.fixed 4 0 (D.map (\x -> ( 4, x )) (D.float32 LE))) (E.float32 LE) isZero 0


isZero : Float -> Bool
isZero x =
    -- NaN first: `x == 0` alone is true of NaN in some compiled forms.
    not (isNaN x) && x == 0


{-| `int32`, a varint, ten bytes when negative.
-}
int32 : Codec Int
int32 =
    scalar 0 10 (Wire.fromVarint32 Wire.signed32 0) Wire.writeInt32 ((==) 0) 0


{-| `sint32`, zigzag-encoded.
-}
sint32 : Codec Int
sint32 =
    scalar 0
        10
        (Wire.fromVarint32 (\z -> Bitwise.xor (Bitwise.shiftRightZfBy 1 z) (negate (Bitwise.and 1 z))) 0)
        (\n -> Wire.writeVarint32 (Bitwise.shiftRightZfBy 0 (Bitwise.xor (Bitwise.shiftLeftBy 1 n) (Bitwise.shiftRightBy 31 n))))
        ((==) 0)
        0


{-| `sfixed32`, four bytes.
-}
sfixed32 : Codec Int
sfixed32 =
    scalar 5 4 (Wire.fixed 4 0 (D.map (\n -> ( 4, n )) (D.signedInt32 LE))) (E.signedInt32 LE) ((==) 0) 0


{-| `uint32`, a varint.
-}
uint32 : Codec Int
uint32 =
    scalar 0 10 Wire.varint32 Wire.writeVarint32 ((==) 0) 0


{-| `fixed32`, four bytes.
-}
fixed32 : Codec Int
fixed32 =
    scalar 5 4 (Wire.fixed 4 0 (D.map (\n -> ( 4, n )) (D.unsignedInt32 LE))) (E.unsignedInt32 LE) ((==) 0) 0


{-| `int64` held as decimal text.
-}
int64 : Codec String
int64 =
    wide 0 Wire.varint64 Wire.writeVarint64 (Just << Wire.signedText) Wire.fromText "0"


{-| `sint64` held as decimal text.
-}
sint64 : Codec String
sint64 =
    wide 0 (Wire.varint64 >> D.map (Tuple.mapSecond Wire.unzigzag64)) (Wire.writeVarint64 << Wire.zigzag64) (Just << Wire.signedText) Wire.fromText "0"


{-| `sfixed64` held as decimal text.
-}
sfixed64 : Codec String
sfixed64 =
    wide 1 Wire.fixed64Read Wire.fixed64Write (Just << Wire.signedText) Wire.fromText "0"


{-| `uint64` held as decimal text.
-}
uint64 : Codec String
uint64 =
    wide 0 Wire.varint64 Wire.writeVarint64 (Just << Wire.unsignedText) Wire.fromText "0"


{-| `fixed64` held as decimal text.
-}
fixed64 : Codec String
fixed64 =
    wide 1 Wire.fixed64Read Wire.fixed64Write (Just << Wire.unsignedText) Wire.fromText "0"


{-| `int64` as two `Int`s, exact for every value: `( 0, n )` for an `n`
within ±(2^53 − 1), and past that the upper and the lower 32 bits as read,
the upper never 0 there.
-}
int64Split : Codec ( Int, Int )
int64Split =
    wide 0
        Wire.varint64
        Wire.writeVarint64
        (\((U64 high low) as u) ->
            case Wire.toInt64 u of
                Just exact ->
                    Just ( 0, exact )

                Nothing ->
                    Just ( high, low )
        )
        (\( high, low ) ->
            if high == 0 then
                Wire.fromInt64 low

            else
                U64 high low
        )
        ( 0, 0 )


{-| `int64` held as an `Int`, within ±(2^53 − 1).
-}
int64AsInt : Codec Int
int64AsInt =
    wide 0 Wire.varint64 Wire.writeVarint64 Wire.toInt64 Wire.fromInt64 0


{-| `sint64` held as an `Int`.
-}
sint64AsInt : Codec Int
sint64AsInt =
    wide 0 (Wire.varint64 >> D.map (Tuple.mapSecond Wire.unzigzag64)) (Wire.writeVarint64 << Wire.zigzag64) Wire.toInt64 Wire.fromInt64 0


{-| `sfixed64` held as an `Int`.
-}
sfixed64AsInt : Codec Int
sfixed64AsInt =
    wide 1 Wire.fixed64Read Wire.fixed64Write Wire.toInt64 Wire.fromInt64 0


{-| `uint64` held as an `Int`, within 0 to 2^53 − 1.
-}
uint64AsInt : Codec Int
uint64AsInt =
    wide 0 Wire.varint64 Wire.writeVarint64 Wire.toUInt64 Wire.fromInt64 0


{-| `fixed64` held as an `Int`.
-}
fixed64AsInt : Codec Int
fixed64AsInt =
    wide 1 Wire.fixed64Read Wire.fixed64Write Wire.toUInt64 Wire.fromInt64 0


{-| `bool`, any non-zero varint reading as `True`.
-}
bool : Codec Bool
bool =
    scalar 0
        10
        (\bound -> D.map (\( width, U64 high low ) -> ( width, width >= 0 && high + low /= 0 )) (Wire.varint64 bound))
        (\b ->
            if b then
                E.unsignedInt8 1

            else
                E.unsignedInt8 0
        )
        not
        False


{-| `string`, UTF-8. A string whose bytes are not UTF-8 fails the decode,
as proto3 requires.
-}
string : Codec String
string =
    delimitedScalar Wire.utf8String
        (\s -> E.sequence [ Wire.writeVarint32 (E.getStringWidth s), E.string s ])
        String.isEmpty
        ""


{-| `bytes` held as base64 text, as the generated code holds it by default:
read as standard base64 with padding, written from either alphabet.
-}
bytes : Codec String
bytes =
    delimitedScalar
        (Wire.rawBytes >> D.map (Tuple.mapSecond Proto.Bytes.toBase64))
        (\text -> Wire.writeBytes (Maybe.withDefault Proto.Bytes.empty (Proto.Bytes.fromBase64 text)))
        String.isEmpty
        ""


{-| `bytes` held as `Bytes`, under `bytes=bytes`.
-}
bytesAsBytes : Codec Bytes
bytesAsBytes =
    delimitedScalar Wire.rawBytes Wire.writeBytes (\b -> Bytes.width b == 0) Proto.Bytes.empty


{-| An enum, from its generated number conversions: a number it does not
know reads as the conversion gives it, the zero value, as a field without
presence reads it when the value is dropped, or, in code generated with
`unknown_enums=keep`, the number held
([`Proto.Enum.Unrecognized`](Proto-Enum#Unrecognized)), which it writes back.
[`enumField`](#enumField) and the builders beside it read the other
placements.
-}
enum : (a -> Int) -> (Int -> a) -> Codec a
enum toNumber fromNumber =
    scalar 0
        10
        (Wire.fromVarint32 (\n -> fromNumber (Wire.signed32 n)) (fromNumber 0))
        (Wire.writeInt32 << toNumber)
        (\v -> toNumber v == 0)
        (fromNumber 0)



-- MESSAGES


{-| A message field's codec, from the message's generated encoder, its
decoder into a value read before (`mergeNoteBinary`) and its default:
length-delimited, and written whenever present.
-}
embedded : (a -> Encoder) -> (a -> Decoder a) -> a -> Codec a
embedded write into zero =
    let
        readInto existing bound =
            Wire.varint32 bound
                |> D.andThen
                    (\( width, length ) ->
                        if width < 0 then
                            D.succeed (Failed (leaf width))

                        else if length > bound - width then
                            D.succeed (Failed pastEnd)

                        else
                            D.map
                                (\result ->
                                    case result of
                                        Ok v ->
                                            Got (width + length) v

                                        Err failure ->
                                            Failed (Internal.crossed width failure)
                                )
                                (run (into existing) length)
                    )

        name () =
            case into zero of
                Internal.Decoder d ->
                    d.name
    in
    Codec
        { wire = 2
        , read = readInto zero
        , raw = Nothing
        , write = \v -> Wire.delimited (write v)
        , isDefault = \_ -> False
        , zero = zero
        , packable = False
        , writeBody = write
        , readBody = \length -> run (into zero) length
        , readInto = readInto
        , name = name
        }


{-| A field of a message that nests, read one level deeper than the message
holding it, which nests too: [`embedded`](#embedded), from the nesting depth
of the message holding it (the outermost message is at 1) and the message's
merge given the depth its own fields are read at. A field read
past 100 levels fails with [`TooDeep`](Proto-Error#Reason), as protobuf
implementations refuse a message nested past 100 levels; writing is not
limited.

    Proto.Binary.recursive depth encodeNode_Binary mergeNestedNode_Binary (Node_ defaultNode)

-}
recursive : Int -> (a -> Encoder) -> (Int -> a -> Decoder a) -> a -> Codec a
recursive depth write into zero =
    if depth < Depth.limit then
        embedded write (into (depth + 1)) zero

    else
        tooDeep write zero


{-| The merge at a depth of a message on a cycle, the outermost message at 1,
from the merge `build` makes for a depth. `memo build` makes the
merges for depths 1 to 100 once, so applied in a top-level value, as
generated code applies it, it makes them once per program, and a read looks
its merge up. Past 100 the merge is made when asked for, and each field it
reads at a depth fails with [`TooDeep`](Proto-Error#Reason).

    mergeNestedNodeBinary =
        Proto.Binary.memo (\depth -> Proto.Binary.merge ...)

-}
memo : (Int -> a -> Decoder a) -> Int -> a -> Decoder a
memo build =
    let
        table =
            Array.initialize Depth.limit (\index -> build (index + 1))
    in
    \depth ->
        case Array.get (depth - 1) table of
            Just merge_ ->
                merge_

            Nothing ->
                build depth


{-| A message field read one level past the depth limit: it fails without
reading, and writes as [`embedded`](#embedded) does.
-}
tooDeep : (a -> Encoder) -> a -> Codec a
tooDeep write zero =
    let
        failure =
            { reason = TooDeep, path = [], offset = 0 }

        deep =
            D.succeed (Failed failure)
    in
    Codec
        { wire = 2
        , read = \_ -> deep
        , raw = Nothing
        , write = \v -> Wire.delimited (write v)
        , isDefault = \_ -> False
        , zero = zero
        , packable = False
        , writeBody = write
        , readBody = \_ -> D.succeed (Err failure)
        , readInto = \_ _ -> deep
        , name = \_ -> ""
        }


{-| The encoder of a whole message from its codec, for a well-known type
a method takes: `messageEncoder Proto.Binary.empty`.
-}
messageEncoder : Codec a -> a -> Encoder
messageEncoder (Codec c) =
    c.writeBody


{-| The decoder of a whole message from its codec, for a well-known type a
method answers.
-}
messageDecoder : Codec a -> Decoder a
messageDecoder (Codec c) =
    Internal.make (c.name ()) c.readBody



-- WELL-KNOWN TYPES


{-| `google.protobuf.Timestamp`, exact: the seconds and nanoseconds are held
as the wire carries them, neither normalised nor clamped, and written back
as held, so a timestamp a peer wrote that is not valid survives a read and a
write unchanged
([`Proto.Timestamp.isValid`](Proto-Timestamp#isValid) says whether it is).
One that arrives twice is merged field by field, as protobuf merges any
message: the seconds or the nanoseconds the later one carries replace the
earlier one's. Seconds outside ±(2^53 − 1), which an Elm `Int` does not hold
exactly, are held exactly too and written back as read;
[`Proto.Timestamp.toSecondsAndNanos`](Proto-Timestamp#toSecondsAndNanos)
gives the nearest `Int` for them.
-}
timestamp : Codec Timestamp
timestamp =
    embedded writeTimestamp timestampInto (InternalTimestamp.Timestamp { seconds = 0, nanos = 0, wideHigh = 0 })


timestampInto : Timestamp -> Decoder Timestamp
timestampInto existing =
    wellKnown "google.protobuf.Timestamp" existing timestampStep identity


{-| A `Timestamp`'s fields: `seconds` (1), all 64 bits of them, and `nanos`
(2).
-}
timestampStep : Int -> Int -> Timestamp -> Field Timestamp
timestampStep number wire ((InternalTimestamp.Timestamp parts) as held) =
    case number of
        1 ->
            field int64Split (\seconds -> InternalTimestamp.fromWireSeconds seconds held) wire held

        2 ->
            field int32 (\v -> InternalTimestamp.Timestamp { parts | nanos = v }) wire held

        _ ->
            skip wire held


{-| A well-known type's decoder from its full name, the value it starts
from, its step and how its fields become its value.
-}
wellKnown : String -> b -> (Int -> Int -> b -> Field b) -> (b -> a) -> Decoder a
wellKnown name start step finish =
    Internal.make name (message name start step identity >> D.map (Result.map finish))


writeTimestamp : Timestamp -> Encoder
writeTimestamp ((InternalTimestamp.Timestamp parts) as held) =
    E.sequence [ implicit int64Split 1 (InternalTimestamp.wireSeconds held), implicit int32 2 parts.nanos ]


{-| `google.protobuf.Duration`, exact: the seconds and nanoseconds are held
as the wire carries them, neither normalised nor clamped, and written back
as held, so a duration a peer wrote that is not valid survives a read and a
write unchanged
([`Proto.Duration.isValid`](Proto-Duration#isValid) says whether it is).
One that arrives twice is merged field by field: the seconds or the
nanoseconds the later one carries replace the earlier one's. Seconds
outside ±(2^53 − 1), which an Elm `Int` does not hold exactly, are held
exactly too and written back as read;
[`Proto.Duration.toSecondsAndNanos`](Proto-Duration#toSecondsAndNanos) gives
the nearest `Int` for them.
-}
duration : Codec Duration
duration =
    embedded writeDuration durationInto (InternalDuration.Duration { seconds = 0, nanos = 0, wideHigh = 0 })


durationInto : Duration -> Decoder Duration
durationInto existing =
    wellKnown "google.protobuf.Duration" existing durationStep identity


{-| A `Duration`'s fields: `seconds` (1), all 64 bits of them, and `nanos`
(2).
-}
durationStep : Int -> Int -> Duration -> Field Duration
durationStep number wire ((InternalDuration.Duration parts) as held) =
    case number of
        1 ->
            field int64Split (\seconds -> InternalDuration.fromWireSeconds seconds held) wire held

        2 ->
            field int32 (\v -> InternalDuration.Duration { parts | nanos = v }) wire held

        _ ->
            skip wire held


writeDuration : Duration -> Encoder
writeDuration ((InternalDuration.Duration parts) as held) =
    E.sequence [ implicit int64Split 1 (InternalDuration.wireSeconds held), implicit int32 2 parts.nanos ]


{-| `google.protobuf.FieldMask` as its paths, proto field names as the
binary form carries them. One that arrives twice adds its paths after the
earlier one's.
-}
fieldMask : Codec FieldMask
fieldMask =
    embedded (list string 1)
        (merge "google.protobuf.FieldMask"
            (\number wire paths ->
                if number == 1 then
                    repeated string identity paths wire paths

                else
                    skip wire paths
            )
            List.reverse
        )
        []


{-| `google.protobuf.Empty` as `()`.
-}
empty : Codec ()
empty =
    embedded (\() -> nothing) (merge "google.protobuf.Empty" (\_ wire acc -> skip wire acc) identity) ()


{-| `google.protobuf.Struct` as its members. One that arrives twice adds its
members to the earlier one's, a member of the same name replacing the
earlier.
-}
struct : Codec Struct
struct =
    structCodec ()


{-| `google.protobuf.ListValue` as its elements. One that arrives twice adds
its elements after the earlier one's.
-}
listValue : Codec ListValue
listValue =
    listCodec ()


{-| `google.protobuf.Value`: an object's members are written in key order.
One with no kind set reads as `ValueKindNotSet`, which is written back as
that, the empty message. One that arrives twice replaces the earlier, unless
both hold an object,
whose members are then merged as `struct`'s, or both a list, whose elements
are then added after the earlier ones, as protobuf merges a oneof's message
member.
-}
value : Codec Value
value =
    valueCodec ()


{-| The codecs of the three types that hold each other, built on use, since
Elm's values cannot refer to themselves. A `Struct` or a `ListValue` is one
level of nesting, as an object or an array is in JSON; a `Value` is none.
-}
structCodec : () -> Codec Struct
structCodec () =
    embedded writeStruct (structInto 1) Dict.empty


listCodec : () -> Codec ListValue
listCodec () =
    embedded writeList (listInto 1) []


valueCodec : () -> Codec Value
valueCodec () =
    embedded writeValue (valueInto 0) ValueKindNotSet


{-| A `Struct`, a `ListValue` or a `Value` read as a field of a message at
`depth`, as a message that nests reads one: the object or array is one level
deeper.
-}
nestedStruct : Int -> Codec Struct
nestedStruct depth =
    recursive depth writeStruct structInto Dict.empty


{-| [`nestedStruct`](#nestedStruct) for a `ListValue`.
-}
nestedListValue : Int -> Codec ListValue
nestedListValue depth =
    recursive depth writeList listInto []


{-| [`nestedStruct`](#nestedStruct) for a `Value`, which is no level of its own.
-}
nestedValue : Int -> Codec Value
nestedValue depth =
    embedded writeValue (valueInto depth) ValueKindNotSet


structInto : Int -> Struct -> Decoder Struct
structInto depth =
    merge "google.protobuf.Struct"
        (\number wire members ->
            if number == 1 then
                mapEntry string (nestedValue depth) (\k v -> Dict.insert k v members) wire members

            else
                skip wire members
        )
        identity


writeStruct : Struct -> Encoder
writeStruct members =
    dict string (valueCodec ()) 1 members


listInto : Int -> ListValue -> Decoder ListValue
listInto depth =
    merge "google.protobuf.ListValue"
        (\number wire items ->
            if number == 1 then
                repeated (nestedValue depth) identity items wire items

            else
                skip wire items
        )
        List.reverse


writeList : ListValue -> Encoder
writeList items =
    list (valueCodec ()) 1 items


valueInto : Int -> Value -> Decoder Value
valueInto depth =
    merge "google.protobuf.Value"
        (\number wire current ->
            case number of
                1 ->
                    field int32 (\_ -> ValueNull) wire current

                2 ->
                    field double ValueNumber wire current

                3 ->
                    field string ValueString wire current

                4 ->
                    field bool ValueBool wire current

                5 ->
                    fieldInto (nestedStruct depth)
                        (case current of
                            ValueStruct members ->
                                Just members

                            _ ->
                                Nothing
                        )
                        ValueStruct
                        wire
                        current

                6 ->
                    fieldInto (nestedListValue depth)
                        (case current of
                            ValueList items ->
                                Just items

                            _ ->
                                Nothing
                        )
                        ValueList
                        wire
                        current

                _ ->
                    skip wire current
        )
        identity


writeValue : Value -> Encoder
writeValue v =
    case v of
        ValueNull ->
            present int32 1 0

        ValueNumber x ->
            present double 2 x

        ValueString s ->
            present string 3 s

        ValueBool b ->
            present bool 4 b

        ValueStruct members ->
            present (structCodec ()) 5 members

        ValueList items ->
            present (listCodec ()) 6 items

        ValueKindNotSet ->
            nothing


{-| `google.protobuf.Any`, holding the packed message's binary, which
[`Proto.Any.unpack`](Proto-Any#unpack) decodes. One held as JSON alone,
which a [lenient](Proto-Registry#lenient) registry reads, is written as its
type URL alone: its message is lost ([`Proto.Any.bytes`](Proto-Any#bytes)
tells it first). One that arrives twice is merged field by field: the type
URL or the value the later one carries replaces the earlier one's.
-}
any : Codec Any
any =
    embedded writeAny anyInto InternalAny.empty


anyInto : Any -> Decoder Any
anyInto (InternalAny.Any start payload) =
    wellKnown "google.protobuf.Any"
        ( start, Maybe.withDefault "" (InternalAny.base64Of payload) )
        (\number wire ( url, current ) ->
            case number of
                1 ->
                    field string (\v -> ( v, current )) wire ( url, current )

                2 ->
                    field bytes (\v -> ( url, v )) wire ( url, current )

                _ ->
                    skip wire ( url, current )
        )
        (\( url, current ) -> InternalAny.Any url (InternalAny.Binary current))


writeAny : Any -> Encoder
writeAny (InternalAny.Any url payload) =
    -- An `Any` held as JSON alone has no binary to write: its type URL is
    -- written alone.
    E.sequence [ implicit string 1 url, implicit bytes 2 (Maybe.withDefault "" (InternalAny.base64Of payload)) ]


wrapper : String -> Codec v -> Codec v
wrapper name ((Codec c) as inner) =
    embedded (implicit inner 1)
        (merge name
            (\number wire current ->
                if number == 1 then
                    field inner identity wire current

                else
                    skip wire current
            )
            identity
        )
        c.zero


{-| `google.protobuf.DoubleValue` as its `Float`.
-}
doubleValue : Codec Float
doubleValue =
    wrapper "google.protobuf.DoubleValue" double


{-| `google.protobuf.FloatValue` as its `Float`.
-}
floatValue : Codec Float
floatValue =
    wrapper "google.protobuf.FloatValue" float


{-| `google.protobuf.Int64Value` as decimal text.
-}
int64Value : Codec String
int64Value =
    wrapper "google.protobuf.Int64Value" int64


{-| `google.protobuf.Int64Value` as an `Int`.
-}
int64ValueAsInt : Codec Int
int64ValueAsInt =
    wrapper "google.protobuf.Int64Value" int64AsInt


{-| `google.protobuf.UInt64Value` as decimal text.
-}
uint64Value : Codec String
uint64Value =
    wrapper "google.protobuf.UInt64Value" uint64


{-| `google.protobuf.UInt64Value` as an `Int`.
-}
uint64ValueAsInt : Codec Int
uint64ValueAsInt =
    wrapper "google.protobuf.UInt64Value" uint64AsInt


{-| `google.protobuf.Int32Value` as its `Int`.
-}
int32Value : Codec Int
int32Value =
    wrapper "google.protobuf.Int32Value" int32


{-| `google.protobuf.UInt32Value` as its `Int`.
-}
uint32Value : Codec Int
uint32Value =
    wrapper "google.protobuf.UInt32Value" uint32


{-| `google.protobuf.BoolValue` as its `Bool`.
-}
boolValue : Codec Bool
boolValue =
    wrapper "google.protobuf.BoolValue" bool


{-| `google.protobuf.StringValue` as its `String`.
-}
stringValue : Codec String
stringValue =
    wrapper "google.protobuf.StringValue" string


{-| `google.protobuf.BytesValue` as base64 text.
-}
bytesValue : Codec String
bytesValue =
    wrapper "google.protobuf.BytesValue" bytes


{-| `google.protobuf.BytesValue` as `Bytes`.
-}
bytesValueAsBytes : Codec Bytes
bytesValueAsBytes =
    wrapper "google.protobuf.BytesValue" bytesAsBytes
