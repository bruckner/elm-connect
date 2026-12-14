module Rpc.ClientTest exposing (suite)

{-| Clients and protocols hold functions, every one a top-level function a
constructor or modifier put there, with their settings as data: two built
alike from top-level registries are `==`, and two that differ compare unequal
on their data before `==` would reach a function, which would throw. A
registry built where the client is holds fresh functions per `register`, so
two such clients built alike throw on `==`; the registry is the client's last
part, so two that differ in anything else compare unequal before reaching it.
-}

import Expect
import Json.Encode
import Proto.Any
import Proto.Error
import Proto.Registry
import Proto.WellKnown
import Rpc
import Rpc.Client
import Rpc.Code
import Rpc.Protocol exposing (Protocol)
import Rpc.Retry exposing (Retry)
import Test exposing (Test, describe, test)


url : String
url =
    "https://api.example.com"


policy : Retry
policy =
    Rpc.Retry.on [ Rpc.Code.Unavailable ]
        |> Rpc.Retry.withAttempts 5
        |> Rpc.Retry.withBackoff 100
        |> Rpc.Retry.withMaxBackoff 1000
        |> Rpc.Retry.withDeadline 10000
        |> Rpc.Retry.withoutJitter
        |> Rpc.Retry.allowNonIdempotent


{-| Every modifier, each named, as protocol modifiers and client modifiers.
-}
type alias Modifiers codec =
    { protocol : List ( String, Protocol codec -> Protocol codec )
    , client : List ( String, Rpc.Client codec -> Rpc.Client codec )
    }


modifiers : Modifiers codec
modifiers =
    { protocol =
        [ ( "withConnectGet", Rpc.Protocol.withConnectGet )
        , ( "withMaxGetUrl", Rpc.Protocol.withMaxGetUrl 2048 )
        , ( "withReadMaxBytes", Rpc.Protocol.withReadMaxBytes 1000000 )
        , ( "withWriteMaxBytes", Rpc.Protocol.withWriteMaxBytes 100000 )
        , ( "withForeignErrors", Rpc.Protocol.withForeignErrors )
        ]
    , client =
        [ ( "withHeaders", Rpc.Client.withHeaders [ ( "Authorization", "Bearer t" ) ] )
        , ( "withTimeout", Rpc.Client.withTimeout 5000 )
        , ( "withCredentials", Rpc.Client.withCredentials )
        , ( "withRetry", Rpc.Client.withRetry policy )
        ]
    }


names : List String
names =
    List.map Tuple.first modifiers.protocol ++ List.map Tuple.first modifiers.client


{-| A client over `protocol` with every modifier whose name `keep` accepts.
-}
built : (String -> Bool) -> Protocol codec -> Rpc.Client codec
built keep protocol =
    let
        apply ( name, modify ) value =
            if keep name then
                modify value

            else
                value
    in
    Rpc.client (List.foldl apply protocol modifiers.protocol) url
        |> (\client -> List.foldl apply client modifiers.client)


every : Protocol codec -> Rpc.Client codec
every =
    built (always True)


{-| For each modifier, `every` over `protocol` but for it.
-}
allBut : Protocol codec -> List ( String, Rpc.Client codec )
allBut protocol =
    List.map (\name -> ( name, built ((/=) name) protocol )) names


{-| Clients over `protocol` differing from `every` over it in one modifier's
argument each.
-}
otherwise : Protocol codec -> List ( String, Rpc.Client codec )
otherwise protocol =
    let
        -- The protocol modifier is applied last, over every other one.
        protocolWith modify =
            Rpc.client (modify (Rpc.Client.protocol (every protocol))) url
                |> (\client -> List.foldl (\( _, modifyClient ) -> modifyClient) client modifiers.client)
    in
    [ ( "withMaxGetUrl", protocolWith (Rpc.Protocol.withMaxGetUrl 10) )
    , ( "withReadMaxBytes", protocolWith (Rpc.Protocol.withReadMaxBytes 10) )
    , ( "withWriteMaxBytes", protocolWith (Rpc.Protocol.withWriteMaxBytes 10) )
    , ( "withHeaders", every protocol |> Rpc.Client.withHeaders [ ( "X", "1" ) ] )
    , ( "withTimeout", every protocol |> Rpc.Client.withTimeout 10 )
    , ( "withRetry", every protocol |> Rpc.Client.withRetry (Rpc.Retry.on [ Rpc.Code.Aborted ]) )
    ]


base : Rpc.Client Rpc.Json
base =
    Rpc.client Rpc.Protocol.connect url


topLevel : Proto.Registry.Registry
topLevel =
    Proto.Registry.empty |> Proto.Registry.register Proto.WellKnown.duration


{-| A client whose registry is a union of top-level registries, built where
the client is: each call builds its own union of the same entries.
-}
unionInline : () -> Rpc.Client Rpc.Json
unionInline () =
    base |> Rpc.Client.withRegistry (Proto.Registry.unionAll [ topLevel, Proto.WellKnown.registry ])


{-| A registry built where it is used: each call registers its entry
afresh, so two such registries hold different functions.
-}
inPlace : () -> Proto.Registry.Registry
inPlace () =
    Proto.Registry.empty |> Proto.Registry.register Proto.WellKnown.duration


{-| Clients differing from `base` in one modifier each.
-}
variants : List ( String, Rpc.Client Rpc.Json )
variants =
    [ ( "protocol", Rpc.client Rpc.Protocol.transcode url )
    , ( "base URL", Rpc.client Rpc.Protocol.connect "https://other.example.com" )
    , ( "withConnectGet", Rpc.client (Rpc.Protocol.withConnectGet Rpc.Protocol.connect) url )
    , ( "withMaxGetUrl", Rpc.client (Rpc.Protocol.withMaxGetUrl 10 Rpc.Protocol.connect) url )
    , ( "withReadMaxBytes", Rpc.client (Rpc.Protocol.withReadMaxBytes 10 Rpc.Protocol.connect) url )
    , ( "withWriteMaxBytes", Rpc.client (Rpc.Protocol.withWriteMaxBytes 10 Rpc.Protocol.connect) url )
    , ( "withForeignErrors", Rpc.client (Rpc.Protocol.withForeignErrors Rpc.Protocol.connect) url )
    , ( "withHeaders", base |> Rpc.Client.withHeaders [ ( "X", "1" ) ] )
    , ( "withTimeout", base |> Rpc.Client.withTimeout 10 )
    , ( "withCredentials", base |> Rpc.Client.withCredentials )
    , ( "withRetry", base |> Rpc.Client.withRetry (Rpc.Retry.on [ Rpc.Code.Unavailable ]) )
    ]


{-| Each named client compared with `to` both ways round, as names of the
ones that compare equal.
-}
equalTo : Rpc.Client codec -> List ( String, Rpc.Client codec ) -> List String
equalTo to clients =
    List.filterMap
        (\( name, other ) ->
            if other == to || to == other then
                Just name

            else
                Nothing
        )
        clients


suite : Test
suite =
    describe "Rpc.Client"
        [ equality
        , readers
        , json
        ]


equality : Test
equality =
    describe "== on clients"
        [ test "two clients built alike with every modifier are ==, over each protocol" <|
            \_ ->
                [ every Rpc.Protocol.connect == every Rpc.Protocol.connect
                , every Rpc.Protocol.transcode == every Rpc.Protocol.transcode
                , every Rpc.Protocol.connectBinary == every Rpc.Protocol.connectBinary
                , every Rpc.Protocol.grpcWeb == every Rpc.Protocol.grpcWeb
                ]
                    |> Expect.equal [ True, True, True, True ]
        , test "a client is == to itself and to one built alike without modifiers" <|
            \_ ->
                ( base == base, base == Rpc.client Rpc.Protocol.connect url )
                    |> Expect.equal ( True, True )
        , test "clients differing from a bare client in one modifier compare unequal, without throwing" <|
            \_ ->
                equalTo base variants
                    |> Expect.equal []
        , test "over Connect, a client lacking any one modifier compares unequal to one with all, without throwing" <|
            \_ ->
                ( equalTo (every Rpc.Protocol.connect) (allBut Rpc.Protocol.connect)
                , equalTo (every Rpc.Protocol.connectBinary) (allBut Rpc.Protocol.connectBinary)
                )
                    |> Expect.equal ( [], [] )
        , test "over transcoding, only the Connect GET modifiers, which leave it as it was, compare equal" <|
            \_ ->
                equalTo (every Rpc.Protocol.transcode) (allBut Rpc.Protocol.transcode)
                    |> Expect.equal [ "withConnectGet", "withMaxGetUrl" ]
        , test "over gRPC-Web, only the Connect GET modifiers, which leave it as it was, compare equal" <|
            \_ ->
                equalTo (every Rpc.Protocol.grpcWeb) (allBut Rpc.Protocol.grpcWeb)
                    |> Expect.equal [ "withConnectGet", "withMaxGetUrl" ]
        , test "a gRPC-Web client compares unequal to a Connect proto one built alike, without throwing" <|
            \_ ->
                ( every Rpc.Protocol.grpcWeb == every Rpc.Protocol.connectBinary
                , Rpc.client Rpc.Protocol.grpcWeb url == Rpc.client Rpc.Protocol.connectBinary url
                )
                    |> Expect.equal ( False, False )
        , test "clients differing in one modifier's argument compare unequal, over each protocol" <|
            \_ ->
                [ equalTo (every Rpc.Protocol.connect) (otherwise Rpc.Protocol.connect)
                , equalTo (every Rpc.Protocol.transcode) (otherwise Rpc.Protocol.transcode)
                , equalTo (every Rpc.Protocol.connectBinary) (otherwise Rpc.Protocol.connectBinary)
                , equalTo (every Rpc.Protocol.grpcWeb) (otherwise Rpc.Protocol.grpcWeb)
                ]
                    |> Expect.equal [ [], [ "withMaxGetUrl" ], [], [ "withMaxGetUrl" ] ]
        , test "a limit below 1 is no limit: a protocol given one, or given a limit then one, is == to one never given any" <|
            \_ ->
                let
                    unlimited protocol =
                        [ Rpc.Protocol.withReadMaxBytes 0 protocol
                        , Rpc.Protocol.withWriteMaxBytes -1 protocol
                        , protocol |> Rpc.Protocol.withReadMaxBytes 1000 |> Rpc.Protocol.withReadMaxBytes 0
                        , protocol |> Rpc.Protocol.withWriteMaxBytes 1000 |> Rpc.Protocol.withWriteMaxBytes -5
                        ]
                            |> List.map (\other -> other == protocol && protocol == other)
                in
                [ unlimited Rpc.Protocol.connect
                , unlimited Rpc.Protocol.transcode
                , unlimited Rpc.Protocol.connectBinary
                , unlimited Rpc.Protocol.grpcWeb
                ]
                    |> Expect.equal (List.repeat 4 [ True, True, True, True ])
        , test "a limit below 1 removes only its own limit" <|
            \_ ->
                (Rpc.Protocol.connectBinary
                    |> Rpc.Protocol.withReadMaxBytes 10
                    |> Rpc.Protocol.withWriteMaxBytes 20
                    |> Rpc.Protocol.withReadMaxBytes 0
                )
                    == Rpc.Protocol.withWriteMaxBytes 20 Rpc.Protocol.connectBinary
                    |> Expect.equal True
        , test "two clients given one top-level registry are ==" <|
            \_ ->
                (base |> Rpc.Client.withRegistry topLevel)
                    == (base |> Rpc.Client.withRegistry topLevel)
                    |> Expect.equal True
        , test "a client given the empty registry is == to one given none; one given another registry, or a lenient one, is not, without throwing" <|
            \_ ->
                ( ( (base |> Rpc.Client.withRegistry Proto.Registry.empty) == base
                  , base == (base |> Rpc.Client.withRegistry Proto.Registry.empty)
                  )
                , ( (base |> Rpc.Client.withRegistry topLevel) == base
                  , base == (base |> Rpc.Client.withRegistry (Proto.Registry.lenient Proto.Registry.empty))
                  )
                )
                    |> Expect.equal ( ( True, True ), ( False, False ) )
        , test "two clients given a union of top-level registries built inline are ==" <|
            \_ ->
                unionInline () == unionInline () |> Expect.equal True
        , test "clients with a registry built in place, differing in anything else, compare unequal without throwing" <|
            \_ ->
                equalTo (base |> Rpc.Client.withRegistry (inPlace ()))
                    (List.map (Tuple.mapSecond (Rpc.Client.withRegistry (inPlace ()))) variants)
                    |> Expect.equal []

        -- Not covered: two clients built alike whose registries are built
        -- alike in place with `Proto.Registry.register`. Each `register`
        -- builds its entry's conversions as new closures, and `==` on two
        -- clients built alike reaches the registry, their last part, and
        -- throws on those closures.
        , test "two retry policies built alike are ==, two that differ are not" <|
            \_ ->
                ( Rpc.Retry.on [ Rpc.Code.Unavailable ] == Rpc.Retry.on [ Rpc.Code.Unavailable ]
                , Rpc.Retry.on [ Rpc.Code.Unavailable ] == Rpc.Retry.on [ Rpc.Code.Aborted ]
                , policy == Rpc.Retry.withAttempts 6 policy
                )
                    |> Expect.equal ( True, False, False )
        ]


readers : Test
readers =
    describe "readers"
        [ test "a bare client reads back what built it, and no settings" <|
            \_ ->
                ( ( Rpc.Client.protocol base == Rpc.Protocol.connect, Rpc.Client.baseUrl base )
                , ( Rpc.Client.headers base, Rpc.Client.timeout base )
                , ( Rpc.Client.credentials base, Rpc.Client.retry base )
                )
                    |> Expect.equal ( ( True, url ), ( [], Nothing ), ( False, Nothing ) )
        , test "a client with every modifier reads each back" <|
            \_ ->
                let
                    client =
                        every Rpc.Protocol.connectBinary
                in
                ( ( Rpc.Client.protocol client
                        == (Rpc.Protocol.connectBinary
                                |> Rpc.Protocol.withConnectGet
                                |> Rpc.Protocol.withMaxGetUrl 2048
                                |> Rpc.Protocol.withReadMaxBytes 1000000
                                |> Rpc.Protocol.withWriteMaxBytes 100000
                                |> Rpc.Protocol.withForeignErrors
                           )
                  , Rpc.Client.baseUrl client
                  )
                , ( Rpc.Client.headers client, Rpc.Client.timeout client )
                , ( Rpc.Client.credentials client, Rpc.Client.retry client == Just policy )
                )
                    |> Expect.equal ( ( True, url ), ( [ ( "Authorization", "Bearer t" ) ], Just 5000 ), ( True, True ) )
        , test "a client converts an Any through no type until a registry is set, then through the one set" <|
            \_ ->
                let
                    written client =
                        Proto.Any.toJson (Rpc.Client.registry client) (Proto.Any.pack Proto.WellKnown.stringValue "kept")
                            |> Result.map (Json.Encode.encode 0)
                in
                ( written base, written (base |> Rpc.Client.withRegistry Proto.WellKnown.registry) )
                    |> Expect.equal
                        ( Err (Proto.Error.UnregisteredType "type.googleapis.com/google.protobuf.StringValue")
                        , Ok """{"@type":"type.googleapis.com/google.protobuf.StringValue","value":"kept"}"""
                        )
        , test "headers added twice are kept in order" <|
            \_ ->
                base
                    |> Rpc.Client.withHeaders [ ( "A", "1" ) ]
                    |> Rpc.Client.withHeaders [ ( "B", "2" ) ]
                    |> Rpc.Client.headers
                    |> Expect.equal [ ( "A", "1" ), ( "B", "2" ) ]
        , test "a protocol's name and codec" <|
            \_ ->
                [ ( Rpc.Protocol.name Rpc.Protocol.connect, Rpc.Protocol.codec Rpc.Protocol.connect )
                , ( Rpc.Protocol.name Rpc.Protocol.connectBinary, Rpc.Protocol.codec Rpc.Protocol.connectBinary )
                , ( Rpc.Protocol.name Rpc.Protocol.transcode, Rpc.Protocol.codec Rpc.Protocol.transcode )
                , ( Rpc.Protocol.name Rpc.Protocol.grpcWeb, Rpc.Protocol.codec Rpc.Protocol.grpcWeb )
                ]
                    |> Expect.equal [ ( "connect", "json" ), ( "connect", "proto" ), ( "transcode", "json" ), ( "grpc-web", "proto" ) ]
        ]


json : Test
json =
    describe "toJson"
        [ test "a client's data reads back, as JSON for logs" <|
            \_ ->
                Json.Encode.encode 0 (Rpc.Client.toJson (Rpc.client (Rpc.Protocol.withConnectGet Rpc.Protocol.connect) url |> Rpc.Client.withTimeout 5000))
                    |> Expect.equal """{"protocol":{"name":"connect","codec":"json","get":true,"maxGetUrl":null,"readMaxBytes":null,"writeMaxBytes":null,"foreignErrors":false},"baseUrl":"https://api.example.com","headers":[],"timeout":5000,"withCredentials":false,"retry":false}"""
        , test "a client with every modifier, over Connect proto" <|
            \_ ->
                Json.Encode.encode 0 (Rpc.Client.toJson (every Rpc.Protocol.connectBinary))
                    |> Expect.equal """{"protocol":{"name":"connect","codec":"proto","get":true,"maxGetUrl":2048,"readMaxBytes":1000000,"writeMaxBytes":100000,"foreignErrors":true},"baseUrl":"https://api.example.com","headers":[["Authorization","Bearer t"]],"timeout":5000,"withCredentials":true,"retry":true}"""
        , test "the Connect GET options do not reach gRPC-Web" <|
            \_ ->
                Json.Encode.encode 0 (Rpc.Protocol.toJson (Rpc.Client.protocol (every Rpc.Protocol.grpcWeb)))
                    |> Expect.equal """{"name":"grpc-web","codec":"proto","get":false,"maxGetUrl":null,"readMaxBytes":1000000,"writeMaxBytes":100000,"foreignErrors":true}"""
        , test "the Connect GET options do not reach transcoding" <|
            \_ ->
                Json.Encode.encode 0 (Rpc.Protocol.toJson (Rpc.Client.protocol (every Rpc.Protocol.transcode)))
                    |> Expect.equal """{"name":"transcode","codec":"json","get":false,"maxGetUrl":null,"readMaxBytes":1000000,"writeMaxBytes":100000,"foreignErrors":true}"""
        ]
