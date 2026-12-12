- The generator option `unknown_enums=drop|keep` (`--unknown-enums`),
  default `drop`: what becomes of the number of an enum value the proto
  does not declare, read from protobuf binary or as a proto3 JSON
  integer. Under `drop` it is dropped, as before. Under `keep` every
  enum gains a last constructor, `StatusUnrecognized
  (Proto.Enum.Unrecognized Status)`, holding the number: a field holds
  it, a list keeps it in its place, a map keeps the entry, an `optional`
  field is `Just` it and a oneof is set to that member, and it is
  written back as the number, in binary, as a bare JSON integer and as
  decimal digits in a URL path or query. An unknown name carries no
  number and stays `unknown_json_fields`'s; a JSON integer outside
  `int32` reads as under `drop`. A declared value whose constructor
  would be `StatusUnrecognized` is `naming::constructor_collision`, with
  renaming the value the escape.
- `Proto.Enum.Unrecognized`, opaque, with `Proto.Enum.number` reading the
  number it holds and `Proto.Enum.orUnrecognized`, which generated code
  under `unknown_enums=keep` builds each enum's conversion from a number
  with. The JSON decoders read a held number through that conversion, so
  `keep` needs no other runtime function.
- Breaking: `Proto.Json.Decode.enum` is the lenient reading, as
  `message` is: a name the enum does not declare reads as the zero
  value, as `enumOrZero`'s did. The strict one, which `enum` was, is
  `enumRejecting`, and `enumOrZero` is gone. Each enum decoder takes the
  enum's conversion from a number (`numberToStatus : Int -> Status`)
  in place of the zero value, through which it reads a JSON integer as
  binary reads one, and `( name, constructor )` rows without numbers;
  `enumMaybe` and `enumMaybeRejecting` also take the conversion to a
  number. A decoder written by hand that calls `enum` or `enumOrZero`
  no longer compiles, so none changes meaning unnoticed
  (docs/migrating.md, "The JSON codecs").
- `Proto.Enum.toNumber` gives the number a value's encoder writes when
  the value has no name, where it gave `0`: a held number's.
