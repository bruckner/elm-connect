//! A failed run reports its warnings beside its errors, whichever stage
//! fails: building the IR, the methods the options reject after it, or
//! emitting.

use elm_connect_gen::diagnostics::{Code, Diagnostics};
use elm_connect_gen::{Failure, Options, generate, ir};

use crate::common::pool;

/// The codes and messages of `diagnostics`, in order.
fn found(diagnostics: &Diagnostics) -> Vec<(Code, String)> {
    diagnostics
        .iter()
        .map(|problem| (problem.code(), problem.message().to_owned()))
        .collect()
}

/// Generates `source` as `chat.proto` under the plugin parameter
/// `parameter`, which must fail.
fn failure(source: &str, parameter: &str) -> Failure {
    let options = Options::from_parameter(parameter).expect("the options parse");
    match generate(&pool(&[("chat.proto", source)]), &["chat.proto"], &options) {
        Ok(generated) => panic!("expected a failure, generated {:?}", generated.files),
        Err(failure) => failure,
    }
}

/// Asserts that `failure` holds one error naming `error` and one warning,
/// a skipped streaming method naming `chat.v1.Chat.Listen`.
fn assert_one_each(failure: &Failure, error: Code, names: &str) {
    let errors = found(&failure.errors);
    assert!(
        errors.len() == 1 && errors[0].0 == error && errors[0].1.contains(names),
        "{errors:#?}"
    );
    assert!(failure.errors.iter().all(|problem| !problem.is_warning()));
    let warnings = found(&failure.warnings);
    assert!(
        warnings.len() == 1
            && warnings[0].0 == Code::Streaming
            && warnings[0].1.contains("`chat.v1.Chat.Listen`"),
        "{warnings:#?}"
    );
    assert!(failure.warnings.iter().all(|problem| problem.is_warning()));
}

/// Building the IR fails on a streaming method left at `error`; another,
/// skipped, warns.
const BUILD: &str = r#"
syntax = "proto3";
package chat.v1;
message Line { string text = 1; }
service Chat {
  rpc Listen(Line) returns (stream Line);
  rpc Talk(stream Line) returns (stream Line);
}
"#;

const SKIP_LISTEN: &str = "streaming_methods=chat.v1.Chat.Listen:skip";

#[test]
fn a_failed_build_returns_its_warnings() {
    let failure = failure(BUILD, SKIP_LISTEN);
    assert_one_each(&failure, Code::Streaming, "`chat.v1.Chat.Talk`");

    let options = Options::from_parameter(SKIP_LISTEN).expect("the options parse");
    let built = ir::build_with(&pool(&[("chat.proto", BUILD)]), &["chat.proto"], &options)
        .expect_err("`Talk` streams");
    assert_eq!(found(&built.errors), found(&failure.errors));
    assert_eq!(found(&built.warnings), found(&failure.warnings));
}

#[test]
fn a_failed_method_check_returns_the_builds_warnings() {
    let source = r#"
syntax = "proto3";
package chat.v1;
message Line { string text = 1; }
service Chat {
  rpc Send(Line) returns (Line);
  rpc Listen(Line) returns (stream Line);
}
"#;
    let failure = failure(source, &format!("{SKIP_LISTEN},unbound_methods=error"));
    assert_one_each(&failure, Code::UnboundMethod, "`chat.v1.Chat.Send`");
}

#[test]
fn a_failed_emit_returns_the_builds_warnings() {
    // A map field's module uses `Dict.Dict` as `Dict`, which the message
    // `Dict` also becomes: an error only emitting finds.
    let source = r#"
syntax = "proto3";
package chat.v1;
message Dict { map<string, string> labels = 1; }
message Line { string text = 1; }
service Chat {
  rpc Send(Line) returns (Line);
  rpc Listen(Line) returns (stream Line);
}
"#;
    let failure = failure(source, SKIP_LISTEN);
    assert_one_each(&failure, Code::ReservedName, "`chat.v1.Dict`");
}

/// A module inside a package module reported as reserved gets no
/// module-name warning, since it moves with that module; another
/// package's module whose name sits inside it is its own, and does.
#[test]
fn a_reserved_package_module_takes_no_warning_for_what_is_inside_it() {
    let reserved = "syntax = \"proto3\";\npackage proto.enum_value;\nmessage Entry {}\n";
    let beside = "syntax = \"proto3\";\npackage proto.enum_value.extra;\nmessage Item {}\n";
    let files = [("reserved.proto", reserved), ("beside.proto", beside)];
    let failure = ir::build_with(
        &pool(&files),
        &["reserved.proto", "beside.proto"],
        &Options::default(),
    )
    .expect_err("`Proto.EnumValue` is the runtime's");
    let errors: Vec<Code> = failure.errors.iter().map(|p| p.code()).collect();
    assert_eq!(errors, [Code::ReservedModule]);
    let warnings = found(&failure.warnings);
    assert_eq!(warnings.len(), 1, "{warnings:#?}");
    assert_eq!(warnings[0].0, Code::RuntimeNamespace);
    assert!(
        warnings[0]
            .1
            .contains("`Proto.EnumValue.Extra` and `Proto.EnumValue.Extra.Item`"),
        "{warnings:#?}"
    );
    assert!(!warnings[0].1.contains("Entry"), "{warnings:#?}");
}
