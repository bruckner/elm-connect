port module Checked exposing (main)

{-| A message with a field a JSON write can refuse (a `Timestamp`) and a list
of messages, but no `Any`, written as proto3 JSON. It must hold none of the
JSON writer's slow path, which only an `Any` reaches
(`just pay-for-use-check`).
-}

import Json.Encode
import Proto.Error
import Proto.Json.Encode
import Proto.Timestamp
import Time


port reply : String -> Cmd msg


encodeEvent : { name : String, at : Maybe Proto.Timestamp.Timestamp, tags : List String } -> Proto.Json.Encode.Encoder Proto.Error.Error
encodeEvent event =
    Proto.Json.Encode.checkedObject
        [ Proto.Json.Encode.fields [ ( "name", Proto.Json.Encode.implicit "" Json.Encode.string event.name ) ]
        , Proto.Json.Encode.checkedFields
            [ ( "at", Proto.Json.Encode.optional Proto.Json.Encode.timestamp event.at )
            , ( "tags", Proto.Json.Encode.checkedRepeated (\tag -> Proto.Json.Encode.object [ ( "tag", Just (Json.Encode.string tag) ) ]) event.tags )
            ]
        ]


main : Program Int () ()
main =
    Platform.worker
        { init =
            \ms ->
                ( ()
                , case Proto.Json.Encode.encode (encodeEvent { name = "x", at = Just (Proto.Timestamp.fromPosix (Time.millisToPosix ms)), tags = [ "a" ] }) of
                    Ok json ->
                        reply (Json.Encode.encode 0 json)

                    Err problem ->
                        reply (Proto.Error.toString problem)
                )
        , update = \_ model -> ( model, Cmd.none )
        , subscriptions = \_ -> Sub.none
        }
