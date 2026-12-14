module Rpc.Internal.Client exposing (Client(..), Data)

{-| A client: a protocol, and where and how to send calls over it. Not
exposed. Two public modules need the constructor: `Rpc.Client` builds and
reads one and aliases the type, `Rpc` sends through it.

Its parts are in the order `==` should meet them, since elm/core's `==`
compares a constructor's arguments in order, stops at the first that differ,
and throws on two functions that are not the same one (how its code works,
not a guarantee of the language: `Rpc.Internal.Protocol` says more): the
data, which holds no function; the protocol and the retry
policy, each data first and functions after; then the registry, whose
functions are fresh wherever it is built in place, so that two clients
differing in anything else are unequal before `==` reaches it; and last the
reader of a `google.rpc.Status` body's details, which `withRegistry`
installs and the data's `registered` records, so that two clients differing
in it are unequal at the data.

-}

import Proto.Registry exposing (Registry)
import Rpc.Error exposing (Error)
import Rpc.Internal.Protocol exposing (Protocol)
import Rpc.Internal.Retry exposing (Retry)


type Client codec
    = Client Data (Protocol codec) (Maybe Retry) Registry (Registry -> Error -> Error)


{-| Where and how calls go: the base URL, the headers, the timeout and
whether credentials go cross-origin; and whether `withRegistry` set the
registry, and with it the details reader.
-}
type alias Data =
    { baseUrl : String
    , headers : List ( String, String )
    , timeout : Maybe Float
    , withCredentials : Bool
    , registered : Bool
    }
