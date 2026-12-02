- `Proto.FieldMask.toString` and `fromString`: a field mask's proto3
  JSON text, each field name in lowerCamelCase and the paths joined by
  commas. `toString` is `Nothing` for a mask whose text would not read
  back as the same paths.
- `Proto.FieldMask.normalize`, `union` and `intersect`, which combine
  masks by their paths' text, as protobuf-go's `fieldmaskpb` does:
  `normalize` sorts a mask's paths and drops each one another covers,
  `union` normalizes the paths of two masks, and `intersect` keeps the
  deeper path wherever one mask's path covers the other's.
- `Proto.FieldMask.FieldMask`, an alias of the `List String` a mask is
  held as, which generated code (`updateMask : Maybe
  Proto.FieldMask.FieldMask`; regenerate) and the runtime's signatures
  (`Proto.Json.Encode.fieldMask : FieldMask -> Encoder Error`) now name.
  It is the same type, so code that says `List String` compiles as
  before.
- Breaking: a proto3 JSON write refuses a field mask with a path that is
  empty or holds a comma, with `Proto.Error.BadValue` and the message
  `a path is empty or holds a comma`. Such a path was written as text
  that read back as other paths: `[ "a,b" ]` as two, `[ "" ]` as none.
  A path whose lowerCamelCase form reads back as another
  (`"address_line_1"`) is refused as before, with `a path's JSON form
  does not read back as the same path`. Nothing else about a path is
  checked: `*`, a wildcard inside a path and a map key are written as
  they are. Protobuf binary still writes any path.
- Breaking: a proto3 JSON read of a field mask fails on an empty path
  (`"a,,b"`), as well as on a path with `_`.
- Breaking: `Proto.Route.fieldMaskText` is removed. A generated route
  prints a field mask in a path or query with `Proto.FieldMask.toString`
  (regenerate); a mask with no JSON form has the text of an unset one,
  and a request over JSON holding one is refused before its route is
  built.
