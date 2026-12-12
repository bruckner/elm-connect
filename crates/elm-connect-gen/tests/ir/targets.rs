//! What an option's targets ask of the IR: the value each element it is a
//! property of resolves to, and the targets it refuses.

use elm_connect_gen::diagnostics::{Code, Diagnostics};
use elm_connect_gen::ir::{self, Message, Package};
use elm_connect_gen::{Options, UnknownEnums, UnknownFields};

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
    ir::build_with(&pool, &["a.proto", "b.proto"], &options).map(|built| built.packages)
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
            "The target `a.v1.Note.LabelsEntry` of `unknown_fields` names the entry of the map \
             field `a.v1.Note.labels`, which elm-connect does not generate as a message. A map \
             is a `Dict` in its message's record, with no record of its own. For the message \
             that holds it, give `unknown_fields=a.v1.Note:keep`."
                .to_owned()
        )]
    );
    // An option that takes fields points at the map field.
    let int64 = texts("int64=a.v1.Note.LabelsEntry:int");
    assert_eq!(int64[0].0, Code::UnknownTarget);
    assert!(
        int64[0]
            .1
            .ends_with("For the map field, give `int64=a.v1.Note.labels:int`."),
        "{}",
        int64[0].1
    );
}

#[test]
fn a_member_of_a_message_points_at_the_message_for_an_option_of_messages() {
    let field = texts("unknown_fields=a.v1.Note.Meta.author:drop");
    assert_eq!(field[0].0, Code::InvalidTarget);
    assert!(
        field[0]
            .1
            .ends_with("For the message that holds it, give `unknown_fields=a.v1.Note.Meta:drop`."),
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
    ir::build_with(&pool, &["e.proto", "f.proto"], &options).map(|built| built.packages)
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
        text.ends_with("For the enum it holds, give `unknown_enums=e.v1.Status:keep`."),
        "{text}"
    );
    let (_, text) = help("unknown_enums=e.v1.Note.shades:drop");
    assert!(
        text.ends_with("For the enum it holds, give `unknown_enums=f.v1.Shade:drop`."),
        "{text}"
    );
    let (_, text) = help("unknown_enums=e.v1.Status.STATUS_ACTIVE:keep");
    assert!(
        text.ends_with("For the enum that holds it, give `unknown_enums=e.v1.Status:keep`."),
        "{text}"
    );
    let (_, text) = help("unknown_enums=e.v1.Note:keep");
    assert!(
        text.ends_with(
            "The enums nested in it are targets of their own: `e.v1.Note.Kind` and 1 more."
        ),
        "{text}"
    );
    let (_, text) = help("unknown_enums=e.v1.Note.title:keep");
    assert!(text.ends_with("and covers what is inside it."), "{text}");
    let (code, text) = help("unknown_enums=e.v1.Note.ShadesEntry:keep");
    assert_eq!(code, Code::UnknownTarget);
    assert!(
        text.ends_with("For the enum of its values, give `unknown_enums=f.v1.Shade:keep`."),
        "{text}"
    );
}
