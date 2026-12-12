- A target can cover the packages below a name with a trailing
  wildcard, as `google.api`'s selectors are written:
  `int64=google.*:string` (`elm-connect gen --int64 'google.*:string'`,
  quoted for the shell) covers `google.type` and every other package
  whose name is `google.` and one or more further parts, but not a
  package named `google`. A package's own target beats a wildcard, and
  a longer prefix beats a shorter. A `*` anywhere but as the whole last
  part is `options::invalid_target`; a wildcard covering no generated
  package is `options::unknown_target`.
