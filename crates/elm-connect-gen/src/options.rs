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
    /// How 64-bit integer fields are held (`int64=`): for everything, and
    /// for the fields, messages and packages its targets name. A field's
    /// `jstype` beats every value but a target naming that field (design
    /// §3.4, §6).
    pub int64: Targeted<Int64>,
    /// How `bytes` fields are held (`bytes=`): for everything, and for
    /// the fields, messages and packages its targets name (design §3.4,
    /// §6).
    pub bytes: Targeted<Bytes>,
    /// What a method without a `google.api.http` rule gets
    /// (`unbound_methods=`, design §4): for everything, and for the
    /// methods, services and packages its targets name.
    pub unbound_methods: Targeted<UnboundMethods>,
    /// What a client, server or bidirectional streaming method gets
    /// (`streaming_methods=`, design §3.8): for everything, and for the
    /// methods, services and packages its targets name.
    pub streaming_methods: Targeted<StreamingMethods>,
    /// The codec a method's generated `Call` values are typed at
    /// (`codec=`), the `codec` parameter of `Rpc.Call codec req res`, and
    /// so which clients send them: free in it under the default, `both`,
    /// so that any client does, or proto3 JSON or protobuf binary alone;
    /// for everything, and for the services and packages its targets
    /// name. It does not decide which codecs exist: every message gets
    /// both whatever it says.
    pub codec: Targeted<Codec>,
    /// Whether a message read from protobuf binary keeps the fields its
    /// schema does not know, in a record field `unknownFields_`
    /// (`unknown_fields=`): for everything, and for the messages and
    /// packages its targets name.
    pub unknown_fields: Targeted<UnknownFields>,
    /// Whether a generated proto3 JSON decoder fails on a name its schema
    /// does not have, an object key naming no field or an enum value name
    /// the enum does not declare (`unknown_json_fields=`, design §3.3).
    pub unknown_json_fields: UnknownJsonFields,
    /// Whether an enum holds the number of a value its proto does not
    /// declare, in a last constructor (`unknown_enums=`, design §3.3): for
    /// everything, and for the enums and packages its targets name.
    pub unknown_enums: Targeted<UnknownEnums>,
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

    /// The option `key` set to `value`, quoted: `` `streaming_methods=skip` `` or
    /// `` `--streaming-methods skip` ``. A target's `value` is
    /// `<proto full name>:<value>`; on the command line one holding a
    /// wildcard is quoted for the shell, which would expand it:
    /// `` `--int64 'notes.*:int'` ``.
    pub fn option(self, key: &str, value: &str) -> String {
        match self {
            Spelling::Parameter => format!("`{key}={value}`"),
            Spelling::Flags if value.contains('*') => {
                format!("`--{} '{value}'`", key.replace('_', "-"))
            }
            Spelling::Flags => format!("`--{} {value}`", key.replace('_', "-")),
        }
    }

    /// The option `key`'s name, quoted: `` `int64` `` or `` `--int64` ``.
    pub fn key(self, key: &str) -> String {
        match self {
            Spelling::Parameter => format!("`{key}`"),
            Spelling::Flags => format!("`--{}`", key.replace('_', "-")),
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
    /// but `rename`, which repeats, and an option that takes targets,
    /// whose `key=<proto full name>:<value>` repeats once per element
    /// beside its one `key=value`. The empty parameter is the defaults.
    /// Every unknown key or value, repeated option or target and
    /// malformed `rename`, target or `module_prefix` is a problem
    /// (`options::*`), all of them reported together.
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
            if key != "rename" && !takes_targets(key) && !seen.insert(key.to_owned()) {
                problems.push(Problem::duplicate_option(key));
                continue;
            }
            let set = match key {
                "int64" => options.int64.add_written(value, Spelling::Parameter),
                "bytes" => options.bytes.add_written(value, Spelling::Parameter),
                "unbound_methods" => options
                    .unbound_methods
                    .add_written(value, Spelling::Parameter),
                "streaming_methods" => options
                    .streaming_methods
                    .add_written(value, Spelling::Parameter),
                "codec" => options.codec.add_written(value, Spelling::Parameter),
                "unknown_fields" => options
                    .unknown_fields
                    .add_written(value, Spelling::Parameter),
                "unknown_json_fields" => value_of(key, value, UnknownJsonFields::VALUES)
                    .map(|v| options.unknown_json_fields = v),
                "unknown_enums" => options
                    .unknown_enums
                    .add_written(value, Spelling::Parameter),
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
    /// `key=value`, in the order of [`KEYS`], followed by its targets as
    /// `key=<proto full name>:<value>` in proto-name order, and a `rename`
    /// once per entry in proto-name order. Empty for the defaults. An
    /// option given its default is left out, so a header written before
    /// an option existed still reads as that option's default.
    pub fn recorded(&self) -> Vec<String> {
        let mut pairs = [
            self.int64.recorded(),
            self.bytes.recorded(),
            self.unbound_methods.recorded(),
            self.streaming_methods.recorded(),
            self.codec.recorded(),
            self.unknown_fields.recorded(),
            recorded(
                "unknown_json_fields",
                self.unknown_json_fields.as_str(),
                UnknownJsonFields::VALUES,
            ),
            self.unknown_enums.recorded(),
        ]
        .concat();
        for (proto, elm) in &self.rename {
            pairs.push(format!("rename={proto}:{elm}"));
        }
        if let Some(prefix) = &self.module_prefix {
            pairs.push(format!("module_prefix={prefix}"));
        }
        pairs
    }
}

/// The option `key`, which takes one value and `values`, the default
/// first, as the header records it at `value`: `key=value`, or nothing at
/// the default.
fn recorded(key: &str, value: &str, values: &[&str]) -> Vec<String> {
    if values.first() == Some(&value) {
        Vec::new()
    } else {
        vec![format!("{key}={value}")]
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
        "streaming_methods" => StreamingMethods::VALUES,
        "codec" => Codec::VALUES,
        "unknown_fields" => UnknownFields::VALUES,
        "unknown_json_fields" => UnknownJsonFields::VALUES,
        "unknown_enums" => UnknownEnums::VALUES,
        _ => return None,
    };
    values.first().copied()
}

/// The plugin parameter's keys.
pub const KEYS: [&str; 10] = [
    "int64",
    "bytes",
    "unbound_methods",
    "streaming_methods",
    "codec",
    "unknown_fields",
    "unknown_json_fields",
    "unknown_enums",
    "rename",
    "module_prefix",
];

/// The keys of the options that take targets, `key=<proto full
/// name>:<value>` beside their `key=value`.
pub const TAKE_TARGETS: [&str; 7] = [
    Int64::KEY,
    Bytes::KEY,
    UnboundMethods::KEY,
    StreamingMethods::KEY,
    Codec::KEY,
    UnknownFields::KEY,
    UnknownEnums::KEY,
];

/// Whether the option `key` takes targets.
fn takes_targets(key: &str) -> bool {
    TAKE_TARGETS.contains(&key)
}

/// The value of the option `key`, which takes `values` and no targets,
/// parsed from `value`.
fn value_of<T: std::str::FromStr>(key: &str, value: &str, values: &[&str]) -> Result<T, Problem> {
    value.parse().map_err(|_| {
        if value.contains(':') {
            Problem::untargeted_option(key, value, values)
        } else {
            Problem::unknown_option_value(key, value, values)
        }
    })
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

/// A kind of proto element an option's target can name.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TargetKind {
    /// A package, exactly as a file declares it, which covers the
    /// messages declared in it and nothing of another package, one whose
    /// name extends it included. An option that takes packages also takes
    /// a wildcard, `notes.*`, which covers every package below `notes`
    /// ([`wildcard`]).
    Package,
    /// A service, which covers its methods.
    Service,
    /// A method.
    Method,
    /// A message, which covers its fields and the messages nested in it.
    Message,
    /// An enum.
    Enum,
    /// A field, inside a oneof or not.
    Field,
}

impl TargetKind {
    /// The kind as a bare noun: "message".
    pub fn noun(self) -> &'static str {
        match self {
            TargetKind::Package => "package",
            TargetKind::Service => "service",
            TargetKind::Method => "method",
            TargetKind::Message => "message",
            TargetKind::Enum => "enum",
            TargetKind::Field => "field",
        }
    }
}

/// The value of an option that takes targets: what the option is called,
/// the values it takes, the kind of element it is a property of, and the
/// kinds of element its targets name.
pub trait Targetable: Copy + Default + std::str::FromStr + 'static {
    /// The option's key, as the plugin parameter writes it.
    const KEY: &'static str;
    /// The values the option takes, as written, the default first.
    const VALUES: &'static [&'static str];
    /// The kind of element the option is a property of: the IR resolves
    /// the option once for each element of this kind, and a target naming
    /// something inside one (a field of a message, say, for an option of
    /// messages) points at the element that holds it.
    const ELEMENT: TargetKind;
    /// The kinds of element a target of the option can name: its
    /// [`Self::ELEMENT`] and the kinds that hold one.
    const KINDS: &'static [TargetKind];

    /// The value as written.
    fn written(self) -> &'static str;
}

/// An option that takes targets (design §6): a value for everything, and
/// a value for each proto element a target names, which covers what is
/// inside that element. The most specific setting wins ([`Self::resolve`]).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Targeted<T> {
    global: Option<T>,
    targets: BTreeMap<String, T>,
}

/// One setting of an option that takes targets, as given: `int` or
/// `notes.v1.Note.revision:int`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Setting<T> {
    /// The value for everything: `key=value`.
    Global(T),
    /// The value for the element of this proto full name:
    /// `key=<proto full name>:<value>`.
    Target(String, T),
}

impl<T: Targetable> Targeted<T> {
    /// The option with `global` for everything and no targets.
    pub fn new(global: T) -> Self {
        Targeted {
            global: Some(global),
            targets: BTreeMap::new(),
        }
    }

    /// The value for everything no target covers: as given, or the
    /// option's default.
    pub fn global(&self) -> T {
        self.global.unwrap_or_default()
    }

    /// The targets, by proto full name, in proto-name order.
    pub fn targets(&self) -> &BTreeMap<String, T> {
        &self.targets
    }

    /// The option as a generated module's header records it, in the
    /// plugin parameter's form: its value for everything as `key=value`
    /// when that is not the default, then each target as
    /// `key=<proto full name>:<value>` in proto-name order.
    pub fn recorded(&self) -> Vec<String> {
        recorded(T::KEY, self.global().written(), T::VALUES)
            .into_iter()
            .chain(
                self.targets
                    .iter()
                    .map(|(name, value)| format!("{}={name}:{}", T::KEY, value.written())),
            )
            .collect()
    }

    /// Adds one setting. The value for everything is given at most once,
    /// and each element takes one target.
    pub fn add(&mut self, setting: Setting<T>, spelling: Spelling) -> Result<(), Problem> {
        match setting {
            Setting::Global(_) if self.global.is_some() => Err(Problem::duplicate_option(T::KEY)),
            Setting::Global(value) => {
                self.global = Some(value);
                Ok(())
            }
            Setting::Target(name, _) if self.targets.contains_key(&name) => {
                Err(Problem::duplicate_target(T::KEY, &name, spelling))
            }
            Setting::Target(name, value) => {
                self.targets.insert(name, value);
                Ok(())
            }
        }
    }

    /// Adds one setting as written where it was given ([`parse_setting`],
    /// [`Self::add`]).
    pub fn add_written(&mut self, text: &str, spelling: Spelling) -> Result<(), Problem> {
        self.add(parse_setting(text, spelling)?, spelling)
    }

    /// The value for the element named `name`, declared in the package
    /// `package`, whose proto annotation for the option, if it has one,
    /// is `annotation`: the target naming the element itself, then the
    /// annotation, then the target of each message or service enclosing
    /// it from the inside out, then the package's target, then the value for
    /// everything. A package is not inside the packages its name extends:
    /// they are separate `package` statements that share a prefix. A
    /// wildcard covering the package (`notes.*` for `notes.v1`) sits
    /// between the package's target and the value for everything, the
    /// longest prefix first.
    pub fn resolve(&self, name: &str, package: &str, annotation: Option<T>) -> T {
        let mut chain = enclosing(name).take_while(|scope| scope.len() > package.len());
        let own = chain.next().and_then(|name| self.targets.get(name));
        own.copied()
            .or(annotation)
            .or_else(|| chain.find_map(|name| self.targets.get(name).copied()))
            .or_else(|| self.targets.get(package).copied())
            .or_else(|| {
                enclosing(package)
                    .skip(1)
                    .find_map(|prefix| self.targets.get(&format!("{prefix}.*")).copied())
            })
            .unwrap_or_else(|| self.global())
    }
}

/// The package prefix of a wildcard target: `notes` of `notes.*`, which
/// covers every package whose name is `notes.` and one or more further
/// parts (`notes.v1`, `notes.admin.v1`), not `notes` itself. As in
/// `google.api`'s selectors, the wildcard is only ever a whole last part.
pub fn wildcard(name: &str) -> Option<&str> {
    name.strip_suffix(".*")
        .filter(|prefix| !prefix.is_empty() && !prefix.contains('*'))
}

/// `name` and each of its dot-separated prefixes, longest first:
/// `notes.v1.Note.Body.id`, `notes.v1.Note.Body`, `notes.v1.Note`,
/// `notes.v1`, `notes`.
pub fn enclosing(name: &str) -> impl Iterator<Item = &str> {
    std::iter::successors(Some(name), |name| {
        name.rsplit_once('.').map(|(outer, _)| outer)
    })
}

/// One setting of the option `T` as written where it was given: a value,
/// or `<proto full name>:<value>`. The CLI's flag and the plugin parameter
/// both read their settings with it.
pub fn parse_setting<T: Targetable>(text: &str, spelling: Spelling) -> Result<Setting<T>, Problem> {
    let parse = |value: &str| value.parse::<T>().ok();
    match text.split_once(':') {
        None => parse(text)
            .map(Setting::Global)
            .ok_or_else(|| Problem::unknown_option_value(T::KEY, text, T::VALUES)),
        Some((name, value)) => {
            let (name, value) = (name.trim(), value.trim());
            if name.is_empty() || value.is_empty() {
                return Err(Problem::target_form(
                    T::KEY,
                    text,
                    T::VALUES,
                    T::ELEMENT,
                    spelling,
                ));
            }
            if name.contains('*') && wildcard(name).is_none() {
                return Err(Problem::wildcard_form(T::KEY, name, value, None, spelling));
            }
            parse(value)
                .map(|parsed| Setting::Target(name.to_owned(), parsed))
                .ok_or_else(|| {
                    Problem::unknown_target_value(T::KEY, name, value, T::VALUES, spelling)
                })
        }
    }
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

impl Targetable for Int64 {
    const KEY: &'static str = "int64";
    const VALUES: &'static [&'static str] = Int64::VALUES;
    const ELEMENT: TargetKind = TargetKind::Field;
    const KINDS: &'static [TargetKind] =
        &[TargetKind::Field, TargetKind::Message, TargetKind::Package];

    fn written(self) -> &'static str {
        self.as_str()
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

impl Targetable for Bytes {
    const KEY: &'static str = "bytes";
    const VALUES: &'static [&'static str] = Bytes::VALUES;
    const ELEMENT: TargetKind = TargetKind::Field;
    const KINDS: &'static [TargetKind] =
        &[TargetKind::Field, TargetKind::Message, TargetKind::Package];

    fn written(self) -> &'static str {
        self.as_str()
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

impl Targetable for UnboundMethods {
    const KEY: &'static str = "unbound_methods";
    const VALUES: &'static [&'static str] = UnboundMethods::VALUES;
    const ELEMENT: TargetKind = TargetKind::Method;
    const KINDS: &'static [TargetKind] =
        &[TargetKind::Method, TargetKind::Service, TargetKind::Package];

    fn written(self) -> &'static str {
        self.as_str()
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
pub enum StreamingMethods {
    /// A diagnostic, `services::streaming`, failing the run.
    #[default]
    Error,
    /// Left out of its service's module, with a `services::streaming`
    /// warning; the rest is generated.
    Skip,
}

impl StreamingMethods {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["error", "skip"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            StreamingMethods::Error => "error",
            StreamingMethods::Skip => "skip",
        }
    }
}

impl Targetable for StreamingMethods {
    const KEY: &'static str = "streaming_methods";
    const VALUES: &'static [&'static str] = StreamingMethods::VALUES;
    const ELEMENT: TargetKind = TargetKind::Method;
    const KINDS: &'static [TargetKind] =
        &[TargetKind::Method, TargetKind::Service, TargetKind::Package];

    fn written(self) -> &'static str {
        self.as_str()
    }
}

impl std::str::FromStr for StreamingMethods {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "error" => Ok(StreamingMethods::Error),
            "skip" => Ok(StreamingMethods::Skip),
            _ => Err(format!(
                "`streaming_methods` is `error` or `skip`, not `{value}`"
            )),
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

impl Targetable for Codec {
    const KEY: &'static str = "codec";
    const VALUES: &'static [&'static str] = Codec::VALUES;
    const ELEMENT: TargetKind = TargetKind::Service;
    const KINDS: &'static [TargetKind] = &[TargetKind::Service, TargetKind::Package];

    fn written(self) -> &'static str {
        self.as_str()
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

impl Targetable for UnknownFields {
    const KEY: &'static str = "unknown_fields";
    const VALUES: &'static [&'static str] = UnknownFields::VALUES;
    const ELEMENT: TargetKind = TargetKind::Message;
    const KINDS: &'static [TargetKind] = &[TargetKind::Message, TargetKind::Package];

    fn written(self) -> &'static str {
        self.as_str()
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
/// enum does not declare. An unknown enum number is [`UnknownEnums`]'s to
/// decide.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum UnknownJsonFields {
    /// The key is skipped, and the enum name dropped as a number is
    /// (`Proto.Json.Decode.enum`, `enumMaybe`), as proto3 JSON
    /// readers do under RPC, so that a client reads what a newer server
    /// writes.
    #[default]
    Ignore,
    /// The decode fails at that key or name, as protobuf's own parsers do
    /// by default (`Proto.Json.Decode.messageRejecting`, `enumRejecting`,
    /// `enumMaybeRejecting`).
    Reject,
}

impl UnknownJsonFields {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["ignore", "reject"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            UnknownJsonFields::Ignore => "ignore",
            UnknownJsonFields::Reject => "reject",
        }
    }
}

impl std::str::FromStr for UnknownJsonFields {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "ignore" => Ok(UnknownJsonFields::Ignore),
            "reject" => Ok(UnknownJsonFields::Reject),
            _ => Err(format!(
                "`unknown_json_fields` is `ignore` or `reject`, not `{value}`"
            )),
        }
    }
}

/// What an enum does with the number of a value its proto does not declare,
/// read from protobuf binary or as a proto3 JSON integer (design §3.3). An
/// unknown name, which carries no number, is `unknown_json_fields`'s to decide.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum UnknownEnums {
    /// Dropped: read as if the field, list element, map entry or oneof
    /// member holding it had not been sent; a field without presence reads
    /// it as the zero value.
    #[default]
    Drop,
    /// Held: the enum gains a last constructor, `<Enum>Unrecognized`,
    /// holding the number in a `Proto.Enum.Unrecognized`, which every
    /// placement keeps and every codec writes back as the number.
    Keep,
}

impl UnknownEnums {
    /// The values the option takes, as written, the default first.
    pub const VALUES: &'static [&'static str] = &["drop", "keep"];

    /// The value as written.
    pub fn as_str(self) -> &'static str {
        match self {
            UnknownEnums::Drop => "drop",
            UnknownEnums::Keep => "keep",
        }
    }
}

impl Targetable for UnknownEnums {
    const KEY: &'static str = "unknown_enums";
    const VALUES: &'static [&'static str] = UnknownEnums::VALUES;
    const ELEMENT: TargetKind = TargetKind::Enum;
    const KINDS: &'static [TargetKind] = &[TargetKind::Enum, TargetKind::Package];

    fn written(self) -> &'static str {
        self.as_str()
    }
}

impl std::str::FromStr for UnknownEnums {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, String> {
        match value {
            "drop" => Ok(UnknownEnums::Drop),
            "keep" => Ok(UnknownEnums::Keep),
            _ => Err(format!(
                "`unknown_enums` is `drop` or `keep`, not `{value}`"
            )),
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
        assert_eq!(parse("int64=int").map(|o| o.int64.global()), Ok(Int64::Int));
        assert_eq!(
            parse(" int64 = string ,").map(|o| o.int64.global()),
            Ok(Int64::String)
        );
        assert!(error("int64=long").contains("`string` or `int`"));
        assert!(error("int64").contains("`key=value`"));
        assert!(error("colour=red").contains("There is no option `colour`."));
        assert!(error("int64=int,int64=string").contains("more than once"));
        let bytes = |parameter| parse(parameter).map(|o| o.bytes.global());
        assert_eq!(bytes(""), Ok(Bytes::String));
        assert_eq!(bytes("bytes=bytes"), Ok(Bytes::Bytes));
        assert_eq!(bytes("bytes=string,int64=int"), Ok(Bytes::String));
        assert_eq!(
            parse("bytes=bytes").map(|o| o.int64.global()),
            Ok(Int64::String)
        );
        assert!(error("bytes=base64").contains("`string` or `bytes`"));
        assert!(error("bytes=bytes,bytes=string").contains("more than once"));
        let unbound = |parameter| parse(parameter).map(|o| o.unbound_methods.global());
        assert_eq!(unbound(""), Ok(UnboundMethods::Implicit));
        assert_eq!(unbound("unbound_methods=error"), Ok(UnboundMethods::Error));
        assert_eq!(
            unbound("int64=int,unbound_methods=implicit"),
            Ok(UnboundMethods::Implicit)
        );
        assert!(error("unbound_methods=drop").contains("`implicit` or `error`"));
        let streaming_methods = |parameter| parse(parameter).map(|o| o.streaming_methods.global());
        assert_eq!(streaming_methods(""), Ok(StreamingMethods::Error));
        assert_eq!(
            streaming_methods("streaming_methods=skip"),
            Ok(StreamingMethods::Skip)
        );
        assert_eq!(
            streaming_methods("streaming_methods=error,int64=int"),
            Ok(StreamingMethods::Error)
        );
        assert!(error("streaming_methods=drop").contains("`error` or `skip`"));
        assert!(error("streaming_methods=skip,streaming_methods=skip").contains("more than once"));
        let unknown_enums = |parameter| parse(parameter).map(|o| o.unknown_enums.global());
        assert_eq!(unknown_enums(""), Ok(UnknownEnums::Drop));
        assert_eq!(unknown_enums("unknown_enums=keep"), Ok(UnknownEnums::Keep));
        assert_eq!(
            unknown_enums("unknown_enums=drop,unknown_json_fields=reject"),
            Ok(UnknownEnums::Drop)
        );
        // An earlier release's values are not this option's.
        assert!(error("unknown_enums=fail").contains("`drop` or `keep`"));
        assert!(error("unknown_enums=zero").contains("`drop` or `keep`"));
        assert_eq!(codes("unknown_enums=fail"), vec![Code::UnknownOption]);
        assert!(error("unknown_enums=keep,unknown_enums=keep").contains("more than once"));
        let unknown_json_fields = |parameter| parse(parameter).map(|o| o.unknown_json_fields);
        assert_eq!(unknown_json_fields(""), Ok(UnknownJsonFields::Ignore));
        assert_eq!(
            unknown_json_fields("unknown_json_fields=reject"),
            Ok(UnknownJsonFields::Reject)
        );
        assert_eq!(
            unknown_json_fields("unknown_json_fields=ignore,int64=int"),
            Ok(UnknownJsonFields::Ignore)
        );
        assert!(error("unknown_json_fields=fail").contains("`ignore` or `reject`"));
        assert!(
            error("unknown_json_fields=reject,unknown_json_fields=reject")
                .contains("more than once")
        );
        let codec = |parameter| parse(parameter).map(|o| o.codec.global());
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
                "int64=string,bytes=string,streaming_methods=error,unknown_json_fields=ignore,\
                 codec=both,unknown_enums=drop"
            ),
            Ok(Vec::new())
        );
        assert_eq!(
            recorded(
                "module_prefix=Api,rename=b.C:D,unknown_enums=keep,unknown_json_fields=reject,\
                 codec=json,rename=a.B:C,unbound_methods=error,streaming_methods=skip,bytes=bytes,\
                 int64=int"
            ),
            Ok([
                "int64=int",
                "bytes=bytes",
                "unbound_methods=error",
                "streaming_methods=skip",
                "codec=json",
                "unknown_json_fields=reject",
                "unknown_enums=keep",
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
            "streaming_methods",
            "codec",
            "unknown_fields",
            "unknown_json_fields",
            "unknown_enums",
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

    #[test]
    fn int64_takes_a_value_and_targets() {
        let int64 = |parameter| parse(parameter).map(|o| o.int64);
        let mut expected = Targeted::new(Int64::Int);
        expected
            .add(
                Setting::Target("notes.v1.Note.revision".into(), Int64::String),
                Spelling::Parameter,
            )
            .expect("a new target");
        expected
            .add(
                Setting::Target("notes".into(), Int64::Int),
                Spelling::Parameter,
            )
            .expect("a new target");
        assert_eq!(
            int64("int64=notes.v1.Note.revision:string, int64=int,int64 = notes : int"),
            Ok(expected)
        );
        let targets_only = int64("int64=notes.v1.Note.revision:int").expect("valid");
        assert_eq!(targets_only.global(), Int64::String);
        assert_eq!(
            targets_only.targets().get("notes.v1.Note.revision"),
            Some(&Int64::Int)
        );
    }

    #[test]
    fn a_setting_reads_alike_in_either_spelling() {
        for spelling in [Spelling::Parameter, Spelling::Flags] {
            assert_eq!(
                parse_setting::<Int64>("int", spelling).ok(),
                Some(Setting::Global(Int64::Int))
            );
            assert_eq!(
                parse_setting::<Int64>("notes.v1.Note.revision:string", spelling).ok(),
                Some(Setting::Target(
                    "notes.v1.Note.revision".into(),
                    Int64::String
                ))
            );
            let code = |text| parse_setting::<Int64>(text, spelling).unwrap_err().code();
            assert_eq!(code("long"), Code::UnknownOption);
            assert_eq!(code("notes.v1.Note.revision:long"), Code::UnknownOption);
            assert_eq!(code(":int"), Code::InvalidTarget);
            assert_eq!(code("notes.v1.Note.revision:"), Code::InvalidTarget);
            assert_eq!(code(":"), Code::InvalidTarget);
        }
        let help = |text, spelling| {
            parse_setting::<Int64>(text, spelling)
                .unwrap_err()
                .help_text()
                .to_owned()
        };
        assert!(help(":int", Spelling::Parameter).contains("`int64=notes.v1.Note.revision:int`"));
        assert!(help(":int", Spelling::Flags).contains("`--int64 notes.v1.Note.revision:int`"));
        assert!(help("a.B:long", Spelling::Flags).contains("`--int64 a.B:int`"));
    }

    #[test]
    fn target_problems_have_codes_and_are_reported_together() {
        assert_eq!(
            codes("int64=a.B:int,int64=a.B:int,int64=a.B:string"),
            [Code::DuplicateOption, Code::DuplicateOption]
        );
        assert_eq!(
            codes("int64=int,int64=a.B:int,int64=string"),
            [Code::DuplicateOption]
        );
        assert_eq!(
            codes("int64=:int,int64=a.B:,int64=a.B:long,int64=long"),
            [
                Code::InvalidTarget,
                Code::InvalidTarget,
                Code::UnknownOption,
                Code::UnknownOption
            ]
        );
        assert_eq!(
            error("int64=a.B:int,int64=a.B:string"),
            "The option `int64` is given more than once for `a.B`. Give `int64=a.B:<value>` \
             once, with the value you mean: a second would silently replace the first."
        );
        assert_eq!(
            error("int64=a.B:long"),
            "The option `int64` is `long` for `a.B`, which is not one of its values. `int64` \
             is `string` or `int`, for everything or for one element: `int64=a.B:int`."
        );
        assert_eq!(
            error("int64=:int"),
            "The option `int64` is `:int`, which is neither one of its values nor \
             `<proto full name>:<value>`. A target names a proto element by its full name and \
             gives the option's value for it, the two separated by `:`, such as \
             `int64=notes.v1.Note.revision:int`; neither may be empty."
        );
    }

    #[test]
    fn the_most_specific_setting_wins() {
        let int64 = |parameter: &str| parse(parameter).expect("valid").int64;
        let option = int64(
            "int64=int,int64=a:string,int64=a.b.v1:int,int64=a.b.v1.M:string,\
             int64=a.b.v1.M.N:int,int64=a.b.v1.M.N.f:string",
        );
        let resolve = |name, package, annotation| option.resolve(name, package, annotation);
        // A field's own target, then its message's, then each enclosing
        // message's from the inside out, then its package's, then the
        // value for everything.
        assert_eq!(resolve("a.b.v1.M.N.f", "a.b.v1", None), Int64::String);
        assert_eq!(resolve("a.b.v1.M.N.g", "a.b.v1", None), Int64::Int);
        assert_eq!(resolve("a.b.v1.M.g", "a.b.v1", None), Int64::String);
        assert_eq!(resolve("a.b.v1.O.g", "a.b.v1", None), Int64::Int);
        assert_eq!(resolve("a.O.g", "a", None), Int64::String);
        assert_eq!(resolve("c.O.g", "c", None), Int64::Int);
        // A package is not inside the packages its name extends: `a`
        // covers neither `a.b.v2` nor `ab.v1`.
        assert_eq!(resolve("a.b.v2.O.g", "a.b.v2", None), Int64::Int);
        assert_eq!(resolve("ab.v1.O.g", "ab.v1", None), Int64::Int);
        // Without a package, a field is inside its messages alone.
        assert_eq!(resolve("O.g", "", None), Int64::Int);
        // The proto's annotation loses only to a target naming the field.
        assert_eq!(
            resolve("a.b.v1.M.N.f", "a.b.v1", Some(Int64::Int)),
            Int64::String
        );
        assert_eq!(
            resolve("a.b.v1.M.N.g", "a.b.v1", Some(Int64::String)),
            Int64::String
        );
        assert_eq!(
            resolve("a.b.v1.M.g", "a.b.v1", Some(Int64::Int)),
            Int64::Int
        );
        assert_eq!(resolve("c.O.g", "c", Some(Int64::String)), Int64::String);
        // With nothing given: the default, or the annotation.
        let default = Targeted::<Int64>::default();
        assert_eq!(default.resolve("a.M.f", "a", None), Int64::String);
        assert_eq!(default.resolve("a.M.f", "a", Some(Int64::Int)), Int64::Int);
        assert_eq!(
            enclosing("a.b.M.f").collect::<Vec<_>>(),
            ["a.b.M.f", "a.b.M", "a.b", "a"]
        );
    }

    #[test]
    fn a_wildcard_covers_the_packages_below_its_prefix() {
        let option = parse("int64=a.*:int,int64=a.b.*:string,int64=a.c:string,int64=a.b.v1.M:int")
            .expect("valid")
            .int64;
        let resolve = |name, package| option.resolve(name, package, None);
        // Not the package its prefix names.
        assert_eq!(resolve("a.M.f", "a"), Int64::String);
        assert_eq!(resolve("a.v1.M.f", "a.v1"), Int64::Int);
        assert_eq!(resolve("a.b.M.f", "a.b"), Int64::Int);
        // A package's own target beats a wildcard, a longer wildcard a
        // shorter, and a message's target and the annotation any wildcard.
        assert_eq!(resolve("a.c.M.f", "a.c"), Int64::String);
        assert_eq!(resolve("a.b.v1.N.f", "a.b.v1"), Int64::String);
        assert_eq!(resolve("a.b.v1.M.f", "a.b.v1"), Int64::Int);
        assert_eq!(
            option.resolve("a.b.v1.N.f", "a.b.v1", Some(Int64::Int)),
            Int64::Int
        );
        // Whole parts only.
        assert_eq!(resolve("ab.v1.M.f", "ab.v1"), Int64::String);
        assert_eq!(wildcard("notes.*"), Some("notes"));
        assert_eq!(wildcard("notes.v1"), None);
        assert_eq!(wildcard(".*"), None);
        assert_eq!(wildcard("notes.*.*"), None);
    }

    #[test]
    fn a_wildcard_is_a_whole_last_part() {
        for spelling in [Spelling::Parameter, Spelling::Flags] {
            assert_eq!(
                parse_setting::<Int64>("notes.*:int", spelling).ok(),
                Some(Setting::Target("notes.*".into(), Int64::Int))
            );
            for text in [
                "no*es:int",
                "notes.*.v1:int",
                "*:int",
                ".*:int",
                "notes.v1*:int",
            ] {
                let problem = parse_setting::<Int64>(text, spelling).unwrap_err();
                assert_eq!(problem.code(), Code::InvalidTarget, "{text}");
            }
        }
        assert_eq!(
            error("int64=no*es:int"),
            "The target `no*es` of `int64` holds a `*` that is not its whole last part. A \
             wildcard is the last part of a package name and covers the packages below it: \
             `int64=notes.*:int` covers `notes.v1` and `notes.admin.v1`. Name anything else by \
             its proto full name."
        );
        assert_eq!(
            error("int64=*:int"),
            "The target `*` of `int64` is a wildcard with no package name. A wildcard is the \
             last part of a package name and covers the packages below it: `int64=notes.*:int` \
             covers `notes.v1` and `notes.admin.v1`. To set `int64` for everything, give the \
             value alone: `int64=int`."
        );
        let flags = parse_setting::<Bytes>("*:bytes", Spelling::Flags).unwrap_err();
        assert!(
            flags.help_text().contains("`--bytes 'notes.*:bytes'`"),
            "{}",
            flags.help_text()
        );
        assert_eq!(
            codes("int64=a.*:int,int64=a.*:string"),
            [Code::DuplicateOption]
        );
        assert_eq!(
            parse("int64=b.*:int,int64=a.b:string,int64=a.*:string").map(|o| o.recorded()),
            Ok(["int64=a.*:string", "int64=a.b:string", "int64=b.*:int"]
                .map(str::to_owned)
                .to_vec())
        );
    }

    #[test]
    fn bytes_takes_a_value_and_targets_as_int64_does() {
        let bytes = parse(
            "bytes=notes.v1.Note.digest:string, bytes=bytes,bytes = notes : bytes,\
             int64=notes.v1.Note.digest:int",
        )
        .expect("valid")
        .bytes;
        assert_eq!(bytes.global(), Bytes::Bytes);
        assert_eq!(
            bytes.targets().iter().collect::<Vec<_>>(),
            [
                (&"notes".to_owned(), &Bytes::Bytes),
                (&"notes.v1.Note.digest".to_owned(), &Bytes::String)
            ]
        );
        let resolve = |name| bytes.resolve(name, "notes.v1", None);
        assert_eq!(resolve("notes.v1.Note.digest"), Bytes::String);
        assert_eq!(resolve("notes.v1.Note.body"), Bytes::Bytes);
        assert_eq!(
            bytes.resolve("notes.Note.body", "notes", None),
            Bytes::Bytes
        );
        assert_eq!(
            bytes.resolve("other.v1.Note.body", "other.v1", None),
            Bytes::Bytes
        );
        for spelling in [Spelling::Parameter, Spelling::Flags] {
            assert_eq!(
                parse_setting::<Bytes>("a.B.c:bytes", spelling).ok(),
                Some(Setting::Target("a.B.c".into(), Bytes::Bytes))
            );
        }
        assert_eq!(
            codes("bytes=a.B:bytes,bytes=a.B:string,bytes=:bytes,bytes=a.B:base64"),
            [
                Code::DuplicateOption,
                Code::InvalidTarget,
                Code::UnknownOption
            ]
        );
        assert_eq!(
            error("bytes=a.B:base64"),
            "The option `bytes` is `base64` for `a.B`, which is not one of its values. `bytes` \
             is `string` or `bytes`, for everything or for one element: `bytes=a.B:bytes`."
        );
    }

    #[test]
    fn unknown_fields_takes_a_value_and_message_and_package_targets() {
        let option = parse(
            "unknown_fields=keep,unknown_fields=a.v1.M:drop,unknown_fields=a.v1.M.N:keep,\
             unknown_fields=b.v1:drop,unknown_fields=b.*:keep",
        )
        .expect("valid")
        .unknown_fields;
        assert_eq!(option.global(), UnknownFields::Keep);
        let resolve = |name, package| option.resolve(name, package, None);
        // A message's own target, then each enclosing message's from the
        // inside out, then its package's, then wildcards, then the value
        // for everything.
        assert_eq!(resolve("a.v1.M", "a.v1"), UnknownFields::Drop);
        assert_eq!(resolve("a.v1.M.N", "a.v1"), UnknownFields::Keep);
        assert_eq!(resolve("a.v1.M.O", "a.v1"), UnknownFields::Drop);
        assert_eq!(resolve("a.v1.M.N.P", "a.v1"), UnknownFields::Keep);
        assert_eq!(resolve("a.v1.Other", "a.v1"), UnknownFields::Keep);
        assert_eq!(resolve("b.v1.M", "b.v1"), UnknownFields::Drop);
        assert_eq!(resolve("b.v2.M", "b.v2"), UnknownFields::Keep);
        assert_eq!(
            Targeted::<UnknownFields>::default().resolve("a.v1.M", "a.v1", None),
            UnknownFields::Drop
        );
        for spelling in [Spelling::Parameter, Spelling::Flags] {
            assert_eq!(
                parse_setting::<UnknownFields>("notes.v1.Note:keep", spelling).ok(),
                Some(Setting::Target("notes.v1.Note".into(), UnknownFields::Keep))
            );
        }
        assert_eq!(
            codes("unknown_fields=a.B:keep,unknown_fields=a.B:drop,unknown_fields=a.C:maybe"),
            [Code::DuplicateOption, Code::UnknownOption]
        );
        assert_eq!(
            parse("unknown_fields=b.C:drop,unknown_fields=keep,int64=int,unknown_fields=a.B:drop")
                .map(|o| o.recorded()),
            Ok([
                "int64=int",
                "unknown_fields=keep",
                "unknown_fields=a.B:drop",
                "unknown_fields=b.C:drop"
            ]
            .map(str::to_owned)
            .to_vec())
        );
        assert_eq!(
            TAKE_TARGETS,
            [
                "int64",
                "bytes",
                "unbound_methods",
                "streaming_methods",
                "codec",
                "unknown_fields",
                "unknown_enums"
            ]
        );
    }

    #[test]
    fn unknown_enums_takes_a_value_and_enum_and_package_targets() {
        let option = parse(
            "unknown_enums=drop,unknown_enums=a.v1.Status:keep,unknown_enums=a.v1.M.Kind:keep,\
             unknown_enums=b.v1:keep,unknown_enums=b.*:drop,unknown_enums=c.*:keep,\
             unknown_enums=c.v1.Mode:drop",
        )
        .expect("valid")
        .unknown_enums;
        assert_eq!(option.global(), UnknownEnums::Drop);
        let resolve = |name, package| option.resolve(name, package, None);
        // An enum's own target, then its package's exact target, then
        // wildcards, then the value for everything.
        assert_eq!(resolve("a.v1.Status", "a.v1"), UnknownEnums::Keep);
        assert_eq!(resolve("a.v1.M.Kind", "a.v1"), UnknownEnums::Keep);
        assert_eq!(resolve("a.v1.Other", "a.v1"), UnknownEnums::Drop);
        assert_eq!(resolve("b.v1.Status", "b.v1"), UnknownEnums::Keep);
        assert_eq!(resolve("b.v2.Status", "b.v2"), UnknownEnums::Drop);
        assert_eq!(resolve("c.v1.Mode", "c.v1"), UnknownEnums::Drop);
        assert_eq!(resolve("c.v1.Status", "c.v1"), UnknownEnums::Keep);
        assert_eq!(
            Targeted::<UnknownEnums>::new(UnknownEnums::Keep).resolve("a.v1.E", "a.v1", None),
            UnknownEnums::Keep
        );
        for spelling in [Spelling::Parameter, Spelling::Flags] {
            assert_eq!(
                parse_setting::<UnknownEnums>("notes.v1.Visibility:keep", spelling).ok(),
                Some(Setting::Target(
                    "notes.v1.Visibility".into(),
                    UnknownEnums::Keep
                ))
            );
        }
        assert_eq!(
            codes("unknown_enums=a.B:keep,unknown_enums=a.B:drop,unknown_enums=a.C:maybe"),
            [Code::DuplicateOption, Code::UnknownOption]
        );
        assert_eq!(
            parse("unknown_enums=b.C:drop,unknown_enums=keep,unknown_fields=keep,unknown_enums=a.*:drop")
                .map(|o| o.recorded()),
            Ok([
                "unknown_fields=keep",
                "unknown_enums=keep",
                "unknown_enums=a.*:drop",
                "unknown_enums=b.C:drop"
            ]
            .map(str::to_owned)
            .to_vec())
        );
    }

    #[test]
    fn method_options_take_a_value_and_method_service_and_package_targets() {
        let option = parse(
            "streaming_methods=a.v1.S.Watch:skip,streaming_methods=a.v1.T:skip,\
             streaming_methods=a.v1.T.Chat:error,streaming_methods=b.v1:skip,\
             streaming_methods=b.*:error,streaming_methods=c.*:skip,\
             streaming_methods=c.admin.*:error",
        )
        .expect("valid")
        .streaming_methods;
        assert_eq!(option.global(), StreamingMethods::Error);
        let resolve = |name, package| option.resolve(name, package, None);
        // A method's own target, then its service's, then its package's
        // exact target, then wildcards from the longest prefix to the
        // shortest, then the value for everything.
        assert_eq!(resolve("a.v1.S.Watch", "a.v1"), StreamingMethods::Skip);
        assert_eq!(resolve("a.v1.S.Listen", "a.v1"), StreamingMethods::Error);
        assert_eq!(resolve("a.v1.T.Listen", "a.v1"), StreamingMethods::Skip);
        assert_eq!(resolve("a.v1.T.Chat", "a.v1"), StreamingMethods::Error);
        // A service covers its own methods, not those of a service whose
        // name it begins.
        assert_eq!(resolve("a.v1.Tx.Listen", "a.v1"), StreamingMethods::Error);
        assert_eq!(resolve("b.v1.S.Listen", "b.v1"), StreamingMethods::Skip);
        assert_eq!(resolve("b.v2.S.Listen", "b.v2"), StreamingMethods::Error);
        assert_eq!(resolve("c.v1.S.Listen", "c.v1"), StreamingMethods::Skip);
        assert_eq!(
            resolve("c.admin.v1.S.Listen", "c.admin.v1"),
            StreamingMethods::Error
        );
        assert_eq!(resolve("S.Listen", ""), StreamingMethods::Error);

        let option = parse(
            "unbound_methods=error,unbound_methods=a.v1.S.Tick:implicit,\
             unbound_methods=a.v1.T:implicit,unbound_methods=b.v1:implicit",
        )
        .expect("valid")
        .unbound_methods;
        let resolve = |name, package| option.resolve(name, package, None);
        assert_eq!(resolve("a.v1.S.Tick", "a.v1"), UnboundMethods::Implicit);
        assert_eq!(resolve("a.v1.S.Tock", "a.v1"), UnboundMethods::Error);
        assert_eq!(resolve("a.v1.T.Tock", "a.v1"), UnboundMethods::Implicit);
        assert_eq!(resolve("b.v1.S.Tock", "b.v1"), UnboundMethods::Implicit);
        assert_eq!(resolve("c.v1.S.Tock", "c.v1"), UnboundMethods::Error);
        assert_eq!(
            Targeted::<UnboundMethods>::default().resolve("a.v1.S.Tick", "a.v1", None),
            UnboundMethods::Implicit
        );

        for spelling in [Spelling::Parameter, Spelling::Flags] {
            assert_eq!(
                parse_setting::<StreamingMethods>("notes.v1.NotesService.Watch:skip", spelling)
                    .ok(),
                Some(Setting::Target(
                    "notes.v1.NotesService.Watch".into(),
                    StreamingMethods::Skip
                ))
            );
            assert_eq!(
                parse_setting::<UnboundMethods>("notes.v1.NotesService:error", spelling).ok(),
                Some(Setting::Target(
                    "notes.v1.NotesService".into(),
                    UnboundMethods::Error
                ))
            );
        }
        assert_eq!(
            codes(
                "streaming_methods=a.B:skip,streaming_methods=a.B:error,\
                 unbound_methods=a.C:maybe,unbound_methods=error,unbound_methods=implicit"
            ),
            [
                Code::DuplicateOption,
                Code::UnknownOption,
                Code::DuplicateOption
            ]
        );
        assert_eq!(
            parse(
                "streaming_methods=b.S:skip,unknown_fields=keep,unbound_methods=a.S.M:error,\
                 streaming_methods=a.*:skip,unbound_methods=error"
            )
            .map(|o| o.recorded()),
            Ok([
                "unbound_methods=error",
                "unbound_methods=a.S.M:error",
                "streaming_methods=a.*:skip",
                "streaming_methods=b.S:skip",
                "unknown_fields=keep"
            ]
            .map(str::to_owned)
            .to_vec())
        );
    }

    #[test]
    fn codec_takes_a_value_and_service_and_package_targets() {
        let option = parse(
            "codec=json,codec=a.v1.S:binary,codec=a.v1:both,codec=b.*:binary,\
             codec=b.admin.*:both,codec=b.admin.v1:json",
        )
        .expect("valid")
        .codec;
        assert_eq!(option.global(), Codec::Json);
        let resolve = |name, package| option.resolve(name, package, None);
        // A service's own target, then its package's exact target, then
        // wildcards from the longest prefix to the shortest, then the
        // value for everything.
        assert_eq!(resolve("a.v1.S", "a.v1"), Codec::Binary);
        assert_eq!(resolve("a.v1.T", "a.v1"), Codec::Both);
        // A service covers itself, not a service whose name it begins.
        assert_eq!(resolve("a.v1.Sx", "a.v1"), Codec::Both);
        assert_eq!(resolve("a.v2.S", "a.v2"), Codec::Json);
        assert_eq!(resolve("b.v1.S", "b.v1"), Codec::Binary);
        assert_eq!(resolve("b.admin.v2.S", "b.admin.v2"), Codec::Both);
        assert_eq!(resolve("b.admin.v1.S", "b.admin.v1"), Codec::Json);
        assert_eq!(resolve("b.S", "b"), Codec::Json);
        assert_eq!(resolve("S", ""), Codec::Json);
        assert_eq!(
            Targeted::<Codec>::default().resolve("a.v1.S", "a.v1", None),
            Codec::Both
        );

        for spelling in [Spelling::Parameter, Spelling::Flags] {
            assert_eq!(
                parse_setting::<Codec>("notes.v1.NotesService:binary", spelling).ok(),
                Some(Setting::Target(
                    "notes.v1.NotesService".into(),
                    Codec::Binary
                ))
            );
            assert_eq!(
                parse_setting::<Codec>("json", spelling).ok(),
                Some(Setting::Global(Codec::Json))
            );
        }
        assert_eq!(
            codes("codec=a.S:json,codec=a.S:binary,codec=a.T:proto,codec=json,codec=both"),
            [
                Code::DuplicateOption,
                Code::UnknownOption,
                Code::DuplicateOption
            ]
        );
        assert_eq!(
            error("codec=:json"),
            "The option `codec` is `:json`, which is neither one of its values nor `<proto full \
             name>:<value>`. A target names a proto element by its full name and gives the \
             option's value for it, the two separated by `:`, such as \
             `codec=notes.v1.NotesService:json`; neither may be empty."
        );
        assert_eq!(
            parse("codec=b.S:json,unknown_fields=keep,codec=a.*:binary,codec=both,bytes=bytes")
                .map(|o| o.recorded()),
            Ok([
                "bytes=bytes",
                "codec=a.*:binary",
                "codec=b.S:json",
                "unknown_fields=keep"
            ]
            .map(str::to_owned)
            .to_vec())
        );
    }

    #[test]
    fn an_option_that_takes_no_targets_says_so() {
        assert_eq!(
            error("unknown_json_fields=notes.v1:reject"),
            "The option `unknown_json_fields` is `notes.v1:reject`, a target, but \
             `unknown_json_fields` takes none. `unknown_json_fields` is `ignore` or `reject` for \
             everything; left out, it is `ignore`. A target, `<proto full name>:<value>`, is for \
             an option that takes them: `int64`, `bytes`, `unbound_methods`, \
             `streaming_methods`, `codec`, `unknown_fields` or `unknown_enums`."
        );
        assert_eq!(codes("unknown_json_fields=a:reject"), [Code::UnknownOption]);
    }

    #[test]
    fn the_header_records_targets_after_the_value_in_proto_name_order() {
        let recorded = |parameter| parse(parameter).map(|o| o.recorded());
        assert_eq!(
            recorded("int64=b.C.d:string,bytes=bytes,int64=int,int64=a.B:string"),
            Ok([
                "int64=int",
                "int64=a.B:string",
                "int64=b.C.d:string",
                "bytes=bytes"
            ]
            .map(str::to_owned)
            .to_vec())
        );
        assert_eq!(
            recorded("bytes=b.C:string,int64=a.B:int,bytes=a.B:bytes,bytes=bytes,codec=json"),
            Ok([
                "int64=a.B:int",
                "bytes=bytes",
                "bytes=a.B:bytes",
                "bytes=b.C:string",
                "codec=json"
            ]
            .map(str::to_owned)
            .to_vec())
        );
        // A target is recorded whatever its value; the value for
        // everything only off its default.
        assert_eq!(
            recorded("int64=string,int64=a.B:string"),
            Ok(vec!["int64=a.B:string".to_owned()])
        );
    }
}
