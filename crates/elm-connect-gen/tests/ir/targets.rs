//! What an option's targets ask of the IR: the value each element it is a
//! property of resolves to, and the targets it refuses.

use elm_connect_gen::diagnostics::{Code, Diagnostics};
use elm_connect_gen::ir::{self, Message, Package};
use elm_connect_gen::{Codec, Options, UnboundMethods, UnknownEnums, UnknownFields};

use crate::common::pool;

const NOTES: &str = r#"syntax = "proto3";
package a.v1;
import "b.proto";
message Note {
  message Body {
    message Span { int32 start = 1; }
    Span span = 1;
  }
  message Meta { string author = 1; }
  Body body = 1;
  Meta meta = 2;
  map<string, string> labels = 3;
  b.v1.Card card = 4;
}
message Draft { Note note = 1; }
"#;

const CARDS: &str = r#"syntax = "proto3";
package b.v1;
message Card { string title = 1; }
"#;

fn build(parameter: &str) -> Result<Vec<Package>, Diagnostics> {
    let options = Options::from_parameter(parameter).expect("valid options");
    let pool = pool(&[("a.proto", NOTES), ("b.proto", CARDS)]);
    ir::build_with(&pool, &["a.proto", "b.proto"], &options)
        .map(|built| built.packages)
        .map_err(|failure| failure.errors)
}

/// Each message's resolved `unknown_fields`, by proto full name.
fn kept(parameter: &str) -> Vec<(String, UnknownFields)> {
    build(parameter)
        .unwrap_or_else(|d| panic!("{}", elm_connect_gen::diagnostics::render_narrow(&d)))
        .iter()
        .flat_map(|package| &package.messages)
        .map(|message: &Message| (message.proto_full_name.clone(), message.unknown_fields))
        .collect()
}

fn texts(parameter: &str) -> Vec<(Code, String)> {
    build(parameter)
        .expect_err("problems")
        .iter()
        .map(|problem| {
            (
                problem.code(),
                format!("{} {}", problem.message(), problem.help_text()),
            )
        })
        .collect()
}

#[test]
fn each_message_carries_its_own_unknown_fields() {
    use UnknownFields::{Drop, Keep};
    let owned = |pairs: &[(&str, UnknownFields)]| -> Vec<(String, UnknownFields)> {
        pairs.iter().map(|&(n, v)| (n.to_owned(), v)).collect()
    };
    assert_eq!(
        kept(
            "unknown_fields=keep,unknown_fields=a.v1.Note.Body:drop,\
             unknown_fields=a.v1.Note.Body.Span:keep,unknown_fields=b.v1:drop"
        ),
        owned(&[
            ("a.v1.Note", Keep),
            ("a.v1.Note.Body", Drop),
            ("a.v1.Note.Body.Span", Keep),
            ("a.v1.Note.Meta", Keep),
            ("a.v1.Draft", Keep),
            ("b.v1.Card", Drop),
        ])
    );
    // A wildcard, beaten by an exact package target; targets alone.
    assert_eq!(
        kept("unknown_fields=a.*:keep,unknown_fields=b.*:keep,unknown_fields=b.v1:drop"),
        owned(&[
            ("a.v1.Note", Keep),
            ("a.v1.Note.Body", Keep),
            ("a.v1.Note.Body.Span", Keep),
            ("a.v1.Note.Meta", Keep),
            ("a.v1.Draft", Keep),
            ("b.v1.Card", Drop),
        ])
    );
}

#[test]
fn a_map_entry_is_refused_with_the_target_to_give_instead() {
    assert_eq!(
        texts("unknown_fields=a.v1.Note.LabelsEntry:keep"),
        [(
            Code::UnknownTarget,
            "`unknown_fields` is set for `a.v1.Note.LabelsEntry`, the entry type of the map \
             field `a.v1.Note.labels`, which elm-connect does not generate. Set it for the \
             field's message instead: `unknown_fields=a.v1.Note:keep`. A map field becomes a \
             `Dict`, with no type for its entries."
                .to_owned()
        )]
    );
    // An option that takes fields points at the map field.
    let int64 = texts("int64=a.v1.Note.LabelsEntry:int");
    assert_eq!(int64[0].0, Code::UnknownTarget);
    assert!(
        int64[0].1.ends_with(
            "Set it for the map field instead: `int64=a.v1.Note.labels:int`. A map field \
                 becomes a `Dict`, with no type for its entries."
        ),
        "{}",
        int64[0].1
    );
}

#[test]
fn a_member_of_a_message_points_at_the_message_for_an_option_of_messages() {
    let field = texts("unknown_fields=a.v1.Note.Meta.author:drop");
    assert_eq!(field[0].0, Code::InvalidTarget);
    assert!(
        field[0].1.ends_with(
            "Set it for its message instead: `unknown_fields=a.v1.Note.Meta:drop`. \
                 `unknown_fields` can be set for a message or package."
        ),
        "{}",
        field[0].1
    );
    // A message, the element itself, is no member: `int64` takes it.
    assert!(build("int64=a.v1.Note.Meta:int").is_ok());
}

const ENUMS: &str = r#"syntax = "proto3";
package e.v1;
import "f.proto";
enum Status {
  STATUS_UNSPECIFIED = 0;
  STATUS_ACTIVE = 1;
}
message Note {
  enum Kind { KIND_UNSPECIFIED = 0; }
  message Meta {
    enum Source { SOURCE_UNSPECIFIED = 0; }
  }
  Status status = 1;
  Kind kind = 2;
  map<string, f.v1.Shade> shades = 3;
  string title = 4;
}
// Its record constructor is the unrecognized constructor of a kept Status.
message StatusUnrecognized { string note = 1; }
"#;

const SHADES: &str = r#"syntax = "proto3";
package f.v1;
enum Shade { SHADE_UNSPECIFIED = 0; }
"#;

fn build_enums(parameter: &str) -> Result<Vec<Package>, Diagnostics> {
    let options = Options::from_parameter(parameter).expect("valid options");
    let pool = pool(&[("e.proto", ENUMS), ("f.proto", SHADES)]);
    ir::build_with(&pool, &["e.proto", "f.proto"], &options)
        .map(|built| built.packages)
        .map_err(|failure| failure.errors)
}

/// Each enum's resolved `unknown_enums`, by proto full name, in name order.
fn enums_kept(parameter: &str) -> Vec<(String, UnknownEnums)> {
    let mut kept: Vec<(String, UnknownEnums)> = build_enums(parameter)
        .unwrap_or_else(|d| panic!("{}", elm_connect_gen::diagnostics::render_narrow(&d)))
        .iter()
        .flat_map(|package| &package.enums)
        .map(|enumeration| {
            (
                enumeration.proto_full_name.clone(),
                enumeration.unknown_enums,
            )
        })
        .collect();
    kept.sort_by(|a, b| a.0.cmp(&b.0));
    kept
}

fn enum_texts(parameter: &str) -> Vec<(Code, String)> {
    build_enums(parameter)
        .expect_err("problems")
        .iter()
        .map(|problem| {
            (
                problem.code(),
                format!("{} {}", problem.message(), problem.help_text()),
            )
        })
        .collect()
}

#[test]
fn each_enum_carries_its_own_unknown_enums() {
    use UnknownEnums::{Drop, Keep};
    let owned = |pairs: &[(&str, UnknownEnums)]| -> Vec<(String, UnknownEnums)> {
        pairs.iter().map(|&(n, v)| (n.to_owned(), v)).collect()
    };
    // An enum's own target, nested or not; its package's; the value for
    // everything.
    assert_eq!(
        enums_kept(
            "unknown_enums=keep,unknown_enums=e.v1.Status:drop,unknown_enums=e.v1.Note.Kind:drop,\
             unknown_enums=f.v1:drop"
        ),
        owned(&[
            ("e.v1.Note.Kind", Drop),
            ("e.v1.Note.Meta.Source", Keep),
            ("e.v1.Status", Drop),
            ("f.v1.Shade", Drop),
        ])
    );
    // A wildcard, beaten by an exact package target and by an enum's
    // own; targets alone.
    assert_eq!(
        enums_kept(
            "unknown_enums=e.*:keep,unknown_enums=e.v1.Status:drop,unknown_enums=f.*:keep,\
             unknown_enums=f.v1:drop"
        ),
        owned(&[
            ("e.v1.Note.Kind", Keep),
            ("e.v1.Note.Meta.Source", Keep),
            ("e.v1.Status", Drop),
            ("f.v1.Shade", Drop),
        ])
    );
}

#[test]
fn the_unrecognized_constructor_is_claimed_for_a_kept_enum_only() {
    assert!(build_enums("unknown_enums=keep,unknown_enums=e.v1.Status:drop").is_ok());
    let texts = enum_texts("unknown_enums=e.v1.Status:keep");
    assert_eq!(texts.len(), 1, "{texts:?}");
    assert_eq!(texts[0].0, Code::ConstructorCollision);
    assert!(
        texts[0].1.contains("`StatusUnrecognized`"),
        "{}",
        texts[0].1
    );
}

#[test]
fn a_target_naming_what_holds_or_nests_an_enum_points_at_the_enum() {
    let help = |parameter: &str| {
        let texts = enum_texts(parameter);
        assert_eq!(texts.len(), 1, "{texts:?}");
        texts.into_iter().next().expect("one problem")
    };
    let (code, text) = help("unknown_enums=e.v1.Note.status:keep");
    assert_eq!(code, Code::InvalidTarget);
    assert!(
        text.ends_with(
            "Set it for the enum the field uses instead: `unknown_enums=e.v1.Status:keep`. \
             `unknown_enums` can be set for an enum or package."
        ),
        "{text}"
    );
    let (_, text) = help("unknown_enums=e.v1.Note.shades:drop");
    assert!(
        text.ends_with(
            "Set it for the enum the field uses instead: `unknown_enums=f.v1.Shade:drop`. \
             `unknown_enums` can be set for an enum or package."
        ),
        "{text}"
    );
    let (_, text) = help("unknown_enums=e.v1.Status.STATUS_ACTIVE:keep");
    assert!(
        text.ends_with(
            "Set it for its enum instead: `unknown_enums=e.v1.Status:keep`. `unknown_enums` \
             can be set for an enum or package."
        ),
        "{text}"
    );
    let (_, text) = help("unknown_enums=e.v1.Note:keep");
    assert!(
        text.ends_with(
            "Set it for each enum nested in it instead: `e.v1.Note.Kind` and 1 more. \
             `unknown_enums` can be set for an enum or package."
        ),
        "{text}"
    );
    let (_, text) = help("unknown_enums=e.v1.Note.title:keep");
    assert!(
        text.ends_with("which is a field. `unknown_enums` can be set for an enum or package."),
        "{text}"
    );
    let (code, text) = help("unknown_enums=e.v1.Note.ShadesEntry:keep");
    assert_eq!(code, Code::UnknownTarget);
    assert!(
        text.ends_with(
            "Set it for the enum of its values instead: `unknown_enums=f.v1.Shade:keep`. A map \
             field becomes a `Dict`, with no type for its entries."
        ),
        "{text}"
    );
}

const SERVICES: &str = r#"syntax = "proto3";
package s.v1;
import "google/api/annotations.proto";
message M { string id = 1; }
service A {
  rpc Get(M) returns (M) { option (google.api.http) = { get: "/v1/m/{id}" }; }
  rpc Tick(M) returns (M);
  rpc Watch(M) returns (stream M);
  rpc Chat(stream M) returns (stream M);
}
service B {
  rpc Tick(M) returns (M);
  rpc Watch(M) returns (stream M);
}
"#;

const OTHER_SERVICES: &str = r#"syntax = "proto3";
package t.v1;
message N { string id = 1; }
service C {
  rpc Tick(N) returns (N);
  rpc Watch(N) returns (stream N);
}
"#;

fn build_services(parameter: &str) -> Result<ir::Built, Diagnostics> {
    let options = Options::from_parameter(parameter).expect("valid options");
    let pool = pool(&[("s.proto", SERVICES), ("t.proto", OTHER_SERVICES)]);
    ir::build_with(&pool, &["s.proto", "t.proto"], &options).map_err(|failure| failure.errors)
}

/// Each generated method, as `<service full name>.<method>`, with its
/// resolved `unbound_methods`; and the methods each warning leaves out.
fn methods(parameter: &str) -> (Vec<(String, UnboundMethods)>, Vec<String>) {
    let built = build_services(parameter)
        .unwrap_or_else(|d| panic!("{}", elm_connect_gen::diagnostics::render_narrow(&d)));
    let methods = built
        .packages
        .iter()
        .flat_map(|package| &package.services)
        .flat_map(|service| {
            service.methods.iter().map(move |method| {
                (
                    format!("{}.{}", service.proto_full_name, method.proto_name),
                    method.unbound_methods,
                )
            })
        })
        .collect();
    let skipped = built
        .warnings
        .iter()
        .map(|problem| problem.message().to_owned())
        .collect();
    (methods, skipped)
}

fn method_texts(parameter: &str) -> Vec<(Code, String)> {
    build_services(parameter)
        .expect_err("problems")
        .iter()
        .map(|problem| {
            (
                problem.code(),
                format!("{} {}", problem.message(), problem.help_text()),
            )
        })
        .collect()
}

#[test]
fn each_streaming_method_gets_what_its_own_streaming_methods_says() {
    let (methods, skipped) = methods(
        "streaming_methods=s.v1.A.Watch:skip,streaming_methods=s.v1.A.Chat:skip,\
         streaming_methods=s.v1.B:skip,streaming_methods=t.v1:skip",
    );
    let names: Vec<&str> = methods.iter().map(|(name, _)| name.as_str()).collect();
    assert_eq!(
        names,
        ["s.v1.A.Get", "s.v1.A.Tick", "s.v1.B.Tick", "t.v1.C.Tick"]
    );
    assert_eq!(skipped.len(), 4, "{skipped:?}");
    // One left at the value for everything is reported, beside the others
    // skipped.
    let problems = method_texts("streaming_methods=s.v1.A:skip,streaming_methods=t.*:skip");
    assert_eq!(problems.len(), 1, "{problems:?}");
    assert_eq!(problems[0].0, Code::Streaming);
    assert!(
        problems[0]
            .1
            .starts_with("The method `s.v1.B.Watch` is server streaming"),
        "{problems:?}"
    );
    // A method's target beats its service's, and its service's its
    // package's.
    let problems = method_texts(
        "streaming_methods=skip,streaming_methods=s.v1:error,streaming_methods=s.v1.A:skip,\
         streaming_methods=s.v1.A.Chat:error",
    );
    let reported: Vec<&str> = problems
        .iter()
        .map(|(_, text)| text.split('`').nth(1).expect("a method"))
        .collect();
    assert_eq!(reported, ["s.v1.A.Chat", "s.v1.B.Watch"]);
}

#[test]
fn each_method_carries_its_own_unbound_methods() {
    use UnboundMethods::{Error, Implicit};
    let options = "streaming_methods=skip,unbound_methods=error,unbound_methods=s.v1.A.Tick:implicit,\
         unbound_methods=s.v1.B:implicit,unbound_methods=t.v1:implicit";
    let (methods, _) = methods(options);
    assert_eq!(
        methods,
        [
            ("s.v1.A.Get".to_owned(), Error),
            ("s.v1.A.Tick".to_owned(), Implicit),
            ("s.v1.B.Tick".to_owned(), Implicit),
            ("t.v1.C.Tick".to_owned(), Implicit),
        ]
    );
}

#[test]
fn a_method_target_that_changes_nothing_is_refused() {
    let problems = method_texts(
        "streaming_methods=skip,streaming_methods=s.v1.A.Tick:error,\
         unbound_methods=s.v1.A.Get:implicit,unbound_methods=s.v1.A.Tick:error,\
         streaming_methods=s.v1.B.Watch:error",
    );
    assert_eq!(
        problems,
        [
            (
                Code::InvalidTarget,
                "`unbound_methods` has no effect on the method `s.v1.A.Get`, which has a \
                 `google.api.http` rule. Remove `unbound_methods=s.v1.A.Get:implicit`, or name \
                 the method without a rule, service or package you meant."
                    .to_owned()
            ),
            (
                Code::InvalidTarget,
                "`streaming_methods` has no effect on the method `s.v1.A.Tick`, which does not \
                 stream. Remove `streaming_methods=s.v1.A.Tick:error`, or name the streaming \
                 method, service or package you meant."
                    .to_owned()
            ),
            (
                Code::Streaming,
                "The method `s.v1.B.Watch` is server streaming, and streaming methods are not \
                 supported. elm-connect generates unary calls only: Connect streaming and the \
                 transcoders' streaming each frame messages differently, and neither has an Elm \
                 design yet. Pass `streaming_methods=s.v1.B.Watch:skip` to leave this method \
                 out, or `streaming_methods=skip` to leave every streaming method out, and \
                 generate the rest."
                    .to_owned()
            ),
        ]
    );
    // A service or package target is a scope, whatever it holds.
    assert!(
        build_services(
            "streaming_methods=skip,streaming_methods=t.v1.C:skip,unbound_methods=s.v1.A:error"
        )
        .is_ok()
    );
}

#[test]
fn a_target_naming_a_message_points_at_the_methods_using_it() {
    let problems = method_texts(
        "streaming_methods=skip,streaming_methods=t.v1.N:skip,unbound_methods=s.v1.M.id:error",
    );
    assert_eq!(problems.len(), 2, "{problems:?}");
    assert!(
        problems[0].1.ends_with(
            "Set it for each method that takes or returns it instead: `t.v1.C.Tick` and 1 \
             more. `streaming_methods` can be set for a method, service or package."
        ),
        "{problems:?}"
    );
    assert!(
        problems[1].1.ends_with(
            "which is a field. `unbound_methods` can be set for a method, service or package."
        ),
        "{problems:?}"
    );
}

/// Each service, by full name, with its resolved `codec`.
fn codecs(parameter: &str) -> Vec<(String, Codec)> {
    build_services(parameter)
        .unwrap_or_else(|d| panic!("{}", elm_connect_gen::diagnostics::render_narrow(&d)))
        .packages
        .iter()
        .flat_map(|package| &package.services)
        .map(|service| (service.proto_full_name.clone(), service.codec))
        .collect()
}

#[test]
fn each_service_carries_its_own_codec() {
    use Codec::{Binary, Both, Json};
    let named =
        |pairs: [(&str, Codec); 3]| pairs.map(|(name, codec)| (name.to_owned(), codec)).to_vec();
    assert_eq!(
        codecs("streaming_methods=skip"),
        named([("s.v1.A", Both), ("s.v1.B", Both), ("t.v1.C", Both)])
    );
    // A service's own target, then its package's, then a wildcard, then
    // the value for everything.
    assert_eq!(
        codecs("streaming_methods=skip,codec=json,codec=s.v1.A:binary,codec=t.*:both"),
        named([("s.v1.A", Binary), ("s.v1.B", Json), ("t.v1.C", Both)])
    );
    assert_eq!(
        codecs("streaming_methods=skip,codec=s.v1:json,codec=s.v1.B:binary,codec=s.*:both"),
        named([("s.v1.A", Json), ("s.v1.B", Binary), ("t.v1.C", Both)])
    );
}

#[test]
fn a_codec_target_names_a_service_or_package() {
    let problems = method_texts(
        "streaming_methods=skip,codec=s.v1.A.Get:json,codec=s.v1.M:binary,codec=s.v1.M.id:json,\
         codec=s.v1.Nothing:json",
    );
    let texts: Vec<&str> = problems.iter().map(|(_, text)| text.as_str()).collect();
    assert_eq!(
        problems.iter().map(|(code, _)| *code).collect::<Vec<_>>(),
        [
            Code::InvalidTarget,
            Code::InvalidTarget,
            Code::InvalidTarget,
            Code::UnknownTarget
        ],
        "{texts:#?}"
    );
    assert!(
        texts[0].ends_with(
            "Set it for its service instead: `codec=s.v1.A:json`. `codec` can be set for a \
             service or package."
        ),
        "{texts:#?}"
    );
    assert_eq!(
        texts[1..3],
        [
            "`codec` cannot be set for `s.v1.M`, which is a message. `codec` can be set for a \
             service or package.",
            "`codec` cannot be set for `s.v1.M.id`, which is a field. `codec` can be set for a \
             service or package.",
        ],
        "{texts:#?}"
    );
    assert!(
        texts[3].contains("Name a service or package by its proto full name"),
        "{texts:#?}"
    );
}

const QUIET: &str = r#"syntax = "proto3";
package q.v1;
import "google/api/annotations.proto";
message M { string id = 1; }
service Empty {}
service Streams {
  rpc Watch(M) returns (stream M);
}
service Routed {
  rpc Get(M) returns (M) { option (google.api.http) = { get: "/v1/m/{id}" }; }
  rpc RouteGet0(M) returns (M);
}
"#;

fn build_quiet(parameter: &str) -> Result<ir::Built, Diagnostics> {
    let options = Options::from_parameter(parameter).expect("valid options");
    ir::build_with(&pool(&[("q.proto", QUIET)]), &["q.proto"], &options)
        .map_err(|failure| failure.errors)
}

#[test]
fn a_codec_target_on_a_service_without_methods_is_accepted() {
    let built = build_quiet(
        "streaming_methods=skip,codec=q.v1.Empty:json,codec=q.v1.Streams:binary,\
         codec=q.v1.Routed:binary",
    )
    .unwrap_or_else(|d| panic!("{}", elm_connect_gen::diagnostics::render_narrow(&d)));
    let codecs: Vec<(&str, Codec)> = built.packages[0]
        .services
        .iter()
        .map(|service| (service.proto_full_name.as_str(), service.codec))
        .collect();
    assert_eq!(
        codecs,
        [
            ("q.v1.Empty", Codec::Json),
            ("q.v1.Streams", Codec::Binary),
            ("q.v1.Routed", Codec::Binary)
        ]
    );
}

#[test]
fn route_function_names_are_claimed_only_by_a_service_with_routes() {
    // `RouteGet0` becomes `routeGet0`, the name of `Get`'s route function,
    // which a service whose calls carry protobuf binary alone does not
    // have.
    let problems = build_quiet("streaming_methods=skip").expect_err("a collision");
    assert_eq!(
        problems
            .iter()
            .map(|problem| problem.message().to_owned())
            .collect::<Vec<_>>(),
        [
            "The service `q.v1.Routed` has a method that becomes the Elm value `routeGet0`, the \
             name of another method's route function."
        ]
    );
    assert!(build_quiet("streaming_methods=skip,codec=q.v1.Routed:binary").is_ok());
    assert!(build_quiet("streaming_methods=skip,codec=binary").is_ok());
    assert!(build_quiet("streaming_methods=skip,codec=binary,codec=q.v1:json").is_err());
}
