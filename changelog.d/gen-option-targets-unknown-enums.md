- `unknown_enums` takes targets, as `int64`, `bytes` and `unknown_fields`
  do: `unknown_enums=<proto full name>:<value>`, repeatable, for an enum,
  a package, or the packages below a name (`notes.*`)
  (`--elm-connect_opt=unknown_enums=notes.v1.Visibility:keep`, or
  `elm-connect gen --unknown-enums notes.v1.Visibility:keep`). Each enum
  keeps or drops the numbers it does not declare, and every field, list,
  map, oneof member, path segment and query parameter holding it follows
  it, so one message may hold a kept enum and a dropped one. A target
  naming a message, field, oneof, enum value, service or method is
  `options::invalid_target`, its help naming the enum to target for an
  enum value, a field or oneof member that holds an enum, or a message
  that nests enums.
- `elm-connect gen --unknown-enums` given twice is
  `options::duplicate_option` rather than an argument error.
- An enum dropped by `unknown_enums` claims no `<Enum>Unrecognized`
  constructor, so a definition of that name beside it is no
  `naming::constructor_collision`.
