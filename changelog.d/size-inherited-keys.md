- `Proto.Json.Decode` gains `fieldDirect`, `fieldEitherDirect`,
  `nullFieldDirect`, `nullFieldEitherDirect`, `memberDirect`,
  `memberEitherDirect`, `nullMemberDirect` and `nullMemberEitherDirect`,
  and `Proto.Json.Encode` gains `objectDirect` and `checkedObjectDirect`:
  the forms generated code calls for a field whose names no JavaScript
  object inherits (`constructor`, `toString`, `__proto__` and the rest)
  and for a message none of whose keys is `__proto__`. They read and
  write as the forms without the suffix do, skipping the test for those
  names; code written by hand keeps calling the forms without it.
