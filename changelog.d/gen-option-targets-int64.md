- Generator options can take targets, a value for one proto element
  beside the value for everything: `key=<proto full name>:<value>`,
  repeatable, as `rename` is written (`--elm-connect_opt=int64=int,int64=notes.v1.Note.revision:string`,
  or `elm-connect gen --int64 int --int64 notes.v1.Note.revision:string`).
  `int64` takes them, for a field, a message (its fields and nested
  messages) or a package (the messages declared in it: `notes` does not
  cover `notes.v1`). The most specific setting wins, so one record can hold
  one 64-bit field as `Int` and another as `String`; a field's `jstype`
  loses only to a target naming that field. Each module's
  `-- Options:` line records the targets after the option's value, and
  `elm-connect check` reads them. New diagnostics:
  `options::unknown_target` for a target naming nothing generated, and
  `options::invalid_target` for a malformed target, one naming a kind
  of element the option does not take, or a field whose code it does
  not change; a target given twice is `options::duplicate_option`.
- `elm-connect gen --int64` given twice is `options::duplicate_option`
  rather than an argument error.
