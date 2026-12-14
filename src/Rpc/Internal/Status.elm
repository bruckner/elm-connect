module Rpc.Internal.Status exposing (answerOf, bodyProblem, bytesFailure, canonicalBase64, completeDetails, connectStated, everyForm, failure, grpcHeaders, otherFailure, ownForms, transcodeStated, unregisteredDetails)

{-| A failure's status as an `Rpc.Error`, from a Connect error body, a
`google.rpc.Status` body, or gRPC status headers and trailers. Not exposed.
Every protocol module (`Rpc.Internal.Connect`, `Rpc.Internal.Transcode`,
`Rpc.Internal.GrpcWeb`) reaches it for an answer that is not its success,
reading the forms its protocol holds (`Rpc.Internal.Protocol.Forms`): its own
([`ownForms`](#ownForms)), or every form ([`everyForm`](#everyForm)), which
`Rpc.Protocol.withForeignErrors` installs, so that a program that never names
it carries no reader of another protocol's form. `Rpc.readStringResponse` and
`Rpc.readBytesResponse` reach `otherFailure` and `bytesFailure` for the arm a
call's codec rules out.
-}

import Bytes exposing (Bytes)
import Http
import Json.Decode exposing (Decoder, Value)
import Proto.Any exposing (Any)
import Proto.Error
import Proto.Internal.Any
import Proto.Internal.JsonError as JsonError
import Proto.Internal.Percent as Percent
import Proto.Internal.Registry
import Proto.Json.Decode
import Proto.Registry exposing (Registry)
import Rpc.Body
import Rpc.Code as Code exposing (Code)
import Rpc.Error as Error exposing (Error)
import Rpc.Internal.Envelope as Envelope
import Rpc.Internal.Protocol exposing (Stated)
import Rpc.Response exposing (Response)


{-| The error of a binary answer read as a failure in the forms `stated`
reads: its body as UTF-8 text, which a failure's JSON is.
-}
bytesFailure : Stated -> Http.Response Bytes -> Error
bytesFailure stated answer =
    case answer of
        Http.GoodStatus_ metadata raw ->
            failure stated metadata (Envelope.bytesText raw)

        Http.BadStatus_ metadata raw ->
            failure stated metadata (Envelope.bytesText raw)

        Http.BadUrl_ _ ->
            unreadableUrl

        Http.Timeout_ ->
            Error.timeout

        Http.NetworkError_ ->
            Error.networkError


{-| The error of an answer that is not a protocol's success, read in the
forms `stated` reads.
-}
otherFailure : Stated -> Http.Response String -> Error
otherFailure stated answer =
    case answer of
        Http.GoodStatus_ metadata raw ->
            failure stated metadata raw

        Http.BadStatus_ metadata raw ->
            failure stated metadata raw

        Http.BadUrl_ _ ->
            unreadableUrl

        Http.Timeout_ ->
            Error.timeout

        Http.NetworkError_ ->
            Error.networkError


{-| A URL elm/http could not send to. The message prints no URL, which may
hold credentials or, over Connect's GET, the request.
-}
unreadableUrl : Error
unreadableUrl =
    Error.badCall Code.Internal "bad URL: the browser could not read it"


{-| An answer as an error keeps it.
-}
answerOf : Http.Metadata -> String -> Response
answerOf metadata raw =
    { url = metadata.url
    , statusCode = metadata.statusCode
    , statusText = metadata.statusText
    , headers = metadata.headers
    , body = Rpc.Body.text raw
    }


{-| The error a failed answer stands for: the status `stated` reads from it,
or failing that an error that states no status, its code inferred from the
HTTP status as the Connect protocol says. The answer is kept whichever it is.
-}
failure : Stated -> Http.Metadata -> String -> Error
failure stated metadata raw =
    case stated metadata raw of
        Just error ->
            error

        Nothing ->
            Error.fromResponse (answerOf metadata raw)


{-| A protocol's own forms alone.
-}
ownForms : Stated -> Stated
ownForms own =
    own


{-| Every form, in this order: a Connect error body, a `google.rpc.Status`
body, the protocol's own reading, and the `grpc-status` and `grpc-message`
headers. The protocol's own reading comes before the plain headers, so that
one that reads the headers more fully than they do keeps doing so.
-}
everyForm : Stated -> Stated
everyForm own metadata raw =
    case Json.Decode.decodeString (Json.Decode.oneOf [ connectBody metadata.statusCode, statusBody ]) raw of
        Ok read ->
            Just (Error.fromStatus read (answerOf metadata raw))

        Err _ ->
            case own metadata raw of
                Just error ->
                    Just error

                Nothing ->
                    grpcHeaders metadata raw


{-| Connect's own form: a Connect error body.
-}
connectStated : Stated
connectStated metadata raw =
    Json.Decode.decodeString (connectBody metadata.statusCode) raw
        |> Result.toMaybe
        |> Maybe.map (\read -> Error.fromStatus read (answerOf metadata raw))


{-| Transcoding's own forms, both of which transcoders send: a
`google.rpc.Status` body, or the `grpc-status` and `grpc-message` headers.
-}
transcodeStated : Stated
transcodeStated metadata raw =
    case Json.Decode.decodeString statusBody raw of
        Ok read ->
            Just (Error.fromStatus read (answerOf metadata raw))

        Err _ ->
            grpcHeaders metadata raw


{-| The `grpc-status` and `grpc-message` headers: the message
percent-decoded, or the status text when there is none; no details.
gRPC-Web's own form on an answer that is not a gRPC-Web success.
-}
grpcHeaders : Stated
grpcHeaders metadata raw =
    Envelope.header "grpc-status" metadata
        |> Maybe.andThen (String.trim >> String.toInt)
        |> Maybe.map
            (\number ->
                let
                    answer =
                        answerOf metadata raw
                in
                Error.fromStatus
                    { code = fromGrpc number
                    , message =
                        Envelope.header "grpc-message" metadata
                            |> Maybe.map (\text -> Percent.percentDecode text |> Maybe.withDefault text)
                            |> Maybe.withDefault (Error.message (Error.fromResponse answer))
                    , details = []
                    , source = Error.GrpcHeaders
                    }
                    answer
            )


{-| A status as a body or the headers state it.
-}
type alias Status =
    { code : Code
    , message : String
    , details : List (Result Proto.Error.Error Any)
    , source : Error.Source
    }


fromGrpc : Int -> Code
fromGrpc number =
    Code.fromInt number |> Maybe.withDefault Code.Unknown


{-| A `google.rpc.Status` body: an integer `code`, an optional `message` and
optional `details`. Its details are proto3 JSON, which only the client's
registry reads ([`completeDetails`](#completeDetails)), so they are read
there.
-}
statusBody : Decoder Status
statusBody =
    Json.Decode.map2 (\number text -> { code = fromGrpc number, message = text, details = [], source = Error.StatusBody })
        (Json.Decode.field "code" Json.Decode.int)
        (optional "message" Json.Decode.string "")


{-| A Connect error body on an answer of HTTP status `status`: its `code`, an
optional `message` and optional `details`. A code the protocol names is the
error's. Without one the code is the status's, as the protocol tells a client
to infer it and connect-go and connect-es do: for a name the protocol does not
define, `"ok"` among them (a failure is never ok), and for a missing or null
code, the message and details kept.
-}
connectBody : Int -> Decoder Status
connectBody status =
    Json.Decode.map3
        (\name text found ->
            { code = name |> Maybe.andThen Code.fromString |> Maybe.withDefault (Code.fromHttpStatus status)
            , message = text
            , details = found
            , source = Error.ConnectBody
            }
        )
        statedCode
        (optional "message" Json.Decode.string "")
        (optional "details" (Json.Decode.list (Json.Decode.map connectDetail Json.Decode.value)) [])


{-| A Connect error body's code name, or `Nothing` when it states none. A
missing or null code counts only beside a string `message`, so `{}` and a
REST server's own JSON state no status; a code that is not a
string, a `google.rpc.Status` body's number among them, is not a Connect
body's.
-}
statedCode : Decoder (Maybe String)
statedCode =
    Json.Decode.maybe (Json.Decode.field "code" Json.Decode.value)
        |> Json.Decode.andThen
            (\found ->
                case Maybe.map (Json.Decode.decodeValue (Json.Decode.nullable Json.Decode.string)) found of
                    Just (Ok (Just name)) ->
                        Json.Decode.succeed (Just name)

                    Just (Err _) ->
                        Json.Decode.fail "a code that is not a name"

                    _ ->
                        Json.Decode.field "message" Json.Decode.string
                            |> Json.Decode.map (\_ -> Nothing)
            )


{-| A Connect error detail: the message's full name as `type` (a type URL
when it holds a `/`) and its protobuf binary as base64 `value`, which may
be left out for an empty message. Its JSON, `debug`, is not read. A detail
with no `type`, or whose `value` is not base64, is its `BadJson`.
-}
connectDetail : Value -> Result Proto.Error.Error Any
connectDetail detail =
    case Json.Decode.decodeValue (Json.Decode.field "type" Json.Decode.string) detail of
        Ok name ->
            let
                url =
                    if String.contains "/" name then
                        name

                    else
                        "type.googleapis.com/" ++ name
            in
            case
                Json.Decode.decodeValue (optional "value" Json.Decode.string "") detail
                    |> Result.toMaybe
                    |> Maybe.andThen canonicalBase64
            of
                Just base64 ->
                    Ok (Proto.Internal.Any.Any url (Proto.Internal.Any.Binary base64))

                Nothing ->
                    -- elm/json's own error, at the field, holding the value.
                    Json.Decode.decodeValue (Json.Decode.field "value" (Json.Decode.fail "Expecting base64 text, standard or URL-safe")) detail
                        |> Result.map (\_ -> Proto.Internal.Any.empty)
                        |> Result.mapError (JsonError.scrub >> Proto.Error.BadJson)

        Err problem ->
            Err (Proto.Error.BadJson (JsonError.scrub problem))


{-| Base64 text in the form an `Any` holds its binary in, the standard
alphabet padded with `=`, from either alphabet with or without padding;
`Nothing` for text that is not base64. It works on the text, without
decoding it, so that reading an error reaches no bytes code.
-}
canonicalBase64 : String -> Maybe String
canonicalBase64 text =
    let
        padding =
            if String.endsWith "==" text then
                if String.endsWith "===" text then
                    3

                else
                    2

            else if String.endsWith "=" text then
                1

            else
                0

        body =
            String.dropRight padding text

        partial =
            modBy 4 (String.length body)

        urlSafe =
            String.contains "-" body || String.contains "_" body
    in
    if
        (partial == 1)
            || (padding /= 0 && (partial == 0 || padding /= 4 - partial))
            -- The padding was dropped natively; `String.all` reads the body
            -- from its end, which `base64Char` makes safe.
            || not (String.all base64Char body)
            || (urlSafe && (String.contains "+" body || String.contains "/" body))
    then
        Nothing

    else if urlSafe then
        Just (String.map standardChar body ++ String.repeat (modBy 4 (4 - partial)) "=")

    else if padding == 0 && partial /= 0 then
        Just (body ++ String.repeat (4 - partial) "=")

    else
        Just text


{-| A character of either base64 alphabet. `String.fromChar` keeps a lone
surrogate, which `String.all` would read with its neighbour, from passing.
-}
base64Char : Char -> Bool
base64Char char =
    let
        code =
            Char.toCode char
    in
    String.length (String.fromChar char) == 1 && ((code >= 0x61 && code <= 0x7A) || (code >= 0x41 && code <= 0x5A) || (code >= 0x30 && code <= 0x39) || char == '+' || char == '/' || char == '-' || char == '_')


standardChar : Char -> Char
standardChar char =
    case char of
        '-' ->
            '+'

        '_' ->
            '/'

        _ ->
            char


{-| An error with the details of a `google.rpc.Status` body read through the
registry: they are proto3 JSON, so [`failure`](#failure), which has no
registry, leaves them out. Any other error is kept as it is.
`Rpc.Client.withRegistry` installs it, so that only a program that sets a
registry carries the conversion of an `Any` from proto3 JSON.
-}
completeDetails : Registry -> Error -> Error
completeDetails registry =
    completeWith (statusDetail registry)


{-| An error with the details of a `google.rpc.Status` body read as the empty
registry reads them, without converting any: each detail of a type URL is
`UnregisteredType`, and any other is the `BadJson` the conversion would
give. The client's reader until `Rpc.Client.withRegistry` installs
[`completeDetails`](#completeDetails); the registry it is given is always the
empty one.
-}
unregisteredDetails : Registry -> Error -> Error
unregisteredDetails _ =
    completeWith unregisteredDetail


completeWith : (Value -> Result Proto.Error.Error Any) -> Error -> Error
completeWith readDetail error =
    case ( Error.source error, Error.cause error ) of
        ( Just Error.StatusBody, Error.BadStatus answer ) ->
            Error.fromStatus
                { code = Error.code error
                , message = Error.message error
                , details = bodyDetails readDetail answer
                , source = Error.StatusBody
                }
                answer

        _ ->
            error


bodyDetails : (Value -> Result Proto.Error.Error Any) -> Response -> List (Result Proto.Error.Error Any)
bodyDetails readDetail answer =
    Rpc.Body.toText answer.body
        |> Maybe.andThen
            (Json.Decode.decodeString
                (optional "details" (Json.Decode.list (Json.Decode.map readDetail Json.Decode.value)) [])
                >> Result.toMaybe
            )
        |> Maybe.withDefault []


{-| A `google.rpc.Status` detail as [`statusDetail`](#statusDetail) reads it
through the empty registry, which has an entry for no type: a detail with no
string `"@type"` fails where that read fails, one whose `"@type"` is not a
type URL fails as the `Any` reader fails it, and any other is a type the
registry lacks.
-}
unregisteredDetail : Value -> Result Proto.Error.Error Any
unregisteredDetail detail =
    case Json.Decode.decodeValue (Json.Decode.field "@type" Json.Decode.string) detail of
        Ok url ->
            if Proto.Internal.Any.isTypeUrl url then
                Err (Proto.Error.UnregisteredType url)

            else
                Err (Proto.Error.BadJson (JsonError.scrub (Json.Decode.Failure Proto.Internal.Any.notTypeUrl detail)))

        Err problem ->
            Err (Proto.Error.BadJson (JsonError.scrub problem))


{-| A JSON read's failure as the proto layer's error: `UnregisteredType` when
an `Any` in it is of a type the registry lacks, else its `BadJson`, scrubbed
of deeply nested JSON. The response reader and the status-detail reader share
it.
-}
bodyProblem : Registry -> Json.Decode.Error -> Proto.Error.Error
bodyProblem registry problem =
    case Proto.Internal.Registry.unregistered registry problem of
        Just url ->
            Proto.Error.UnregisteredType url

        Nothing ->
            Proto.Error.BadJson (JsonError.scrub problem)


{-| A `google.rpc.Status` detail: a proto3 JSON `Any`, converted to its
message's binary through the registry. A type the registry lacks is
`UnregisteredType`, read from the failure (`Proto.Internal.Registry.unregistered`);
any other failure, a detail with no `"@type"` among them, is its `BadJson`.
-}
statusDetail : Registry -> Value -> Result Proto.Error.Error Any
statusDetail registry detail =
    case Json.Decode.decodeValue (Json.Decode.field "@type" Json.Decode.string |> Json.Decode.andThen (\_ -> Proto.Json.Decode.any registry)) detail of
        Ok any ->
            Ok any

        Err problem ->
            Err (bodyProblem registry problem)


optional : String -> Decoder a -> a -> Decoder a
optional key decoder default =
    Json.Decode.oneOf
        [ Json.Decode.field key (Json.Decode.nullable decoder)
            |> Json.Decode.map (Maybe.withDefault default)
        , Json.Decode.succeed default
        ]
