- Breaking: `Proto.Value.Value` has a seventh constructor, its first,
  `ValueKindNotSet`, for a `google.protobuf.Value` whose kind is not set,
  so an exhaustive `case` on it gains a branch. Protobuf binary reads
  such a `Value` (the empty message) as `ValueKindNotSet` wherever it
  sits and writes it back as the empty message, where it read as
  `ValueNull` and was written back as an explicit `null_value`. A proto3
  JSON write refuses it with `Proto.Error.BadValue` ("a value's kind is
  not set"), as protobuf-go and protobuf-es do; a JSON read never gives
  it.
- Breaking: `Proto.Value.toJson` gives a `Maybe Json.Encode.Value`,
  `Nothing` for a value JSON has no form for (a number that is NaN or
  infinite, or a `ValueKindNotSet`, at any depth), where it wrote such a
  number as `null`. `Proto.Value.isValid` tells the same without
  writing.
- Breaking: `Proto.Value.decoder` is removed; `Proto.Json.Decode.value`
  is the same decoder. `Proto.Value.fromJson` behaves as before, and is
  faster on most values.
- A proto3 JSON write that refuses a `Value`, `Struct` or `ListValue`
  says which cause it met: "a number is NaN or infinite" or "a value's
  kind is not set".
