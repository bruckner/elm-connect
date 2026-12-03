- Breaking: a singular or `optional` field of `google.protobuf.Empty` is
  `Maybe ()`, where it was `()` (regenerate). `Nothing` is absent and is
  not written; `Just ()` is written, as `{}` in proto3 JSON and as the
  field with an empty payload in protobuf binary. A JSON `null` or an
  absent key reads as `Nothing`, an object as `Just ()`. The field was
  written always and read as `()` whether or not the peer sent it, so a
  client could not leave it out, and a read followed by a write added a
  field the peer never sent. A oneof member of `Empty` stays a
  constructor without an argument; a list, a map value and a method's
  request or response keep `()`.
