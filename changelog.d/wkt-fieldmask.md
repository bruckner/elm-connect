- `Proto.FieldMask.toString` and `fromString`: a field mask's proto3
  JSON text, each field name in lowerCamelCase and the paths joined by
  commas. `toString` is `Nothing` for a mask with a path proto3 JSON
  has no form for.
- Breaking: a proto3 JSON write refuses a field mask with a path that is
  not field names joined by dots (`""`, `"a,b"`, `"a..b"`, `"1x"`), as
  protobuf's JSON writers do, with `Proto.Error.BadValue` and the
  message `a path is not field names joined by dots`. Such a path was
  written as text that read back as other paths: `[ "a,b" ]` as two,
  `[ "" ]` as none. A path whose lowerCamelCase form reads back as
  another (`"address_line_1"`) is refused as before, with `a path's
  JSON form does not read back as the same path`. Protobuf binary
  still writes any path.
- Breaking: a proto3 JSON read of a field mask fails on an empty path
  (`"a,,b"`) and on a field name that is not a letter followed by
  letters and digits, as well as on a path with `_`.
- Breaking: `Proto.Route.fieldMaskText` is removed. A generated route
  prints a field mask in a path or query with `Proto.FieldMask.toString`
  (regenerate); a mask with no JSON form has the text of an unset one,
  and a request over JSON holding one is refused before its route is
  built.
