//! `elm-connect gen` end to end, in-process: the conformance corpus's
//! scalars case, a problem rendered against its proto source, and
//! `--include-imports` and where `--module-prefix` writes, which the
//! corpus cannot express (its `options.txt` is the plugin parameter).

use std::fs;
use std::path::{Path, PathBuf};

use elm_connect_gen::{Options, Spelling};
use miette::{GraphicalReportHandler, GraphicalTheme};

fn scalars_case() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../conformance/cases/scalars")
}

#[test]
fn scalars_case_generates_its_expected_output() {
    let case = scalars_case();
    let generated = elm_connect::generate(
        &[PathBuf::from("scalars.proto")],
        &[case.join("input")],
        false,
        &Options::default(),
    )
    .unwrap_or_else(|report| panic!("{report:?}"));
    let out = Path::new(env!("CARGO_TARGET_TMPDIR")).join("cli-scalars");
    let _ = fs::remove_dir_all(&out);
    let written = elm_connect::write(&generated.files, &out).expect("write the output");

    assert_eq!(
        written,
        [
            out.join("Scalars/V1.elm"),
            out.join("Scalars/V1/Empty.elm"),
            out.join("Scalars/V1/Scalars.elm"),
        ]
    );
    // The corpus carries `0.2.X` for the version.
    let expected = elm_connect_gen::real_version(
        &fs::read_to_string(case.join("expected/Scalars/V1.elm")).expect("blessed"),
    );
    let actual = fs::read_to_string(&written[0]).expect("written");
    assert!(
        actual == expected,
        "the CLI's output differs from the blessed expected output; run the \
         conformance tests for a diff"
    );
}

#[test]
fn problems_render_against_the_proto_source() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("cli-problem");
    fs::create_dir_all(&dir).expect("create the input directory");
    fs::write(
        dir.join("clash.proto"),
        "syntax = \"proto3\";\n\npackage clash.v1;\n\nmessage Note {\n  string display_name = 1;\n  \
         oneof displayName {\n    string text = 2;\n  }\n}\n",
    )
    .expect("write the input");
    let mut options = Options::default();
    options.spelling = Spelling::Flags;
    let report = elm_connect::generate(&[PathBuf::from("clash.proto")], &[dir], false, &options)
        .expect_err("two fields become `displayName`")
        .report;
    let mut rendered = String::new();
    GraphicalReportHandler::new_themed(GraphicalTheme::unicode_nocolor())
        .with_width(80)
        .render_report(&mut rendered, report.as_ref())
        .expect("rendering into a String cannot fail");

    assert!(rendered.contains("naming::field_collision"), "{rendered}");
    assert!(rendered.contains("╭─[clash.proto:6:10]"), "{rendered}");
    assert!(rendered.contains("string display_name = 1;"), "{rendered}");
    assert!(rendered.contains("`--rename"), "{rendered}");
    assert!(
        rendered.contains("clash.v1.Note.displayName:<Elm"),
        "{rendered}"
    );
    assert!(!rendered.contains("`rename="), "{rendered}");
}

#[test]
fn google_api_annotations_need_no_include_path() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("cli-annotations");
    fs::create_dir_all(&dir).expect("create the input directory");
    fs::write(
        dir.join("notes.proto"),
        "syntax = \"proto3\";\npackage notes.v1;\nimport \"google/api/annotations.proto\";\n\
         message Note { string name = 1; }\nservice Notes {\n  rpc GetNote(Note) returns (Note) {\n    \
         option (google.api.http) = { get: \"/v1/{name=notes/*}\" };\n  }\n}\n",
    )
    .expect("write the input");
    let compiled =
        elm_connect::compile(&[PathBuf::from("notes.proto")], &[dir]).expect("it compiles");
    assert_eq!(compiled.inputs, ["notes.proto"]);
    let packages = elm_connect_gen::ir::build(&compiled.pool, &["notes.proto"]).expect("builds");
    let rule = packages[0].services[0].methods[0].http.as_ref();
    assert_eq!(
        rule.map(|rule| rule.template.as_str()),
        Some("/v1/{name=notes/*}")
    );
}

#[test]
fn warnings_come_back_with_the_files() {
    let case = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../conformance/cases/services_streaming_skip");
    let mut options = Options::default();
    options.streaming_methods =
        elm_connect_gen::Targeted::new(elm_connect_gen::StreamingMethods::Skip);
    let generated = elm_connect::generate(
        &[PathBuf::from("chat.proto")],
        &[case.join("input")],
        false,
        &options,
    )
    .unwrap_or_else(|report| panic!("{report:?}"));

    let paths: Vec<&str> = generated.files.iter().map(|f| f.path.as_str()).collect();
    assert_eq!(
        paths,
        ["Chat/V1.elm", "Chat/V1/Chat.elm", "Chat/V1/Line.elm"]
    );
    let warnings = elm_connect_gen::diagnostics::render_narrow(&generated.warnings);
    assert_eq!(
        warnings,
        fs::read_to_string(case.join("expected/warnings.txt")).expect("blessed"),
        "the CLI's warnings carry the proto source, as the corpus pins them"
    );
}

/// Two packages, `notes.v1` importing `users.v1`, which imports a
/// well-known type, the googleapis annotations and a file declaring
/// nothing.
fn two_packages(name: &str) -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join(name);
    let _ = fs::remove_dir_all(&dir);
    for (path, text) in [
        (
            "notes/v1/note.proto",
            "syntax = \"proto3\";\npackage notes.v1;\nimport \"users/v1/user.proto\";\n\
             message Note {\n  string title = 1;\n  users.v1.User author = 2;\n}\n",
        ),
        (
            "users/v1/user.proto",
            "syntax = \"proto3\";\npackage users.v1;\n\
             import \"google/protobuf/timestamp.proto\";\n\
             import \"google/api/annotations.proto\";\nimport \"shared/v1/empty.proto\";\n\
             message User {\n  string name = 1;\n  google.protobuf.Timestamp joined = 2;\n}\n",
        ),
        (
            "shared/v1/empty.proto",
            "syntax = \"proto3\";\npackage shared.v1;\n",
        ),
    ] {
        let path = dir.join(path);
        fs::create_dir_all(path.parent().unwrap()).expect("create the input directory");
        fs::write(path, text).expect("write the input");
    }
    dir
}

#[test]
fn imported_packages_are_not_generated_by_default() {
    let dir = two_packages("cli-imports-off");
    let report = elm_connect::generate(
        &[PathBuf::from("notes/v1/note.proto")],
        &[dir],
        false,
        &Options::default(),
    )
    .expect_err("`users.v1` is not requested")
    .report;
    let diagnostics = report
        .downcast_ref::<elm_connect_gen::diagnostics::Diagnostics>()
        .expect("the generator's diagnostics");
    let codes: Vec<_> = diagnostics.iter().map(|d| d.code()).collect();
    assert_eq!(codes, [elm_connect_gen::diagnostics::Code::NotGenerated]);
}

#[test]
fn include_imports_generates_the_imported_packages() {
    let dir = two_packages("cli-imports-on");
    let generated = elm_connect::generate(
        &[PathBuf::from("notes/v1/note.proto")],
        &[dir],
        true,
        &Options::default(),
    )
    .unwrap_or_else(|report| panic!("{report:?}"));

    let paths: Vec<&str> = generated.files.iter().map(|f| f.path.as_str()).collect();
    assert_eq!(
        paths,
        [
            "Notes/V1.elm",
            "Notes/V1/Note.elm",
            "Users/V1.elm",
            "Users/V1/User.elm"
        ]
    );
    assert!(generated.files[0].content.contains("import Users.V1"));
}

#[test]
fn include_imports_leaves_out_runtime_googleapis_and_empty_files() {
    let dir = two_packages("cli-imports-set");
    let mut compiled =
        elm_connect::compile(&[PathBuf::from("notes/v1/note.proto")], &[dir]).expect("compiles");
    assert_eq!(compiled.inputs, ["notes/v1/note.proto"]);
    assert!(compiled.imports.is_empty());
    compiled.include_imports();
    assert_eq!(compiled.inputs, ["notes/v1/note.proto"]);
    assert_eq!(compiled.imports, ["users/v1/user.proto"]);
}

/// An API importing googleapis files for their options alone
/// (`annotations.proto`, and a `client.proto` that also declares
/// messages, as googleapis' does), `httpbody.proto` for a type it
/// returns, and a file of another package it never refers to.
fn option_imports(name: &str) -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join(name);
    let _ = fs::remove_dir_all(&dir);
    for (path, text) in [
        (
            "files/v1/files.proto",
            "syntax = \"proto3\";\npackage files.v1;\n\
             import \"google/api/annotations.proto\";\nimport \"google/api/client.proto\";\n\
             import \"google/api/httpbody.proto\";\nimport \"other/v1/other.proto\";\n\
             message GetFileRequest { string name = 1; }\n\
             service Files {\n  option (google.api.default_host) = \"files.example.com\";\n  \
             rpc GetFile(GetFileRequest) returns (google.api.HttpBody) {\n    \
             option (google.api.http) = { get: \"/v1/{name=files/*}\" };\n  }\n}\n",
        ),
        (
            "google/api/client.proto",
            "syntax = \"proto3\";\npackage google.api;\n\
             import \"google/protobuf/descriptor.proto\";\n\
             extend google.protobuf.ServiceOptions { string default_host = 1049; }\n\
             message CommonLanguageSettings { string reference_docs_uri = 1; }\n",
        ),
        (
            "google/api/httpbody.proto",
            "syntax = \"proto3\";\npackage google.api;\n\
             message HttpBody { string content_type = 1; bytes data = 2; }\n",
        ),
        (
            "other/v1/other.proto",
            "syntax = \"proto3\";\npackage other.v1;\nmessage Unused { string x = 1; }\n",
        ),
    ] {
        let path = dir.join(path);
        fs::create_dir_all(path.parent().unwrap()).expect("create the input directory");
        fs::write(path, text).expect("write the input");
    }
    dir
}

#[test]
fn include_imports_generates_only_what_is_referred_to() {
    let dir = option_imports("cli-imports-options");
    let mut compiled = elm_connect::compile(
        &[PathBuf::from("files/v1/files.proto")],
        std::slice::from_ref(&dir),
    )
    .expect("compiles");
    compiled.include_imports();
    assert_eq!(compiled.imports, ["google/api/httpbody.proto"]);

    let generated = elm_connect::generate(
        &[PathBuf::from("files/v1/files.proto")],
        &[dir],
        true,
        &Options::default(),
    )
    .unwrap_or_else(|report| panic!("{report:?}"));
    let paths: Vec<&str> = generated.files.iter().map(|f| f.path.as_str()).collect();
    assert_eq!(
        paths,
        [
            "Files/V1.elm",
            "Files/V1/Files.elm",
            "Files/V1/GetFileRequest.elm",
            "Google/Api.elm",
            "Google/Api/HttpBody.elm"
        ]
    );
    // `google.api` is assembled from the one file that survives, not from
    // `client.proto` and `http.proto` beside it.
    let api = &generated.files[3].content;
    assert!(
        api.starts_with(&format!(
            "-- Generated by elm-connect {} from google/api/httpbody.proto. ",
            elm_connect_gen::VERSION
        )),
        "{api}"
    );
    assert!(api.contains("type alias HttpBody ="), "{api}");
    assert!(!api.contains("CommonLanguageSettings"), "{api}");
    assert!(!api.contains("HttpRule"), "{api}");
}

#[test]
fn module_prefix_moves_every_generated_module_and_its_path() {
    let dir = two_packages("cli-module-prefix");
    let mut options = Options::default();
    options.module_prefix = Some(elm_connect_gen::parse_module_prefix("Api.Example").unwrap());
    let generated = elm_connect::generate(
        &[PathBuf::from("notes/v1/note.proto")],
        std::slice::from_ref(&dir),
        true,
        &options,
    )
    .unwrap_or_else(|report| panic!("{report:?}"));
    let out = dir.join("out");
    let written = elm_connect::write(&generated.files, &out).expect("write the output");

    assert_eq!(
        written,
        [
            out.join("Api/Example/Notes/V1.elm"),
            out.join("Api/Example/Notes/V1/Note.elm"),
            out.join("Api/Example/Users/V1.elm"),
            out.join("Api/Example/Users/V1/User.elm"),
        ]
    );
    let notes = &generated.files[0].content;
    assert!(notes.contains("module Api.Example.Notes.V1 exposing"));
    assert!(notes.contains("import Api.Example.Users.V1\n"));
    assert!(notes.contains("import Proto.Json.Decode\n"));
}

/// `elm-connect <command>` on `streaming_methods_targets_error`'s input
/// with `flags`: its exit status and stderr. Nothing is written.
fn run_on_streaming_case(command: &str, flags: &[&str]) -> (Option<i32>, String) {
    let case = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../conformance/cases/streaming_methods_targets_error");
    let out = Path::new(env!("CARGO_TARGET_TMPDIR")).join("cli-report");
    let _ = fs::remove_dir_all(&out);
    let output = std::process::Command::new(env!("CARGO_BIN_EXE_elm-connect"))
        .args([command, "chat.proto", "--out"])
        .arg(&out)
        .arg("-I")
        .arg(case.join("input"))
        .args(flags)
        .output()
        .expect("run elm-connect");
    let _ = fs::remove_dir_all(&out);
    (
        output.status.code(),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

/// The lines of `stderr` that head the report: the lead (without its
/// icon), the sub-heads and the problem codes, in order.
fn report_heads(stderr: &str) -> Vec<String> {
    stderr
        .lines()
        .filter_map(|line| {
            if let Some(at) = line.find("elm-connect has ") {
                Some(line[at..].to_owned())
            } else if line == "warnings:" || line == "errors:" || line.starts_with("services::") {
                Some(line.to_owned())
            } else {
                None
            }
        })
        .collect()
}

const SKIP_TWO: [&str; 4] = [
    "--streaming-methods",
    "chat.v1.Chat.Listen:skip",
    "--streaming-methods",
    "chat.v1.Uploads:skip",
];

/// A failing run prints one report, its lead counting both kinds, its
/// warnings and then its errors each under a sub-head, then the pointer
/// to the codes, exiting as any failure does: 1 for `gen`, 2 for `check`.
#[test]
fn a_failing_run_prints_one_report_with_its_warnings_before_its_errors() {
    for (command, status) in [("gen", 1), ("check", 2)] {
        let (code, stderr) = run_on_streaming_case(command, &SKIP_TWO);
        assert_eq!(code, Some(status), "{stderr}");
        assert_eq!(
            report_heads(&stderr),
            [
                "elm-connect has 1 error and 2 warnings for the input protos",
                "warnings:",
                "services::streaming",
                "services::streaming",
                "errors:",
                "services::streaming",
            ],
            "{stderr}"
        );
        let listen = stderr.find("`chat.v1.Chat.Listen`").expect("Listen");
        let upload = stderr.find("`chat.v1.Uploads.Upload`").expect("Upload");
        let talk = stderr.find("`chat.v1.Chat.Talk`").expect("Talk");
        assert!(listen < upload && upload < talk, "{stderr}");
        assert!(
            !stderr.contains("Warning:") && !stderr.contains("Error:"),
            "{stderr}"
        );
        assert!(
            stderr
                .trim_end()
                .lines()
                .last()
                .unwrap_or_default()
                .starts_with("Codes and their escapes:"),
            "the pointer is the last line:\n{stderr}"
        );
    }
}

/// A failing run without warnings has the same shape: the lead, then the
/// errors under their sub-head. The lead counts each kind in the singular
/// or the plural.
#[test]
fn a_failing_run_without_warnings_prints_its_errors_under_their_head() {
    let (code, stderr) = run_on_streaming_case("gen", &[]);
    assert_eq!(code, Some(1), "{stderr}");
    assert_eq!(
        report_heads(&stderr),
        [
            "elm-connect has 3 errors for the input protos",
            "errors:",
            "services::streaming",
            "services::streaming",
            "services::streaming",
        ],
        "{stderr}"
    );
    let (code, stderr) =
        run_on_streaming_case("gen", &["--streaming-methods", "chat.v1.Chat.Listen:skip"]);
    assert_eq!(code, Some(1), "{stderr}");
    assert_eq!(
        report_heads(&stderr)[0],
        "elm-connect has 2 errors and 1 warning for the input protos",
        "{stderr}"
    );
}

/// A successful run with warnings prints the same report, with only its
/// warnings, before its summary.
#[test]
fn a_successful_run_prints_its_warnings_as_a_report() {
    let (code, stderr) = run_on_streaming_case("gen", &["--streaming-methods", "skip"]);
    assert_eq!(code, Some(0), "{stderr}");
    assert_eq!(
        report_heads(&stderr),
        [
            "elm-connect has 3 warnings for the input protos",
            "warnings:",
            "services::streaming",
            "services::streaming",
            "services::streaming",
        ],
        "{stderr}"
    );
    assert!(!stderr.contains("errors:"), "{stderr}");
    assert!(!stderr.contains("Codes and their escapes:"), "{stderr}");
    let report = stderr.find("services::streaming").expect("a warning");
    let wrote = stderr.find("Wrote 3 modules under").expect("the summary");
    assert!(report < wrote, "{stderr}");
}
