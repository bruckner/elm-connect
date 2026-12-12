- Breaking: three generator options are renamed, in the plugin
  parameter and as CLI flags, with their values and defaults as they
  were: `streaming` is `streaming_methods` (`--streaming-methods`),
  `enum_unknown` is `unknown_enums` (`--unknown-enums`), and
  `json_unknown`, which only builds of `main` had, is
  `unknown_json_fields` (`--unknown-json-fields`). An old name is an
  unknown option, `options::unknown_option`, and an old flag an unknown
  argument. The options about unknown data now all start with
  `unknown_`, as `unknown_fields` does, and `streaming_methods` reads as
  `unbound_methods` does.
