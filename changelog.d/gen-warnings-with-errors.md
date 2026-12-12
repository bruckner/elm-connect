- A run that fails reports its warnings as well as its errors: the CLI
  prints them to stderr, and the plugin to stderr beside the errors it
  sends protoc, the warnings first and the errors last. Before, a
  failing run dropped every warning. The library's `generate` and
  `generate_with_imports` return a `Failure` holding `errors` and
  `warnings` in place of the errors alone.
