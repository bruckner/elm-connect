- `streaming_methods` and `unbound_methods` take targets, as `int64`,
  `bytes`, `unknown_fields` and `unknown_enums` do:
  `streaming_methods=<proto full name>:<value>`, repeatable, for a method,
  a service, a package, or the packages below a name (`notes.*`)
  (`--elm-connect_opt=streaming_methods=connectrpc.eliza.v1.ElizaService.Introduce:skip`,
  or `elm-connect gen --unbound-methods error --unbound-methods
  notes.v1.NotesService.Ping:implicit`). Each streaming method is
  reported or left out as its own setting says, so one run may do both,
  and each method without a `google.api.http` rule is a call on the
  implicit route or `services::unbound_method` as its own setting says.
  A target naming a message, field, oneof, enum or enum value is
  `options::invalid_target`, as is one naming a unary method for
  `streaming_methods` or a method with a rule for `unbound_methods`.
- The helps of `services::streaming` and `services::unbound_method` name
  the setting for the one method before the setting for everything:
  `streaming_methods=chat.v1.Chat.Listen:skip`, then
  `streaming_methods=skip`.
- `elm-connect gen --streaming-methods` and `--unbound-methods` given
  twice for everything are `options::duplicate_option` rather than an
  argument error.
- An `options::unknown_target` help shows a proto full name of the kind
  the option takes, a message's for `unknown_fields`
  (`notes.v1.Note.Body`, not `NoteBody`), an enum's for `unknown_enums`
  and a method's for `streaming_methods` and `unbound_methods`, rather
  than a field's for every option.
