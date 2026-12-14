port module NoAny exposing (main)

{-| A generated Connect call whose messages hold no `Any`, from a client
given no registry. It must hold none of the conversion of an `Any` from
proto3 JSON, which only a registry installs to read a `google.rpc.Status`
body's details (`just pay-for-use-check`).
-}

import Connectrpc.Eliza.V1.ElizaService as ElizaService
import Rpc
import Rpc.Error
import Rpc.Protocol


port reply : String -> Cmd msg


main : Program String () (Result Rpc.Error String)
main =
    Platform.worker
        { init =
            \sentence ->
                ( ()
                , ElizaService.say { sentence = sentence }
                    |> Rpc.send (Rpc.client Rpc.Protocol.connect "https://api.example.com") (Result.map .sentence)
                )
        , update =
            \result _ ->
                case result of
                    Ok sentence ->
                        ( (), reply sentence )

                    Err error ->
                        ( (), reply (Rpc.Error.message error) )
        , subscriptions = \_ -> Sub.none
        }
