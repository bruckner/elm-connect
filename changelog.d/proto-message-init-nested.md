- `Proto.Message.initNested` builds the typed value of a message that
  nests (it holds, at any depth, a message that can contain itself, or a
  `Value`, `Struct` or `ListValue`) and holds no `google.protobuf.Any`,
  from its proto3 JSON decoder at a nesting depth. Generated code now
  builds such messages with it (`Proto.Message.initNested "pkg.Tree"
  encodeTree decodeNestedTree …`), and so do `Proto.WellKnown.value`,
  `struct` and `listValue`. `init` and `initWith` are unchanged; a typed
  value written by hand with `init` still compiles and reads as before.
- Behaviour change: such a message read from proto3 JSON inside an `Any`
  now counts on from the `Any`, against the one limit of 100 levels, as a
  message that holds an `Any` already did; it counted from 1 there, so
  the levels inside the `Any` had 100 of their own. A JSON document
  between 101 and about 200 levels deep through an `Any`, which read
  before, is now refused with "Expecting messages nested at most 100
  deep". A binary read, and an `Any` read from binary and written as
  JSON, are unchanged.
