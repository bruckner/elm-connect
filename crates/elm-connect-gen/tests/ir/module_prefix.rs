//! `module_prefix` in the IR: every generated module goes inside it,
//! renamed or derived, and the problems that name a module name the
//! prefixed one.

use elm_connect_gen::Options;
use elm_connect_gen::diagnostics::{Code, Diagnostics};
use elm_connect_gen::ir::{self, Package};

use crate::common::pool;

const NOTES: &str = r#"syntax = "proto3";
package notes.v1;
import "users.proto";
message Note { users.v1.User author = 1; }
service NotesService {
  rpc GetNote(Note) returns (Note);
}
"#;

const USERS: &str = r#"syntax = "proto3";
package users.v1;
message User {}
"#;

fn build(parameter: &str) -> Result<Vec<Package>, Diagnostics> {
    let options = Options::from_parameter(parameter).expect("options");
    let files = [("notes.proto", NOTES), ("users.proto", USERS)];
    ir::build_with(&pool(&files), &["notes.proto", "users.proto"], &options)
        .map(|built| built.packages)
        .map_err(|failure| failure.errors)
}

/// Each package's module, and its services', in order.
fn modules(packages: &[Package]) -> Vec<String> {
    packages
        .iter()
        .flat_map(|package| {
            let services = package.services.iter().map(|s| s.module.to_string());
            std::iter::once(package.module.to_string()).chain(services)
        })
        .collect()
}

#[test]
fn every_generated_module_goes_inside_the_prefix() {
    let packages = build("module_prefix=Api.Example").expect("builds");
    assert_eq!(
        modules(&packages),
        [
            "Api.Example.Notes.V1",
            "Api.Example.Notes.V1.NotesService",
            "Api.Example.Users.V1",
        ]
    );
}

#[test]
fn a_renamed_module_goes_inside_the_prefix_too() {
    let packages =
        build("module_prefix=Api,rename=notes.v1:Memos,rename=notes.v1.NotesService:Service")
            .expect("builds");
    assert_eq!(
        modules(&packages),
        ["Api.Memos", "Api.Memos.Service", "Api.Users.V1"]
    );
}

#[test]
fn a_module_collision_names_the_prefixed_module() {
    let diagnostics =
        build("module_prefix=Api,rename=notes.v1:Users.V1").expect_err("two `Api.Users.V1`");
    let problems: Vec<_> = diagnostics.iter().collect();
    assert_eq!(problems.len(), 1);
    assert_eq!(problems[0].code(), Code::ModuleCollision);
    assert!(
        problems[0].message().contains("`Api.Users.V1`"),
        "{}",
        problems[0].message()
    );
}

/// The `naming::runtime_namespace` warning of building the two files under
/// `options`: its message and help.
fn namespace_warning(options: &Options) -> (String, String) {
    let files = [("notes.proto", NOTES), ("users.proto", USERS)];
    let built =
        ir::build_with(&pool(&files), &["notes.proto", "users.proto"], options).expect("builds");
    let warnings: Vec<_> = built.warnings.iter().collect();
    assert_eq!(warnings.len(), 1, "{warnings:#?}");
    assert_eq!(warnings[0].code(), Code::RuntimeNamespace);
    (
        warnings[0].message().to_owned(),
        warnings[0].help_text().to_owned(),
    )
}

#[test]
fn a_prefix_in_a_runtime_namespace_is_the_thing_to_change() {
    // Every module is inside the prefix, a renamed package's too, so the
    // help offers no rename: only another prefix moves them.
    let options = Options::from_parameter("module_prefix=Proto.Api,rename=users.v1:Members")
        .expect("options");
    assert_eq!(
        namespace_warning(&options),
        (
            "The generated modules `Proto.Api.Members`, `Proto.Api.Members.User`, \
             `Proto.Api.Notes.V1`, `Proto.Api.Notes.V1.Note` and \
             `Proto.Api.Notes.V1.NotesService` begin with `Rpc` or `Proto`, the names the \
             runtime package bruckner/elm-connect uses for its own modules."
                .to_owned(),
            "Change `module_prefix=Proto.Api` to a prefix that does not begin with `Rpc` or \
             `Proto`. A later release of the runtime may add a module of the same name, which \
             would make its imports ambiguous."
                .to_owned()
        )
    );

    // As the CLI's flags write it.
    let mut flags = Options::default();
    flags.spelling = elm_connect_gen::Spelling::Flags;
    flags.module_prefix = elm_connect_gen::parse_module_prefix("Rpc").ok();
    assert!(
        namespace_warning(&flags)
            .1
            .starts_with("Change `--module-prefix Rpc` to a prefix that does not begin with"),
        "{}",
        namespace_warning(&flags).1
    );
}

#[test]
fn modules_in_a_runtime_namespace_by_their_packages_can_be_moved_or_renamed() {
    // No prefix: the rename puts the package's module in `Proto`, and a
    // prefix or another rename moves it out.
    let options = Options::from_parameter("rename=users.v1:Proto.Members").expect("options");
    assert_eq!(
        namespace_warning(&options).1,
        "Move them with `module_prefix=<Elm module>`, or rename their packages with \
         `rename=<package>:<Elm module>`. A later release of the runtime may add a module of \
         the same name, which would make its imports ambiguous."
    );
}
