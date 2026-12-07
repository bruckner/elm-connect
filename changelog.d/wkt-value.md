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
- `Proto.Value.structFromJson` and `Proto.Value.listFromJson` read a
  `Struct`'s members or a `ListValue`'s elements from elm/json's JSON,
  and `fromJsonToDepth`, `structFromJsonToDepth` and
  `listFromJsonToDepth` read with a stricter nesting limit, for input
  you do not trust.
- `Proto.Json.Decode.value`, `struct`, `listValue` and their `nested`
  forms read through `Proto.Value`'s reader: what they read and how they
  fail is unchanged, most reads are faster, and a program no longer
  builds a table of decoders at start.
- A proto3 JSON write that refuses a `Value`, `Struct` or `ListValue`
  says which cause it met: "a number is NaN or infinite" or "a value's
  kind is not set".
- `Proto.Value.Struct` and `Proto.Value.ListValue` name
  `google.protobuf.Struct` and `ListValue`: aliases of
  `Dict String Proto.Value.Value` and `List Proto.Value.Value`, as
  `Proto.FieldMask.FieldMask` is of `List String`. Generated code
  writes them for those fields (`Maybe Proto.Value.Struct`), and the
  runtime's signatures for the two types use them; code that spells
  the types out still compiles.
