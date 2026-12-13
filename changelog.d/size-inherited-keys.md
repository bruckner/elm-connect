- `Proto.Json.Decode` gains `fieldDirect`, `fieldEitherDirect`,
  `nullFieldDirect`, `nullFieldEitherDirect`, `memberDirect`,
  `memberEitherDirect`, `nullMemberDirect` and `nullMemberEitherDirect`,
  and `Proto.Json.Encode` gains `objectDirect` and `checkedObjectDirect`:
  the forms generated code calls for a field whose names no JavaScript
  object inherits (`constructor`, `toString`, `__proto__` and the rest)
  and for a message none of whose keys is `__proto__`. They read and
  write as the forms without the suffix do, skipping the test for those
  names; code written by hand keeps calling the forms without it.
- Generated decoders read a field none of whose names is inherited with
  the `Direct` step, and generated encoders write a message without a
  `__proto__` key with `objectDirect` or `checkedObjectDirect`: a
  program whose messages have no such name no longer carries the test
  for them, about 230 to 350 B smaller gzipped; one with such a field
  pays a few dozen bytes more. Regenerate to take it.
