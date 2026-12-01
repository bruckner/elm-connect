- `Proto.Any.fromJson : Registry -> Json.Decode.Value -> Result Error
  Any` reads an `Any` from its proto3 JSON, as `Proto.Json.Decode.any`
  does, failing with `UnregisteredType` for a type the registry lacks,
  its own or that of an `Any` it holds at any depth, and `BadJson`
  otherwise, as `Proto.Message.decodeJson` does. Before, an application
  read one with the decoder written for generated code.
- `Proto.Any.toJson` gives the `Any`'s own proto3 JSON, with its
  `"@type"`, as `Proto.Json.Encode.any` writes it, so `fromJson` reads it
  back. It gave the packed message's JSON alone.
