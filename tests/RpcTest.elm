module RpcTest exposing (suite)

import Answers exposing (heldAnswer)
import Bytes.Encode
import Dict
import Expect
import Fuzz exposing (Fuzzer)
import Fuzzers
import Generated.Routes.Routes.V1 exposing (defaultResource)
import Generated.Routes.Routes.V1.Routes as Routes
import Http
import Json.Decode
import Json.Encode
import Notes exposing (GetNote, base, decodeTitle, decodeTitleBinaryAs, encodeGetNote, over, titleAs)
import Proto.Any
import Proto.Binary
import Proto.Bytes
import Proto.Duration
import Proto.Error
import Proto.Field exposing (Cardinality(..), Kind(..), Scalar(..))
import Proto.Http
import Proto.Internal.Binding
import Proto.Internal.Method
import Proto.Internal.Percent
import Proto.Internal.Registry
import Proto.Internal.Timestamp
import Proto.Json.Decode
import Proto.Json.Encode
import Proto.Message exposing (Message)
import Proto.Method exposing (Idempotency(..))
import Proto.Registry
import Proto.WellKnown
import Requests exposing (builtOf, refusalOf, requestOf)
import Rpc
import Rpc.Body
import Rpc.Call
import Rpc.Client
import Rpc.Code exposing (Code(..))
import Rpc.Error exposing (Error, Source(..))
import Rpc.Internal.Call
import Rpc.Internal.Envelope
import Rpc.Internal.Http
import Rpc.Internal.Limit
import Rpc.Internal.Plan
import Rpc.Internal.Retry as Retry
import Rpc.Internal.Status
import Rpc.Internal.Trace
import Rpc.Protocol
import Rpc.Retry
import Rpc.Trace
import Test exposing (Test, describe, fuzz, test)
import Time


{-| `GetNote`'s response under the type name the details and the `Any`s of
these tests carry, `notes.v1.Note`.
-}
title : Message String
title =
    titleAs "notes.v1.Note"


decodeTitleBinary : Proto.Binary.Decoder String
decodeTitleBinary =
    decodeTitleBinaryAs "notes.v1.Note"


{-| The registry generated code gives a package of
`notes.v1.Note`.
-}
noteRegistry : Proto.Registry.Registry
noteRegistry =
    Proto.Registry.register title Proto.Registry.empty


notes : String -> Idempotency -> List Proto.Http.Binding -> GetNote -> Rpc.Call Rpc.Json GetNote String
notes name idempotency bindings =
    Rpc.call
        (Proto.Method.initJson "notes.v1.Notes" name (encodeGetNote >> Proto.Json.Encode.succeed) (\_ -> decodeTitle)
            |> Proto.Method.withIdempotency idempotency
            |> Proto.Internal.Binding.withBindings bindings
        )


getNote : GetNote -> Rpc.Call Rpc.Json GetNote String
getNote =
    notes "GetNote" IdempotencyNoSideEffects []


createNote : GetNote -> Rpc.Call Rpc.Json GetNote String
createNote =
    notes "CreateNote" IdempotencyUnknown []


{-| A method whose repeat changes nothing more, though it has effects.
-}
deleteNote : GetNote -> Rpc.Call Rpc.Json GetNote String
deleteNote =
    notes "DeleteNote" IdempotencyIdempotent []


{-| A method with a rule and one additional binding.
-}
listNotes : GetNote -> Rpc.Call Rpc.Json GetNote String
listNotes =
    notes "ListNotes"
        IdempotencyNoSideEffects
        [ Proto.Http.binding { method = "GET", path = [ Proto.Http.literal "v1", Proto.Http.literal "notes" ], customVerb = Nothing, body = Proto.Http.noBody, responseBody = Nothing, query = [] }
        , Proto.Http.binding { method = "GET", path = [ Proto.Http.literal "v2", Proto.Http.literal "notes" ], customVerb = Nothing, body = Proto.Http.noBody, responseBody = Nothing, query = [] }
        ]


connectGet : Rpc.Protocol.Protocol Rpc.Json
connectGet =
    Rpc.Protocol.withConnectGet Rpc.Protocol.connect


getting : Maybe Int -> Rpc.Client Rpc.Json
getting maxGetUrl =
    over
        (case maxGetUrl of
            Just limit ->
                Rpc.Protocol.withMaxGetUrl limit connectGet

            Nothing ->
                connectGet
        )


{-| The request an attempt sends with `left` milliseconds of a retry deadline
to go.
-}
withBudget : Rpc.Client Rpc.Json -> Rpc.Call Rpc.Json GetNote String -> Maybe Float -> Rpc.Request -> Rpc.Request
withBudget client c =
    Rpc.Internal.Plan.withBudget (Rpc.Internal.Plan.plan client c)


metadata : Int -> String -> Http.Metadata
metadata status text =
    { url = "https://api.example.com/notes.v1.Notes/GetNote"
    , statusCode = status
    , statusText = text
    , headers = Dict.empty
    }


failed : Int -> String -> String -> Result Error String
failed status text body =
    Rpc.readStringResponse base (getNote { name = "x" }) (Http.BadStatus_ (metadata status text) body)


{-| A client of the test server over Connect with JSON, reading every form
of a failure's status.
-}
foreign : Rpc.Client Rpc.Json
foreign =
    over (Rpc.Protocol.withForeignErrors Rpc.Protocol.connect)


blank : Rpc.Response
blank =
    { url = "", statusCode = 0, statusText = "", headers = Dict.empty, body = Rpc.Body.text "" }


{-| A success, as a bad response holds one.
-}
ok200 : Rpc.Response
ok200 =
    { blank | statusCode = 200, statusText = "OK" }


{-| The problem `getNote`'s JSON decoder finds in this body.
-}
decodeProblem : String -> Proto.Error.Error
decodeProblem body =
    case Json.Decode.decodeString decodeTitle body of
        Err problem ->
            Proto.Error.BadJson problem

        Ok _ ->
            Proto.Error.BadJson (Json.Decode.Failure "decoded" Json.Encode.null)


{-| A failure answer with this status and status text that states no status.
-}
httpError : Int -> String -> Error
httpError status text =
    Rpc.Error.fromResponse { blank | statusCode = status, statusText = text }


{-| An answer to `getNote` as an error keeps it.
-}
answerOf : Int -> String -> String -> Rpc.Response
answerOf status text body =
    { url = "https://api.example.com/notes.v1.Notes/GetNote", statusCode = status, statusText = text, headers = Dict.empty, body = Rpc.Body.text body }


{-| The failure `failed` reads from this answer: one stated in a Connect body
without details.
-}
fromBody : Int -> String -> String -> Code -> String -> Result Error String
fromBody status text body code message =
    Err (Rpc.Error.fromStatus { code = code, message = message, details = [], source = ConnectBody } (answerOf status text body))


{-| The error of a failed result. A success stands for an error no test
expects.
-}
errorOf : Result Error a -> Error
errorOf result =
    case result of
        Err error ->
            error

        Ok _ ->
            Rpc.Error.badCall Unknown "the call succeeded"


{-| A detail's type URL and its binary's base64.
-}
forms : Result Proto.Error.Error Proto.Any.Any -> Result Proto.Error.Error ( String, String )
forms =
    Result.map (\detail -> ( Proto.Any.typeUrl detail, Maybe.withDefault "(JSON alone)" (Maybe.map Proto.Bytes.toBase64 (Proto.Any.bytes detail)) ))


{-| An error's details that were read and unpack as this message.
-}
detailsOf : Message a -> Error -> List a
detailsOf message error =
    List.filterMap (Result.toMaybe >> Maybe.andThen (Proto.Any.unpack message)) (Rpc.Error.details error)


{-| A detail problem in brief: an unregistered type's URL, a JSON failure's
path and message, a binary failure's message.
-}
brief : Proto.Error.Error -> String
brief problem =
    case problem of
        Proto.Error.UnregisteredType url ->
            "unregistered " ++ url

        Proto.Error.BadValue unwritable ->
            "unwritable " ++ unwritable.typeName

        Proto.Error.BadJson error ->
            "json " ++ jsonFailure [] error

        Proto.Error.BadBinary binary ->
            "binary " ++ binary.typeName

        Proto.Error.TypeMismatch { expected } ->
            "mismatch " ++ expected


jsonFailure : List String -> Json.Decode.Error -> String
jsonFailure path error =
    case error of
        Json.Decode.Field name inner ->
            jsonFailure (path ++ [ name ]) inner

        Json.Decode.Index index inner ->
            jsonFailure (path ++ [ String.fromInt index ]) inner

        Json.Decode.OneOf (first :: _) ->
            jsonFailure path first

        Json.Decode.OneOf [] ->
            String.join "." path ++ ": no decoder"

        Json.Decode.Failure text _ ->
            String.join "." path ++ ": " ++ text


{-| An error's detail problems, in brief.
-}
problemsOf : Error -> List String
problemsOf error =
    List.filterMap
        (\detail ->
            case detail of
                Err problem ->
                    Just (brief problem)

                Ok _ ->
                    Nothing
        )
        (Rpc.Error.details error)


suite : Test
suite =
    describe "Rpc"
        [ calls
        , requests
        , responses
        , keptResponses
        , retries
        , protocols
        , refusals
        , receiveLimits
        , sendLimits
        , encodings
        , headerRules
        , bodies
        , traces
        , trailers
        , percentEncoding
        ]


percentEncoding : Test
percentEncoding =
    let
        encode : String -> String
        encode =
            Proto.Internal.Percent.percentEncode Proto.Internal.Percent.unreserved
    in
    describe "percentEncode"
        [ test "writes a character outside the BMP as four bytes" <|
            \_ -> encode "😀" |> Expect.equal "%F0%9F%98%80"
        , test "writes a lone surrogate as U+FFFD" <|
            \_ -> encode (String.left 1 "😀") |> Expect.equal "%EF%BF%BD"
        , test "writes a lone low surrogate as U+FFFD wherever it is" <|
            \_ ->
                [ "\u{DC00}a", "a\u{DC00}b", "a\u{DC00}", "\u{DC00}", "\u{DC00}\u{DC01}", "\u{D800}a", String.right 1 "😀" ++ "x" ]
                    |> List.map encode
                    |> Expect.equal [ "%EF%BF%BDa", "a%EF%BF%BDb", "a%EF%BF%BD", "%EF%BF%BD", "%EF%BF%BD%EF%BF%BD", "%EF%BF%BDa", "%EF%BF%BDx" ]
        , test "long text is written the same way, a lone surrogate included" <|
            \_ ->
                let
                    pad =
                        String.repeat 40 "a"
                in
                [ "{\"name\":\"notes/42\"}", "café 😀 ~-._", "\u{DC00}a", "a\u{D800}", "\\ud800" ]
                    |> List.map (\text -> encode (pad ++ text) |> String.dropLeft 40)
                    |> Expect.equal [ "%7B%22name%22%3A%22notes%2F42%22%7D", "caf%C3%A9%20%F0%9F%98%80%20~-._", "%EF%BF%BDa", "a%EF%BF%BD", "%5Cud800" ]
        , test "a route's literal text with a lone low surrogate is written with U+FFFD" <|
            \_ ->
                List.map Proto.Internal.Percent.encodeRouteText [ "\u{DC00}x", "x\u{DC00}", "%41\u{DC00}" ]
                    |> Expect.equal [ "%EF%BF%BDx", "x%EF%BF%BD", "%41%EF%BF%BD" ]
        , test "decoding reads a lone low surrogate as U+FFFD" <|
            \_ ->
                List.map Proto.Internal.Percent.percentDecode [ "\u{DC00}a", "a\u{DC00}%41", "\u{DC00}" ]
                    |> Expect.equal [ Just "�a", Just "a�A", Just "�" ]
        , test "decodes 100,000 characters without exhausting the stack" <|
            \_ ->
                Proto.Internal.Percent.percentDecode (String.repeat 100000 "x")
                    |> Expect.equal (Just (String.repeat 100000 "x"))
        , test "every byte's escape is in the table, in uppercase hex" <|
            \_ ->
                let
                    hexDigit digit =
                        String.slice digit (digit + 1) "0123456789ABCDEF"

                    expected byte =
                        "%" ++ hexDigit (byte // 16) ++ hexDigit (modBy 16 byte)
                in
                List.filter (\byte -> Proto.Internal.Percent.escaped byte /= expected byte) (List.range 0 255)
                    |> Expect.equal []
        , test "decodes 100,000 escapes without exhausting the stack" <|
            \_ ->
                Proto.Internal.Percent.percentDecode (String.repeat 25000 "%F0%9F%98%80")
                    |> Expect.equal (Just (String.repeat 25000 "😀"))
        , test "fails on a byte that is not UTF-8 at the end of a long text" <|
            \_ ->
                Proto.Internal.Percent.percentDecode (String.repeat 100000 "x" ++ "%FF")
                    |> Expect.equal Nothing
        , test "a base URL with a query or a fragment is a bad URL" <|
            \_ ->
                [ "https://api.example.com", "/api/", "https://api.example.com/base?x=1", "https://api.example.com#top", "?" ]
                    |> List.map Rpc.Internal.Http.badBaseUrl
                    |> Expect.equal [ False, False, True, True, True ]
        ]


type Msg
    = GotNote (Result Error String)


{-| `cancel` is a command, which elm-test cannot run; this checks that it is
one of any message type, reporting nothing.
-}
cancelGotNote : Cmd Msg
cancelGotNote =
    Rpc.cancel "note-42"


calls : Test
calls =
    let
        c =
            getNote { name = "notes/42" }
    in
    describe "calls"
        [ test "cancel is a command of any message type" <|
            \_ -> cancelGotNote |> always Expect.pass
        , test "read back" <|
            \_ ->
                ( ( Rpc.Call.serviceName c, Rpc.Call.methodName c ), ( Rpc.Call.idempotency c, Rpc.Call.requestMessage c ) )
                    |> Expect.equal ( ( "notes.v1.Notes", "GetNote" ), ( Proto.Method.IdempotencyNoSideEffects, { name = "notes/42" } ) )
        , test "a method's idempotency is unknown and it has no routes until told" <|
            \_ ->
                let
                    bare =
                        Rpc.call (Proto.Method.initJson "notes.v1.Notes" "GetNote" (encodeGetNote >> Proto.Json.Encode.succeed) (\_ -> decodeTitle)) { name = "x" }
                in
                ( Rpc.Call.idempotency bare, Rpc.Call.viaBinding 0 bare |> Maybe.map Rpc.Call.procedure )
                    |> Expect.equal ( IdempotencyUnknown, Nothing )
        , test "the method and the procedure are the ones the call was made from" <|
            \_ ->
                ( Proto.Method.encodeRequest Proto.Registry.empty (Rpc.Call.method c) { name = "x" } |> Result.map (Json.Encode.encode 0), Rpc.Call.procedure c )
                    |> Expect.equal ( Ok "{\"name\":\"x\"}", "/notes.v1.Notes/GetNote" )
        , test "requestJson is the request's JSON" <|
            \_ ->
                Rpc.Call.requestJson Proto.Registry.empty c
                    |> Result.map (Json.Encode.encode 0)
                    |> Expect.equal (Ok "{\"name\":\"notes/42\"}")
        , test "viaBinding gives a call for each binding the method has, and only those" <|
            \_ ->
                [ -1, 0, 1, 2 ]
                    |> List.map (\index -> Rpc.Call.viaBinding index (listNotes { name = "x" }) |> Maybe.map Rpc.Call.methodName)
                    |> Expect.equal [ Nothing, Just "ListNotes", Just "ListNotes", Nothing ]
        , test "a method without bindings has none to choose" <|
            \_ ->
                [ -1, 0, 1 ]
                    |> List.map (\index -> Rpc.Call.viaBinding index c |> Maybe.map Rpc.Call.methodName)
                    |> Expect.equal [ Nothing, Nothing, Nothing ]
        , test "toJson names the method and holds the request" <|
            \_ ->
                Rpc.Call.toJson Proto.Registry.empty (Rpc.Call.withTimeout 5 c)
                    |> Result.map (Json.Encode.encode 0)
                    |> Expect.equal (Ok "{\"service\":\"notes.v1.Notes\",\"method\":\"GetNote\",\"procedure\":\"/notes.v1.Notes/GetNote\",\"request\":{\"name\":\"notes/42\"}}")
        ]


requests : Test
requests =
    describe "request"
        [ test "a POST to the service and method" <|
            \_ ->
                requestOf base (getNote { name = "notes/42" })
                    |> Expect.equal
                        { method = "POST"
                        , url = "https://api.example.com/notes.v1.Notes/GetNote"
                        , headers = [ ( "Connect-Protocol-Version", "1" ) ]
                        , body = Rpc.Body.text "{\"name\":\"notes/42\"}"
                        , timeout = Nothing
                        , withCredentials = False
                        }
        , test "the client's headers come first, and a trailing slash is dropped" <|
            \_ ->
                requestOf
                    (Rpc.client Rpc.Protocol.connect "/api/" |> Rpc.Client.withHeaders [ ( "Authorization", "Bearer t" ) ])
                    (getNote { name = "x" })
                    |> (\r -> ( r.url, r.headers ))
                    |> Expect.equal
                        ( "/api/notes.v1.Notes/GetNote"
                        , [ ( "Authorization", "Bearer t" ), ( "Connect-Protocol-Version", "1" ) ]
                        )
        , test "a call's headers follow the client's, in the order added" <|
            \_ ->
                getNote { name = "x" }
                    |> Rpc.Call.withHeaders [ ( "X-A", "1" ) ]
                    |> Rpc.Call.withHeaders [ ( "X-B", "2" ) ]
                    |> requestOf (Rpc.Client.withHeaders [ ( "Authorization", "Bearer t" ) ] base)
                    |> .headers
                    |> Expect.equal
                        [ ( "Authorization", "Bearer t" ), ( "X-A", "1" ), ( "X-B", "2" ), ( "Connect-Protocol-Version", "1" ) ]
        , test "a timeout is sent in whole milliseconds, rounded up" <|
            \_ ->
                requestOf (Rpc.Client.withTimeout 1500.2 base) (getNote { name = "x" })
                    |> (\r -> ( r.headers, r.timeout ))
                    |> Expect.equal
                        ( [ ( "Connect-Protocol-Version", "1" ), ( "Connect-Timeout-Ms", "1501" ) ]
                        , Just 1500.2
                        )
        , test "a call's timeout replaces the client's" <|
            \_ ->
                getNote { name = "x" }
                    |> Rpc.Call.withTimeout 20
                    |> requestOf (Rpc.Client.withTimeout 1000 base)
                    |> (\r -> ( r.headers, r.timeout ))
                    |> Expect.equal
                        ( [ ( "Connect-Protocol-Version", "1" ), ( "Connect-Timeout-Ms", "20" ) ]
                        , Just 20
                        )
        , test "a timeout is at least one millisecond and at most ten digits" <|
            \_ ->
                [ 0.4, 1.0e12 ]
                    |> List.map (\t -> (requestOf (Rpc.Client.withTimeout t base) (getNote { name = "x" })).headers)
                    |> Expect.equal
                        [ [ ( "Connect-Protocol-Version", "1" ), ( "Connect-Timeout-Ms", "1" ) ]
                        , [ ( "Connect-Protocol-Version", "1" ), ( "Connect-Timeout-Ms", "9999999999" ) ]
                        ]
        , test "a timeout that is not a positive number is no timeout" <|
            \_ ->
                [ 0, -5, 0 / 0, 1 / 0, -(1 / 0) ]
                    |> List.map (\t -> requestOf (Rpc.Client.withTimeout t base) (getNote { name = "x" }))
                    |> List.map (\r -> ( r.headers, r.timeout ))
                    |> Expect.equal (List.repeat 5 ( [ ( "Connect-Protocol-Version", "1" ) ], Nothing ))
        , test "a call's timeout that is not a positive number leaves the client's" <|
            \_ ->
                [ 0, -5, 0 / 0 ]
                    |> List.map (\t -> requestOf (Rpc.Client.withTimeout 1000 base) (Rpc.Call.withTimeout t (getNote { name = "x" })))
                    |> List.map (\r -> ( r.headers, r.timeout ))
                    |> Expect.equal (List.repeat 3 ( [ ( "Connect-Protocol-Version", "1" ), ( "Connect-Timeout-Ms", "1000" ) ], Just 1000 ))
        , test "withCredentials is carried to the request" <|
            \_ ->
                (requestOf (Rpc.Client.withCredentials base) (getNote { name = "x" })).withCredentials
                    |> Expect.equal True
        , test "withConnectGet sends a call without side effects as a GET with the message in the query" <|
            \_ ->
                requestOf (Rpc.Client.withTimeout 20 (over connectGet))
                    (getNote { name = "notes/42 é" })
                    |> Expect.equal
                        { method = "GET"
                        , url =
                            "https://api.example.com/notes.v1.Notes/GetNote"
                                ++ "?connect=v1&encoding=json&message="
                                ++ "%7B%22name%22%3A%22notes%2F42%20%C3%A9%22%7D"
                        , headers = [ ( "Connect-Timeout-Ms", "20" ) ]
                        , body = Rpc.Body.none
                        , timeout = Just 20
                        , withCredentials = False
                        }
        , test "a GET carries the client's headers, then the call's, then the timeout, and no protocol version" <|
            \_ ->
                getNote { name = "x" }
                    |> Rpc.Call.withHeaders [ ( "X-A", "1" ) ]
                    |> Rpc.Call.withHeaders [ ( "X-B", "2" ) ]
                    |> requestOf
                        (over connectGet
                            |> Rpc.Client.withHeaders [ ( "Authorization", "Bearer t" ) ]
                            |> Rpc.Client.withTimeout 20
                        )
                    |> (\r -> ( r.method, r.headers ))
                    |> Expect.equal
                        ( "GET"
                        , [ ( "Authorization", "Bearer t" ), ( "X-A", "1" ), ( "X-B", "2" ), ( "Connect-Timeout-Ms", "20" ) ]
                        )
        , test "withConnectGet still POSTs a call with side effects" <|
            \_ ->
                (requestOf (getting Nothing) (createNote { name = "x" })).method
                    |> Expect.equal "POST"
        , test "withConnectGet POSTs an idempotent call with effects: only IdempotencyNoSideEffects is a GET" <|
            \_ ->
                ( (requestOf (getting Nothing) (deleteNote { name = "x" })).method, Rpc.Call.idempotency (deleteNote { name = "x" }) )
                    |> Expect.equal ( "POST", Proto.Method.IdempotencyIdempotent )
        , test "GET is off by default" <|
            \_ ->
                (requestOf base (getNote { name = "x" })).method
                    |> Expect.equal "POST"
        , test "withMaxGetUrl POSTs a call whose GET URL would be longer" <|
            \_ ->
                let
                    length =
                        String.length (requestOf (getting Nothing) (getNote { name = "x" })).url
                in
                [ length - 1, length, length + 1 ]
                    |> List.map (\limit -> (requestOf (getting (Just limit)) (getNote { name = "x" })).method)
                    |> Expect.equal [ "POST", "GET", "GET" ]
        , test "a POST's URL is the method's, with no query" <|
            \_ ->
                let
                    length =
                        String.length (requestOf (getting Nothing) (getNote { name = "x" })).url
                in
                [ requestOf base (getNote { name = "x" })
                , requestOf (getting (Just (length - 1))) (getNote { name = "x" })
                , requestOf (getting Nothing) (createNote { name = "x" })
                , requestOf (getting Nothing) (deleteNote { name = "x" })
                ]
                    |> List.map .url
                    |> Expect.equal
                        [ "https://api.example.com/notes.v1.Notes/GetNote"
                        , "https://api.example.com/notes.v1.Notes/GetNote"
                        , "https://api.example.com/notes.v1.Notes/CreateNote"
                        , "https://api.example.com/notes.v1.Notes/DeleteNote"
                        ]
        , test "a GET at or under withMaxGetUrl's limit carries the whole message in its URL" <|
            \_ ->
                let
                    url =
                        "https://api.example.com/notes.v1.Notes/GetNote?connect=v1&encoding=json&message=%7B%22name%22%3A%22x%22%7D"
                in
                [ Nothing, Just (String.length url), Just (String.length url + 1) ]
                    |> List.map (\limit -> requestOf (getting limit) (getNote { name = "x" }) |> (\r -> ( r.method, r.url )))
                    |> Expect.equal (List.repeat 3 ( "GET", url ))
        , test "Connect ignores the binding chosen" <|
            \_ ->
                listNotes { name = "x" }
                    |> Rpc.Call.viaBinding 1
                    |> Maybe.map (requestOf base)
                    |> Expect.equal (Just (requestOf base (listNotes { name = "x" })))
        ]


responses : Test
responses =
    describe "response"
        [ test "200 decodes the response" <|
            \_ ->
                Rpc.readStringResponse base (getNote { name = "x" }) (Http.GoodStatus_ (metadata 200 "OK") "{\"title\":\"hi\"}")
                    |> Expect.equal (Ok "hi")
        , test "a 100,000-character grpc-message is decoded without exhausting the stack" <|
            \_ ->
                let
                    long =
                        String.repeat 50000 "%C3%A9" ++ String.repeat 50000 "x"
                in
                Rpc.readStringResponse foreign
                    (getNote { name = "x" })
                    (Http.BadStatus_ { url = "", statusCode = 503, statusText = "", headers = Dict.fromList [ ( "grpc-status", "14" ), ( "grpc-message", long ) ] } "")
                    |> Result.mapError Rpc.Error.message
                    |> Expect.equal (Err (String.repeat 50000 "é" ++ String.repeat 50000 "x"))
        , test "a bad body's message holds no value, and protoError the whole problem" <|
            \_ ->
                let
                    body =
                        "[\"secret\"]"
                in
                Rpc.readStringResponse base (getNote { name = "x" }) (Http.GoodStatus_ (metadata 200 "OK") body)
                    |> Result.mapError (\error -> ( Rpc.Error.message error, Rpc.Error.protoError error |> Maybe.map Proto.Error.toString |> Maybe.map (String.contains "secret") ))
                    |> Expect.equal (Err ( "bad response body", Just True ))
        , test "200 with a body that does not decode is a bad response, the answer kept" <|
            \_ ->
                Rpc.readStringResponse base (getNote { name = "x" }) (Http.GoodStatus_ (metadata 200 "OK") "{}")
                    |> Expect.equal (Err (Rpc.Error.badBody (decodeProblem "{}") (answerOf 200 "OK" "{}")))
        , test "a JSON response holding an Any of a type the registry lacks is a bad body naming it" <|
            \_ ->
                let
                    getAny =
                        Rpc.call (Proto.Method.initJson "t.v1.S" "Get" (\_ -> Proto.Json.Encode.succeed (Json.Encode.object [])) Proto.Json.Decode.any) ()

                    answer =
                        Http.GoodStatus_ (metadata 200 "OK") """{"@type":"type.googleapis.com/notes.v1.Note","title":"hi"}"""
                in
                ( Rpc.readStringResponse base getAny answer
                    |> Result.map Proto.Any.typeName
                , Rpc.readStringResponse (Rpc.Client.withRegistry noteRegistry base) getAny answer |> Result.map Proto.Any.typeName
                )
                    |> Expect.equal
                        ( Err
                            (Rpc.Error.badBody
                                (Proto.Error.UnregisteredType "type.googleapis.com/notes.v1.Note")
                                (answerOf 200 "OK" """{"@type":"type.googleapis.com/notes.v1.Note","title":"hi"}""")
                            )
                        , Ok "notes.v1.Note"
                        )
        , test "another 2xx is an error inferred from its status" <|
            \_ ->
                Rpc.readStringResponse base (getNote { name = "x" }) (Http.GoodStatus_ (metadata 204 "No Content") "")
                    |> Result.mapError (\error -> ( error, Rpc.Error.code error, Rpc.Error.message error ))
                    |> Expect.equal (Err ( Rpc.Error.fromResponse (answerOf 204 "No Content" ""), Unknown, "No Content" ))
        , test "a Connect error body gives code, message and details, as their binary" <|
            \_ ->
                failed 404
                    "Not Found"
                    """{"code":"not_found","message":"no note","details":[{"type":"google.rpc.RetryInfo","value":"CgIIPA"},{"type":"notes.v1.Note","value":"CgJoaQ==","debug":{"title":"hi"}}]}"""
                    |> Result.mapError (\error -> ( Rpc.Error.code error, Rpc.Error.message error, List.map forms (Rpc.Error.details error) ))
                    |> Expect.equal
                        (Err
                            ( NotFound
                            , "no note"
                            , [ Ok ( "type.googleapis.com/google.rpc.RetryInfo", "CgIIPA==" )
                              , Ok ( "type.googleapis.com/notes.v1.Note", "CgJoaQ==" )
                              ]
                            )
                        )
        , test "a Connect detail is read from its binary, not its debug JSON" <|
            \_ ->
                failed 404 "Not Found" """{"code":"not_found","details":[{"type":"notes.v1.Note","value":"CgJoaQ==","debug":{"title":"other"}}]}"""
                    |> Result.mapError (detailsOf title)
                    |> Expect.equal (Err [ "hi" ])
        , test "a Connect detail with no type, or whose value is not base64, is a problem, and the rest are read" <|
            \_ ->
                failed 404 "Not Found" """{"code":"not_found","message":"gone","details":[{"value":"CgJoaQ=="},{"type":"notes.v1.Note","value":"*"},{"type":"notes.v1.Note","value":"CgJoaQ"},"text"]}"""
                    |> Result.mapError (\error -> ( Rpc.Error.message error, detailsOf title error, problemsOf error ))
                    |> Expect.equal
                        (Err
                            ( "gone"
                            , [ "hi" ]
                            , [ "json : Expecting an OBJECT with a field named `type`"
                              , "json value: Expecting base64 text, standard or URL-safe"
                              , "json : Expecting an OBJECT with a field named `type`"
                              ]
                            )
                        )
        , test "a Connect detail whose value holds a surrogate without its pair is a problem" <|
            \_ ->
                failed 404 "Not Found" """{"code":"not_found","details":[{"type":"notes.v1.Note","value":"\\udc00CgJoaQ"},{"type":"notes.v1.Note","value":"CgJoaQ\\ud800="}]}"""
                    |> Result.mapError problemsOf
                    |> Expect.equal
                        (Err
                            [ "json value: Expecting base64 text, standard or URL-safe"
                            , "json value: Expecting base64 text, standard or URL-safe"
                            ]
                        )
        , fuzz Fuzzers.base64Like "a Connect detail's value is read as base64 by the same rules as a bytes field" <|
            \text ->
                Rpc.Internal.Status.canonicalBase64 text
                    |> Expect.equal (Fuzzers.canonicalBase64 text)
        , test "a Connect detail's binary needs no registry, and unpadded base64 reads as padded" <|
            \_ ->
                ( failed 404 "Not Found" """{"code":"not_found","details":[{"type":"notes.v1.Note","value":"CgJoaQ"}]}"""
                , failed 404 "Not Found" """{"code":"not_found","details":[{"type":"notes.v1.Note","value":"CgJoaQ=="}]}"""
                )
                    |> (\( unpadded, padded ) -> ( Result.mapError Rpc.Error.details unpadded == Result.mapError Rpc.Error.details padded, Result.mapError (detailsOf title) unpadded ))
                    |> Expect.equal ( True, Err [ "hi" ] )
        , test "a Status body's details are proto3 JSON Any objects, read through the registry" <|
            \_ ->
                let
                    body =
                        """{"code":5,"message":"no note","details":[{"@type":"type.googleapis.com/notes.v1.Note","title":"hi"},{"@type":"type.googleapis.com/google.protobuf.Duration","value":"2s"},{"no":"type"}]}"""

                    read client =
                        Rpc.readStringResponse client (getNote { name = "x" }) (Http.BadStatus_ (metadata 404 "Not Found") body)
                            |> Result.mapError
                                (\error ->
                                    ( detailsOf title error
                                    , detailsOf Proto.WellKnown.duration error |> List.map Proto.Duration.toMillis
                                    , problemsOf error
                                    )
                                )

                    noType =
                        "json : Expecting an OBJECT with a field named `@type`"
                in
                ( read (Rpc.Client.withRegistry (Proto.Registry.union noteRegistry Proto.WellKnown.registry) foreign)
                , read foreign
                , read (Rpc.Client.withRegistry noteRegistry foreign)
                    |> Result.mapError (\( _, _, found ) -> found)
                )
                    |> Expect.equal
                        ( Err ( [ "hi" ], [ 2000 ], [ noType ] )
                        , Err
                            ( []
                            , []
                            , [ "unregistered type.googleapis.com/notes.v1.Note"
                              , "unregistered type.googleapis.com/google.protobuf.Duration"
                              , noType
                              ]
                            )
                        , Err [ "unregistered type.googleapis.com/google.protobuf.Duration", noType ]
                        )
        , test "a lenient client registry reads a Status body's detail of a type it lacks as JSON alone, which unpacks" <|
            \_ ->
                let
                    body =
                        """{"code":5,"message":"no note","details":[{"@type":"type.googleapis.com/notes.v1.Note","title":"hi"},{"@type":"type.googleapis.com/google.protobuf.Duration","value":"2s"},{"no":"type"},{"@type":"type.googleapis.com/notes.v1.Note","title":7}]}"""

                    read registry =
                        Rpc.readStringResponse (Rpc.Client.withRegistry registry foreign) (getNote { name = "x" }) (Http.BadStatus_ (metadata 404 "Not Found") body)
                            |> Result.mapError
                                (\error ->
                                    ( ( detailsOf title error
                                      , detailsOf Proto.WellKnown.duration error |> List.map Proto.Duration.toMillis
                                      )
                                    , List.map (Result.map (Proto.Any.bytes >> (/=) Nothing)) (Rpc.Error.details error)
                                        |> List.map (Result.mapError (\_ -> ()))
                                    )
                                )
                in
                ( read (Proto.Registry.lenient Proto.Registry.empty)
                , read (Proto.Registry.lenient noteRegistry)
                )
                    |> Expect.equal
                        ( Err ( ( [ "hi" ], [ 2000 ] ), [ Ok False, Ok False, Err (), Ok False ] )
                        , Err ( ( [ "hi" ], [ 2000 ] ), [ Ok True, Ok False, Err (), Err () ] )
                        )
        , test "a Status body's detail of a registered type that is not its message is its BadJson, failing where its message does" <|
            \_ ->
                Rpc.readStringResponse (Rpc.Client.withRegistry noteRegistry foreign)
                    (getNote { name = "x" })
                    (Http.BadStatus_ (metadata 404 "Not Found") """{"code":5,"details":[{"@type":"type.googleapis.com/notes.v1.Note","title":7}]}""")
                    |> Result.mapError
                        (\error ->
                            List.map
                                (\detail ->
                                    case detail of
                                        Err (Proto.Error.BadJson (Json.Decode.Field field (Json.Decode.Failure text _))) ->
                                            Just ( field, text )

                                        _ ->
                                            Nothing
                                )
                                (Rpc.Error.details error)
                        )
                    |> Expect.equal (Err [ Just ( "title", "Expecting a STRING" ) ])
        , test "details gives those of a type that decode, and an error whose status was not stated has none" <|
            \_ ->
                ( failed 400
                    "Bad Request"
                    """{"code":"invalid_argument","details":[{"type":"notes.v1.Note","value":"CgNvbmU="},{"type":"notes.v1.Note","value":"CgVv"},{"type":"other.v1.Thing","value":"CgJubw=="},{"type":"notes.v1.Note","value":"CgN0d28="}]}"""
                    |> Result.mapError (detailsOf title)
                , ( detailsOf title (httpError 404 "Not Found"), detailsOf title Rpc.Error.timeout )
                )
                    |> Expect.equal ( Err [ "one", "two" ], ( [], [] ) )
        , test "a request holding a value JSON cannot write is not sent, over JSON" <|
            \_ ->
                let
                    unregistered =
                        Rpc.call
                            (Proto.Method.init "notes.v1.Notes"
                                "GetNote"
                                (\_ -> Proto.Json.Encode.timestamp (Proto.Internal.Timestamp.Timestamp { seconds = 300000000000, nanos = 0, wideHigh = 0 }))
                                (\_ -> decodeTitle)
                                (\_ -> Bytes.Encode.sequence [])
                                decodeTitleBinary
                            )
                            { name = "x" }

                    refusal client =
                        refusalOf client unregistered
                in
                ( refusal base
                , refusal (Rpc.client Rpc.Protocol.connectBinary "https://api.example.com")
                )
                    |> Expect.equal
                        ( Just (Rpc.Error.badValue { typeName = "google.protobuf.Timestamp", path = [], message = "the time is outside years 1 to 9999" })
                        , Nothing
                        )
        , test "a transcoded request whose field mask has no JSON form is not sent, rather than sent without the mask" <|
            \_ ->
                let
                    update mask =
                        Routes.updateResource { resource = Just { defaultResource | name = "resources/r" }, updateMask = Just mask }

                    transcoding =
                        over Rpc.Protocol.transcode
                in
                ( refusalOf transcoding (update [ "address_line_1" ])
                , refusalOf transcoding (update [ "a,b" ])
                , ( Result.map .url (Rpc.toRequest transcoding (update [ "display_name", "labels" ]))
                  , refusalOf (Rpc.client Rpc.Protocol.connectBinary "https://api.example.com") (update [ "address_line_1" ])
                  )
                )
                    |> Expect.equal
                        ( Just (Rpc.Error.badValue { typeName = "google.protobuf.FieldMask", path = [ "updateMask" ], message = "a path's JSON form does not read back as the same path" })
                        , Just (Rpc.Error.badValue { typeName = "google.protobuf.FieldMask", path = [ "updateMask" ], message = "a path is empty or holds a comma" })
                        , ( Ok "https://api.example.com/v1/resources/r?update_mask=displayName%2Clabels"
                          , Nothing
                          )
                        )
        , test "an empty field mask is sent as an empty parameter, and an unset one as none" <|
            \_ ->
                let
                    update mask =
                        Routes.updateResource { resource = Just { defaultResource | name = "resources/r" }, updateMask = mask }
                in
                ( Result.map .url (Rpc.toRequest (over Rpc.Protocol.transcode) (update (Just [])))
                , Result.map .url (Rpc.toRequest (over Rpc.Protocol.transcode) (update Nothing))
                )
                    |> Expect.equal
                        ( Ok "https://api.example.com/v1/resources/r?update_mask="
                        , Ok "https://api.example.com/v1/resources/r"
                        )
        , test "message and details are optional" <|
            \_ ->
                failed 503 "Service Unavailable" """{"code":"unavailable"}"""
                    |> Expect.equal (fromBody 503 "Service Unavailable" """{"code":"unavailable"}""" Unavailable "")
        , test "an unknown code name takes the HTTP status's code, the message kept" <|
            \_ ->
                [ failed 400 "Bad Request" """{"code":"teapot","message":"short and stout"}"""
                , failed 503 "Service Unavailable" """{"code":"teapot","message":"short and stout"}"""
                ]
                    |> Expect.equal
                        [ fromBody 400 "Bad Request" """{"code":"teapot","message":"short and stout"}""" Internal "short and stout"
                        , fromBody 503 "Service Unavailable" """{"code":"teapot","message":"short and stout"}""" Unavailable "short and stout"
                        ]
        , test "a failed answer claiming ok takes the HTTP status's code" <|
            \_ ->
                failed 503 "Service Unavailable" """{"code":"ok","message":"fine"}"""
                    |> Expect.equal (fromBody 503 "Service Unavailable" """{"code":"ok","message":"fine"}""" Unavailable "fine")
        , test "a Connect body with a message and a missing or null code takes the HTTP status's code, its message and details kept" <|
            \_ ->
                [ failed 401 "Unauthorized" """{"message":"oops"}"""
                , failed 404 "Not Found" """{"code":null,"message":"gone"}"""
                , failed 429 "Too Many Requests" """{"message":"slow down","details":[]}"""
                ]
                    |> Expect.equal
                        [ fromBody 401 "Unauthorized" """{"message":"oops"}""" Unauthenticated "oops"
                        , fromBody 404 "Not Found" """{"code":null,"message":"gone"}""" Unimplemented "gone"
                        , fromBody 429 "Too Many Requests" """{"message":"slow down","details":[]}""" Unavailable "slow down"
                        ]
        , test "a body with no code and no string message, or a code that is no name, is not a Connect body" <|
            \_ ->
                [ ( 400, """{"error":"bad"}""" ), ( 400, """{"message":3}""" ), ( 400, """{"code":true,"message":"x"}""" ), ( 401, """["oops"]""" ) ]
                    |> List.map (\( status, body ) -> ( failed status "" body, Err (Rpc.Error.fromResponse (answerOf status "" body)) ))
                    |> List.map (\( got, want ) -> got == want)
                    |> Expect.equal [ True, True, True, True ]
        , test "a body without a code states no status, its code inferred from the HTTP status" <|
            \_ ->
                [ ( 400, "{}" ), ( 401, "" ), ( 403, "<html>" ), ( 404, "{\"code\":null}" ), ( 429, "" ), ( 502, "" ), ( 503, "" ), ( 504, "" ), ( 500, "" ), ( 409, "" ) ]
                    |> List.map (\( status, body ) -> failed status "" body |> Result.mapError (\error -> ( error == Rpc.Error.fromResponse (answerOf status "" body), Rpc.Error.code error, Rpc.Error.message error )))
                    |> Expect.equal
                        [ Err ( True, Internal, "HTTP 400" )
                        , Err ( True, Unauthenticated, "HTTP 401" )
                        , Err ( True, PermissionDenied, "HTTP 403" )
                        , Err ( True, Unimplemented, "HTTP 404" )
                        , Err ( True, Unavailable, "HTTP 429" )
                        , Err ( True, Unavailable, "HTTP 502" )
                        , Err ( True, Unavailable, "HTTP 503" )
                        , Err ( True, Unavailable, "HTTP 504" )
                        , Err ( True, Unknown, "HTTP 500" )
                        , Err ( True, Unknown, "HTTP 409" )
                        ]
        , test "a failure that states no status has its status text as its message when there is one" <|
            \_ ->
                failed 502 "Bad Gateway" "upstream reset"
                    |> Result.mapError (\error -> ( error, Rpc.Error.code error, Rpc.Error.message error ))
                    |> Expect.equal (Err ( Rpc.Error.fromResponse (answerOf 502 "Bad Gateway" "upstream reset"), Unavailable, "Bad Gateway" ))
        , test "no answer is a timeout, a network failure, or a call that could not be made" <|
            \_ ->
                [ Http.Timeout_, Http.NetworkError_, Http.BadUrl_ "::" ]
                    |> List.map (Rpc.readStringResponse base (getNote { name = "x" }))
                    |> Expect.equal
                        [ Err Rpc.Error.timeout
                        , Err Rpc.Error.networkError
                        , Err (Rpc.Error.badCall Internal "bad URL: the browser could not read it")
                        ]
        , test "an error the client produced has the code the Connect clients give it" <|
            \_ ->
                let
                    call =
                        getNote { name = "x" }

                    writeLimited =
                        over (Rpc.Protocol.withWriteMaxBytes 10 Rpc.Protocol.connect)
                in
                [ Rpc.Error.timeout
                , Rpc.Error.networkError
                , Rpc.readStringResponse base call (Http.BadUrl_ "::") |> errorOf
                , refusalOf writeLimited call
                    |> Maybe.withDefault (Rpc.Error.badCall Unknown "sent")
                , readAs (limited Rpc.Protocol.connect 10) "{\"title\":\"é\"}" |> errorOf
                , Rpc.readStringResponse base call (Http.GoodStatus_ { url = "", statusCode = 200, statusText = "", headers = Dict.fromList [ ( "content-type", "application/proto" ) ] } "") |> errorOf
                ]
                    |> Expect.equal
                        [ Rpc.Error.timeout
                        , Rpc.Error.networkError
                        , Rpc.Error.badCall Internal "bad URL: the browser could not read it"
                        , Rpc.Error.badCall ResourceExhausted "message size 12 is larger than configured writeMaxBytes 10"
                        , Rpc.Error.badResponse ResourceExhausted "message size 14 is larger than configured readMaxBytes 10" { url = "https://api.example.com/notes.v1.Notes/GetNote", statusCode = 200, statusText = "OK", headers = Dict.empty, body = Rpc.Body.none }
                        , Rpc.Error.badResponse Internal "bad response: content-type application/proto, not application/json" { url = "", statusCode = 200, statusText = "", headers = Dict.fromList [ ( "content-type", "application/proto" ) ], body = Rpc.Body.text "" }
                        ]
        , test "a bad URL's message prints no URL" <|
            \_ ->
                [ "https://user:secret@api.example.com/base/notes.v1.Notes/GetNote?connect=v1&message=%7B%7D"
                , "/api/notes.v1.Notes/GetNote"
                ]
                    |> List.map (\url -> Rpc.readStringResponse base (getNote { name = "x" }) (Http.BadUrl_ url) |> errorOf |> Rpc.Error.message)
                    |> Expect.equal [ "bad URL: the browser could not read it", "bad URL: the browser could not read it" ]
        , test "toString is the code and the message" <|
            \_ ->
                [ Rpc.Error.fromCode NotFound |> Rpc.Error.withMessage "no note"
                , Rpc.Error.fromCode Internal
                , httpError 404 "Not Found"
                , httpError 400 ""
                , Rpc.Error.timeout
                , Rpc.Error.networkError
                , Rpc.Error.badCall Internal "bad URL: ::"
                , Rpc.Error.badCall ResourceExhausted "message size 11 is larger than configured writeMaxBytes 10"
                , Rpc.Error.badResponse ResourceExhausted "message size 11 is larger than configured readMaxBytes 10" ok200
                , Rpc.Error.badResponse Internal "bad response: oops" ok200
                ]
                    |> List.map Rpc.Error.toString
                    |> Expect.equal
                        [ "not_found: no note"
                        , "internal"
                        , "unimplemented: Not Found"
                        , "internal: HTTP 400"
                        , "deadline_exceeded: timeout"
                        , "unavailable: network error"
                        , "internal: bad URL: ::"
                        , "resource_exhausted: message size 11 is larger than configured writeMaxBytes 10"
                        , "resource_exhausted: message size 11 is larger than configured readMaxBytes 10"
                        , "internal: bad response: oops"
                        ]
        ]


{-| The answer an error was read from, kept whether it stated a status or not.
-}
keptResponses : Test
keptResponses =
    let
        answerOver client code headers body =
            Rpc.readStringResponse client
                (getNote { name = "x" })
                (Http.BadStatus_ { url = "https://api.example.com/notes.v1.Notes/GetNote", statusCode = code, statusText = "", headers = Dict.fromList headers } body)
                |> Result.mapError
                    (\error ->
                        let
                            kept got =
                                ( got.statusCode, Dict.get "x-request-id" got.headers, Maybe.withDefault "" (Rpc.Body.toText got.body) )
                        in
                        heldAnswer error |> Maybe.map (\got -> ( Rpc.Error.source error, kept got ))
                    )

        answer =
            answerOver foreign

        connect =
            """{"code":"not_found","message":"no note"}"""

        statusBody =
            """{"code":5,"message":"no note"}"""

        legacy =
            """{"error":{"kind":"missing","id":42}}"""
    in
    describe "the answer an error was read from"
        [ test "a Connect body" <|
            \_ ->
                answer 404 [ ( "x-request-id", "r1" ) ] connect
                    |> Expect.equal (Err (Just ( Just ConnectBody, ( 404, Just "r1", connect ) )))
        , test "a google.rpc.Status body" <|
            \_ ->
                answer 404 [ ( "x-request-id", "r2" ) ] statusBody
                    |> Expect.equal (Err (Just ( Just StatusBody, ( 404, Just "r2", statusBody ) )))
        , test "the grpc-status headers" <|
            \_ ->
                answer 503 [ ( "grpc-status", "14" ), ( "x-request-id", "r3" ) ] "upstream reset"
                    |> Expect.equal (Err (Just ( Just GrpcHeaders, ( 503, Just "r3", "upstream reset" ) )))
        , test "a failure that states no status, the body in a shape the reader does not know" <|
            \_ ->
                answer 404 [ ( "x-request-id", "r4" ) ] legacy
                    |> Expect.equal (Err (Just ( Nothing, ( 404, Just "r4", legacy ) )))
        , test "by default Connect reads only a Connect body: a google.rpc.Status body and the grpc-status headers state no status, the answer kept" <|
            \_ ->
                ( answerOver base 404 [ ( "x-request-id", "r1" ) ] connect
                , answerOver base 404 [ ( "x-request-id", "r2" ) ] statusBody
                , answerOver base 503 [ ( "grpc-status", "14" ), ( "x-request-id", "r3" ) ] "upstream reset"
                )
                    |> Expect.equal
                        ( Err (Just ( Just ConnectBody, ( 404, Just "r1", connect ) ))
                        , Err (Just ( Nothing, ( 404, Just "r2", statusBody ) ))
                        , Err (Just ( Nothing, ( 503, Just "r3", "upstream reset" ) ))
                        )
        , test "a 2xx that is not a Connect success keeps its answer too" <|
            \_ ->
                Rpc.readStringResponse base (getNote { name = "x" }) (Http.GoodStatus_ (metadata 204 "No Content") "")
                    |> Result.mapError
                        (\error ->
                            heldAnswer error
                                |> Maybe.map (\got -> ( got.statusCode, got.statusText, Maybe.withDefault "" (Rpc.Body.toText got.body) ))
                        )
                    |> Expect.equal (Err (Just ( 204, "No Content", "" )))
        , test "the URL the answer came from, after any redirect" <|
            \_ ->
                Rpc.readStringResponse base
                    (getNote { name = "x" })
                    (Http.BadStatus_ { url = "https://api.example.com/moved", statusCode = 404, statusText = "", headers = Dict.empty } "")
                    |> Result.mapError (\error -> heldAnswer error |> Maybe.map .url)
                    |> Expect.equal (Err (Just "https://api.example.com/moved"))
        ]


retries : Test
retries =
    let
        policy =
            Rpc.Retry.on [ Unavailable ]
                |> Rpc.Retry.withBackoff 100
                |> Rpc.Retry.withoutJitter

        delays retry =
            List.map (\tried -> Retry.delay retry Proto.Method.IdempotencyNoSideEffects tried Unavailable)
    in
    describe "retry policy"
        [ test "a listed code waits the backoff, doubled per attempt, until attempts run out" <|
            \_ ->
                delays policy [ 1, 2, 3 ]
                    |> Expect.equal [ Just 100, Just 200, Nothing ]
        , test "the defaults: 3 attempts, 200 ms doubling, idempotent only, jitter" <|
            \_ ->
                let
                    defaults =
                        Rpc.Retry.on [ Unavailable ]
                in
                ( delays defaults [ 1, 2, 3 ]
                , Retry.delay defaults Proto.Method.IdempotencyUnknown 1 Unavailable
                , defaults == (defaults |> Rpc.Retry.withoutJitter)
                )
                    |> Expect.equal ( [ Just 200, Just 400, Nothing ], Nothing, False )
        , test "the defaults cap a wait at 30 seconds" <|
            \_ ->
                delays (Rpc.Retry.on [ Unavailable ] |> Rpc.Retry.withAttempts 20) [ 8, 9, 10 ]
                    |> Expect.equal [ Just 25600, Just 30000, Just 30000 ]
        , test "withMaxBackoff caps the doubling" <|
            \_ ->
                delays (policy |> Rpc.Retry.withAttempts 10 |> Rpc.Retry.withMaxBackoff 350) [ 1, 2, 3, 4 ]
                    |> Expect.equal [ Just 100, Just 200, Just 350, Just 350 ]
        , test "no wait is longer than setTimeout runs, 2^31 - 1 ms" <|
            \_ ->
                delays (policy |> Rpc.Retry.withAttempts 2000 |> Rpc.Retry.withMaxBackoff (1 / 0)) [ 40, 1500 ]
                    |> Expect.equal [ Just 2147483647, Just 2147483647 ]
        , test "a backoff that is not a positive number waits not at all, however many attempts" <|
            \_ ->
                [ 0, -5, 0 / 0 ]
                    |> List.concatMap (\ms -> delays (policy |> Rpc.Retry.withAttempts 2000 |> Rpc.Retry.withBackoff ms) [ 1, 1500 ])
                    |> Expect.equal (List.repeat 6 (Just 0))
        , test "a code not listed stops" <|
            \_ ->
                Retry.delay policy IdempotencyNoSideEffects 1 NotFound
                    |> Expect.equal Nothing
        , test "idempotent-only stops a call that may have side effects; allowNonIdempotent retries it" <|
            \_ ->
                ( Retry.delay policy Proto.Method.IdempotencyUnknown 1 Unavailable
                , Retry.delay (Rpc.Retry.allowNonIdempotent policy) Proto.Method.IdempotencyUnknown 1 Unavailable
                )
                    |> Expect.equal ( Nothing, Just 100 )
        , test "idempotent-only retries both idempotency levels" <|
            \_ ->
                ( Retry.delay policy IdempotencyNoSideEffects 1 Unavailable
                , Retry.delay policy IdempotencyIdempotent 1 Unavailable
                )
                    |> Expect.equal ( Just 100, Just 100 )
        , test "one attempt never retries" <|
            \_ ->
                Retry.delay (Rpc.Retry.withAttempts 1 policy) Proto.Method.IdempotencyNoSideEffects 1 Unavailable
                    |> Expect.equal Nothing
        , test "a timeout retries when DeadlineExceeded is listed, and not otherwise" <|
            \_ ->
                ( Retry.delay (Rpc.Retry.on [ DeadlineExceeded ] |> Rpc.Retry.withBackoff 100) Proto.Method.IdempotencyNoSideEffects 1 (Rpc.Error.code Rpc.Error.timeout)
                , Retry.delay policy Proto.Method.IdempotencyNoSideEffects 1 (Rpc.Error.code Rpc.Error.timeout)
                )
                    |> Expect.equal ( Just 100, Nothing )
        , test "a network failure retries when Unavailable is listed" <|
            \_ ->
                Retry.delay policy IdempotencyNoSideEffects 1 (Rpc.Error.code Rpc.Error.networkError)
                    |> Expect.equal (Just 100)
        , test "idempotent-only stops a transport failure of a call with side effects" <|
            \_ ->
                ( Retry.delay policy Proto.Method.IdempotencyUnknown 1 (Rpc.Error.code Rpc.Error.networkError)
                , Retry.delay (Rpc.Retry.on [ DeadlineExceeded ]) Proto.Method.IdempotencyUnknown 1 (Rpc.Error.code Rpc.Error.timeout)
                )
                    |> Expect.equal ( Nothing, Nothing )
        , describe "jitter" (jitters policy)
        , describe "the schedule" (schedules policy)
        , describe "the deadline" (deadlines policy)
        , describe "a call's own policy" (overrides policy)
        ]


{-| The moment after a first failed attempt of a call without side effects,
failing with `Unavailable`, at the start of the epoch.
-}
moment : Retry.Moment
moment =
    { tried = 1
    , code = Unavailable
    , idempotency = IdempotencyNoSideEffects
    , now = Time.millisToPosix 0
    , elapsed = 0
    }


schedules : Rpc.Retry.Retry -> List Test
schedules policy =
    let
        waits retry =
            List.map (\tried -> Retry.wait retry { moment | tried = tried })

        jittered =
            Rpc.Retry.on [ Unavailable ] |> Rpc.Retry.withAttempts 6
    in
    [ test "the attempts limit stops it" <|
        \_ ->
            waits policy [ 1, 2, 3, 4 ]
                |> Expect.equal [ Just 100, Just 200, Nothing, Nothing ]
    , test "a code not listed stops it" <|
        \_ ->
            ( Retry.wait policy { moment | code = NotFound }
            , Retry.wait policy { moment | code = Unavailable }
            )
                |> Expect.equal ( Nothing, Just 100 )
    , test "idempotent-only stops a method that may have side effects" <|
        \_ ->
            [ IdempotencyNoSideEffects, IdempotencyIdempotent, IdempotencyUnknown ]
                |> List.map (\idempotency -> Retry.wait policy { moment | idempotency = idempotency })
                |> Expect.equal [ Just 100, Just 100, Nothing ]
    , test "the wait doubles up to the cap" <|
        \_ ->
            waits (policy |> Rpc.Retry.withAttempts 6 |> Rpc.Retry.withMaxBackoff 500) [ 1, 2, 3, 4, 5 ]
                |> Expect.equal [ Just 100, Just 200, Just 400, Just 500, Just 500 ]
    , test "without jitter the wait is the bound" <|
        \_ ->
            List.range 0 99
                |> List.map (\ms -> Retry.wait policy { moment | now = Time.millisToPosix (1760000000000 + ms) })
                |> List.all ((==) (Just 100))
                |> Expect.equal True
    , test "with jitter the wait is from zero to the bound" <|
        \_ ->
            List.range 0 999
                |> List.concatMap
                    (\ms ->
                        List.map2
                            (\tried bound ->
                                case Retry.wait jittered { moment | tried = tried, now = Time.millisToPosix (1760000000000 + ms) } of
                                    Just wait ->
                                        wait >= 0 && wait <= bound

                                    Nothing ->
                                        False
                            )
                            [ 1, 2, 3 ]
                            [ 200, 400, 800 ]
                    )
                |> List.all identity
                |> Expect.equal True
    , fuzz moments "next is the wait the loop takes" <|
        \( retry, at ) ->
            Retry.step (Just retry) at.idempotency Just { tried = at.tried, now = at.now, elapsed = at.elapsed } (Err at.code)
                |> Expect.equal
                    (Rpc.Retry.next retry
                        { tried = at.tried
                        , error = Rpc.Error.fromCode at.code
                        , idempotency = at.idempotency
                        , now = at.now
                        , elapsed = at.elapsed
                        }
                    )
    , test "next reads the error's code and stops where nothing was sent" <|
        \_ ->
            let
                internal =
                    Rpc.Retry.on [ Unavailable, Internal ] |> Rpc.Retry.withBackoff 100 |> Rpc.Retry.withoutJitter

                at error =
                    Rpc.Retry.next internal { tried = 1, error = error, idempotency = IdempotencyNoSideEffects, now = moment.now, elapsed = 0 }
            in
            [ at Rpc.Error.networkError, at Rpc.Error.timeout, at (httpError 503 ""), at (httpError 400 ""), at (Rpc.Error.badCall Internal "bad URL: nowhere") ]
                |> Expect.equal [ Just 100, Nothing, Just 100, Just 100, Nothing ]
    , test "next never retries a call that could not be made or an answer that could not be used, whatever the policy's codes" <|
        \_ ->
            let
                listed =
                    Rpc.Retry.on [ ResourceExhausted, Internal, InvalidArgument ] |> Rpc.Retry.withBackoff 100 |> Rpc.Retry.withoutJitter

                at error =
                    Rpc.Retry.next listed { tried = 1, error = error, idempotency = IdempotencyNoSideEffects, now = moment.now, elapsed = 0 }
            in
            [ at (Rpc.Error.badCall ResourceExhausted "message size 11 is larger than configured writeMaxBytes 10")
            , at (Rpc.Error.badResponse ResourceExhausted "message size 11 is larger than configured readMaxBytes 10" ok200)
            , at (Rpc.Error.badCall Internal "invalid header \"a b\"")
            , at (Rpc.Error.badCall InvalidArgument "path field \"name\" does not match notes/*")
            , at (Rpc.Error.badResponse Internal "bad response: oops" ok200)
            , at (Rpc.Error.fromCode ResourceExhausted)
            , at (Rpc.Error.fromCode Internal)
            ]
                |> Expect.equal [ Nothing, Nothing, Nothing, Nothing, Nothing, Just 100, Just 100 ]
    , test "the loop does not wait after a success, without a policy, or for a failure trying again cannot help" <|
        \_ ->
            ( Retry.step (Just policy) IdempotencyNoSideEffects Just { tried = 1, now = moment.now, elapsed = 0 } (Ok ())
            , Retry.step Nothing IdempotencyNoSideEffects Just { tried = 1, now = moment.now, elapsed = 0 } (Err Unavailable)
            , Retry.step (Just policy) IdempotencyNoSideEffects (\_ -> Nothing) { tried = 1, now = moment.now, elapsed = 0 } (Err Unavailable)
            )
                |> Expect.equal ( Nothing, Nothing, Nothing )
    ]


{-| Policies with and without jitter and a deadline, each with a moment after
a failed attempt: any code, idempotency and attempt count, at any time.
-}
moments : Fuzzer ( Rpc.Retry.Retry, Retry.Moment )
moments =
    let
        retry =
            Fuzz.map4
                (\attempts backoff jitter deadline ->
                    Rpc.Retry.on [ Unavailable, ResourceExhausted, DeadlineExceeded ]
                        |> Rpc.Retry.withAttempts attempts
                        |> Rpc.Retry.withBackoff backoff
                        |> (if jitter then
                                identity

                            else
                                Rpc.Retry.withoutJitter
                           )
                        |> (case deadline of
                                Just ms ->
                                    Rpc.Retry.withDeadline ms

                                Nothing ->
                                    identity
                           )
                )
                (Fuzz.intRange 0 8)
                (Fuzz.floatRange 0 5000)
                Fuzz.bool
                (Fuzz.maybe (Fuzz.floatRange -100 60000))

        at =
            Fuzz.map5 Retry.Moment
                (Fuzz.intRange 1 10)
                (Fuzz.oneOfValues [ Unavailable, ResourceExhausted, DeadlineExceeded, NotFound, Internal ])
                (Fuzz.oneOfValues [ IdempotencyNoSideEffects, IdempotencyIdempotent, IdempotencyUnknown ])
                (Fuzz.map Time.millisToPosix (Fuzz.intRange 0 2000000000000))
                (Fuzz.floatRange 0 60000)
    in
    Fuzz.pair retry at


deadlines : Rpc.Retry.Retry -> List Test
deadlines policy =
    let
        bounded =
            policy |> Rpc.Retry.withAttempts 10 |> Rpc.Retry.withDeadline 1000
    in
    [ test "a wait that would reach the deadline stops it" <|
        \_ ->
            [ 0, 899, 900, 2000 ]
                |> List.map (\elapsed -> Retry.wait bounded { moment | elapsed = elapsed })
                |> Expect.equal [ Just 100, Just 100, Nothing, Nothing ]
    , test "a deadline that is not a positive finite number is none" <|
        \_ ->
            [ 0, -5, 0 / 0, 1 / 0 ]
                |> List.map (\ms -> Retry.wait (policy |> Rpc.Retry.withDeadline ms) { moment | elapsed = 1.0e9 })
                |> Expect.equal (List.repeat 4 (Just 100))
    , test "an attempt's budget is what is left of the deadline, at least 1 ms" <|
        \_ ->
            [ 0, 400, 999.5, 5000 ]
                |> List.map (Retry.budget bounded)
                |> Expect.equal [ Just 1000, Just 600, Just 1, Just 1 ]
    , test "without a deadline there is no budget" <|
        \_ ->
            Retry.budget policy 400
                |> Expect.equal Nothing
    , test "an attempt's timeout is the smaller of its own and the budget" <|
        \_ ->
            [ ( Nothing, Nothing ), ( Nothing, Just 500 ), ( Just 300, Nothing ), ( Just 300, Just 500 ), ( Just 300, Just 100 ) ]
                |> List.map (\( left, timeout ) -> Retry.attemptTimeout left timeout)
                |> Expect.equal [ Nothing, Just 500, Just 300, Just 300, Just 100 ]
    , test "a clipped Connect attempt tells the server the clipped timeout" <|
        \_ ->
            let
                c =
                    getNote { name = "notes/42" } |> Rpc.Call.withTimeout 5000
            in
            requestOf base c
                |> withBudget base c (Just 299.5)
                |> (\sent -> ( sent.timeout, List.filter (\( name, _ ) -> name == "Connect-Timeout-Ms") sent.headers ))
                |> Expect.equal ( Just 299.5, [ ( "Connect-Timeout-Ms", "300" ) ] )
    , test "an attempt without a timeout takes the budget as its timeout" <|
        \_ ->
            let
                c =
                    getNote { name = "notes/42" }
            in
            requestOf base c
                |> withBudget base c (Just 700)
                |> (\sent -> ( sent.timeout, List.member ( "Connect-Timeout-Ms", "700" ) sent.headers ))
                |> Expect.equal ( Just 700, True )
    , test "an attempt within the budget, or without one, is sent as it is" <|
        \_ ->
            let
                c =
                    getNote { name = "notes/42" } |> Rpc.Call.withTimeout 200

                sent =
                    requestOf base c
            in
            ( withBudget base c (Just 700) sent == sent
            , withBudget base c Nothing sent == sent
            )
                |> Expect.equal ( True, True )
    , test "a transcoded attempt over a binding is clipped without a header" <|
        \_ ->
            let
                c =
                    listNotes { name = "notes/42" }

                client =
                    over Rpc.Protocol.transcode

                sent =
                    requestOf client c
            in
            withBudget client c (Just 700) sent
                |> Expect.equal { sent | timeout = Just 700 }
    ]


overrides : Rpc.Retry.Retry -> List Test
overrides policy =
    let
        retrying =
            Rpc.Client.withRetry policy base

        own =
            Rpc.Retry.on [ NotFound ]

        inEffect client c =
            Rpc.Internal.Call.retryIn (Rpc.Client.retry client) c
    in
    [ test "a call without a choice takes the client's" <|
        \_ ->
            ( inEffect retrying (getNote { name = "x" }), inEffect base (getNote { name = "x" }) )
                |> Expect.equal ( Just policy, Nothing )
    , test "withRetry replaces the client's, or gives one where it has none" <|
        \_ ->
            ( inEffect retrying (getNote { name = "x" } |> Rpc.Call.withRetry own)
            , inEffect base (getNote { name = "x" } |> Rpc.Call.withRetry own)
            )
                |> Expect.equal ( Just own, Just own )
    , test "withoutRetry leaves none in effect" <|
        \_ ->
            inEffect retrying (getNote { name = "x" } |> Rpc.Call.withoutRetry)
                |> Expect.equal Nothing
    , test "the last choice made holds" <|
        \_ ->
            ( inEffect retrying (getNote { name = "x" } |> Rpc.Call.withoutRetry |> Rpc.Call.withRetry own)
            , inEffect retrying (getNote { name = "x" } |> Rpc.Call.withRetry own |> Rpc.Call.withoutRetry)
            )
                |> Expect.equal ( Just own, Nothing )
    , test "the choice does not change the request" <|
        \_ ->
            requestOf retrying (getNote { name = "x" } |> Rpc.Call.withoutRetry)
                |> Expect.equal (requestOf retrying (getNote { name = "x" }))
    ]


jitters : Rpc.Retry.Retry -> List Test
jitters policy =
    let
        jittered =
            Rpc.Retry.on [ Unavailable ]

        -- Times a millisecond apart, as clients that failed together read them.
        seeds =
            List.range 1760000000000 1760000000999

        draws tried =
            List.map (\seed -> Retry.jitter jittered seed tried 1000) seeds

        mean values =
            List.sum values / toFloat (List.length values)
    in
    [ test "without jitter the wait is the bound" <|
        \_ ->
            Retry.jitter policy 1760000000000 1 1000
                |> Expect.equal 1000
    , test "each wait is from zero to the bound" <|
        \_ ->
            draws 1
                |> List.all (\wait -> wait >= 0 && wait < 1000)
                |> Expect.equal True
    , test "the same time and attempt draw the same wait" <|
        \_ ->
            Retry.jitter jittered 1760000000123 2 1000
                |> Expect.within (Expect.Absolute 0) (Retry.jitter jittered 1760000000123 2 1000)
    , test "waits drawn a millisecond apart spread over the range" <|
        \_ ->
            let
                waits =
                    draws 1

                tenths =
                    List.map (\wait -> floor (wait / 100)) waits
            in
            ( mean waits > 450 && mean waits < 550
            , List.all (\tenth -> List.member tenth tenths) (List.range 0 9)
            )
                |> Expect.equal ( True, True )
    , test "consecutive attempts draw differently" <|
        \_ ->
            List.map2 (/=) (draws 1) (draws 2)
                |> List.filter identity
                |> List.length
                |> Expect.atLeast 990
    ]


protocols : Test
protocols =
    describe "protocols"
        [ test "the names and codecs" <|
            \_ ->
                [ Rpc.Protocol.connect, connectGet, Rpc.Protocol.withMaxGetUrl 10 connectGet, Rpc.Protocol.transcode ]
                    |> List.map (\protocol -> ( Rpc.Protocol.name protocol, Rpc.Protocol.codec protocol ))
                    |> Expect.equal [ ( "connect", "json" ), ( "connect", "json" ), ( "connect", "json" ), ( "transcode", "json" ) ]
        , test "withMaxGetUrl leaves a protocol that sends no GET as it was" <|
            \_ ->
                ( requestOf (over (Rpc.Protocol.withMaxGetUrl 1 Rpc.Protocol.connect)) (getNote { name = "x" })
                , Rpc.Protocol.withMaxGetUrl 1 Rpc.Protocol.transcode
                )
                    |> Expect.equal ( requestOf base (getNote { name = "x" }), Rpc.Protocol.transcode )
        , test "withConnectGet leaves transcoding as it was, and its requests unchanged" <|
            \_ ->
                let
                    unchanged call =
                        requestOf (over (Rpc.Protocol.withConnectGet Rpc.Protocol.transcode)) call
                            == requestOf (over Rpc.Protocol.transcode) call
                in
                ( Rpc.Protocol.withConnectGet Rpc.Protocol.transcode == Rpc.Protocol.transcode
                , List.map (\method -> unchanged (method { name = "x" })) [ getNote, createNote, deleteNote, listNotes ]
                , (requestOf (over (Rpc.Protocol.withConnectGet Rpc.Protocol.transcode)) (getNote { name = "x" })).method
                )
                    |> Expect.equal ( True, [ True, True, True, True ], "POST" )
        , test "Connect starts POST only, and a client holds the protocol it was built over" <|
            \_ ->
                ( Rpc.Client.protocol base == Rpc.Protocol.connect
                , Rpc.Protocol.connect == connectGet
                )
                    |> Expect.equal ( True, False )
        ]


refusals : Test
refusals =
    let
        refusal client c =
            refusalOf client c

        at =
            Rpc.client Rpc.Protocol.connect

        call =
            getNote { name = "x" }
    in
    describe "a call that cannot be sent"
        [ test "a base URL that is an origin or a path is sent" <|
            \_ ->
                [ "https://api.example.com", "https://api.example.com/v1/", "/api", "" ]
                    |> List.map (\u -> refusal (at u) call)
                    |> Expect.equal [ Nothing, Nothing, Nothing, Nothing ]
        , test "a base URL holding a query or a fragment fails unsent as a BadCall, printing no URL" <|
            \_ ->
                [ "https://api.example.com/?key=1", "https://api.example.com/#top" ]
                    |> List.map (\u -> refusal (at u) call)
                    |> Expect.equal
                        [ Just (Rpc.Error.badCall Internal "bad URL: the base URL holds a query or a fragment")
                        , Just (Rpc.Error.badCall Internal "bad URL: the base URL holds a query or a fragment")
                        ]
        , test "a header a request cannot carry fails unsent as a BadCall, naming the first" <|
            \_ ->
                [ refusal (Rpc.Client.withHeaders [ ( "X-Fine", "  ok  " ), ( "Authorization", "Bearer s3cr3t\n" ), ( "Bad Name", "v" ) ] base) call
                , refusal base (call |> Rpc.Call.withHeaders [ ( "Bad Name", "v" ) ])
                , refusal (Rpc.Client.withHeaders [ ( "X-Fine", "  ok  " ) ] base) call
                ]
                    |> Expect.equal [ Just (Rpc.Error.badCall Internal "invalid header \"Authorization\""), Just (Rpc.Error.badCall Internal "invalid header \"Bad Name\""), Nothing ]
        ]


limited : Rpc.Protocol.Protocol Rpc.Json -> Int -> Rpc.Client Rpc.Json
limited protocol limit =
    over (Rpc.Protocol.withReadMaxBytes limit protocol)


{-| A 200 answer with this body to `getNote`, read by a client.
-}
readAs : Rpc.Client Rpc.Json -> String -> Result Error String
readAs client body =
    Rpc.readStringResponse client (getNote { name = "x" }) (Http.GoodStatus_ (metadata 200 "OK") body)


receiveLimits : Test
receiveLimits =
    let
        -- 13 UTF-16 units, 14 bytes of UTF-8: a limit read as String.length
        -- would let it through at 13.
        note =
            "{\"title\":\"é\"}"
    in
    describe "withReadMaxBytes"
        [ test "UTF-8 lengths: one to four bytes a character" <|
            \_ ->
                [ "", "a", "é", "€", "😀", "a😀é" ]
                    |> List.map Rpc.Internal.Limit.utf8Length
                    |> Expect.equal [ 0, 1, 2, 3, 4, 7 ]
        , test "a multi-megabyte body is counted without exhausting the stack" <|
            \_ ->
                Rpc.Internal.Limit.utf8Length (String.repeat 1000000 "aé€😀")
                    |> Expect.equal 10000000
        , test "a body at the limit is read, one byte over is refused with both sizes" <|
            \_ ->
                [ Rpc.Protocol.connect, connectGet, Rpc.Protocol.transcode ]
                    |> List.map (\protocol -> List.map (\limit -> readAs (limited protocol limit) note) [ 14, 13 ])
                    |> List.concat
                    |> Expect.equal
                        (List.concat
                            (List.repeat 3
                                [ Ok "é"
                                , Err
                                    (Rpc.Error.badResponse ResourceExhausted
                                        "message size 14 is larger than configured readMaxBytes 13"
                                        { url = "https://api.example.com/notes.v1.Notes/GetNote", statusCode = 200, statusText = "OK", headers = Dict.empty, body = Rpc.Body.none }
                                    )
                                ]
                            )
                        )
        , test "every protocol starts with no limit" <|
            \_ ->
                [ Rpc.Protocol.connect, connectGet, Rpc.Protocol.transcode ]
                    |> List.map (\protocol -> readAs (over protocol) ("{\"title\":\"" ++ String.repeat 100000 "x" ++ "\"}") |> Result.map String.length)
                    |> Expect.equal [ Ok 100000, Ok 100000, Ok 100000 ]
        , test "an error answer is read whatever its size" <|
            \_ ->
                Rpc.readStringResponse (limited Rpc.Protocol.connect 1) (getNote { name = "x" }) (Http.BadStatus_ (metadata 404 "Not Found") "{\"code\":\"not_found\",\"message\":\"no note\"}")
                    |> Result.mapError (\error -> ( Rpc.Error.code error, Rpc.Error.message error ))
                    |> Expect.equal (Err ( NotFound, "no note" ))
        , test "a limit below 1 is no limit, and removes one set before" <|
            \_ ->
                [ limited Rpc.Protocol.connect 0
                , limited Rpc.Protocol.transcode -1
                , over (Rpc.Protocol.connect |> Rpc.Protocol.withReadMaxBytes 1 |> Rpc.Protocol.withReadMaxBytes 0)
                , limited Rpc.Protocol.connect 1
                ]
                    |> List.map (\client -> readAs client note)
                    |> Expect.equal
                        [ Ok "é"
                        , Ok "é"
                        , Ok "é"
                        , Err (Rpc.Error.badResponse ResourceExhausted "message size 14 is larger than configured readMaxBytes 1" { url = "https://api.example.com/notes.v1.Notes/GetNote", statusCode = 200, statusText = "OK", headers = Dict.empty, body = Rpc.Body.none })
                        ]
        , test "the knob keeps the protocol and its other options" <|
            \_ ->
                ( List.map (Rpc.Protocol.withReadMaxBytes 10 >> Rpc.Protocol.name) [ Rpc.Protocol.connect, Rpc.Protocol.transcode ]
                , requestOf (limited (Rpc.Protocol.withMaxGetUrl 30 connectGet) 10) (getNote { name = "x" })
                    == requestOf (getting (Just 30)) (getNote { name = "x" })
                )
                    |> Expect.equal ( [ "connect", "transcode" ], True )
        ]


sendLimits : Test
sendLimits =
    let
        -- {"name":"é"}: 12 UTF-16 units, 13 bytes of UTF-8.
        call =
            getNote { name = "é" }

        json =
            Rpc.Call.requestJson Proto.Registry.empty call |> Result.map (Json.Encode.encode 0) |> Result.withDefault ""

        tooLarge protocol c =
            (Rpc.Internal.Plan.plan (over protocol) c).tooLarge ()

        refused protocol limit =
            let
                client =
                    over (Rpc.Protocol.withWriteMaxBytes limit protocol)

                plan =
                    Rpc.Internal.Plan.plan client call
            in
            Maybe.map2 (\size error -> ( size, Rpc.Error.code error, Rpc.Error.message error ))
                (plan.tooLarge ())
                (Rpc.Internal.Plan.refused "https://api.example.com" plan (builtOf client call))
    in
    describe "withWriteMaxBytes"
        [ test "the request measured is the JSON a POST sends" <|
            \_ ->
                ( requestOf base call |> .body |> Rpc.Body.toText, String.length json )
                    |> Expect.equal ( Just json, 12 )
        , test "a request at the limit is sent, one byte over is refused with both sizes" <|
            \_ ->
                [ Rpc.Protocol.connect, connectGet, Rpc.Protocol.transcode ]
                    |> List.concatMap (\protocol -> [ refused protocol 13, refused protocol 12 ])
                    |> Expect.equal
                        (List.concat
                            (List.repeat 3
                                [ Nothing
                                , Just ( "message size 13 is larger than configured writeMaxBytes 12", ResourceExhausted, "message size 13 is larger than configured writeMaxBytes 12" )
                                ]
                            )
                        )
        , test "every protocol starts with no limit" <|
            \_ ->
                [ Rpc.Protocol.connect, connectGet, Rpc.Protocol.transcode ]
                    |> List.map (\protocol -> tooLarge protocol (getNote { name = String.repeat 100000 "x" }))
                    |> Expect.equal [ Nothing, Nothing, Nothing ]
        , test "a limit below 1 is no limit, and removes one set before" <|
            \_ ->
                [ Rpc.Protocol.withWriteMaxBytes 0 Rpc.Protocol.transcode
                , Rpc.Protocol.withWriteMaxBytes -1 connectGet
                , Rpc.Protocol.connect |> Rpc.Protocol.withWriteMaxBytes 1 |> Rpc.Protocol.withWriteMaxBytes 0
                , Rpc.Protocol.withWriteMaxBytes 1 Rpc.Protocol.connect
                ]
                    |> List.map (\protocol -> tooLarge protocol call)
                    |> Expect.equal [ Nothing, Nothing, Nothing, Just "message size 13 is larger than configured writeMaxBytes 1" ]
        , test "the knob keeps the protocol and its other options" <|
            \_ ->
                ( List.map (Rpc.Protocol.withWriteMaxBytes 10 >> Rpc.Protocol.name) [ Rpc.Protocol.connect, Rpc.Protocol.transcode ]
                , builtOf (over (Rpc.Protocol.withWriteMaxBytes 10 (Rpc.Protocol.withMaxGetUrl 30 connectGet))) call
                    == builtOf (getting (Just 30)) call
                )
                    |> Expect.equal ( [ "connect", "transcode" ], True )
        ]


encodings : Test
encodings =
    let
        -- A method whose request stops the test if it is ever encoded, with
        -- JSON codecs alone and with both.
        neverEncoded =
            [ Rpc.call (Proto.Method.initJson "notes.v1.Notes" "GetNote" (\_ -> Debug.todo "the message was encoded") (\_ -> decodeTitle))
            , Rpc.call
                (Proto.Method.init "notes.v1.Notes"
                    "GetNote"
                    (\_ -> Debug.todo "the message was encoded")
                    (\_ -> decodeTitle)
                    (\_ -> Bytes.Encode.sequence [])
                    decodeTitleBinary
                )
            ]

        -- The same over a binding read from the JSON, whose answer is the
        -- response's `title` field.
        routedNeverEncoded =
            Rpc.call
                (Proto.Method.initJson "notes.v1.Notes" "GetNote" (\_ -> Debug.todo "the message was encoded") (\_ -> decodeTitle)
                    |> Proto.Internal.Binding.withBindings
                        [ Proto.Http.binding { method = "GET", path = [ Proto.Http.literal "v1", Proto.Http.literal "notes" ], customVerb = Nothing, body = Proto.Http.noBody, responseBody = Just (Proto.Field.descriptor "title" "title" 1 CardinalitySingular (KindScalar ScalarString)), query = [] } ]
                )

        read client c body =
            Rpc.readStringResponse client (c { name = "x" }) (Http.GoodStatus_ (metadata 200 "OK") body)

        -- A request whose JSON says which registry wrote it, in the field
        -- its path binds and the field its body holds alike. No public
        -- encoder's JSON depends on the registry but by an `Any`, so the
        -- method's JSON half is given it directly, replacing the one its
        -- placeholder encoder would give.
        taggedJson (Proto.Internal.Method.Method m) =
            Proto.Internal.Method.Method { m | json = { encode = taggedWith, decoder = m.json.decoder } }

        taggedWith registry r =
            let
                tag =
                    if Proto.Internal.Registry.member "notes.v1.Note" registry then
                        "registered"

                    else
                        "plain"
            in
            Ok (Json.Encode.object [ ( "name", Json.Encode.string ("notes/" ++ r.name ++ "-" ++ tag) ), ( "text", Json.Encode.string tag ) ])

        update =
            Rpc.call
                (Proto.Method.init "notes.v1.Notes"
                    "UpdateNote"
                    (\_ -> Proto.Json.Encode.succeed Json.Encode.null)
                    (\_ -> decodeTitle)
                    (\_ -> Bytes.Encode.sequence [])
                    decodeTitleBinary
                    |> taggedJson
                    |> Proto.Internal.Binding.withBindings
                        [ Proto.Http.binding
                            { method = "PATCH"
                            , path =
                                [ Proto.Http.literal "v1"
                                , Proto.Http.variable { fieldPath = [ Proto.Field.descriptor "name" "name" 1 CardinalitySingular (KindScalar ScalarString) ], template = [ Proto.Http.literal "notes", Proto.Http.wildcard ] }
                                ]
                            , customVerb = Nothing
                            , body = Proto.Http.wholeBody
                            , responseBody = Nothing
                            , query = []
                            }
                        ]
                )
                { name = "42" }

        built client =
            let
                sent =
                    requestOf client update
            in
            ( ( sent.method, sent.url, Rpc.Body.toText sent.body ), Ok sent == Rpc.toRequest client update )
    in
    describe "a request's JSON"
        [ test "an answer is read without encoding the request" <|
            \_ ->
                ( [ Rpc.Protocol.connect, connectGet, Rpc.Protocol.transcode ]
                    |> List.concatMap (\protocol -> List.map (\c -> read (over protocol) c "{\"title\":\"t\"}") neverEncoded)
                , ( read base routedNeverEncoded "{\"title\":\"t\"}", read (over Rpc.Protocol.transcode) routedNeverEncoded "\"t\"" )
                )
                    |> Expect.equal ( List.repeat 6 (Ok "t"), ( Ok "t", Ok "t" ) )
        , test "an interpreted route binds its path and its body from one encoding, the client's registry's" <|
            \_ ->
                ( built (over Rpc.Protocol.transcode)
                , built (Rpc.Client.withRegistry noteRegistry (over Rpc.Protocol.transcode))
                )
                    |> Expect.equal
                        ( ( ( "PATCH", "https://api.example.com/v1/notes/42-plain", Just "{\"text\":\"plain\"}" ), True )
                        , ( ( "PATCH", "https://api.example.com/v1/notes/42-registered", Just "{\"text\":\"registered\"}" ), True )
                        )
        ]


headerRules : Test
headerRules =
    describe "header validation"
        [ test "a value is refused for a newline, NUL or a character above U+00FF" <|
            \_ ->
                [ "ab\ncd", "ab\u{000D}cd", "名", "a\u{0000}b", "fine", "café", "", "a\tb" ]
                    |> List.map Rpc.Internal.Http.validHeaderValue
                    |> Expect.equal [ False, False, False, False, True, True, True, True ]
        , test "a value with spaces and tabs at either end is fine, a trailing newline is not" <|
            \_ ->
                [ "  Bearer x  ", "\tx\t", "x\n", "\u{000D}\nx" ]
                    |> List.map Rpc.Internal.Http.validHeaderValue
                    |> Expect.equal [ True, True, False, False ]
        , test "spaces and tabs anywhere are fine, an invalid character between them is not" <|
            \_ ->
                [ " ", "\t\t", " a b ", "a \t b", " \n ", "\t名\t", "  a\u{0000}  " ]
                    |> List.map Rpc.Internal.Http.validHeaderValue
                    |> Expect.equal [ True, True, True, True, False, False, False ]
        , test "control characters but NUL, LF and CR are fine, as is U+00FF, not U+0100" <|
            \_ ->
                [ "\u{0001}", "\u{001F}", "\u{007F}", "\u{0085}", "ÿ", "Ā" ]
                    |> List.map Rpc.Internal.Http.validHeaderValue
                    |> Expect.equal [ True, True, True, True, True, False ]
        , test "a lone surrogate is refused" <|
            \_ ->
                Rpc.Internal.Http.validHeaderValue (String.left 1 "😀")
                    |> Expect.equal False
        , test "a lone low surrogate is refused wherever it is, in a value or a name" <|
            \_ ->
                let
                    texts =
                        [ "\u{DC00}abc", "a\u{DC00}bc", "abc\u{DC00}", "\u{DC00}", String.right 1 "😀" ++ "x" ]
                in
                ( List.map Rpc.Internal.Http.validHeaderValue texts
                , List.map Rpc.Internal.Http.validHeaderName texts
                , Rpc.Internal.Http.invalidHeader [ ( "X-A", "1" ), ( "X-B", "a\u{DC00}" ) ]
                )
                    |> Expect.equal ( List.repeat 5 False, List.repeat 5 False, Just "X-B" )
        , test "a surrogate pair is one character above U+00FF" <|
            \_ ->
                ( Rpc.Internal.Http.validHeaderValue "a😀b", Rpc.Internal.Http.validHeaderName "a😀b" )
                    |> Expect.equal ( False, False )
        , test "a name must be a token" <|
            \_ ->
                [ "X-Request-Id", "x_y.z~!#$%&'*+^`|", "", "Bad Name", "a:b", "a\nb", "Ä", "(x)" ]
                    |> List.map Rpc.Internal.Http.validHeaderName
                    |> Expect.equal [ True, True, False, False, False, False, False, False ]
        , test "the first header a browser would refuse is named" <|
            \_ ->
                [ [ ( "A", "1" ), ( "B", "名" ), ( "C d", "3" ) ], [ ( "A", "1" ) ], [] ]
                    |> List.map Rpc.Internal.Http.invalidHeader
                    |> Expect.equal [ Just "B", Nothing, Nothing ]
        , test "Rpc.toRequest refuses an invalid header, as sending does" <|
            \_ ->
                Rpc.toRequest base (getNote { name = "x" } |> Rpc.Call.withHeaders [ ( "X-User", "名" ) ])
                    |> Result.map .headers
                    |> Expect.equal (Err (Rpc.Error.badCall Internal "invalid header \"X-User\""))
        , test "an invalid header is Internal, named in the message without its value" <|
            \_ ->
                let
                    c =
                        getNote { name = "x" } |> Rpc.Call.withHeaders [ ( "X-User", "名" ) ]
                in
                refusalOf base c
                    |> Expect.equal (Just (Rpc.Error.badCall Internal "invalid header \"X-User\""))
        ]


bodies : Test
bodies =
    describe "Rpc.Body"
        [ test "text reads back, none has no text" <|
            \_ ->
                ( Rpc.Body.toText (Rpc.Body.text "{}"), Rpc.Body.toText Rpc.Body.none )
                    |> Expect.equal ( Just "{}", Nothing )
        , test "a GET has no body, a POST the request's JSON" <|
            \_ ->
                ( Rpc.Body.toText (requestOf (getting Nothing) (getNote { name = "x" })).body
                , Rpc.Body.toText (requestOf base (getNote { name = "x" })).body
                )
                    |> Expect.equal ( Nothing, Just "{\"name\":\"x\"}" )
        ]


traces : Test
traces =
    let
        sent =
            requestOf base (getNote { name = "notes/42" })

        trace error status attempts =
            Rpc.Internal.Trace.Trace
                { serviceName = "notes.v1.Notes"
                , methodName = "GetNote"
                , protocol = "connect"
                , codec = "json"
                , binding = Nothing
                , request = sent
                , requestBase64 = Nothing
                , httpStatus = status
                , headers = Dict.fromList [ ( "content-type", "application/json" ) ]
                , trailers = Dict.empty
                , code = error
                , detailProblems = []
                , duration = 12.4
                , attempts = attempts
                }

        succeeded =
            trace Nothing (Just 200) 1
    in
    describe "Rpc.Trace"
        [ test "toJson gives every field under its key" <|
            \_ ->
                Json.Encode.encode 0 (Rpc.Trace.toJson succeeded)
                    |> Expect.equal
                        ("""{"service":"notes.v1.Notes","method":"GetNote","procedure":"/notes.v1.Notes/GetNote","protocol":"connect","codec":"json","binding":null,"""
                            ++ """"request":{"method":"POST","url":"https://api.example.com/notes.v1.Notes/GetNote","headers":[["Connect-Protocol-Version","1"]],"body":"{\\"name\\":\\"notes/42\\"}","timeout":null,"withCredentials":false},"""
                            ++ """"httpStatus":200,"headers":{"content-type":"application/json"},"trailers":{},"code":"ok","detailProblems":[],"duration":12.4,"attempts":1}"""
                        )
        , test "toJson gives a failure's code as Connect writes it" <|
            \_ ->
                trace (Just DeadlineExceeded) Nothing 2
                    |> Rpc.Trace.toJson
                    |> Json.Decode.decodeValue (Json.Decode.map2 Tuple.pair (Json.Decode.field "code" Json.Decode.string) (Json.Decode.field "httpStatus" (Json.Decode.null ())))
                    |> Expect.equal (Ok ( "deadline_exceeded", () ))
        , test "toString is one line without the request" <|
            \_ ->
                [ Rpc.Trace.toString succeeded
                , Rpc.Trace.toString (trace (Just Unavailable) Nothing 3)
                ]
                    |> Expect.equal
                        [ "notes.v1.Notes/GetNote over connect: ok, HTTP 200, 1 attempt, 12 ms"
                        , "notes.v1.Notes/GetNote over connect: unavailable, no answer, 3 attempts, 12 ms"
                        ]
        , test "a status's detail problems are in the trace, in toJson and counted in toString" <|
            \_ ->
                let
                    c =
                        getNote { name = "notes/42" }

                    plan =
                        Rpc.Internal.Plan.plan base c

                    status =
                        { code = NotFound
                        , message = "gone"
                        , details =
                            [ Err (Proto.Error.UnregisteredType "type.googleapis.com/google.rpc.ErrorInfo")
                            , Ok (Proto.Any.pack Proto.WellKnown.stringValue "kept")
                            , Err (Proto.Error.BadBinary { typeName = "google.rpc.Status", reason = Proto.Error.InvalidWireType 7, path = [], offset = 0 })
                            , Err (Proto.Error.BadJson (Json.Decode.Failure "no type" (Json.Encode.object [])))
                            ]
                        , source = ConnectBody
                        }

                    traced =
                        Rpc.Internal.Trace.init (Rpc.Client.protocol base) c plan sent { attempts = 1, metadata = Nothing, result = Err (Rpc.Error.fromStatus status blank) } 9
                in
                ( Rpc.Trace.toJson traced |> Json.Decode.decodeValue (Json.Decode.field "detailProblems" (Json.Decode.list Json.Decode.string))
                , Rpc.Trace.toString traced
                )
                    |> Expect.equal
                        ( Ok
                            [ "An Any holding type.googleapis.com/google.rpc.ErrorInfo was converted through a registry that has no entry for its type."
                            , "Not a google.rpc.Status in protobuf binary: a field has wire type 7, which proto3 does not use, at byte 0."
                            , "Problem with the given value:\n\n{}\n\nno type"
                            ]
                        , "notes.v1.Notes/GetNote over connect: not_found (3 details unread), no answer, 1 attempt, 9 ms"
                        )
        , test "the procedure is the call's" <|
            \_ ->
                Rpc.Trace.procedure succeeded
                    |> Expect.equal "/notes.v1.Notes/GetNote"
        , test "the accessors" <|
            \_ ->
                ( ( Rpc.Trace.serviceName succeeded, Rpc.Trace.methodName succeeded, ( Rpc.Trace.protocol succeeded, Rpc.Trace.codec succeeded ) )
                , ( Rpc.Trace.binding succeeded, Rpc.Trace.request succeeded == sent, Rpc.Trace.httpStatus succeeded )
                , ( Rpc.Trace.code succeeded, Rpc.Trace.duration succeeded, Rpc.Trace.attempts succeeded )
                )
                    |> Expect.equal
                        ( ( "notes.v1.Notes", "GetNote", ( "connect", "json" ) )
                        , ( Nothing, True, Just 200 )
                        , ( Nothing, 12.4, 1 )
                        )
        ]


trailers : Test
trailers =
    let
        split pairs =
            Rpc.splitTrailers (Dict.fromList pairs)

        answered headers =
            { url = "https://api.example.com/notes.v1.Notes/GetNote"
            , statusCode = 200
            , statusText = "OK"
            , headers = Dict.fromList headers
            }

        -- How taskTraced fills a Trace's headers and trailers from an answer.
        traceMetadata answer =
            Rpc.Internal.Envelope.metadataOf answer
                |> Maybe.map (.headers >> Rpc.splitTrailers)
    in
    describe "headers and trailers"
        [ test "a trailer- header of any case is a trailer, its name without the prefix" <|
            \_ ->
                split [ ( "Trailer-X-Custom-Trailer", "a" ), ( "TRAILER-x-other", "b" ), ( "trailer-lower", "c" ) ]
                    |> Expect.equal
                        { headers = Dict.empty
                        , trailers = Dict.fromList [ ( "x-custom-trailer", "a" ), ( "x-other", "b" ), ( "lower", "c" ) ]
                        }
        , test "header names are lowercased" <|
            \_ ->
                split [ ( "Content-Type", "application/json" ), ( "X-Custom-Header", "v" ) ]
                    |> Expect.equal
                        { headers = Dict.fromList [ ( "content-type", "application/json" ), ( "x-custom-header", "v" ) ]
                        , trailers = Dict.empty
                        }
        , test "no trailer- headers leave the trailers empty" <|
            \_ ->
                (split [ ( "trailer", "x-custom-trailer" ), ( "grpc-trailer-x", "v" ) ]).trailers
                    |> Expect.equal Dict.empty
        , test "a header named trailer- alone stays a header" <|
            \_ ->
                split [ ( "Trailer-", "v" ) ]
                    |> Expect.equal { headers = Dict.fromList [ ( "trailer-", "v" ) ], trailers = Dict.empty }
        , test "names differing only in case are joined with a comma" <|
            \_ ->
                split [ ( "X-Dup", "a" ), ( "x-dup", "b" ), ( "Trailer-T", "c" ), ( "trailer-t", "d" ) ]
                    |> Expect.equal
                        { headers = Dict.fromList [ ( "x-dup", "a, b" ) ]
                        , trailers = Dict.fromList [ ( "t", "c, d" ) ]
                        }
        , test "an answer's headers reach the trace split" <|
            \_ ->
                Http.GoodStatus_ (answered [ ( "content-type", "application/json" ), ( "x-custom-header", "foo, bar" ), ( "trailer-x-custom-trailer", "baz" ) ]) "{}"
                    |> traceMetadata
                    |> Expect.equal
                        (Just
                            { headers = Dict.fromList [ ( "content-type", "application/json" ), ( "x-custom-header", "foo, bar" ) ]
                            , trailers = Dict.fromList [ ( "x-custom-trailer", "baz" ) ]
                            }
                        )
        , test "an error answer's headers reach the trace split" <|
            \_ ->
                Http.BadStatus_ (answered [ ( "trailer-x-custom-trailer", "baz" ) ]) "{}"
                    |> traceMetadata
                    |> Maybe.map .trailers
                    |> Expect.equal (Just (Dict.fromList [ ( "x-custom-trailer", "baz" ) ]))
        , test "no answer, no metadata" <|
            \_ ->
                [ Http.Timeout_, Http.NetworkError_, Http.BadUrl_ "x" ]
                    |> List.map traceMetadata
                    |> Expect.equal [ Nothing, Nothing, Nothing ]
        ]
