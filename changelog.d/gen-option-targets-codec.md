- `codec` takes targets, as the other options but `unknown_json_fields`,
  `rename` and `module_prefix` do: `codec=<proto full name>:<value>`,
  repeatable, for a service, a package, or the packages below a name
  (`notes.*`) (`--elm-connect_opt=codec=json,codec=notes.v1.NotesService:binary`,
  or `elm-connect gen --codec json --codec notes.v1.NotesService:binary`).
  Each service's module follows its own setting: its calls' type, the
  codecs they carry, their docs and whether they have routes. A request
  message gets a query encoder when a service whose calls carry JSON puts
  its fields in a query. A target naming a method is
  `options::invalid_target`, its help naming the method's service; one
  naming a message, field, oneof, enum or enum value is too.
- A method of a service whose `codec` is `binary` no longer claims the
  names of route functions it does not have, so a method named for
  another's route function (`RouteGetNote0` beside `GetNote`) is no
  longer `naming::value_collision` there.
- The help of a malformed target (`options::invalid_target`) shows a
  target of the kind the option takes (`codec=notes.v1.NotesService:json`)
  rather than a field's for every option.
