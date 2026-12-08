- Breaking: three functions of `Rpc` are renamed, with the same types
  and behaviour: `Rpc.request` is `Rpc.toRequest`, `Rpc.response` is
  `Rpc.readStringResponse` and `Rpc.responseBytes` is
  `Rpc.readBytesResponse`. The readers are named for the elm/http
  function each plugs into, `Http.expectStringResponse` and
  `Http.expectBytesResponse`. The old names are gone; the compiler names
  every use.
