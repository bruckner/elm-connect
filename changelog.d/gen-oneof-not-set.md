- Breaking: a oneof's unset constructor is named `…NotSet`, where it
  was `…Unset` (`NoteKindNotSet` for `NoteKindUnset`; regenerate). It
  is still the type's first constructor and its default, and the codecs
  are unchanged. A oneof member named `not_set` now collides with it
  (`naming::constructor_collision`); one named `unset` generates.
