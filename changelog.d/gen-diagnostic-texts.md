- The generator's diagnostics are reworded for the person running it.
  Each message says what is wrong with which element, in one sentence;
  each help starts with what to type, the option as the CLI or the
  plugin takes it or the proto edit, and adds at most one sentence of
  why. A help with a "Did you mean" is that question alone. Codes,
  severities and the places a problem points at are as they were. A
  script that matches on a message's or a help's words must be
  updated: the texts are no contract (docs/diagnostics.md).
- The line the CLI prints under a failure's diagnostics is `Each code
  and its fix: <docs/diagnostics.md>. ...`, where it began `Codes and
  their escapes:`.
