//! The generator's options (design §6): what a protoc plugin parameter or
//! the CLI's flags set.

use std::collections::{BTreeMap, BTreeSet};

use crate::diagnostics::{Diagnostics, Problem};
use crate::ir::ModuleName;

/// How to generate (design §6). The options design §6 lists that are not
/// here arrive with the features they control.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
#[non_exhaustive]
pub struct Options {
    /// How 64-bit integer fields are held (`int64=`), unless a field's
    /// `jstype` says otherwise (design §3.4).
    pub int64: Int64,
    /// How `bytes` fields are held (`bytes=`, design §3.4).
    pub bytes: Bytes,
    /// What a method without a `google.api.http` rule gets
    /// (`unbound_methods=`, design §4).
    pub unbound_methods: UnboundMethods,
    /// What a client, server or bidirectional streaming method gets
    /// (`streaming=`, design §3.8).
    pub streaming: Streaming,
    /// The codec a method's generated `Call` values are typed at
    /// (`codec=`), the `codec` parameter of `Rpc.Call codec req res`, and
    /// so which clients send them: free in it under the default, `both`,
    /// so that any client does, or proto3 JSON or protobuf binary alone.
    /// It does not decide which codecs exist: every message gets both
    /// whatever it says.
    pub codec: Codec,
    /// Whether a message read from protobuf binary keeps the fields its
    /// schema does not know, in a record field `unknownFields_`
    /// (`unknown_fields=`).
    pub unknown_fields: UnknownFields,
    /// Whether a generated proto3 JSON decoder fails on a name its schema
    /// does not have, an object key naming no field or an enum value name
    /// the enum does not declare (`json_unknown=`, design §3.3).
    pub json_unknown: JsonUnknown,
    /// Whether an enum holds the number of a value its proto does not
    /// declare, in a last constructor (`enum_unknown=`, design §3.3).
    pub enum_unknown: EnumUnknown,
    /// The rename map (`rename=`, design §3.7): Elm names given by proto
    /// full name, each used in place of the name the naming rules would
    /// derive. [`Options::add_rename`] adds one; the IR builder checks
    /// each against the element it names.
    pub rename: BTreeMap<String, String>,
    /// The module every generated module goes inside (`module_prefix=`,
    /// design §3.1): with `Api`, `notes.v1` becomes `Api.Notes.V1`. The
    /// runtime's modules are not generated, so never prefixed.
    pub module_prefix: Option<ModuleName>,
    /// How the options are written where they were given, so that a
    /// diagnostic's help names an option the way its reader writes it.
    /// Not an option itself: each binary sets its own.
    pub spelling: Spelling,
}

/// How a front end's options are written.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Spelling {
    /// The protoc plugin's parameter: `rename=notes.v1.Note:Memo`.
    #[default]
    Parameter,
    /// The CLI's flags: `--rename notes.v1.Note:Memo`.
    Flags,
}

impl Spelling {
    /// The `rename` option for the proto element `proto`, with a
    /// placeholder for the Elm name, quoted: `` `rename=notes.v1.Note:<Elm
    /// name>` ``.
    pub fn rename(self, proto: &str) -> String {
        match self {
            Spelling::Parameter => format!("`rename={proto}:<Elm name>`"),
            Spelling::Flags => format!("`--rename {proto}:<Elm name>`"),
        }
    }

    /// The `rename` option giving `proto` the Elm name `elm`, quoted:
    /// `` `rename=notes.v1.Note.title:heading` ``.
    pub fn rename_to(self, proto: &str, elm: &str) -> String {
        match self {
            Spelling::Parameter => format!("`rename={proto}:{elm}`"),
            Spelling::Flags => format!("`--rename {proto}:{elm}`"),
        }
    }

    /// The `rename` option's name, quoted: `` `rename` `` or `` `--rename` ``.
    pub fn rename_key(self) -> &'static str {
        match self {
            Spelling::Parameter => "`rename`",
            Spelling::Flags => "`--rename`",
        }
    }

    /// The option `key` set to `value`, quoted: `` `streaming=skip` `` or
    /// `` `--streaming skip` ``.
    pub fn option(self, key: &str, value: &str) -> String {
        match self {
            Spelling::Parameter => format!("`{key}={value}`"),
            Spelling::Flags => format!("`--{} {value}`", key.replace('_', "-")),
        }
    }

    /// The `module_prefix` option with a placeholder, quoted.
    pub fn module_prefix(self) -> &'static str {
        match self {
            Spelling::Parameter => "`module_prefix=<Elm module>`",
            Spelling::Flags => "`--module-prefix <Elm module>`",
        }
    }
}

impl Options {
    /// The options a protoc plugin parameter sets: comma-separated
    /// `key=value` pairs, such as `int64=int`, each option at most once
    /// but `rename`, which repeats. The empty parameter is the defaults.
    /// Every unknown key or value, repeated option and malformed `rename`
    /// or `module_prefix` is a problem (`options::*`), all of them
    /// reported together.
    pub fn from_parameter(parameter: &str) -> Result<Self, Diagnostics> {
        let mut options = Options::default();
        let mut problems = Diagnostics::new();
        let mut seen = BTreeSet::new();
        for pair in parameter
            .split(',')
            .map(str::trim)
            .filter(|p| !p.is_empty())
        {
            let Some((key, value)) = pair.split_once('=') else {
                problems.push(Problem::option_without_value(pair));
                continue;
            };
            let (key, value) = (key.trim(), value.trim());
            if !KEYS.contains(&key) {
                problems.push(Problem::unknown_option(key, &KEYS));
                continue;
            }
            if key != "rename" && !seen.insert(key.to_owned()) {
                problems.push(Problem::duplicate_option(key));
                continue;
            }
            let set = match key {
                "int64" => value_of(key, value, Int64::VALUES).map(|v| options.int64 = v),
                "bytes" => value_of(key, value, Bytes::VALUES).map(|v| options.bytes = v),
                "unbound_methods" => value_of(key, value, UnboundMethods::VALUES)
                    .map(|v| options.unbound_methods = v),
                "streaming" => {
                    value_of(key, value, Streaming::VALUES).map(|v| options.streaming = v)
                }
                "codec" => value_of(key, value, Codec::VALUES).map(|v| options.codec = v),
                "unknown_fields" => {
                    value_of(key, value, UnknownFields::VALUES).map(|v| options.unknown_fields = v)
                }
                "json_unknown" => {
                    value_of(key, value, JsonUnknown::VALUES).map(|v| options.json_unknown = v)
                }
                "enum_unknown" => {
                    value_of(key, value, EnumUnknown::VALUES).map(|v| options.enum_unknown = v)
                }
                "rename" => options.add_rename(value),
                _ => parse_module_prefix(value).map(|v| options.module_prefix = Some(v)),
            };
            if let Err(problem) = set {
                problems.push(problem);
            }
        }
        if problems.is_empty() {
            Ok(options)
        } else {
            Err(problems)
        }
    }

    /// Adds one entry of the rename map, written `<proto full name>:<Elm
    /// name>` (`notes.v1.Note:Memo`). Neither side may be empty, and a
    /// proto name may be renamed once. Whether the Elm name suits what the
    /// proto name denotes is the IR builder's to check, since that needs
    /// the descriptors.
    pub fn add_rename(&mut self, entry: &str) -> Result<(), Problem> {
        let (proto, elm) = parse_rename(entry)?;
        if self.rename.contains_key(&proto) {
            return Err(Problem::duplicate_rename(&proto));
        }
        self.rename.insert(proto, elm);
        Ok(())
    }
}

impl Options {
    /// The options as a generated module's header records them, in the
    /// plugin parameter's form: each option not at its default as
    /// `key=value`, in the order of [`KEYS`], a `rename` once per entry
    /// in proto-name order. Empty for the defaults. An option given its
    /// default is left out, so a header written before an option existed
    /// still reads as that option's default.
    pub fn recorded(&self) -> Vec<String> {
        let mut pairs = Vec::new();
        let mut set = |key: &str, value: &str, default: &[&str]| {
            if default.first() != Some(&value) {
                pairs.push(format!("{key}={value}"));
            }
        };
        set("int64", self.int64.as_str(), Int64::VALUES);
        set("bytes", self.bytes.as_str(), Bytes::VALUES);
        set(
            "unbound_methods",
            self.unbound_methods.as_str(),
            UnboundMethods::VALUES,
        );
        set("streaming", self.streaming.as_str(), Streaming::VALUES);
        set("codec", self.codec.as_str(), Codec::VALUES);
        set(
            "unknown_fields",
            self.unknown_fields.as_str(),
            UnknownFields::VALUES,
        );
        set(
            "json_unknown",
            self.json_unknown.as_str(),
            JsonUnknown::VALUES,
        );
        set(
            "enum_unknown",
            self.enum_unknown.as_str(),
            EnumUnknown::VALUES,
        );
        for (proto, elm) in &self.rename {
            pairs.push(format!("rename={proto}:{elm}"));
        }
        if let Some(prefix) = &self.module_prefix {
            pairs.push(format!("module_prefix={prefix}"));
        }
        pairs
    }
}

/// The value an option takes when it is not given, as written: `string`
/// for `int64`; `None` for `rename` and `module_prefix`, which are absent
/// unless given, and for a key that is no option.
pub fn default_value(key: &str) -> Option<&'static str> {
    let values = match key {
        "int64" => Int64::VALUES,
        "bytes" => Bytes::VALUES,
        "unbound_methods" => UnboundMethods::VALUES,
        "streaming" => Streaming::VALUES,
        "codec" => Codec::VALUES,
        "unknown_fields" => UnknownFields::VALUES,
        "json_unknown" => JsonUnknown::VALUES,
        "enum_unknown" => EnumUnknown::VALUES,
        _ => return None,
    };
    values.first().copied()
}

/// The plugin parameter's keys.
pub const KEYS: [&str; 10] = [
    "int64",
    "bytes",
    "unbound_methods",
    "streaming",
    "codec",
    "unknown_fields",
    "json_unknown",
    "enum_unknown",
    "rename",
    "module_prefix",
];

/// The value of the option `key`, which takes `values`, parsed from
/// `value`.
fn value_of<T: std::str::FromStr>(key: &str, value: &str, values: &[&str]) -> Result<T, Problem> {
    value
        .parse()
        .map_err(|_| Problem::unknown_option_value(key, value, values))
}

/// One entry of the rename map, `<proto full name>:<Elm name>`, as its two
/// sides, trimmed: what [`Options::add_rename`] accepts.
pub fn parse_rename(entry: &str) -> Result<(String, String), Problem> {
    match entry.split_once(':') {
        Some((proto, elm)) if !proto.trim().is_empty() && !elm.trim().is_empty() => {
            Ok((proto.trim().to_owned(), elm.trim().to_owned()))
        }
        _ => Err(Problem::rename_form(entry)),
    }
}

/// A `module_prefix` value: dot-separated Elm module segments, each an
/// ASCII uppercase letter followed by ASCII letters, digits or
/// underscores, such as `Api.Notes`.
pub fn parse_module_prefix(value: &str) -> Result<ModuleName, Problem> {
    ModuleName::parse(value).ok_or_else(|| Problem::invalid_module_prefix(value))
}

/// How 64-bit integers (`int64`, `uint64`, `sint64`, `fixed64`,
/// `sfixed64`) are held in Elm (design §3.4).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Int64 {
    /// `String`, the decimal integer as proto3 JSON writes it: exact for
    /// every value.
    #[default]
    String,
    /// `Int`, exact within ±(2^53 − 1); a value outside that range fails
    /// to decode.
    Int,
}

impl Int64 {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["string", "int"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            Int64::String => "string",
            Int64::Int => "int",
        }
    }
}

impl std::str::FromStr for Int64 {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "string" => Ok(Int64::String),
            "int" => Ok(Int64::Int),
            _ => Err(format!("`int64` is `string` or `int`, not `{value}`")),
        }
    }
}

/// How `bytes` fields are held in Elm (design §3.4).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Bytes {
    /// `String`, the base64 text as proto3 JSON carries it, validated
    /// when decoded and kept as received.
    #[default]
    String,
    /// elm/bytes' `Bytes`, decoded from base64 and encoded as standard
    /// base64 with padding. Elm's `==` finds any two `Bytes` equal.
    Bytes,
}

impl Bytes {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["string", "bytes"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            Bytes::String => "string",
            Bytes::Bytes => "bytes",
        }
    }
}

impl std::str::FromStr for Bytes {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "string" => Ok(Bytes::String),
            "bytes" => Ok(Bytes::Bytes),
            _ => Err(format!("`bytes` is `string` or `bytes`, not `{value}`")),
        }
    }
}

/// What a method without a `google.api.http` rule gets (design §4).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum UnboundMethods {
    /// Generated like any other, with no bindings: the runtime calls it
    /// over the implicit route `POST /<package>.<Service>/<Method>`, which
    /// grpc-gateway (`generate_unbound_methods`), Envoy's transcoder
    /// (`auto_mapping`) and a Connect handler serve.
    #[default]
    Implicit,
    /// A diagnostic, `services::unbound_method`, for a server that serves
    /// rules alone.
    Error,
}

impl UnboundMethods {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["implicit", "error"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            UnboundMethods::Implicit => "implicit",
            UnboundMethods::Error => "error",
        }
    }
}

impl std::str::FromStr for UnboundMethods {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "implicit" => Ok(UnboundMethods::Implicit),
            "error" => Ok(UnboundMethods::Error),
            _ => Err(format!(
                "`unbound_methods` is `implicit` or `error`, not `{value}`"
            )),
        }
    }
}

/// What a streaming method gets (design §3.8). elm-connect generates unary
/// calls only.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Streaming {
    /// A diagnostic, `services::streaming`, failing the run.
    #[default]
    Error,
    /// Left out of its service's module, with a `services::streaming`
    /// warning; the rest is generated.
    Skip,
}

impl Streaming {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["error", "skip"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            Streaming::Error => "error",
            Streaming::Skip => "skip",
        }
    }
}

impl std::str::FromStr for Streaming {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "error" => Ok(Streaming::Error),
            "skip" => Ok(Streaming::Skip),
            _ => Err(format!("`streaming` is `error` or `skip`, not `{value}`")),
        }
    }
}

/// The codec a method's generated `Call` values are typed at, which
/// decides the clients that send them. It sets the `codec` type parameter
/// of `Rpc.Call codec req res`, so the option takes that word. It says
/// nothing of which codecs exist: messages get both, their typed values
/// and the package's `registry` whatever the option says.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Codec {
    /// Both, so a method's calls go over any protocol: each is free in its
    /// codec, `Rpc.Call codec`.
    #[default]
    Both,
    /// proto3 JSON alone, which Connect's JSON codec and transcoding
    /// speak: `Rpc.Call Rpc.Json`.
    Json,
    /// Protobuf binary alone (`encodeNoteBinary`, `decodeNoteBinary`),
    /// which Connect's binary codec and gRPC-Web speak:
    /// `Rpc.Call Rpc.Binary`.
    Binary,
}

impl Codec {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["both", "json", "binary"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            Codec::Both => "both",
            Codec::Json => "json",
            Codec::Binary => "binary",
        }
    }

    /// Whether methods carry their proto3 JSON codecs.
    pub fn json(self) -> bool {
        matches!(self, Codec::Json | Codec::Both)
    }

    /// Whether methods carry their protobuf binary codecs.
    pub fn binary(self) -> bool {
        matches!(self, Codec::Binary | Codec::Both)
    }
}

impl std::str::FromStr for Codec {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "both" => Ok(Codec::Both),
            "json" => Ok(Codec::Json),
            "binary" => Ok(Codec::Binary),
            _ => Err(format!(
                "`codec` is `both`, `json` or `binary`, not `{value}`"
            )),
        }
    }
}

/// What a message read from protobuf binary does with a field its schema
/// does not know.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum UnknownFields {
    /// Skipped, so a message read and written back loses it.
    #[default]
    Drop,
    /// Kept in the record field `unknownFields_ : Proto.Unknown.Fields`,
    /// written back after the known fields, and seen by `==`.
    Keep,
}

impl UnknownFields {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["drop", "keep"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            UnknownFields::Drop => "drop",
            UnknownFields::Keep => "keep",
        }
    }
}

impl std::str::FromStr for UnknownFields {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "drop" => Ok(UnknownFields::Drop),
            "keep" => Ok(UnknownFields::Keep),
            _ => Err(format!(
                "`unknown_fields` is `drop` or `keep`, not `{value}`"
            )),
        }
    }
}

/// What a generated proto3 JSON decoder does with a name its schema does
/// not have (design §3.3): an object key that is neither the JSON name nor
/// the proto name of a field of its message, or an enum value name the
/// enum does not declare. An unknown enum number is dropped under either:
/// read as if the field, list element, map entry or oneof member holding it
/// had not been sent.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum JsonUnknown {
    /// The key is skipped, and the enum name dropped as a number is
    /// (`Proto.Json.Decode.enumOrZero`, `enumOrNothing`), as proto3 JSON
    /// readers do under RPC, so that a client reads what a newer server
    /// writes.
    #[default]
    Ignore,
    /// The decode fails at that key or name, as protobuf's own parsers do
    /// by default (`Proto.Json.Decode.messageRejecting`, `enum`,
    /// `enumMaybe`).
    Reject,
}

impl JsonUnknown {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["ignore", "reject"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            JsonUnknown::Ignore => "ignore",
            JsonUnknown::Reject => "reject",
        }
    }
}

impl std::str::FromStr for JsonUnknown {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "ignore" => Ok(JsonUnknown::Ignore),
            "reject" => Ok(JsonUnknown::Reject),
            _ => Err(format!(
                "`json_unknown` is `ignore` or `reject`, not `{value}`"
            )),
        }
    }
}

/// What an enum does with the number of a value its proto does not declare,
/// read from protobuf binary or as a proto3 JSON integer (design §3.3). An
/// unknown name, which carries no number, is `json_unknown`'s to decide.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum EnumUnknown {
    /// Dropped: read as if the field, list element, map entry or oneof
    /// member holding it had not been sent; a field without presence reads
    /// it as the zero value.
    #[default]
    Drop,
    /// Held: every enum gains a last constructor, `<Enum>Unrecognized`,
    /// holding the number in a `Proto.Enum.Unrecognized`, which every
    /// placement keeps and every codec writes back as the number.
    Keep,
}

impl EnumUnknown {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["drop", "keep"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            EnumUnknown::Drop => "drop",
            EnumUnknown::Keep => "keep",
        }
    }
}

impl std::str::FromStr for EnumUnknown {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "drop" => Ok(EnumUnknown::Drop),
            "keep" => Ok(EnumUnknown::Keep),
            _ => Err(format!("`enum_unknown` is `drop` or `keep`, not `{value}`")),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::diagnostics::Code;

    /// The message and help of every problem `parameter` gives, one line
    /// each.
    fn error(parameter: &str) -> String {
        Options::from_parameter(parameter)
            .unwrap_err()
            .iter()
            .map(|problem| format!("{} {}", problem.message(), problem.help_text()))
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// The codes of the problems `parameter` gives.
    fn codes(parameter: &str) -> Vec<Code> {
        Options::from_parameter(parameter)
            .unwrap_err()
            .iter()
            .map(Problem::code)
            .collect()
    }

    /// The options `parameter` sets, or the message and help of its
    /// problems.
    fn parse(parameter: &str) -> Result<Options, String> {
        Options::from_parameter(parameter).map_err(|_| error(parameter))
    }

    #[test]
    fn options_come_from_a_plugin_parameter() {
        assert_eq!(parse(""), Ok(Options::default()));
        assert_eq!(parse("int64=int").map(|o| o.int64), Ok(Int64::Int));
        assert_eq!(
            parse(" int64 = string ,").map(|o| o.int64),
            Ok(Int64::String)
        );
        assert!(error("int64=long").contains("`string` or `int`"));
        assert!(error("int64").contains("`key=value`"));
        assert!(error("colour=red").contains("There is no option `colour`."));
        assert!(error("int64=int,int64=string").contains("more than once"));
        let bytes = |parameter| parse(parameter).map(|o| o.bytes);
        assert_eq!(bytes(""), Ok(Bytes::String));
        assert_eq!(bytes("bytes=bytes"), Ok(Bytes::Bytes));
        assert_eq!(bytes("bytes=string,int64=int"), Ok(Bytes::String));
        assert_eq!(parse("bytes=bytes").map(|o| o.int64), Ok(Int64::String));
        assert!(error("bytes=base64").contains("`string` or `bytes`"));
        assert!(error("bytes=bytes,bytes=string").contains("more than once"));
        let unbound = |parameter| parse(parameter).map(|o| o.unbound_methods);
        assert_eq!(unbound(""), Ok(UnboundMethods::Implicit));
        assert_eq!(unbound("unbound_methods=error"), Ok(UnboundMethods::Error));
        assert_eq!(
            unbound("int64=int,unbound_methods=implicit"),
            Ok(UnboundMethods::Implicit)
        );
        assert!(error("unbound_methods=drop").contains("`implicit` or `error`"));
        let streaming = |parameter| parse(parameter).map(|o| o.streaming);
        assert_eq!(streaming(""), Ok(Streaming::Error));
        assert_eq!(streaming("streaming=skip"), Ok(Streaming::Skip));
        assert_eq!(streaming("streaming=error,int64=int"), Ok(Streaming::Error));
        assert!(error("streaming=drop").contains("`error` or `skip`"));
        assert!(error("streaming=skip,streaming=skip").contains("more than once"));
        let enum_unknown = |parameter| parse(parameter).map(|o| o.enum_unknown);
        assert_eq!(enum_unknown(""), Ok(EnumUnknown::Drop));
        assert_eq!(enum_unknown("enum_unknown=keep"), Ok(EnumUnknown::Keep));
        assert_eq!(
            enum_unknown("enum_unknown=drop,json_unknown=reject"),
            Ok(EnumUnknown::Drop)
        );
        // An earlier release's values are not this option's.
        assert!(error("enum_unknown=fail").contains("`drop` or `keep`"));
        assert!(error("enum_unknown=zero").contains("`drop` or `keep`"));
        assert_eq!(codes("enum_unknown=fail"), vec![Code::UnknownOption]);
        assert!(error("enum_unknown=keep,enum_unknown=keep").contains("more than once"));
        let json_unknown = |parameter| parse(parameter).map(|o| o.json_unknown);
        assert_eq!(json_unknown(""), Ok(JsonUnknown::Ignore));
        assert_eq!(json_unknown("json_unknown=reject"), Ok(JsonUnknown::Reject));
        assert_eq!(
            json_unknown("json_unknown=ignore,int64=int"),
            Ok(JsonUnknown::Ignore)
        );
        assert!(error("json_unknown=fail").contains("`ignore` or `reject`"));
        assert!(error("json_unknown=reject,json_unknown=reject").contains("more than once"));
        let codec = |parameter| parse(parameter).map(|o| o.codec);
        assert_eq!(codec(""), Ok(Codec::Both));
        assert_eq!(codec("codec=json"), Ok(Codec::Json));
        assert_eq!(codec("codec=binary,int64=int"), Ok(Codec::Binary));
        assert!(error("codec=bytes").contains("`both`, `json` or `binary`"));
        assert!(error("codec=json,codec=both").contains("more than once"));
        // No release took `wire=` or `codec=proto`: neither is an alias.
        assert!(error("wire=json").contains("There is no option `wire`."));
        assert_eq!(codes("wire=json"), vec![Code::UnknownOption]);
        assert!(error("codec=proto").contains("`both`, `json` or `binary`"));
        assert_eq!(codes("codec=proto"), vec![Code::UnknownOption]);
    }

    #[test]
    fn the_header_records_options_off_their_defaults_in_a_fixed_order() {
        let recorded = |parameter| parse(parameter).map(|o| o.recorded());
        assert_eq!(recorded(""), Ok(Vec::new()));
        assert_eq!(
            recorded(
                "int64=string,bytes=string,streaming=error,json_unknown=ignore,codec=both,\
                 enum_unknown=drop"
            ),
            Ok(Vec::new())
        );
        assert_eq!(
            recorded(
                "module_prefix=Api,rename=b.C:D,enum_unknown=keep,json_unknown=reject,codec=json,\
                 rename=a.B:C,unbound_methods=error,streaming=skip,bytes=bytes,int64=int"
            ),
            Ok([
                "int64=int",
                "bytes=bytes",
                "unbound_methods=error",
                "streaming=skip",
                "codec=json",
                "json_unknown=reject",
                "enum_unknown=keep",
                "rename=a.B:C",
                "rename=b.C:D",
                "module_prefix=Api",
            ]
            .map(str::to_owned)
            .to_vec())
        );
        for key in [
            "int64",
            "bytes",
            "unbound_methods",
            "streaming",
            "codec",
            "unknown_fields",
            "json_unknown",
            "enum_unknown",
        ] {
            assert!(default_value(key).is_some(), "{key}");
        }
        assert_eq!(default_value("rename"), None);
        assert_eq!(default_value("module_prefix"), None);
    }

    #[test]
    fn option_problems_have_codes_and_are_reported_together() {
        assert_eq!(codes("colour=red"), [Code::UnknownOption]);
        assert_eq!(codes("int64"), [Code::UnknownOption]);
        assert_eq!(codes("int64=long"), [Code::UnknownOption]);
        assert_eq!(codes("int64=int,int64=int"), [Code::DuplicateOption]);
        assert_eq!(codes("rename=a.B:C,rename=a.B:D"), [Code::DuplicateOption]);
        assert_eq!(codes("rename=a.B"), [Code::InvalidRename]);
        assert_eq!(codes("module_prefix=api"), [Code::InvalidModulePrefix]);
        assert_eq!(
            codes("colour=red,int64=long,bytes=bytes,bytes=string,module_prefix=api"),
            [
                Code::UnknownOption,
                Code::UnknownOption,
                Code::DuplicateOption,
                Code::InvalidModulePrefix
            ]
        );
        assert_eq!(
            error("int64=long"),
            "The option `int64` is `long`, which is not one of its values. `int64` is \
             `string` or `int`; left out, it is `string`."
        );
        // An unknown key repeated is unknown each time, not a duplicate.
        assert_eq!(
            codes("colour=red,colour=blue"),
            [Code::UnknownOption, Code::UnknownOption]
        );
    }

    #[test]
    fn rename_repeats_and_takes_proto_and_elm_names() {
        let rename = |parameter| parse(parameter).map(|o| o.rename);
        assert_eq!(rename(""), Ok(BTreeMap::new()));
        assert_eq!(
            rename("rename=notes.v1.Note:Memo, rename = notes.v1.Note.title : heading"),
            Ok(BTreeMap::from([
                ("notes.v1.Note".to_owned(), "Memo".to_owned()),
                ("notes.v1.Note.title".to_owned(), "heading".to_owned()),
            ]))
        );
        assert!(error("rename=notes.v1.Note").contains("`<proto full name>:<Elm name>`"));
        assert!(error("rename=notes.v1.Note:").contains("`<proto full name>:<Elm name>`"));
        assert!(error("rename=:Memo").contains("`<proto full name>:<Elm name>`"));
        assert!(
            error("rename=notes.v1.Note:Memo,rename=notes.v1.Note:Note")
                .contains("rename `notes.v1.Note` more than once")
        );
        assert!(
            error("rename=a.B:C,int64=int,int64=int").contains("`int64` is given more than once")
        );
    }

    #[test]
    fn module_prefix_takes_elm_module_segments_once() {
        let prefix =
            |parameter| parse(parameter).map(|o| o.module_prefix.map(|module| module.to_string()));
        assert_eq!(prefix(""), Ok(None));
        assert_eq!(prefix("module_prefix=Api"), Ok(Some("Api".to_owned())));
        assert_eq!(
            prefix("module_prefix = Api.Notes_2 ,int64=int"),
            Ok(Some("Api.Notes_2".to_owned()))
        );
        for invalid in [
            "",
            "api",
            "Api.",
            ".Api",
            "Api..Notes",
            "Api.1V",
            "Api-Notes",
        ] {
            let parameter = format!("module_prefix={invalid}");
            assert_eq!(codes(&parameter), [Code::InvalidModulePrefix]);
            assert!(
                error(&parameter).starts_with(&format!(
                    "The module prefix `{invalid}` is not an Elm module name. A module \
                     prefix is dot-separated Elm module segments"
                )),
                "{invalid}"
            );
        }
        assert!(error("module_prefix=Api,module_prefix=Api").contains("more than once"));
    }
}
