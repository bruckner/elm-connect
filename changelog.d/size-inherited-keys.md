- Changed: `Proto.Json.Decode.field`, `fieldEither`, `nullField`,
  `nullFieldEither` and the four `member` steps read a key as given, and
  `Proto.Json.Encode.object` and `checkedObject` set each key as given.
  Hand-written code that reads a field named after a property every
  JavaScript object inherits (`constructor`, `toString`, `__proto__`,
  the list is in `Proto.Json.Decode`'s docs) calls the new `fieldOwn`,
  `fieldEitherOwn`, `nullFieldOwn`, `nullFieldEitherOwn`, `memberOwn`,
  `memberEitherOwn`, `nullMemberOwn` or `nullMemberEitherOwn` instead,
  which look the key up among the object's own keys; one that writes a
  `__proto__` key calls `objectWithProto` or `checkedObjectWithProto`.
  Generated code picks the right one: regenerate.
- A program whose messages have no field named after an inherited
  property no longer carries the test for those names: about 180 to
  340 B smaller gzipped. One with such a field pays a few dozen bytes
  more.
