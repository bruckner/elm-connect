- `Proto.Any.fromJson : Registry -> Json.Decode.Value -> Result Error
  Any` reads an `Any` from its proto3 JSON, as `Proto.Json.Decode.any`
  does, failing with `UnregisteredType` for a type the registry lacks and
  `BadJson` otherwise, as `Proto.Message.decodeJson` does. Before, an
  application read one with the decoder written for generated code.
