port module Plain exposing (main)

{-| A generated call sent over a protocol given no size limit, by a client
given no retry policy. It must hold none of the limits' error texts and none
of the clock the retry loop reads; and, no field of its messages being named
after a property every JavaScript object inherits, none of the test for those
names or the `__proto__`-safe object writer; and, its protocol not given
`Rpc.Protocol.withForeignErrors`, none of the reading of another protocol's
error form (`just pay-for-use-check`).
-}

import Notes.V1
import Notes.V1.NotesService as NotesService
import Rpc
import Rpc.Error
import Rpc.Protocol


port reply : String -> Cmd msg


main : Program String () (Result Rpc.Error Notes.V1.Note)
main =
    Platform.worker
        { init = \name -> ( (), NotesService.getNote { name = name } |> Rpc.send (Rpc.client Rpc.Protocol.connect "https://api.example.com") identity )
        , update =
            \result _ ->
                case result of
                    Ok note ->
                        ( (), reply note.title )

                    Err error ->
                        ( (), reply (Rpc.Error.message error) )
        , subscriptions = \_ -> Sub.none
        }
