- `docs/diagnostics.md` has an entry for each diagnostic code under a
  heading that is the code, in place of one table: what the code
  reports, then the fix as something to type, in the plugin's form and
  the CLI's, then each case a code covers on a line of its own. It says
  "fix" where it said "escape", as the CLI's pointer to it and the guide
  now do.
- Three helps say more exactly what to type. A `rename` offered for a
  package writes its placeholder `<Elm module>`, since a package's name
  is a whole module name; every other element's stays `<Elm name>`.
  `naming::reserved_name` offers a rename in the proto before the
  `rename` option, as its siblings do, and points at the `rename` that
  gave the name when one did. `route::path_field` for a variable inside
  a well-known type (`{at.seconds}`) names the field to bind instead
  (`{at}`).
