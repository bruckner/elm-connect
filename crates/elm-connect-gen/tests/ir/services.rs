//! Services and methods in the IR: names, types, idempotency, the
//! `google.api.http` rule as written, and the problems reported instead.

use elm_connect_gen::diagnostics::{Code, Diagnostics};
use elm_connect_gen::ir::{
    HttpRule, HttpVerb, Idempotency, Method, Package, TypeName, TypeRef, WellKnown,
};

use crate::common::{package, problems, render};

fn method<'a>(package: &'a Package, proto_name: &str) -> &'a Method {
    package
        .services
        .iter()
        .flat_map(|service| &service.methods)
        .find(|method| method.proto_name == proto_name)
        .unwrap_or_else(|| panic!("no method {proto_name} in {package:#?}"))
}

fn codes(diagnostics: &Diagnostics) -> Vec<Code> {
    diagnostics.iter().map(|problem| problem.code()).collect()
}

const NOTES: &str = r#"
syntax = "proto3";
package notes.v1;
import "google/api/annotations.proto";
import "google/protobuf/empty.proto";

message Note { string name = 1; }
message GetNoteRequest { string name = 1; }

service Notes {
  rpc GetNote(GetNoteRequest) returns (Note) {
    option idempotency_level = NO_SIDE_EFFECTS;
    option (google.api.http) = {
      get: "/v1/{name=notes/*}"
      additional_bindings { get: "/v1/{name=users/*/notes/*}" }
      additional_bindings {
        custom: { kind: "HEAD" path: "/v1/{name=notes/*}" }
        response_body: "name"
      }
    };
  }
  rpc UpdateNote(Note) returns (Note) {
    option idempotency_level = IDEMPOTENT;
    option (google.api.http) = { patch: "/v1/{name=notes/*}" body: "*" };
  }
  rpc Purge(google.protobuf.Empty) returns (google.protobuf.Empty);
}
"#;

#[test]
fn methods_are_named_and_typed() {
    let package = package(NOTES);
    assert_eq!(package.services.len(), 1);
    assert_eq!(package.services[0].proto_full_name, "notes.v1.Notes");
    assert_eq!(package.services[0].module.to_string(), "Notes.V1.Notes");
    let names: Vec<_> = package.services[0]
        .methods
        .iter()
        .map(|method| (method.proto_name.as_str(), method.elm_name.as_str()))
        .collect();
    assert_eq!(
        names,
        [
            ("GetNote", "getNote"),
            ("UpdateNote", "updateNote"),
            ("Purge", "purge")
        ]
    );

    let get = method(&package, "GetNote");
    let note = |name: &str| {
        TypeRef::Message(TypeName {
            module: package.module.clone(),
            name: name.into(),
            proto_full_name: format!("notes.v1.{name}"),
        })
    };
    assert_eq!(get.input, note("GetNoteRequest"));
    assert_eq!(get.output, note("Note"));
    assert_eq!(get.idempotency, Idempotency::NoSideEffects);
    assert_eq!(
        method(&package, "UpdateNote").idempotency,
        Idempotency::Idempotent
    );

    let purge = method(&package, "Purge");
    assert_eq!(purge.input, TypeRef::WellKnown(WellKnown::Empty));
    assert_eq!(purge.output, TypeRef::WellKnown(WellKnown::Empty));
    assert_eq!(purge.http, None);
    assert_eq!(purge.idempotency, Idempotency::Unknown);
}

#[test]
fn the_http_rule_is_read_as_written() {
    let package = package(NOTES);
    let get = method(&package, "GetNote");
    let rule = |verb, template: &str, body: &str, response_body: &str| HttpRule {
        verb,
        template: template.into(),
        body: body.into(),
        response_body: response_body.into(),
        additional_bindings: Vec::new(),
    };
    let mut expected = rule(HttpVerb::Get, "/v1/{name=notes/*}", "", "");
    expected.additional_bindings = vec![
        rule(HttpVerb::Get, "/v1/{name=users/*/notes/*}", "", ""),
        rule(
            HttpVerb::Custom("HEAD".into()),
            "/v1/{name=notes/*}",
            "",
            "name",
        ),
    ];
    assert_eq!(get.http.as_ref(), Some(&expected));
    assert_eq!(
        method(&package, "UpdateNote").http,
        Some(rule(HttpVerb::Patch, "/v1/{name=notes/*}", "*", ""))
    );
}

const STREAMING: &str = r#"syntax = "proto3";
package chat.v1;
message Line { string text = 1; }
service Chat {
  rpc Listen(Line) returns (stream Line);
  rpc Say(stream Line) returns (Line);
  rpc Talk(stream Line) returns (stream Line);
}
"#;

#[test]
fn streaming_methods_are_errors() {
    let files = [("chat.proto", STREAMING)];
    let diagnostics = problems(&files, &["chat.proto"]);
    assert_eq!(codes(&diagnostics), [Code::Streaming; 3]);
    let rendered = render(&diagnostics, &files);
    assert!(
        rendered.contains("`chat.v1.Chat.Listen` is server streaming"),
        "{rendered}"
    );
    assert!(
        rendered.contains("`chat.v1.Chat.Say` is client streaming"),
        "{rendered}"
    );
    assert!(
        rendered.contains("`chat.v1.Chat.Talk` is bidirectional streaming"),
        "{rendered}"
    );
    assert!(rendered.contains("streams here"), "{rendered}");
}

#[test]
fn method_types_must_be_generated() {
    let other = "syntax = \"proto3\"; package other.v1; message Thing {}";
    let notes = r#"syntax = "proto3";
package notes.v1;
import "other.proto";
import "google/protobuf/api.proto";
service Notes {
  rpc Get(other.v1.Thing) returns (google.protobuf.Api);
}
"#;
    let files = [("other.proto", other), ("notes.proto", notes)];
    let diagnostics = problems(&files, &["notes.proto"]);
    assert_eq!(
        codes(&diagnostics),
        [Code::NotGenerated, Code::UnsupportedWellKnown]
    );
    let rendered = render(&diagnostics, &files);
    assert!(
        rendered.contains("The request of `notes.v1.Notes.Get` refers to `other.v1.Thing`"),
        "{rendered}"
    );
    assert!(
        rendered.contains("The response of `notes.v1.Notes.Get` has type `google.protobuf.Api`"),
        "{rendered}"
    );
}

#[test]
fn method_values_share_only_their_service_namespace() {
    let source = r#"syntax = "proto3";
package t.v1;
message Settings {}
message Value {}
service A {
  rpc DefaultSettings(Settings) returns (Settings);
  rpc EncodeSettings(Settings) returns (Settings);
  rpc Value(Settings) returns (Value);
  rpc Identity(Settings) returns (Settings);
  rpc Get(Settings) returns (Settings);
}
service B {
  rpc Get(Settings) returns (Settings);
}
"#;
    let package = package(source);
    let modules: Vec<String> = package
        .services
        .iter()
        .map(|service| service.module.to_string())
        .collect();
    assert_eq!(modules, ["T.V1.A", "T.V1.B"]);
    assert_eq!(package.services[0].methods.len(), 5);
    assert_eq!(package.services[1].methods[0].elm_name, "get");
}

#[test]
fn methods_of_one_service_collide() {
    let source = r#"syntax = "proto3";
package t.v1;
message Note {}
service Notes {
  rpc GetNote(Note) returns (Note);
  rpc Get_Note(Note) returns (Note);
}
"#;
    let files = [("t.proto", source)];
    let diagnostics = problems(&files, &["t.proto"]);
    assert_eq!(codes(&diagnostics), [Code::ValueCollision]);
    assert_eq!(
        diagnostics.iter().next().map(|problem| problem.message()),
        Some("The service `t.v1.Notes` has two methods that both become the Elm value `getNote`.")
    );
    let rendered = render(&diagnostics, &files);
    for expected in [
        "method `t.v1.Notes.GetNote` becomes `getNote`",
        "method `t.v1.Notes.Get_Note` becomes `getNote`",
    ] {
        assert!(rendered.contains(expected), "{expected}\n{rendered}");
    }
}

#[test]
fn each_method_has_a_descriptor_named_for_its_call() {
    // `DescriptorSettings` is free: the message's descriptor lives in the
    // package's module, the method's call in the service's.
    let source = r#"syntax = "proto3";
package t.v1;
message Settings {}
service A {
  rpc GetSettings(Settings) returns (Settings);
  rpc Type(Settings) returns (Settings);
  rpc DescriptorSettings(Settings) returns (Settings);
  rpc Descriptor(Settings) returns (Settings);
}
"#;
    let package = package(source);
    let names: Vec<(String, String)> = package.services[0]
        .methods
        .iter()
        .map(|method| (method.elm_name.clone(), method.descriptor_name()))
        .collect();
    assert_eq!(
        names,
        [
            ("getSettings".into(), "descriptorGetSettings".into()),
            ("type_".into(), "descriptorType_".into()),
            (
                "descriptorSettings".into(),
                "descriptorDescriptorSettings".into()
            ),
            ("descriptor".into(), "descriptorDescriptor".into()),
        ]
    );
}

#[test]
fn a_method_named_for_another_methods_descriptor_collides() {
    let message = "The service `t.v1.Notes` has a method that becomes the Elm value \
                   `descriptorGetNote`, the name of another method's descriptor.";
    // In either order, and once: the call that clashes is not also
    // reported through its own descriptor.
    for (methods, labels) in [
        (
            "rpc GetNote(Note) returns (Note);\n  rpc DescriptorGetNote(Note) returns (Note);",
            [
                "the descriptor of method `t.v1.Notes.GetNote` becomes `descriptorGetNote`",
                "method `t.v1.Notes.DescriptorGetNote` becomes `descriptorGetNote`",
            ],
        ),
        (
            "rpc DescriptorGetNote(Note) returns (Note);\n  rpc GetNote(Note) returns (Note);",
            [
                "method `t.v1.Notes.DescriptorGetNote` becomes `descriptorGetNote`",
                "the descriptor of method `t.v1.Notes.GetNote` becomes `descriptorGetNote`",
            ],
        ),
    ] {
        let source = format!(
            "syntax = \"proto3\";\npackage t.v1;\nmessage Note {{}}\nservice Notes {{\n  \
             {methods}\n}}\n"
        );
        let files = [("t.proto", source.as_str())];
        let diagnostics = problems(&files, &["t.proto"]);
        assert_eq!(codes(&diagnostics), [Code::ValueCollision], "{methods}");
        assert_eq!(
            diagnostics.iter().next().map(|problem| problem.message()),
            Some(message)
        );
        let rendered = render(&diagnostics, &files);
        for expected in labels {
            assert!(rendered.contains(expected), "{expected}\n{rendered}");
        }
    }
}

#[test]
fn a_service_named_like_a_type_collides_with_its_descriptor_module() {
    // Proto forbids a message and a service of one name in a package, but
    // not two whose Elm names coincide; the message's descriptor module
    // and the service's module then have one name.
    let source = r#"syntax = "proto3";
package t.v1;
message notes {}
service Notes {
  rpc Notes(notes) returns (notes);
}
"#;
    let files = [("t.proto", source)];
    let diagnostics = problems(&files, &["t.proto"]);
    assert_eq!(codes(&diagnostics), [Code::ModuleCollision]);
    let rendered = render(&diagnostics, &files);
    for expected in [
        "Two proto names both become the Elm module `T.V1.Notes`",
        "message `t.v1.notes` becomes `T.V1.Notes`",
        "service `t.v1.Notes` becomes `T.V1.Notes`",
    ] {
        assert!(rendered.contains(expected), "{expected}\n{rendered}");
    }
}

#[test]
fn services_of_one_package_collide_by_module() {
    let source = r#"syntax = "proto3";
package t.v1;
message Note {}
service Notes {
  rpc Get(Note) returns (Note);
}
service notes {
  rpc Get(Note) returns (Note);
}
"#;
    let files = [("t.proto", source)];
    let diagnostics = problems(&files, &["t.proto"]);
    assert_eq!(codes(&diagnostics), [Code::ModuleCollision]);
    let rendered = render(&diagnostics, &files);
    for expected in [
        "Two proto names both become the Elm module `T.V1.Notes`",
        "service `t.v1.Notes` becomes `T.V1.Notes`",
        "service `t.v1.notes` becomes `T.V1.Notes`",
    ] {
        assert!(rendered.contains(expected), "{expected}\n{rendered}");
    }
}

#[test]
fn a_service_collides_with_a_package_module() {
    let outer = r#"syntax = "proto3";
package notes.v1;
message Note {}
service NotesService {
  rpc Get(Note) returns (Note);
}
"#;
    let inner = "syntax = \"proto3\"; package notes.v1.notes_service; message Other {}";
    let files = [("outer.proto", outer), ("inner.proto", inner)];
    let diagnostics = problems(&files, &["outer.proto", "inner.proto"]);
    assert_eq!(codes(&diagnostics), [Code::ModuleCollision]);
    let rendered = render(&diagnostics, &files);
    for expected in [
        "`Notes.V1.NotesService`",
        "package `notes.v1.notes_service` becomes `Notes.V1.NotesService`",
        "service `notes.v1.NotesService` becomes `Notes.V1.NotesService`",
    ] {
        assert!(rendered.contains(expected), "{expected}\n{rendered}");
    }
}

#[test]
fn packages_collide_by_module() {
    let lower = "syntax = \"proto3\"; package notes.v1; message A {}";
    let upper = "syntax = \"proto3\"; package notes.V1; message B {}";
    let files = [("lower.proto", lower), ("upper.proto", upper)];
    let diagnostics = problems(&files, &["lower.proto", "upper.proto"]);
    assert_eq!(codes(&diagnostics), [Code::ModuleCollision]);
    let rendered = render(&diagnostics, &files);
    assert!(
        rendered.contains("package `notes.V1` becomes `Notes.V1`"),
        "{rendered}"
    );
}

#[test]
fn a_service_needs_a_module_name() {
    let source = r#"syntax = "proto3";
package t.v1;
message Note {}
service _1Notes {
  rpc Get(Note) returns (Note);
}
"#;
    let files = [("t.proto", source)];
    let diagnostics = problems(&files, &["t.proto"]);
    assert_eq!(codes(&diagnostics), [Code::InvalidService]);
    let rendered = render(&diagnostics, &files);
    assert!(
        rendered.contains("The service `t.v1._1Notes` has no Elm module name"),
        "{rendered}"
    );
}
