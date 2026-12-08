- `Proto.Value.toJson`, and so the proto3 JSON write of a `Value`,
  `Struct` or `ListValue`, checks and builds in one walk rather than
  two: about 0.55 to 0.9 of the time on values with content. Its
  answers are unchanged.
