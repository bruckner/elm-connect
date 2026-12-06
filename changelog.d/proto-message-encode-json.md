- `Proto.Message.encodeJson : Registry -> Message a -> a -> Result
  Error Json.Encode.Value` writes a message as proto3 JSON given only its
  typed value, the write twin of `Proto.Message.decodeJson`: what the
  message's generated encoder writes under `Proto.Json.Encode.encodeWith`
  with the registry, failing as it does. Before, code generic over
  `Message a` had no way to write the message.
- `Proto.Message.encodeBinary : Message a -> a -> Bytes` writes a message
  as protobuf binary given only its typed value, the write twin of
  `Proto.Message.decodeBinary`: what `Proto.Binary.encode` gives with the
  message's generated encoder.
