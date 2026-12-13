//! `docs/diagnostics.md` lists every diagnostic code: one entry per code,
//! under a heading that is the code, and no entry for a code the generator
//! does not have, so adding or renaming a code without its entry fails
//! here.

use std::collections::BTreeSet;
use std::path::Path;

use elm_connect_gen::diagnostics::Code;

/// The code an entry's heading names, a third-level heading that is a
/// code in backticks and nothing else (`` ### `naming::type_collision` ``).
fn entry(line: &str) -> Option<&str> {
    line.strip_prefix("### `")?.strip_suffix('`')
}

/// The family a family's heading names, a second-level heading that is
/// its prefix in backticks (`` ## `naming::` ``).
fn family(line: &str) -> Option<&str> {
    line.strip_prefix("## `")?.strip_suffix('`')
}

/// The code of each entry of the catalogue, in order.
fn catalogued() -> Vec<String> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../docs/diagnostics.md");
    let text =
        std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
    text.lines().filter_map(entry).map(str::to_owned).collect()
}

#[test]
fn the_catalogue_lists_every_code_once() {
    let rows = catalogued();
    let listed: BTreeSet<&str> = rows.iter().map(String::as_str).collect();
    assert_eq!(listed.len(), rows.len(), "a code has two entries: {rows:?}");
    let codes: BTreeSet<&str> = Code::ALL.iter().map(|code| code.as_str()).collect();
    assert_eq!(codes.len(), Code::ALL.len(), "two codes render alike");
    let missing: Vec<&&str> = codes.difference(&listed).collect();
    let extra: Vec<&&str> = listed.difference(&codes).collect();
    assert!(
        missing.is_empty() && extra.is_empty(),
        "docs/diagnostics.md lacks an entry for {missing:?} and has an entry for \
         {extra:?}, which is no code"
    );
}

#[test]
fn each_code_is_listed_under_its_family() {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../docs/diagnostics.md");
    let text = std::fs::read_to_string(path).expect("the catalogue");
    let mut under = None;
    for line in text.lines() {
        if let Some(name) = family(line) {
            under = Some(name);
        } else if let Some(code) = entry(line) {
            let under = under.expect("a family heading before any code");
            assert!(code.starts_with(under), "{code} is listed under {under}");
        }
    }
}
