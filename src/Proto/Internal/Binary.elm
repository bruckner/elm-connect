module Proto.Internal.Binary exposing (Decoder(..), Failure, crossed, make, run, runBase64)

{-| The binary decoder type and what runs one, below every module that needs
them: `Proto.Binary` builds decoders and aliases the type,
`Proto.Internal.Message` holds a message's, and `Proto.Message`, `Proto.Any`
and `Proto.Registry` run it (`run`, `runBase64`). Each imports this module, so
the modules that hold a message's codecs and the wire format's module do not
import one another. It also keeps what the package needs of a decoder and
`Proto.Binary` does not expose: the constructor, `make`, `Failure`,
`crossed` and `runBase64`.

A decoder has one reader, which reads once. It is bounded at every step by
the region it is in (the input, a message, a packed run, a map entry), so it
never reads past it, and when the bytes are not the message it says why and
where, building the report as the failure unwinds.

-}

import Bytes exposing (Bytes)
import Bytes.Decode
import Proto.Bytes
import Proto.Error exposing (Reason(..))


{-| A message decoder: the message's full name and its reader, given the
number of bytes the message occupies. `fast` is the same reader with the
report dropped, for code that asks only whether bytes decode; build both
with [`make`](#make).
-}
type Decoder a
    = Decoder
        { name : String
        , fast : Int -> Bytes.Decode.Decoder a
        , located : Int -> Bytes.Decode.Decoder (Result Failure a)
        }


{-| A failure while it unwinds: its reason, the fields it is in (message
name and field number, outermost first) and its offset from the start of
the region it has unwound to.

While a failure unwinds, `Truncated` means a read past the end of the
region being read; whether that is the end of the input or of a region the
input holds whole is known only once the failure leaves the region
([`crossed`](#crossed)) or reaches the top.

It is a `Proto.Error.Binary` without the message's name, which belongs to
the decoder that was run and which [`run`](#run) adds once the failure
reaches the top.

-}
type alias Failure =
    { reason : Reason
    , path : List ( String, Int )
    , offset : Int
    }


{-| A message decoder from its full name and its reader.
-}
make : String -> (Int -> Bytes.Decode.Decoder (Result Failure a)) -> Decoder a
make name located =
    Decoder
        { name = name
        , fast =
            \width ->
                Bytes.Decode.andThen
                    (\result ->
                        case result of
                            Ok value ->
                                Bytes.Decode.succeed value

                            Err _ ->
                                Bytes.Decode.fail
                    )
                    (located width)
        , located = located
        }


{-| A failure leaving a length-delimited region that started `base` bytes
into the enclosing one: a read past the region's end is a `LengthOverrun`,
since the enclosing region held all of it.
-}
crossed : Int -> Failure -> Failure
crossed base failure =
    { reason =
        if failure.reason == Truncated then
            LengthOverrun

        else
            failure.reason
    , path = failure.path
    , offset = failure.offset + base
    }


{-| A whole input decoded as one message. The reader never reads past the
input, so elm/bytes never fails it; were it to, the report says
`Unlocated`, a bug.
-}
run : Decoder a -> Bytes -> Result Proto.Error.Binary a
run (Decoder d) input =
    case Bytes.Decode.decode (d.located (Bytes.width input)) input of
        Just (Ok value) ->
            Ok value

        Just (Err failure) ->
            Err
                { typeName = d.name
                , reason = failure.reason
                , path = failure.path
                , offset = failure.offset
                }

        Nothing ->
            Err { typeName = d.name, reason = Unlocated, path = [], offset = 0 }


{-| A message from its binary as base64 text, as an `Any` holds it. An `Any`
holds only base64 its own code wrote or checked, so text that is not base64
is a bug here, and reads as `Unlocated`.
-}
runBase64 : Decoder a -> String -> Result Proto.Error.Binary a
runBase64 ((Decoder d) as decoder) base64 =
    case Proto.Bytes.fromBase64 base64 of
        Just input ->
            run decoder input

        Nothing ->
            Err { typeName = d.name, reason = Unlocated, path = [], offset = 0 }
