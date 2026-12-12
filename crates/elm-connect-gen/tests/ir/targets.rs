//! What an option's targets ask of the IR: the value each element it is a
//! property of resolves to, and the targets it refuses.

use elm_connect_gen::diagnostics::{Code, Diagnostics};
use elm_connect_gen::ir::{self, Message, Package};
use elm_connect_gen::{Options, UnknownFields};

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
