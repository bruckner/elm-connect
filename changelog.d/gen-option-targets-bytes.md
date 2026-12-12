- `bytes` takes targets, as `int64` does: `bytes=<proto full name>:<value>`,
  repeatable, for a field, a message (its fields and nested messages)
  or a package (and every package under it)
  (`--elm-connect_opt=bytes=bytes,bytes=notes.v1.Note.digest:string`, or
  `elm-connect gen --bytes bytes --bytes notes.v1.Note.digest:string`).
  The most specific setting wins, so one record can hold one `bytes`
  field as `String` and another as `Bytes`; a module imports elm/bytes'
  `Bytes` only where a value is held so. A target naming a field that
  holds no `bytes` or `BytesValue` is `options::invalid_target`.
- `elm-connect gen --bytes` given twice is `options::duplicate_option`
  rather than an argument error.
