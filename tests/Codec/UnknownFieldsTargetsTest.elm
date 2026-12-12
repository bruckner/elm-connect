module Codec.UnknownFieldsTargetsTest exposing (suite)

{-| A tree of messages that keep and drop unknown fields by target
(`Generated.Codec.MixedKeep.*`, generated under `unknown_fields=keep` with
`codec.v1.Outer` targeted `drop` and `codec.v1.Outer.Inner` targeted
`keep`), read from protobuf binary carrying a field its schema does not know
at every level and written back: each message keeps or drops its own,
whatever the messages holding it do.
-}

import Expect
import Generated.Codec.MixedKeep.Codec.V1 as MixedKeep
import Octets exposing (fromHex, toHex)
import Proto.Binary
import Proto.Error
import Test exposing (Test, describe, test)


{-| An `Everything` holding an `Outer` holding an `Inner`, each followed by
field 1000 as a varint, which none declares: `Everything` writes `03`,
`Outer` `02` and `Inner` `01`.
-}
tree : { everything : String, outer : String, inner : String } -> String
tree unknown =
    let
        inner =
            "120178" ++ "c03e" ++ unknown.inner

        outer =
            "1206" ++ inner ++ "c03e" ++ unknown.outer
    in
    "3a0b" ++ outer ++ "c03e" ++ unknown.everything


read : String -> Result Proto.Error.Binary MixedKeep.Everything
read hex =
    Proto.Binary.decode MixedKeep.decodeEverythingBinary (fromHex hex)


suite : Test
suite =
    describe "unknown_fields targets"
        [ test "a kept message writes its unknown fields back, a dropped one does not, at every level" <|
            \_ ->
                read (tree { everything = "03", outer = "02", inner = "01" })
                    |> Result.map (Proto.Binary.encode MixedKeep.encodeEverythingBinary >> toHex)
                    |> Expect.equal (Ok ("3a08" ++ "1206" ++ "120178c03e01" ++ "c03e03"))
        , test "== sees the unknown fields of kept messages only" <|
            \_ ->
                let
                    base =
                        read (tree { everything = "03", outer = "02", inner = "01" })
                in
                Expect.equal
                    [ read (tree { everything = "03", outer = "09", inner = "01" }) == base
                    , read (tree { everything = "03", outer = "02", inner = "09" }) == base
                    , read (tree { everything = "09", outer = "02", inner = "01" }) == base
                    ]
                    [ True, False, False ]
        ]
