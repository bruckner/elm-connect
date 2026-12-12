- `unknown_fields` takes targets, as `int64` and `bytes` do:
  `unknown_fields=<proto full name>:<value>`, repeatable, for a message
  (and the messages nested in it), a package, or the packages below a
  name (`notes.*`)
  (`--elm-connect_opt=unknown_fields=notes.v1.Note:keep`, or
  `elm-connect gen --unknown-fields notes.v1.Note:keep`). Each message
  keeps or drops its own unknown fields, so a kept message may hold a
  dropped one and the reverse; a module imports `Proto.Unknown` only
  where a message keeps them. A target naming a field, oneof, enum,
  service or method is `options::invalid_target`, its help naming the
  message to target for a field or oneof.
- `elm-connect gen --unknown-fields` given twice is
  `options::duplicate_option` rather than an argument error.
- A target naming a map field's entry message (`notes.v1.Note.LabelsEntry`)
  says that a map has no message of its own and names the map field to
  target, or for `unknown_fields` the message that holds it.
