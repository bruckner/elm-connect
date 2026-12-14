- A client given no registry (`Rpc.Client.withRegistry`) no longer
  carries the conversion of an `Any` from proto3 JSON, which only a
  `google.rpc.Status` body's details reached: such a program whose
  messages hold no `Any` is about 600 B smaller gzipped. Those
  details read as before, `UnregisteredType` with their type URL
  without a registry, converted through it with one.
