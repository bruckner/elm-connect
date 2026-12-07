module Snippets.Migrating exposing (byInstant, client, clientFor, color, createdText, describe, extraJson, fetch, getNote, getNoteBinding, newestFirst, noteFields, procedure, retryable, routeGetNote, touch, withColor)

{-| docs/migrating.md's code: what a 0.1 application writes in 0.2.

Each `before-*` region is the 0.1 code it replaces, kept in a comment since it
no longer compiles; it compiled against the 0.1.0 runtime and the notes
example's 0.1.0 generated code.

-}

import Dict
import Json.Encode
import Notes.V1
import Notes.V1.GetNoteRequest
import Proto.Descriptors
import Proto.Field
import Proto.Http
import Proto.Message
import Proto.Method
import Proto.Route
import Proto.Timestamp
import Proto.Value exposing (Value(..))
import Rpc
import Rpc.Call
import Rpc.Client
import Rpc.Code
import Rpc.Error
import Rpc.Protocol
import Rpc.Retry
import Rpc.Trace
import Time



{-
   -- region before-client
   config : Rpc.Config
   config =
       let
           base =
               Rpc.config "https://api.example.com"
       in
       { base
           | transport =
               Rpc.Transport.connectGet
                   |> Rpc.Transport.withMaxGetUrl 2048
           , headers = [ ( "X-Api-Key", "key-7" ) ]
           , timeout = Just 10000
           , retry = Just (Rpc.Retry.on [ Rpc.Code.Unavailable ])
       }
   -- endregion before-client
-}
-- region client


client : Rpc.Client Rpc.Json
client =
    Rpc.client
        (Rpc.Protocol.connect
            |> Rpc.Protocol.withConnectGet
            |> Rpc.Protocol.withMaxGetUrl 2048
        )
        "https://api.example.com"
        |> Rpc.Client.withHeaders [ ( "X-Api-Key", "key-7" ) ]
        |> Rpc.Client.withTimeout 10000
        |> Rpc.Client.withRetry (Rpc.Retry.on [ Rpc.Code.Unavailable ])



-- endregion client
-- region client-for


clientFor : { token : String } -> Rpc.Client Rpc.Json
clientFor session =
    Rpc.client Rpc.Protocol.connect "https://api.example.com"
        |> Rpc.Client.withHeaders [ ( "Authorization", "Bearer " ++ session.token ) ]



-- endregion client-for
{-
   -- region before-fetch
   fetch : Rpc.Config -> (Result Rpc.Error res -> msg) -> Rpc.Call req res -> Cmd msg
   fetch cfg toMsg call =
       call
           |> Rpc.Call.withTimeout 10000
           |> Rpc.send cfg toMsg
   -- endregion before-fetch
-}
-- region fetch


fetch : Rpc.Client codec -> (Result Rpc.Error res -> msg) -> Rpc.Call codec req res -> Cmd msg
fetch rpcClient toMsg call =
    call
        |> Rpc.Call.withTimeout 10000
        |> Rpc.send rpcClient toMsg



-- endregion fetch
{-
   -- region before-trace
   describe : Rpc.Trace.Trace -> String
   describe trace =
       Rpc.Trace.transport trace
           ++ " "
           ++ Rpc.Trace.serviceName trace
           ++ "/"
           ++ Rpc.Trace.methodName trace
   -- endregion before-trace
-}
-- region trace


describe : Rpc.Trace.Trace -> String
describe trace =
    -- "connect json /notes.v1.NotesService/GetNote"
    Rpc.Trace.protocol trace
        ++ " "
        ++ Rpc.Trace.codec trace
        ++ " "
        ++ Rpc.Trace.procedure trace



-- endregion trace
{-
   -- region before-method
   getNote : Notes.V1.GetNoteRequest -> Rpc.Call Notes.V1.GetNoteRequest Notes.V1.Note
   getNote =
       Rpc.call
           (Proto.Method.method Notes.V1.encodeGetNoteRequest
               Notes.V1.decodeNote
               (Proto.Method.descriptor "notes.v1.NotesService"
                   "GetNote"
                   Proto.Method.IdempotencyNoSideEffects
                   "notes.v1.GetNoteRequest"
                   "notes.v1.Note"
                   [ getNoteBinding ]
               )
           )
   -- endregion before-method
-}
-- region method


getNote : Notes.V1.GetNoteRequest -> Rpc.Call Rpc.Json Notes.V1.GetNoteRequest Notes.V1.Note
getNote =
    Rpc.call
        (Proto.Method.initJson "notes.v1.NotesService"
            "GetNote"
            Notes.V1.encodeGetNoteRequest
            Notes.V1.decodeNoteWith
            |> Proto.Method.withIdempotency Proto.Method.IdempotencyNoSideEffects
            |> Proto.Method.withRoutes [ routeGetNote ]
        )



-- endregion method
-- region route


routeGetNote : Notes.V1.GetNoteRequest -> Proto.Route.Route
routeGetNote request =
    -- GET /v1/{name=notes/*}
    { method = "GET"
    , path = "v1/" ++ Proto.Route.segments request.name
    , query = []
    , body = Nothing
    , invalid = Proto.Route.checkSegments "name" [ "notes", "*" ] request.name
    }



-- endregion route
-- region binding


getNoteBinding : Proto.Http.Binding
getNoteBinding =
    -- GET /v1/{name=notes/*}
    Proto.Http.binding
        { method = "GET"
        , path =
            [ Proto.Http.literal "v1"
            , Proto.Http.variable
                { fieldPath = [ Notes.V1.GetNoteRequest.name ]
                , template = [ Proto.Http.literal "notes", Proto.Http.wildcard ]
                }
            ]
        , customVerb = Nothing
        , body = Proto.Http.noBody
        , responseBody = Nothing
        , query = []
        }



-- endregion binding
{-
   -- region before-procedure
   procedure : Rpc.Call req res -> String
   procedure call =
       let
           descriptor =
               Rpc.Call.descriptor call
       in
       "/" ++ Proto.Method.service descriptor ++ "/" ++ Proto.Method.name descriptor
   -- endregion before-procedure
-}
-- region procedure


procedure : Rpc.Call codec req res -> String
procedure call =
    -- "/notes.v1.NotesService/GetNote"
    Rpc.Call.procedure call



-- endregion procedure
{-
   -- region before-details
   violations : Rpc.Error -> List String
   violations error =
       Rpc.Error.details Google.Rpc.messageBadRequest error
           |> List.concatMap .fieldViolations
           |> List.map .description
   -- endregion before-details
-}
{-
   -- region before-note-fields
   noteFields : List String
   noteFields =
       Proto.Registry.message "notes.v1.Note" Notes.V1.registry
           |> Maybe.map (Proto.Message.fields >> List.map Proto.Field.name)
           |> Maybe.withDefault []
   -- endregion before-note-fields
-}
-- region note-fields


noteFields : List String
noteFields =
    Proto.Descriptors.message "notes.v1.Note" Notes.V1.descriptors
        |> Maybe.map (Proto.Message.fields >> List.map Proto.Field.name)
        |> Maybe.withDefault []



-- endregion note-fields
-- region errors


retryable : Rpc.Error -> Bool
retryable error =
    case Rpc.Error.cause error of
        Rpc.Error.BadStatus answer ->
            List.member answer.statusCode [ 502, 503, 504 ]

        Rpc.Error.NetworkError ->
            True

        Rpc.Error.Timeout ->
            True

        Rpc.Error.BadCall ->
            False

        Rpc.Error.BadResponse _ ->
            False



-- endregion errors
{-
   -- region before-extra
   color : Notes.V1.Note -> Maybe String
   color note =
       note.extra
           |> Maybe.andThen (Dict.get "color")
           |> Maybe.andThen (Json.Decode.decodeValue Json.Decode.string >> Result.toMaybe)


   withColor : String -> Notes.V1.Note -> Notes.V1.Note
   withColor c note =
       { note | extra = Just (Dict.insert "color" (Json.Encode.string c) (Maybe.withDefault Dict.empty note.extra)) }


   extraJson : Notes.V1.Note -> Json.Encode.Value
   extraJson note =
       Json.Encode.dict identity identity (Maybe.withDefault Dict.empty note.extra)
   -- endregion before-extra
-}
-- region extra


color : Notes.V1.Note -> Maybe String
color note =
    case note.extra |> Maybe.andThen (Dict.get "color") of
        Just (ValueString c) ->
            Just c

        _ ->
            Nothing


withColor : String -> Notes.V1.Note -> Notes.V1.Note
withColor c note =
    { note | extra = Just (Dict.insert "color" (ValueString c) (Maybe.withDefault Dict.empty note.extra)) }


extraJson : Notes.V1.Note -> Maybe Json.Encode.Value
extraJson note =
    Proto.Value.toJson (ValueStruct (Maybe.withDefault Dict.empty note.extra))



-- endregion extra
{-
   -- region before-timestamps
   createdText : Time.Zone -> Notes.V1.Note -> String
   createdText zone note =
       case note.createTime of
           Just posix ->
               clock zone posix

           Nothing ->
               ""


   touch : Time.Posix -> Notes.V1.Note -> Notes.V1.Note
   touch now note =
       { note | updateTime = Just now }


   newestFirst : List Notes.V1.Note -> List Notes.V1.Note
   newestFirst =
       List.sortBy (.updateTime >> Maybe.map Time.posixToMillis >> Maybe.withDefault 0)
           >> List.reverse


   byInstant : List Notes.V1.Note -> Dict.Dict String Notes.V1.Note
   byInstant notes =
       notes
           |> List.filterMap (\note -> Maybe.map (\t -> ( String.fromInt (Time.posixToMillis t), note )) note.createTime)
           |> Dict.fromList
   -- endregion before-timestamps
-}
-- region timestamps


createdText : Time.Zone -> Notes.V1.Note -> String
createdText zone note =
    case note.createTime of
        Just created ->
            clock zone (Proto.Timestamp.toPosix created)

        Nothing ->
            ""


touch : Time.Posix -> Notes.V1.Note -> Notes.V1.Note
touch now note =
    { note | updateTime = Just (Proto.Timestamp.fromPosix now) }


newestFirst : List Notes.V1.Note -> List Notes.V1.Note
newestFirst =
    List.sortBy (.updateTime >> Maybe.map instantKey >> Maybe.withDefault ( 0, 0 ))
        >> List.reverse


byInstant : List Notes.V1.Note -> Dict.Dict ( Int, Int ) Notes.V1.Note
byInstant notes =
    notes
        |> List.filterMap (\note -> Maybe.map (\t -> ( instantKey t, note )) note.createTime)
        |> Dict.fromList


instantKey : Proto.Timestamp.Timestamp -> ( Int, Int )
instantKey timestamp =
    let
        parts =
            Proto.Timestamp.toSecondsAndNanos timestamp
    in
    ( parts.seconds, parts.nanos )



-- endregion timestamps


{-| An application's own way of showing a time of day.
-}
clock : Time.Zone -> Time.Posix -> String
clock zone posix =
    String.fromInt (Time.toHour zone posix) ++ ":" ++ String.padLeft 2 '0' (String.fromInt (Time.toMinute zone posix))
