- The generator option `enum_unknown=drop|keep` (`--enum-unknown`),
  default `drop`: what becomes of the number of an enum value the proto
  does not declare, read from protobuf binary or as a proto3 JSON
  integer. Under `drop` it is dropped, as before. Under `keep` every enum
  gains a last constructor, `StatusUnrecognized (Proto.Enum.Unrecognized
  Status)`, holding the number: a field holds it, a list keeps it in its
  place, a map keeps the entry, an `optional` field is `Just` it and a
  oneof is set to that member, and it is written back as the number, in
  binary, as a bare JSON integer and as decimal digits in a URL path or
  query. An unknown name carries no number and stays `json_unknown`'s;
  a JSON integer outside `int32` reads as under `drop`. A declared value
  whose constructor would be `StatusUnrecognized` is
  `naming::constructor_collision`, with renaming the value the escape.
- `Proto.Enum.Unrecognized`, opaque, with `Proto.Enum.number` reading the
  number it holds and `Proto.Enum.orUnrecognized`, which generated code
  under `enum_unknown=keep` builds each enum's conversion from a number
  with. `Proto.Json.Decode.enumKeeping`, `enumOrZeroKeeping`,
  `enumMaybeKeeping` and `enumOrNothingKeeping`, which that code reads
  enums with.
- `Proto.Enum.toNumber` gives the number a value's encoder writes when
  the value has no name, where it gave `0`: a held number's.
