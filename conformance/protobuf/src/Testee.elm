port module Testee exposing (main)

{-| The protobuf conformance suite's testee, for `conformance_test_runner`
(protocolbuffers/protobuf `conformance/`), driven by `testee.mjs`: each
request on `requests` is a `protobuf_test_messages.proto3.TestAllTypesProto3`
in protobuf binary (base64) or proto3 JSON, read with the generated decoders
and written back in the format asked for with the generated encoders,
answered on `responses`. The test messages are generated under `codec=both`,
so an `Any` holds its message's binary, and is read from and written to
proto3 JSON through the generation's registry, the test messages' and the
well-known types': one of a type it lacks fails to parse, and to serialize.

They are generated twice, as the suite's JSON categories ask for two
readings of a name the schema does not have, an object key or an enum value
name: under `unknown_json_fields=reject` ([`rejecting`](#rejecting)) for a plain
JSON test, which expects a parser's default, failing on it, and under the
default, `unknown_json_fields=ignore` ([`ignoring`](#ignoring)), for an
ignore-unknown test, which expects it skipped, and for every request whose
input is protobuf binary. A request is read and written back by one
generation.

The other formats (JSPB, text) and the other message types (proto2,
editions) are answered `skipped`. The answer dispatches on the output format
and `read` on the input format.

-}

import Bytes.Encode
import Ignore.ProtobufTestMessages.Proto3 as Ignore
import Json.Decode
import Json.Encode
import Proto.Binary
import Proto.Bytes
import Proto.Error
import Proto.Json.Encode
import Proto.Registry exposing (Registry)
import Proto.WellKnown
import Reject.ProtobufTestMessages.Proto3 as Reject


{-| One generation of the test messages: the codecs of `TestAllTypesProto3`,
and the types an `Any` of the suite's may hold, the generated package's own
messages and the well-known types, which a generated registry leaves out.
-}
type alias Generation message =
    { registry : Registry
    , decodeJson : Registry -> Json.Decode.Decoder message
    , encodeJson : message -> Proto.Json.Encode.Encoder Proto.Error.Error
    , decodeBinary : Proto.Binary.Decoder message
    , encodeBinary : message -> Bytes.Encode.Encoder
    }


ignoring : Generation Ignore.TestAllTypesProto3
ignoring =
    { registry = Proto.Registry.unionAll [ Ignore.registry, Proto.WellKnown.registry ]
    , decodeJson = Ignore.decodeTestAllTypesProto3With
    , encodeJson = Ignore.encodeTestAllTypesProto3
    , decodeBinary = Ignore.decodeTestAllTypesProto3Binary
    , encodeBinary = Ignore.encodeTestAllTypesProto3Binary
    }


rejecting : Generation Reject.TestAllTypesProto3
rejecting =
    { registry = Proto.Registry.unionAll [ Reject.registry, Proto.WellKnown.registry ]
    , decodeJson = Reject.decodeTestAllTypesProto3With
    , encodeJson = Reject.encodeTestAllTypesProto3
    , decodeBinary = Reject.decodeTestAllTypesProto3Binary
    , encodeBinary = Reject.encodeTestAllTypesProto3Binary
    }


port requests : (Request -> msg) -> Sub msg


port responses : { id : Int, kind : String, payload : String } -> Cmd msg


{-| One request, as `testee.mjs` reads it: the input's format (`protobuf`,
`json` or another) and payload (base64 for `protobuf`), the output's format,
the message's full name, and the test's category (`json`,
`jsonIgnoreUnknown`, `binary` or another).
-}
type alias Request =
    { id : Int
    , messageType : String
    , inputFormat : String
    , payload : String
    , outputFormat : String
    , category : String
    }


main : Program () () Request
main =
    Platform.worker
        { init = \() -> ( (), Cmd.none )
        , update = \request () -> ( (), responses (answer request) )
        , subscriptions = \() -> requests identity
        }


{-| The answer of the generation the request's input and category ask for.
-}
answer : Request -> { id : Int, kind : String, payload : String }
answer request =
    if request.inputFormat == "json" && request.category /= "jsonIgnoreUnknown" then
        answerWith rejecting request

    else
        answerWith ignoring request


answerWith : Generation message -> Request -> { id : Int, kind : String, payload : String }
answerWith generation request =
    let
        reply kind payload =
            { id = request.id, kind = kind, payload = payload }
    in
    if request.messageType /= "protobuf_test_messages.proto3.TestAllTypesProto3" then
        reply "skipped" ("message type " ++ request.messageType)

    else
        case request.outputFormat of
            "json" ->
                case read generation request of
                    Err ( kind, problem ) ->
                        reply kind problem

                    Ok message ->
                        case Proto.Json.Encode.encodeWith generation.registry (generation.encodeJson message) of
                            Ok json ->
                                reply "json" (Json.Encode.encode 0 json)

                            Err problem ->
                                reply "serializeError" (Proto.Error.toString problem)

            "protobuf" ->
                case read generation request of
                    Err ( kind, problem ) ->
                        reply kind problem

                    Ok message ->
                        reply "protobuf" (Proto.Bytes.toBase64 (Proto.Binary.encode generation.encodeBinary message))

            other ->
                reply "skipped" ("output format " ++ other)


read : Generation message -> Request -> Result ( String, String ) message
read generation request =
    case request.inputFormat of
        "protobuf" ->
            case Proto.Bytes.fromBase64 request.payload of
                Just input ->
                    Proto.Binary.decode generation.decodeBinary input
                        |> Result.mapError (\problem -> ( "parseError", Proto.Error.toString (Proto.Error.BadBinary problem) ))

                Nothing ->
                    Err ( "parseError", "the payload is not base64" )

        "json" ->
            Json.Decode.decodeString (generation.decodeJson generation.registry) request.payload
                |> Result.mapError (\problem -> ( "parseError", Json.Decode.errorToString problem ))

        other ->
            Err ( "skipped", "input format " ++ other )
