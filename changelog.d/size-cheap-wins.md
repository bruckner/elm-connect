- A client that sets no size limit (`withReadMaxBytes`,
  `withWriteMaxBytes`) no longer carries the limits' error texts: such
  a program is about 120 B smaller gzipped, and one that sets a limit
  is a few dozen bytes smaller too.
- A client without a retry policy no longer carries the retry loop's
  clock (elm/time's kernel) or the bounding of an attempt by a
  deadline: such a program is about 160 B smaller gzipped; one with a
  policy pays a few dozen bytes more.
- A client that writes a message holding a `Timestamp`, `Duration`,
  `FieldMask` or `Struct` field to JSON but holds no `Any` no longer
  carries the JSON writer's `Any`-only path: such a program is about
  270 B smaller gzipped; one that holds an `Any` pays a few dozen
  bytes more.
