- Breaking: an enum's generated conversions to and from its number are
  `numberOfStatus : Status -> Int` and `numberToStatus : Int -> Status`,
  where they were `encodeStatusBinary` and `decodeStatusBinary`. The JSON
  decoders read a number through them too, and they read and write no
  bytes, so they are named as conversions rather than binary codecs.
  Code that calls the old names, such as a JSON enum decoder written by
  hand (`Proto.Json.Decode.enum "Status" numberToStatus rows`), renames
  them; nothing else changes but where they are in a generated module, a
  section of their own before the encoders, and their doc strings. A
  message keeps `encodeNoteBinary`,
  `decodeNoteBinary` and `mergeNoteBinary`.
- A type named for an enum with `Binary` at the end (`StatusBinary`
  beside an enum `Status`) generates, since an enum has no `…Binary`
  name any more; `naming::codec_collision` still reports one beside a
  message or oneof.
