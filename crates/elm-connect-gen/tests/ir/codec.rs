//! What the `codec` option asks of the IR: the names the binary codecs
//! claim, and which repeated fields protobuf binary writes unpacked.

use elm_connect_gen::diagnostics::{Code, Diagnostics};
use elm_connect_gen::ir::{self, Package};
use elm_connect_gen::{Codec, Options};

use crate::common::pool;

const BESIDE: &str = r#"syntax = "proto3";
package t;
message Note { string title = 1; }
message NoteBinary { bytes content = 1; }
message Status { int32 code = 1; }
enum StatusBinary { STATUS_BINARY_UNSPECIFIED = 0; }
"#;

fn build(source: &str, codec: Codec, renames: &[&str]) -> Result<Vec<Package>, Diagnostics> {
    let mut options = Options::default();
    options.codec = elm_connect_gen::Targeted::new(codec);
    for entry in renames {
        options.add_rename(entry).expect("a rename");
    }
    ir::build_with(&pool(&[("t.proto", source)]), &["t.proto"], &options)
        .map(|built| built.packages)
        .map_err(|failure| failure.errors)
}

fn collisions(diagnostics: &Diagnostics) -> Vec<String> {
    diagnostics
        .iter()
        .inspect(|problem| assert_eq!(problem.code(), Code::CodecCollision))
        .map(|problem| problem.message().to_owned())
        .collect()
}

#[test]
fn both_codecs_meet_a_type_named_with_binary() {
    let diagnostics = build(BESIDE, Codec::Both, &[]).expect_err("two collisions");
    let messages = collisions(&diagnostics);
    assert_eq!(messages.len(), 2, "{messages:?}");
    assert!(
        messages[0].contains("`encodeNoteBinary` and `decodeNoteBinary`"),
        "{messages:?}"
    );
    assert!(
        messages[1].contains("`encodeStatusBinary` and `decodeStatusBinary`"),
        "{messages:?}"
    );
}

#[test]
fn every_option_meets_a_type_named_with_binary() {
    // Package modules carry both codecs whatever the option.
    for codec in [Codec::Json, Codec::Binary] {
        let diagnostics = build(BESIDE, codec, &[]).expect_err("two collisions");
        assert_eq!(collisions(&diagnostics).len(), 2);
    }
}

#[test]
fn a_type_named_with_bytes_meets_nothing() {
    // `Bytes` is no codec suffix: `NoteBytes`'s JSON codecs are
    // `encodeNoteBytes` and `decodeNoteBytes`, and `Note`'s binary codecs
    // `encodeNoteBinary` and `decodeNoteBinary`.
    let source = r#"syntax = "proto3";
package t;
message Note { string title = 1; }
message NoteBytes { bytes content = 1; }
"#;
    assert!(build(source, Codec::Both, &[]).is_ok());
}

#[test]
fn a_type_named_for_an_enum_with_binary_meets_nothing() {
    // An enum has no binary codecs: `Status`'s number conversions are
    // `numberOfStatus` and `numberToStatus`, and `StatusBinary`'s JSON
    // codecs `encodeStatusBinary` and `decodeStatusBinary`.
    let source = r#"syntax = "proto3";
package t;
enum Status { STATUS_UNSPECIFIED = 0; }
message StatusBinary { bytes content = 1; }
enum Kind { KIND_UNSPECIFIED = 0; }
enum KindBinary { KIND_BINARY_UNSPECIFIED = 0; }
"#;
    for codec in [Codec::Both, Codec::Json, Codec::Binary] {
        assert!(build(source, codec, &[]).is_ok());
    }
}

#[test]
fn a_rename_parts_the_codecs() {
    let renames = ["t.NoteBinary:NoteContent", "t.StatusBinary:StatusKind"];
    assert!(build(BESIDE, Codec::Both, &renames).is_ok());
}

#[test]
fn a_rename_that_makes_the_collision_is_named() {
    let source = r#"syntax = "proto3";
package t;
message Note { string title = 1; }
message Memo { bytes content = 1; }
"#;
    let diagnostics = build(source, Codec::Both, &["t.Memo:NoteBinary"]).expect_err("a collision");
    assert_eq!(collisions(&diagnostics).len(), 1);
    let help = diagnostics.iter().next().unwrap().help_text();
    assert_eq!(
        help,
        "The name comes from `rename=t.Memo:NoteBinary`. Change it there, or rename the other \
         one in the proto."
    );
}

#[test]
fn a_field_declared_unpacked_is_read_from_its_own_options() {
    let source = r#"syntax = "proto3";
package t;
message Lists {
  repeated int32 packed = 1;
  repeated int32 unpacked = 2 [packed = false];
  repeated string names = 3;
}
"#;
    let packages = build(source, Codec::Both, &[]).expect("built");
    let unpacked: Vec<(&str, bool)> = packages[0].messages[0]
        .fields
        .iter()
        .map(|field| (field.elm_name.as_str(), field.unpacked))
        .collect();
    assert_eq!(
        unpacked,
        [("packed", false), ("unpacked", true), ("names", false)]
    );
}
