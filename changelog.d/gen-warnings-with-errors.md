- A run that fails reports its warnings as well as its errors: the CLI
  prints them to stderr, and the plugin to stderr beside the errors it
  sends protoc, the warnings first and the errors last. Before, a
  failing run dropped every warning. A warning an error of the same run
  causes is left out: no `naming::runtime_namespace` or
  `naming::shadowing_module` for a module inside a package module
  reported as `naming::reserved_module`, or for the name a refused
  rename of a package or service leaves in place. The library's `generate` and
  `generate_with_imports` return a `Failure` holding `errors` and
  `warnings` in place of the errors alone.
