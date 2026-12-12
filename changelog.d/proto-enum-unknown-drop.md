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
- Breaking: the generator option `unknown_enums` (`--unknown-enums`) no
  longer takes `zero`; an unknown name is dropped as an unknown number
  is dropped under the default `unknown_json_fields=ignore`, and fails
  the decode under `unknown_json_fields=reject`.
- Every enum gets one more generated decoder, `decodeMaybeStatus :
  Json.Decode.Decoder (Maybe Status)`, giving `Nothing` for a value it
  drops, which `optional`, repeated, map and oneof fields read it with.
  The runtime has the decoders those placements are read with:
  `Proto.Json.Decode.enumMaybe`, `enumMaybeRejecting`, `filteredList`,
  `filteredDict`, `filteredBoolMap` and `filteredMembers`, and
  `Proto.Binary.enumField`, `enumRepeated` and `enumMapEntry`. A program
  that reads its enums only in fields without presence links what it
  did.
- Breaking: since every enum has `decodeMaybeStatus`, a type named
  `MaybeStatus` beside an enum `Status`, whose JSON decoder takes that
  name, is `naming::codec_collision`, and a type named `Maybe` in a
  package with an enum is `naming::reserved_name`. `rename=` one of
  them.
