- The generator option `unknown_json_fields=ignore|reject`
  (`--unknown-json-fields`), default `ignore`: what proto3 JSON does
  with a name the client's schema does not have, an object key its
  message has no field for or an enum value name its enum does not
  declare. Under `ignore` the key is skipped, as before, and the name
  dropped, as an unknown number is. Under `reject` both fail the decode:
  a key at its place in the failure's path (`Expecting only the fields
  of notes.v1.Note`), a name with `Expecting a value of enum "Status"`;
  a `google.protobuf.Empty` reads from `{}` alone, and an `Any` holding
  a well-known type in its `"value"` form takes no other key. An unknown
  number is dropped under both, unless `unknown_enums=keep` holds it. A
  Connect error body, `google.rpc.Status`, the runtime's own well-known
  types and error details, and an `Any` of a type generated without the
  option stay lenient; an error detail of a type generated under
  `reject` that holds an unknown key reads as an `Err` for that detail
  alone.
- Breaking: the generator option `unknown_enums` (`--unknown-enums`) no
  longer takes `fail`, which is now `unknown_json_fields=reject`; its
  `drop` is the default.
- Breaking: an enum value name the client does not know no longer fails
  the decode by default. It is dropped, read as if the field, list
  element, map entry or oneof member holding it had not been sent (a
  field without presence reads it as the zero value), as protobuf-go
  and protobuf-es read it under connect-go's and connect-es's defaults.
  Generated enum decoders call `Proto.Json.Decode.enum` and `enumMaybe`
  by default, and `enumRejecting` and `enumMaybeRejecting` under
  `unknown_json_fields=reject`.
- `Proto.Json.Decode.messageRejecting`, `emptyRejecting` and
  `anyRejecting`, which code generated under
  `unknown_json_fields=reject` reads messages, `Empty` and `Any` with.
