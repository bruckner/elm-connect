module Live.Codec exposing (empty, entry, registry)

{-| The dispatch tables' entries. The bindings are generated with the
default `codec=both`, so a generated call is free in its codec: an entry has
it as a JSON call and as a protobuf binary one, and sends an envelope in the
codec it names.
-}

import Connectrpc.Conformance.V1
import Json.Decode exposing (Decoder)
import Json.Encode
import Live.Call exposing (Entry)
import Notes.V1
import Proto.Any
import Proto.Bytes
import Proto.ErrorDetails
import Proto.Internal.Registry
import Proto.Message exposing (Message)
import Proto.Registry exposing (Registry)
import Proto.WellKnown
import Routes.V1
import Rpc


{-| The entry for a method, from its generated call function, given twice
(an argument holds one type, so one is taken at each codec), its request's
decoder and its response's typed value: the response is written as its
protobuf binary, and as the proto3 JSON the registries convert that to.
-}
entry : (req -> Rpc.Call Rpc.Json req res) -> (req -> Rpc.Call Rpc.Binary req res) -> Decoder req -> Message res -> Entry msg
entry toJsonCall toBinaryCall decoder message =
    Live.Call.entryWith { json = Just toJsonCall, binary = Just toBinaryCall }
        decoder
        { response =
            \response ->
                let
                    packed =
                        Proto.Any.pack message response
                in
                [ ( "ok"
                  , Proto.Internal.Registry.anyToJson registry packed
                        |> Result.withDefault Json.Encode.null
                  )
                , ( "okBinary", Json.Encode.string (Proto.Any.bytes packed |> Maybe.map Proto.Bytes.toBase64 |> Maybe.withDefault "") )
                ]
        , detail = Live.Call.detailWith (Proto.Registry.union Proto.ErrorDetails.registry registry)
        }



-- region registry


{-| Every type the build's packages hold, and the well-known types: what an
application calling these services gives its client, and the runner's
`"registry": "build"`. It holds no `google.rpc` error detail.
-}
registry : Registry
registry =
    Proto.Registry.unionAll
        [ Notes.V1.registry
        , Routes.V1.registry
        , Connectrpc.Conformance.V1.registry
        , Proto.WellKnown.registry
        ]



-- endregion registry


{-| `google.protobuf.Empty`'s typed value.
-}
empty : Message ()
empty =
    Proto.WellKnown.empty
