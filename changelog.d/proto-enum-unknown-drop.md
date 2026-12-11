- Breaking: an enum value the client does not know is dropped, read as
  if the field, list element, map entry or oneof member holding it had
  not been sent, rather than read as the zero value. A field without
  presence still reads it as the zero value; an `optional` field reads
  as `Nothing`; a list skips the element and a map the entry; a oneof
  is not set by the member (from protobuf binary the member read before
  it stays set; in proto3 JSON it does not count as present, so a known
  member beside it is read). This changes what the default reads: an
  unknown number in a list, map, `optional` field or oneof, from binary
  or JSON, is now left out where it was read as the zero value. An enum
  decoded on its own, with `decodeStatus` or `Proto.Enum.decoder`, still
  reads as the zero value.
- Breaking: the generator option `enum_unknown=zero` (`--enum-unknown
  zero`) is now `enum_unknown=drop` (`--enum-unknown drop`), which drops
  an unknown name as an unknown number is dropped; `zero` is refused as
  an unknown value. The default stays `fail`, an unknown name failing
  the decode.
- An enum that an `optional`, repeated, map or oneof field holds gets
  one more generated decoder, `maybeStatus : Json.Decode.Decoder (Maybe
  Status)`, giving `Nothing` for a value it drops. The runtime has the
  decoders those placements are read with: `Proto.Json.Decode.enumMaybe`,
  `enumOrNothing`, `listMaybe`, `dictMaybe`, `boolMapMaybe` and
  `membersMaybe`, and `Proto.Binary.enumField`, `enumRepeated` and
  `enumMapEntry`. A program whose enums sit only in fields without
  presence generates and links what it did.
