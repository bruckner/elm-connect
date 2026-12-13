- A run that fails reports its warnings as well as its errors. Before,
  a failing run dropped every warning.
- Both binaries print a run's problems as one report: one lead line for
  the whole run (`elm-connect has 1 error and 2 warnings for the input
  protos`, replacing "elm-connect found a problem in the protos" and
  "elm-connect has 2 warnings about the protos"), then the warnings
  under `warnings:` and the errors under `errors:`, errors last, each
  problem without miette's `Error:` or `Warning:` prefix. The plugin
  sends a failed run's whole report, warnings included, as its error
  to protoc, and prints a successful run's warnings report to stderr. A warning an error of the same run
  causes is left out: no `naming::runtime_namespace` or
  `naming::shadowing_module` for a module inside a package module
  reported as `naming::reserved_module`, or for the name a refused
  rename of a package or service leaves in place. The library's `generate` and
  `generate_with_imports` return a `Failure` holding `errors` and
  `warnings` in place of the errors alone.
