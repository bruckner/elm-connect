- The generator option `json_unknown=ignore|reject` (`--json-unknown`),
  default `ignore`. Under `reject` a generated proto3 JSON decoder fails
  on an object key its message has no field for (`Expecting only the
  fields of notes.v1.Note`, the key in the failure's path), a
  `google.protobuf.Empty` reads from `{}` alone, and an `Any` holding a
  well-known type in its `"value"` form takes no other key. A Connect
  error body, `google.rpc.Status`, the runtime's own well-known types and
  error details, and an `Any` of a type generated without the option stay
  lenient; an error detail of a type generated under `reject` that holds
  an unknown key reads as an `Err` for that detail alone. Under the
  default, unknown keys are skipped as before.
- `Proto.Json.Decode.messageRejecting`, `emptyRejecting` and
  `anyRejecting`, which code generated under `json_unknown=reject` reads
  messages, `Empty` and `Any` with.
