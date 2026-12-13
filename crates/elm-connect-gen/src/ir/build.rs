//! Building the IR from a descriptor pool: naming every type, resolving
//! every field's type, and reporting what has no Elm form.

mod codecs;
mod modules;
mod read;
mod renames;
mod routes;
mod targets;

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use prost_reflect::{
    DescriptorPool, EnumDescriptor, FieldDescriptor, FileDescriptor, Kind, MessageDescriptor,
    MethodDescriptor,
};

pub(crate) use self::read::declared_fields;
pub(super) use self::read::declared_values;
use self::read::{
    all_enums, all_messages, annotations, http_rule, idempotency, jstype, map_key, unpacked,
};
use super::comments::Comments;
use super::cycles::mark_cycles;
use super::graph::strongly_connected;
use super::{
    Annotations, Cardinality, Doc, Element, Enum, EnumValue, Field, Holding, Message, Method,
    ModuleName, Oneof, OneofVariant, Package, ScalarKind, Service, TypeName, TypeRef, WellKnown,
};
use super::{Counted, declaration, nesting};
use crate::diagnostics::{Diagnostics, Failure, LineColSpan, Problem, Referrer, Site, Spans, tag};
use crate::naming::{self, NameError};
use crate::options::{
    Bytes, Codec, Int64, Options, Spelling, StreamingMethods, Targeted, UnboundMethods,
    UnknownEnums, UnknownFields,
};

/// What a rename's help names in place of the proto element's full name.
const RENAME_PLACEHOLDER: &str = "<proto full name>";

/// The package whose types are well-known types, never generated.
const WELL_KNOWN_PACKAGE: &str = "google.protobuf";

/// Builds one [`Package`] per proto package declared by the files in
/// `generate` (protoc's `file_to_generate`: names as the pool knows them),
/// sorted by package name. Each is built in full, from every file of the
/// pool that declares it, so a package's module is the same whichever of
/// its files were asked for (design §3.1).
///
/// Every type those packages refer to must be in a generated package or be
/// a supported well-known type: a package with no file in `generate` is
/// not generated, and a reference to it is a diagnostic naming the ways to
/// add it (design §3.1, §3.8). Files of `google.protobuf` in `generate` are
/// skipped. Every method must be unary, and its request and response types
/// are held to the same rule.
///
/// On any error, returns every error found instead, with the warnings.
///
/// This is [`build_with`] under the default options, without the
/// warnings of a successful build.
pub fn build(pool: &DescriptorPool, generate: &[&str]) -> Result<Vec<Package>, Failure> {
    build_with(pool, generate, &Options::default()).map(|built| built.packages)
}

/// A built IR, and what building it warned about. A build that fails
/// returns its warnings with its errors instead, in a [`Failure`].
#[derive(Clone, Debug)]
pub struct Built {
    /// One package per proto package, as [`build`] gives them.
    pub packages: Vec<Package>,
    /// The warnings, in the order found: what `options` left out, the
    /// module names that compile but put the application at risk, and the
    /// bindings and the nesting that other software refuses.
    pub warnings: Diagnostics,
}

/// [`build`], under the options that shape the IR: `streaming_methods`
/// leaves out of its service each streaming method it skips, each a
/// warning, `unbound_methods` is resolved for each method, `codec` for
/// each service, and the rename map gives Elm names in place of derived ones, each checked
/// against what it renames (design §3.7), and `module_prefix` puts every
/// generated module inside it (design §3.1).
///
/// On any error, returns every error found instead, with the warnings.
pub fn build_with(
    pool: &DescriptorPool,
    generate: &[&str],
    options: &Options,
) -> Result<Built, Failure> {
    build_with_imports(pool, generate, &[], options)
}

/// [`build_with`], and also the packages of the files in `imports`
/// (names as `pool` knows them), each built from those files alone rather
/// than from every file declaring it, unless a file in `generate` declares
/// it too: the CLI's `--include-imports`, which asks for the imports that
/// declare what the requested packages refer to, and not for the other
/// files of their packages (design §6).
///
/// On any error, returns every error found instead, with the warnings.
pub fn build_with_imports(
    pool: &DescriptorPool,
    generate: &[&str],
    imports: &[&str],
    options: &Options,
) -> Result<Built, Failure> {
    let mut builder = Builder {
        streaming_methods: options.streaming_methods.clone(),
        unbound_methods: options.unbound_methods.clone(),
        spelling: options.spelling,
        unknown_enums: options.unknown_enums.clone(),
        unknown_fields: options.unknown_fields.clone(),
        int64: options.int64.clone(),
        bytes: options.bytes.clone(),
        codec: options.codec.clone(),
        ..Builder::default()
    };

    // Files are checked in the order asked for, then the rest of their
    // packages'.
    let mut asked = BTreeSet::new();
    let mut checked = BTreeSet::new();
    let mut requested = Vec::new();
    for &name in generate {
        if !asked.insert(name) {
            continue;
        }
        let Some(file) = pool.get_file_by_name(name) else {
            builder.diagnostics.push(Problem::unknown_file(name));
            continue;
        };
        if file.package_name() != WELL_KNOWN_PACKAGE {
            checked.insert(name.to_owned());
            builder.check_file(&file);
            requested.push(file);
        }
    }
    let mut by_package = whole_packages(pool, requested);
    let imported: Vec<FileDescriptor> = imports
        .iter()
        .filter_map(|&name| pool.get_file_by_name(name))
        .filter(|file| !by_package.contains_key(file.package_name()))
        .collect();
    for file in imported {
        let files = by_package
            .entry(file.package_name().to_owned())
            .or_default();
        if !files.iter().any(|f| f.name() == file.name()) {
            files.push(file);
            files.sort_by(|a, b| a.name().cmp(b.name()));
        }
    }
    builder.generated = by_package.keys().cloned().collect();
    for file in by_package.values().flatten() {
        if checked.insert(file.name().to_owned()) {
            builder.check_file(file);
        }
    }
    builder.check_renames(pool, &options.rename, &by_package);
    builder.check_targets(pool, &options.int64, &by_package);
    builder.check_targets(pool, &options.bytes, &by_package);
    builder.check_targets(pool, &options.unknown_fields, &by_package);
    builder.check_targets(pool, &options.unknown_enums, &by_package);
    builder.check_targets(pool, &options.streaming_methods, &by_package);
    builder.check_targets(pool, &options.unbound_methods, &by_package);
    builder.check_targets(pool, &options.codec, &by_package);

    for (package, files) in &by_package {
        let module = match builder.renames.get(package) {
            Some(given) => ModuleName::parse(given).ok_or(NameError::EmptyPackage),
            None => naming::module_name(package),
        };
        // The prefix goes in front of every package module, a renamed one
        // too; service modules, inside their package's, follow.
        let module = match &options.module_prefix {
            Some(prefix) => module.map(|module| module.under(prefix)),
            None => module,
        };
        match module {
            Ok(module) => {
                let what = format!("package `{package}`");
                let origin = builder.origin(
                    &files[0],
                    &[],
                    tag::FILE_PACKAGE,
                    what,
                    Some(package.as_str()),
                );
                builder.claim_module(&module, origin, package);
                builder.modules.insert(package.clone(), module);
            }
            Err(NameError::InvalidSegment { segment }) => {
                let site = builder.site(&files[0], &[tag::FILE_PACKAGE], "this package".into());
                builder.diagnostics.push(Problem::invalid_module(
                    package,
                    &segment,
                    site,
                    &builder.spelling.rename_package(package),
                ));
            }
            Err(_) => {
                for file in files {
                    let site = Site {
                        file: file.name().to_owned(),
                        span: None,
                        label: String::new(),
                        within: Vec::new(),
                    };
                    builder.diagnostics.push(Problem::missing_package(site));
                }
            }
        }
    }

    for (package, files) in &by_package {
        if let Some(module) = builder.modules.get(package).cloned() {
            for file in files {
                builder.name_types(file, &module);
            }
        }
    }

    let mut packages = Vec::new();
    for (package, files) in &by_package {
        if let Some(module) = builder.modules.get(package).cloned() {
            packages.push(builder.package(package, &module, files));
        }
    }

    mark_cycles(&mut packages);
    builder.check_import_cycles(&by_package);
    builder.check_ambiguous_bindings(pool, &packages);
    builder.check_nesting(pool, &packages);
    if !builder.runtime_namespace.is_empty() {
        let modules: Vec<String> = builder.runtime_namespace.iter().cloned().collect();
        // A prefix in a runtime namespace puts every module there, a
        // renamed package's too: the prefix is then the one thing to change.
        let prefix = options
            .module_prefix
            .as_ref()
            .map(ToString::to_string)
            .filter(|prefix| naming::in_runtime_namespace(prefix))
            .map(|prefix| builder.spelling.option("module_prefix", &prefix));
        builder.diagnostics.push(Problem::runtime_namespace(
            &modules,
            builder.spelling.module_prefix(),
            &builder.spelling.rename_package("<package>"),
            prefix.as_deref(),
        ));
    }

    let (errors, warnings) = builder.diagnostics.split_warnings();
    assert!(
        !builder.unnamed_route || !errors.is_empty(),
        "internal error: a route named a field without an Elm name, and no problem reports it"
    );
    if errors.is_empty() {
        Ok(Built { packages, warnings })
    } else {
        Err(Failure { errors, warnings })
    }
}

/// The files of every package to generate, by package name, each
/// package's sorted by file name: the packages of `requested`, each with
/// every file of `pool` that declares it. Files without a package are not
/// one package: only the requested ones are taken, each reported as
/// missing its package.
fn whole_packages(
    pool: &DescriptorPool,
    requested: Vec<FileDescriptor>,
) -> BTreeMap<String, Vec<FileDescriptor>> {
    let mut by_package: BTreeMap<String, Vec<FileDescriptor>> = BTreeMap::new();
    for file in requested {
        by_package
            .entry(file.package_name().to_owned())
            .or_default()
            .push(file);
    }
    for file in pool.files() {
        let package = file.package_name();
        if package.is_empty() {
            continue;
        }
        if let Some(files) = by_package.get_mut(package)
            && !files.iter().any(|f| f.name() == file.name())
        {
            files.push(file);
        }
    }
    for files in by_package.values_mut() {
        files.sort_by(|a, b| a.name().cmp(b.name()));
    }
    by_package
}

/// A `services::unbound_method` problem for every method of `packages`
/// (built from `pool`) without a `google.api.http` rule whose
/// `unbound_methods` is `error`, at the method's name (design §4).
pub fn unbound_methods(
    pool: &DescriptorPool,
    packages: &[Package],
    spelling: Spelling,
) -> Diagnostics {
    let mut builder = Builder {
        spelling,
        ..Builder::default()
    };
    for service in packages.iter().flat_map(|package| &package.services) {
        let Some(descriptor) = pool.get_service_by_name(&service.proto_full_name) else {
            continue;
        };
        let file = descriptor.parent_file();
        for method in descriptor.methods() {
            let built = service
                .methods
                .iter()
                .find(|m| m.proto_name == method.name());
            if built.is_some_and(|built| {
                built.http.is_none() && built.unbound_methods == UnboundMethods::Error
            }) {
                let path = [method.path(), &[tag::METHOD_NAME]].concat();
                let site = builder.site(&file, &path, "no `google.api.http` rule".into());
                builder.diagnostics.push(Problem::unbound_method(
                    method.full_name(),
                    site,
                    builder.spelling,
                ));
            }
        }
    }
    builder.diagnostics
}

/// The site of `element`'s name in `pool`, labelled `label`, or `None`
/// when `pool` does not declare it.
pub fn name_site(pool: &DescriptorPool, element: &Element, label: String) -> Option<Site> {
    let message = |name: &str| pool.get_message_by_name(name);
    let (file, path) = match element {
        Element::Message(name) => {
            let message = message(name)?;
            (
                message.parent_file(),
                [message.path(), &[tag::MESSAGE_NAME]].concat(),
            )
        }
        Element::Oneof {
            message: owner,
            name,
        } => {
            let oneof = message(owner)?
                .oneofs()
                .find(|oneof| oneof.name() == name)?;
            (
                oneof.parent_file(),
                [oneof.path(), &[tag::ONEOF_NAME]].concat(),
            )
        }
        Element::Field {
            message: owner,
            name,
        } => {
            let field = message(owner)?.get_field_by_name(name)?;
            (
                field.parent_file(),
                [field.path(), &[tag::FIELD_NAME]].concat(),
            )
        }
        Element::Enum(name) => {
            let enumeration = pool.get_enum_by_name(name)?;
            (
                enumeration.parent_file(),
                [enumeration.path(), &[tag::ENUM_NAME]].concat(),
            )
        }
        Element::EnumValue { enumeration, name } => {
            let value = pool
                .get_enum_by_name(enumeration)?
                .get_value_by_name(name)?;
            (
                value.parent_file(),
                [value.path(), &[tag::ENUM_VALUE_NAME]].concat(),
            )
        }
    };
    Some(Builder::default().site(&file, &path, label))
}

/// A proto element that claims an Elm name: what it is, for labels,
/// where its name is, and the proto full name a `rename` of which would
/// change the name it claims, if one would.
struct Origin {
    what: String,
    site: Site,
    proto: Option<String>,
    /// Whether this is a message's claim of its type or its record
    /// constructor, which share one name.
    record: bool,
    /// The Elm name the rename map gives `proto`, if it gives one, and the
    /// `rename` option's name as the reader writes it.
    given: Option<(String, &'static str)>,
}

impl Origin {
    /// Whether `name`, which this claims, is the one its rename gives:
    /// the name itself, or the last segments of a module name.
    fn renamed_to(&self, name: &str) -> bool {
        self.given.as_ref().is_some_and(|(given, _)| {
            name == given
                || name
                    .strip_suffix(given.as_str())
                    .is_some_and(|rest| rest.ends_with('.'))
        })
    }

    /// The label of this claim of `name`: "message `a.B` becomes `B`",
    /// or, when its rename gives the name, "... is renamed to `B` by
    /// `rename`". Each of a clash's two labels stands alone, since a
    /// snippet shows them in the file's order, not the claims'.
    fn label(&self, name: &str) -> String {
        match &self.given {
            Some((_, option)) if self.renamed_to(name) => {
                format!("{} is renamed to `{name}` by {option}", self.what)
            }
            _ => format!("{} becomes `{name}`", self.what),
        }
    }
}

/// Two claims of one name: the first claimant's site and the new one's,
/// labelled, and the proto full name whose `rename` would part them, the
/// new one's if a rename of it would.
struct Clash {
    first: Site,
    second: Site,
    rename: Option<String>,
    /// The proto full name and Elm name of a claimant whose rename gave
    /// it the name, the new one's first.
    renamed: Option<(String, String)>,
}

/// The names claimed in one Elm namespace, and by whom first.
#[derive(Default)]
struct Namespace {
    claimed: HashMap<String, Origin>,
}

impl Namespace {
    /// Claims `name` for `origin`; `None` unless it clashes.
    fn claim(&mut self, name: &str, origin: Origin) -> Option<Clash> {
        match self.claimed.get(name) {
            Some(first) => {
                let renamed = [&origin, first]
                    .into_iter()
                    .find(|claim| claim.renamed_to(name))
                    .and_then(|claim| Some((claim.proto.clone()?, claim.given.clone()?.0)));
                Some(Clash {
                    first: Site {
                        label: first.label(name),
                        ..first.site.clone()
                    },
                    second: Site {
                        label: origin.label(name),
                        ..origin.site
                    },
                    rename: origin.proto.or_else(|| first.proto.clone()),
                    renamed,
                })
            }
            None => {
                self.claimed.insert(name.to_owned(), origin);
                None
            }
        }
    }
}

/// The value namespace of a service's module: every method's call and
/// descriptor, and which of the names are descriptors, so a clash names
/// what clashed.
#[derive(Default)]
struct ServiceValues {
    names: Namespace,
    descriptors: HashSet<String>,
    routes: HashSet<String>,
}

/// A reference from a field to a generated type, for the
/// import-cycle graph.
struct Reference {
    from_package: String,
    to_package: String,
    site: Site,
}

#[derive(Default)]
struct Builder {
    diagnostics: Diagnostics,
    spans: HashMap<String, Spans>,
    /// The comments of each file, by file name.
    comments: HashMap<String, Comments>,
    modules: BTreeMap<String, ModuleName>,
    /// Every package being generated, whether or not it has a module name.
    generated: BTreeSet<String>,
    /// Every generated module name, a package's or a service's, so no two
    /// generated modules share one.
    module_names: Namespace,
    /// The first generated module name of each lowercase spelling, with
    /// the site that claimed it, so no two differ only in case.
    module_cases: HashMap<String, (String, Site)>,
    /// The generated modules reported for a segment Windows reserves.
    device_modules: HashSet<String>,
    /// The packages and services whose rename was refused, leaving the
    /// derived module name in its place.
    refused_renames: HashSet<String>,
    /// The generated modules an error of this run makes their element
    /// give up: one reported as reserved, or a derived name a refused
    /// rename left in place. They, and the modules inside them, get no
    /// module-name warning ([`Builder::claim_module`]).
    unwarned_modules: HashSet<String>,
    /// The generated modules in the runtime's namespaces, for the one
    /// warning that lists them.
    runtime_namespace: BTreeSet<String>,
    /// How the options are written, for the escapes a problem names.
    spelling: Spelling,
    types: HashMap<String, TypeName>,
    references: Vec<Reference>,
    /// What a streaming method gets, resolved for each method as it is
    /// built.
    streaming_methods: Targeted<StreamingMethods>,
    /// What a method without a `google.api.http` rule gets, resolved for
    /// each method as it is built.
    unbound_methods: Targeted<UnboundMethods>,
    /// Whether enums gain a constructor holding a number they do not
    /// declare, which claims its name, resolved for each enum as it is
    /// built.
    unknown_enums: Targeted<UnknownEnums>,
    /// The rename map's entries that name a generated element and suit it:
    /// Elm names by proto full name (an enum value's under its enum's).
    renames: HashMap<String, String>,
    /// Whether a route failed for a field without an Elm name, which only
    /// the field's own problem reports.
    unnamed_route: bool,
    /// How 64-bit integers are held, resolved for each field as it is
    /// built.
    int64: Targeted<Int64>,
    /// How `bytes` are held, resolved for each field as it is built.
    bytes: Targeted<Bytes>,
    /// Whether messages keep the unknown fields binary carries, resolved
    /// for each message as it is built.
    unknown_fields: Targeted<UnknownFields>,
    /// The codec services' calls are typed at, resolved for each service
    /// as it is built.
    codec: Targeted<Codec>,
}

impl Builder {
    /// The constructor of the value `value_name` of the enum
    /// `enum_full_name` in `package` (whose Elm name is `enum_elm_name`):
    /// its rename, or the naming rule's.
    fn enum_constructor(
        &self,
        enum_full_name: &str,
        enum_elm_name: &str,
        package: &str,
        value_name: &str,
    ) -> String {
        match self.renames.get(&format!("{enum_full_name}.{value_name}")) {
            Some(given) => given.clone(),
            None => {
                let nested = enum_full_name
                    .strip_prefix(package)
                    .and_then(|name| name.strip_prefix('.'))
                    .unwrap_or(enum_full_name);
                let path: Vec<&str> = nested.split('.').collect();
                naming::enum_constructor(enum_elm_name, &path, value_name)
            }
        }
    }

    /// Reports `file` if it is not proto3, or if its name holds a control
    /// character, which the header of its package's module would carry.
    fn check_file(&mut self, file: &FileDescriptor) {
        if file.name().chars().any(char::is_control) {
            self.diagnostics.push(Problem::file_name(file.name()));
        }
        let proto = file.file_descriptor_proto();
        let syntax = proto.syntax();
        if syntax == "proto3" {
            return;
        }
        // A descriptor leaves `syntax` empty for proto2, whether the file
        // says `syntax = "proto2";` or nothing; the source info tells the
        // two apart, when there is any.
        let spans = self
            .spans
            .entry(file.name().to_owned())
            .or_insert_with(|| Spans::new(proto));
        let undeclared = (syntax.is_empty() || syntax == "proto2")
            && proto.source_code_info.is_some()
            && spans.get(&[tag::FILE_SYNTAX]).is_none();
        if undeclared {
            // No statement to point at: the file's start, where the
            // statement belongs, rather than the whole file.
            let site = Site {
                file: file.name().to_owned(),
                span: Some(LineColSpan {
                    start_line: 0,
                    start_col: 0,
                    end_line: 0,
                    end_col: 0,
                }),
                label: "no `syntax` statement before this".into(),
                within: Vec::new(),
            };
            self.diagnostics
                .push(Problem::not_proto3(file.name(), None, site));
        } else {
            let syntax = if syntax.is_empty() { "proto2" } else { syntax };
            let site = self.site(file, &[tag::FILE_SYNTAX], format!("{syntax} here"));
            self.diagnostics
                .push(Problem::not_proto3(file.name(), Some(syntax), site));
        }
    }

    /// A site at `path` in `file`, or at its parent element when the
    /// compiler recorded nothing for `path` itself.
    fn site(&mut self, file: &FileDescriptor, path: &[i32], label: String) -> Site {
        let spans = self
            .spans
            .entry(file.name().to_owned())
            .or_insert_with(|| Spans::new(file.file_descriptor_proto()));
        let span = spans
            .get(path)
            .or_else(|| path.split_last().and_then(|(_, parent)| spans.get(parent)));
        Site {
            file: file.name().to_owned(),
            span,
            label,
            within: Vec::new(),
        }
    }

    /// The doc of the element at `path` in `file`: its comment, with
    /// `declaration` and `deprecated`.
    fn doc(
        &mut self,
        file: &FileDescriptor,
        path: &[i32],
        declaration: String,
        deprecated: bool,
    ) -> Doc {
        let comments = self
            .comments
            .entry(file.name().to_owned())
            .or_insert_with(|| Comments::new(file.file_descriptor_proto()));
        Doc {
            comment: comments.get(path).map(str::to_owned),
            declaration,
            deprecated,
        }
    }

    /// The comment `file` gives its package: the leading comment of its
    /// `package` statement, or else of its `syntax` statement.
    fn package_comment(&mut self, file: &FileDescriptor) -> Option<String> {
        let comments = self
            .comments
            .entry(file.name().to_owned())
            .or_insert_with(|| Comments::new(file.file_descriptor_proto()));
        comments
            .leading(&[tag::FILE_PACKAGE])
            .or_else(|| comments.leading(&[tag::FILE_SYNTAX]))
            .map(str::to_owned)
    }

    /// The doc of `field`, a field or a oneof member of a message of
    /// `file`, deprecated as `annotations` say.
    fn field_doc(
        &mut self,
        file: &FileDescriptor,
        field: &FieldDescriptor,
        annotations: &Annotations,
    ) -> Doc {
        // The source records `json_name` where the proto sets it; without
        // source info, a JSON name other than protoc's default was set.
        let json_path = [field.path(), &[tag::FIELD_JSON_NAME]].concat();
        let explicit = self
            .spans
            .entry(file.name().to_owned())
            .or_insert_with(|| Spans::new(file.file_descriptor_proto()))
            .get(&json_path)
            .is_some()
            || field.json_name() != declaration::default_json_name(field.name());
        let line = declaration::field(field, explicit);
        self.doc(file, field.path(), line, annotations.deprecated)
    }

    fn origin(
        &mut self,
        file: &FileDescriptor,
        element: &[i32],
        name_tag: i32,
        what: String,
        proto: Option<&str>,
    ) -> Origin {
        let path = [element, &[name_tag]].concat();
        let site = self.site(file, &path, String::new());
        Origin {
            what,
            site,
            proto: proto.map(str::to_owned),
            record: false,
            given: proto
                .and_then(|proto| self.renames.get(proto))
                .map(|given| (given.clone(), self.spelling.rename_key())),
        }
    }

    /// The `rename` option for `proto`, written as the options are, with a
    /// placeholder for the Elm name; a placeholder for the proto name too
    /// when no proto element's rename would help.
    fn rename_of(&self, proto: Option<&str>) -> String {
        match proto {
            Some(package) if self.generated.contains(package) => {
                self.spelling.rename_package(package)
            }
            _ => self.spelling.rename(proto.unwrap_or(RENAME_PLACEHOLDER)),
        }
    }

    /// The rename option that gave a clash's claimant its name, written
    /// as the reader wrote it, if one did.
    fn renamed_by(&self, renamed: Option<&(String, String)>) -> Option<String> {
        renamed.map(|(proto, elm)| self.spelling.rename_to(proto, elm))
    }

    /// Names every message and enum of `file`, so references can resolve
    /// before any message is built.
    fn name_types(&mut self, file: &FileDescriptor, module: &ModuleName) {
        let package = file.package_name().to_owned();
        let named = |builder: &mut Builder, full_name: &str, path: &[i32], name_tag: i32| {
            let nested: Vec<&str> = full_name
                .strip_prefix(&package)
                .map(|rest| rest.trim_start_matches('.'))
                .unwrap_or(full_name)
                .split('.')
                .collect();
            // A nested type's name follows its enclosing message's Elm
            // name, renamed or not, as an enum's constructors follow the
            // enum's; the enclosing message is named first.
            let enclosing = full_name
                .rsplit_once('.')
                .filter(|(parent, _)| *parent != package)
                .and_then(|(parent, last)| Some((builder.types.get(parent)?, last)));
            let name = match (builder.renames.get(full_name), enclosing) {
                (Some(given), _) => Ok(given.clone()),
                (None, Some((parent, last))) => Ok(naming::nested_type_name(&parent.name, last)),
                (None, None) => naming::type_name(&nested),
            };
            match name {
                Ok(name) => {
                    builder.types.insert(
                        full_name.to_owned(),
                        TypeName {
                            module: module.clone(),
                            name,
                            proto_full_name: full_name.to_owned(),
                        },
                    );
                }
                Err(error) => {
                    let converted = match error {
                        NameError::WrongStart { converted } => converted,
                        _ => String::new(),
                    };
                    let path = [path, &[name_tag]].concat();
                    let site = builder.site(file, &path, "this name".into());
                    builder.diagnostics.push(Problem::invalid_type(
                        full_name,
                        &converted,
                        site,
                        &builder.spelling.rename(full_name),
                    ));
                }
            }
        };
        for message in all_messages(file) {
            named(self, message.full_name(), message.path(), tag::MESSAGE_NAME);
        }
        for enumeration in all_enums(file) {
            named(
                self,
                enumeration.full_name(),
                enumeration.path(),
                tag::ENUM_NAME,
            );
        }
    }

    fn package(
        &mut self,
        proto_name: &str,
        module: &ModuleName,
        files: &[FileDescriptor],
    ) -> Package {
        let mut types = Namespace::default();
        let mut constructors = Namespace::default();
        let mut messages = Vec::new();
        let mut enums = Vec::new();

        for file in files {
            for enumeration in all_enums(file) {
                if let Some(built) =
                    self.enumeration(file, &enumeration, &mut types, &mut constructors)
                {
                    enums.push(built);
                }
            }
            for message in all_messages(file) {
                if let Some(built) = self.message(file, &message, &mut types, &mut constructors) {
                    messages.push(built);
                }
            }
        }

        self.check_codec_names(proto_name, &types, &messages, &enums);
        self.check_registry_codec_names(proto_name, &types, &messages, files);
        self.check_maybe_codec_names(proto_name, &types, &enums, |name| {
            codecs::reaches_any(&messages, files, name)
        });

        let mut services = Vec::new();
        for file in files {
            for service in file.services() {
                let full_name = service.full_name();
                let service_module = match self.renames.get(full_name) {
                    Some(given) => {
                        let segments = [module.segments(), std::slice::from_ref(given)].concat();
                        ModuleName::new(segments).ok_or(NameError::Empty)
                    }
                    None => naming::service_module(module, service.name()),
                };
                let service_module = match service_module {
                    Ok(service_module) => {
                        let what = format!("service `{full_name}`");
                        let origin = self.origin(
                            file,
                            service.path(),
                            tag::SERVICE_NAME,
                            what,
                            Some(full_name),
                        );
                        self.claim_module(&service_module, origin, full_name);
                        Some(service_module)
                    }
                    Err(_) => {
                        let path = [service.path(), &[tag::SERVICE_NAME]].concat();
                        let site = self.site(file, &path, "this name".into());
                        self.diagnostics.push(Problem::invalid_service(
                            full_name,
                            site,
                            &self.spelling.rename(full_name),
                        ));
                        None
                    }
                };
                let codec: Codec = self.setting(full_name, proto_name, None);
                let mut values = ServiceValues::default();
                let mut methods = Vec::new();
                for method in service.methods() {
                    if let Some(built) = self.method(file, &method, codec, &mut values) {
                        methods.push(built);
                    }
                }
                let deprecated = service
                    .service_descriptor_proto()
                    .options
                    .as_ref()
                    .is_some_and(|options| options.deprecated());
                let doc = self.doc(
                    file,
                    service.path(),
                    declaration::service(&service),
                    deprecated,
                );
                if let Some(module) = service_module {
                    services.push(Service {
                        proto_full_name: full_name.to_owned(),
                        module,
                        methods,
                        doc,
                        codec,
                    });
                }
            }
        }

        let mut comments = Vec::new();
        for file in files {
            if let Some(comment) = self.package_comment(file)
                && !comments.contains(&comment)
            {
                comments.push(comment);
            }
        }

        Package {
            proto_name: proto_name.to_owned(),
            module: module.clone(),
            files: files.iter().map(|file| file.name().to_owned()).collect(),
            comments,
            messages,
            enums,
            services,
        }
    }

    /// A `types::deep_nesting` warning when the longest chain of messages
    /// of `packages` (built from `pool`) is longer than the runtime's read
    /// limit ([`nesting::longest`]), saying whether a read counts its
    /// messages: those that nest ([`Counted`]), a prefix of the chain, since
    /// a message holding one that nests nests too.
    fn check_nesting(&mut self, pool: &DescriptorPool, packages: &[Package]) {
        let Some(chain) = nesting::longest(packages) else {
            return;
        };
        if chain.messages.len() <= nesting::LIMIT {
            return;
        }
        let site = pool.get_message_by_name(&chain.messages[0]).map(|message| {
            let path = [message.path(), &[tag::MESSAGE_NAME]].concat();
            self.site(
                &message.parent_file(),
                &path,
                "the chain starts here".into(),
            )
        });
        let nests = Counted::of(packages);
        let counted = chain
            .messages
            .iter()
            .take_while(|name| nests.message(name))
            .count();
        self.diagnostics.push(Problem::deep_nesting(
            &chain.messages,
            chain.recursive.as_deref(),
            counted,
            nesting::LIMIT,
            site,
        ));
    }

    /// The Elm value of `field`'s descriptor in its message's descriptor
    /// module, as [`Builder::message`] declares it and a route names it: a
    /// oneof member's [`naming::member_value_name`], any other field's
    /// record field name, renamed or derived, as
    /// [`naming::field_value_name`] escapes it.
    fn field_value(&self, field: &FieldDescriptor) -> Result<String, NameError> {
        let member = field
            .containing_oneof()
            .is_some_and(|oneof| !oneof.is_synthetic());
        if member {
            return naming::member_value_name(field.name());
        }
        let elm_name = match self.renames.get(field.full_name()) {
            Some(given) => given.clone(),
            None => naming::field_name(field.name())?,
        };
        Ok(naming::field_value_name(&elm_name))
    }

    /// A unary method, named and with its types resolved; `None` after
    /// reporting why it has no Elm form. Its call's and its descriptor's
    /// Elm values are claimed in `values`, the namespace of its service's
    /// module, and its route functions' too when `codec`, its service's,
    /// gives it routes.
    fn method(
        &mut self,
        file: &FileDescriptor,
        method: &MethodDescriptor,
        codec: Codec,
        values: &mut ServiceValues,
    ) -> Option<Method> {
        let full_name = method.full_name();
        let path = method.path();
        let streaming = match (method.is_client_streaming(), method.is_server_streaming()) {
            (false, false) => None,
            (true, false) => Some(("client", tag::METHOD_CLIENT_STREAMING)),
            (false, true) => Some(("server", tag::METHOD_SERVER_STREAMING)),
            (true, true) => Some(("bidirectional", tag::METHOD_CLIENT_STREAMING)),
        };
        let streaming_methods: StreamingMethods = self.method_setting(file, method);
        let unbound_methods: UnboundMethods = self.method_setting(file, method);
        if let Some((which, stream_tag)) = streaming {
            let site = self.site(file, &[path, &[stream_tag]].concat(), "streams here".into());
            self.diagnostics.push(match streaming_methods {
                StreamingMethods::Error => {
                    Problem::streaming(full_name, which, site, self.spelling)
                }
                StreamingMethods::Skip => {
                    Problem::streaming_skipped(full_name, which, site, self.spelling)
                }
            });
            return None;
        }

        let input = self.resolve_type(
            file,
            &Referrer::Request(full_name.to_owned()),
            &[path, &[tag::METHOD_INPUT]].concat(),
            Kind::Message(method.input()),
        );
        let output = self.resolve_type(
            file,
            &Referrer::Response(full_name.to_owned()),
            &[path, &[tag::METHOD_OUTPUT]].concat(),
            Kind::Message(method.output()),
        );

        let elm_name = match self.renames.get(full_name) {
            Some(given) => Ok(given.clone()),
            None => naming::method_name(method.name()),
        };
        let elm_name = match elm_name {
            Ok(name) => name,
            Err(error) => {
                let converted = match error {
                    NameError::WrongStart { converted } => converted,
                    _ => String::new(),
                };
                let site = self.site(
                    file,
                    &[path, &[tag::METHOD_NAME]].concat(),
                    "this name".into(),
                );
                self.diagnostics.push(Problem::invalid_method(
                    full_name,
                    &converted,
                    site,
                    &self.spelling.rename(full_name),
                ));
                return None;
            }
        };
        let http = http_rule(method);
        let routes = match &http {
            Some(rule) => self.routes(file, method, rule)?,
            None => Vec::new(),
        };
        let deprecated = method
            .method_descriptor_proto()
            .options
            .as_ref()
            .is_some_and(|options| options.deprecated());
        let doc = self.doc(file, path, declaration::method(method), deprecated);
        let built = Method {
            proto_name: method.name().to_owned(),
            elm_name,
            input: input?,
            output: output?,
            idempotency: idempotency(method),
            http,
            unbound_methods,
            routes,
            doc,
        };

        let service = method.parent_service();
        let what = format!("method `{full_name}`");
        let origin = self.origin(file, path, tag::METHOD_NAME, what, Some(full_name));
        if let Some(Clash {
            first,
            second,
            rename,
            renamed,
        }) = values.names.claim(&built.elm_name, origin)
        {
            let problem = if values.descriptors.contains(&built.elm_name) {
                Problem::descriptor_collision
            } else if values.routes.contains(&built.elm_name) {
                Problem::route_collision
            } else {
                Problem::value_collision
            };
            self.diagnostics.push(problem(
                service.full_name(),
                &built.elm_name,
                first,
                second,
                &self.rename_of(rename.as_deref()),
                self.renamed_by(renamed.as_ref()).as_deref(),
            ));
        } else {
            // A call that clashes with another call has a descriptor that
            // clashes with the other's too; that is one problem, reported.
            let descriptor = built.descriptor_name();
            let what = format!("the descriptor of method `{full_name}`");
            let origin = self.origin(file, path, tag::METHOD_NAME, what, Some(full_name));
            if let Some(Clash {
                first,
                second,
                rename,
                renamed,
            }) = values.names.claim(&descriptor, origin)
            {
                self.diagnostics.push(Problem::descriptor_collision(
                    service.full_name(),
                    &descriptor,
                    first,
                    second,
                    &self.rename_of(rename.as_deref()),
                    self.renamed_by(renamed.as_ref()).as_deref(),
                ));
            }
            values.descriptors.insert(descriptor);
            // A route takes the request's JSON: a method whose calls carry
            // protobuf binary alone has no route functions.
            let routes = if codec.json() { built.routes.len() } else { 0 };
            for index in 0..routes {
                let route = crate::naming::route_name(&built.elm_name, index);
                let what = format!("route function {index} of method `{full_name}`");
                let origin = self.origin(file, path, tag::METHOD_NAME, what, Some(full_name));
                if let Some(Clash {
                    first,
                    second,
                    rename,
                    renamed,
                }) = values.names.claim(&route, origin)
                {
                    self.diagnostics.push(Problem::route_collision(
                        service.full_name(),
                        &route,
                        first,
                        second,
                        &self.rename_of(rename.as_deref()),
                        self.renamed_by(renamed.as_ref()).as_deref(),
                    ));
                }
                values.routes.insert(route);
            }
        }
        Some(built)
    }

    /// Claims the type `name` in its package's module; `false` after
    /// reporting that another type has it.
    fn claim_type(
        &mut self,
        types: &mut Namespace,
        package: &str,
        name: &str,
        origin: Origin,
    ) -> bool {
        // Two messages clash as record constructors too, which is the same
        // mistake: this problem says so, and [`Builder::message`] leaves
        // the constructors' clash unreported.
        let records = origin.record && types.claimed.get(name).is_some_and(|first| first.record);
        if let Some(Clash {
            first,
            second,
            rename,
            renamed,
        }) = types.claim(name, origin)
        {
            self.diagnostics.push(Problem::type_collision(
                package,
                name,
                first,
                second,
                &self.rename_of(rename.as_deref()),
                records,
                self.renamed_by(renamed.as_ref()).as_deref(),
            ));
            return false;
        }
        true
    }

    /// Claims `name`, the Elm value of the descriptor of a field or oneof
    /// member of `message` in its descriptor module, for `origin`. The
    /// module also defines `descriptor` (claimed first, by the message)
    /// and [`naming::VERSION_VALUE`], which no field's value can be: a
    /// derived name ends in `_` only as an escape, and a rename never does.
    fn claim_field_value(
        &mut self,
        values: &mut Namespace,
        message: &str,
        name: &str,
        origin: Origin,
    ) {
        if let Some(Clash {
            first,
            second,
            rename,
            renamed,
        }) = values.claim(name, origin)
        {
            self.diagnostics.push(Problem::field_value_collision(
                message,
                name,
                first,
                second,
                &self.rename_of(rename.as_deref()),
                self.renamed_by(renamed.as_ref()).as_deref(),
            ));
        }
    }

    fn claim_constructor(
        &mut self,
        constructors: &mut Namespace,
        package: &str,
        name: &str,
        origin: Origin,
    ) {
        if let Some(Clash {
            first,
            second,
            rename,
            renamed,
        }) = constructors.claim(name, origin)
        {
            self.diagnostics.push(Problem::constructor_collision(
                package,
                name,
                first,
                second,
                &self.rename_of(rename.as_deref()),
                self.renamed_by(renamed.as_ref()).as_deref(),
            ));
        }
    }

    fn enumeration(
        &mut self,
        file: &FileDescriptor,
        enumeration: &EnumDescriptor,
        types: &mut Namespace,
        constructors: &mut Namespace,
    ) -> Option<Enum> {
        let elm_name = self.types.get(enumeration.full_name())?.name.clone();
        let package = file.package_name();
        let what = format!("enum `{}`", enumeration.full_name());
        let origin = self.origin(
            file,
            enumeration.path(),
            tag::ENUM_NAME,
            what.clone(),
            Some(enumeration.full_name()),
        );
        if self.claim_type(types, package, &elm_name, origin) {
            let origin = self.origin(
                file,
                enumeration.path(),
                tag::ENUM_NAME,
                what,
                Some(enumeration.full_name()),
            );
            self.claim_descriptor_module(enumeration.full_name(), &elm_name, origin);
        }

        let mut values: Vec<EnumValue> = Vec::new();
        let mut declared = Vec::new();
        let mut deprecated = Vec::new();
        let mut value_docs = Vec::new();
        for value in declared_values(enumeration) {
            declared.push(value.name().to_owned());
            let options = value.enum_value_descriptor_proto().options.as_ref();
            let is_deprecated = options.is_some_and(|options| options.deprecated());
            if is_deprecated {
                deprecated.push(value.name().to_owned());
            }
            let doc = self.doc(
                file,
                value.path(),
                declaration::enum_value(&value),
                is_deprecated,
            );
            value_docs.push((value.name().to_owned(), doc));
            // An alias joins the constructor of the first value with its
            // number and claims no name of its own.
            if let Some(first) = values.iter_mut().find(|v| v.number == value.number()) {
                first.aliases.push(value.name().to_owned());
                continue;
            }
            let elm_ctor =
                self.enum_constructor(enumeration.full_name(), &elm_name, package, value.name());
            let what = format!("enum value `{}`", value.name());
            let origin = self.origin(
                file,
                value.path(),
                tag::ENUM_VALUE_NAME,
                what,
                Some(&format!("{}.{}", enumeration.full_name(), value.name())),
            );
            self.claim_constructor(constructors, package, &elm_ctor, origin);
            values.push(EnumValue {
                proto_name: value.name().to_owned(),
                number: value.number(),
                elm_ctor,
                aliases: Vec::new(),
            });
        }
        let unknown_enums: UnknownEnums = self.setting(enumeration.full_name(), package, None);
        if unknown_enums == UnknownEnums::Keep {
            let unrecognized = naming::enum_unrecognized_constructor(&elm_name);
            let origin = self.origin(
                file,
                enumeration.path(),
                tag::ENUM_NAME,
                format!(
                    "the unrecognized constructor of enum `{}`",
                    enumeration.full_name()
                ),
                None,
            );
            if let Some(Clash {
                first,
                second,
                rename,
                renamed,
            }) = constructors.claim(&unrecognized, origin)
            {
                self.diagnostics.push(Problem::unrecognized_collision(
                    package,
                    &unrecognized,
                    first,
                    second,
                    &self.rename_of(rename.as_deref()),
                    self.renamed_by(renamed.as_ref()).as_deref(),
                ));
            }
        }
        let mut values = values.into_iter();
        // Proto3 compilers reject an enum whose first value is not 0.
        let full_name = enumeration.full_name();
        let proto_name = full_name
            .strip_prefix(package)
            .and_then(|name| name.strip_prefix('.'))
            .unwrap_or(full_name);
        let deprecated_enum = enumeration
            .enum_descriptor_proto()
            .options
            .as_ref()
            .is_some_and(|options| options.deprecated());
        let doc = self.doc(
            file,
            enumeration.path(),
            declaration::enumeration(enumeration),
            deprecated_enum,
        );
        Enum::new(
            full_name.to_owned(),
            proto_name.to_owned(),
            elm_name,
            values.next()?,
            values.collect(),
        )
        .map(|built| Enum {
            doc,
            unknown_enums,
            ..built
                .with_declaration_order(declared)
                .with_deprecated(deprecated)
                .with_value_docs(value_docs)
        })
    }

    fn message(
        &mut self,
        file: &FileDescriptor,
        message: &MessageDescriptor,
        types: &mut Namespace,
        constructors: &mut Namespace,
    ) -> Option<Message> {
        let elm_name = self.types.get(message.full_name())?.name.clone();
        let package = file.package_name();
        let full_name = message.full_name();
        let what = format!("message `{full_name}`");
        let origin = Origin {
            record: true,
            ..self.origin(
                file,
                message.path(),
                tag::MESSAGE_NAME,
                what.clone(),
                Some(full_name),
            )
        };
        let typed = self.claim_type(types, package, &elm_name, origin);
        if typed {
            let origin = self.origin(
                file,
                message.path(),
                tag::MESSAGE_NAME,
                what.clone(),
                Some(full_name),
            );
            self.claim_descriptor_module(full_name, &elm_name, origin);
        }
        let origin = Origin {
            record: true,
            ..self.origin(
                file,
                message.path(),
                tag::MESSAGE_NAME,
                what,
                Some(full_name),
            )
        };
        let partner = constructors
            .claimed
            .get(&elm_name)
            .is_some_and(|first| first.record);
        if !typed && partner {
            // The other message's: the type's problem reported it.
            constructors.claim(&elm_name, origin);
        } else {
            self.claim_constructor(constructors, package, &elm_name, origin);
        }

        // The values of the message's descriptor module: its descriptor,
        // then one per field and oneof member. No field's value can be
        // `descriptor` (`naming::field_value_name`); claiming it keeps
        // that checked.
        let mut values = Namespace::default();
        let what = format!("the descriptor of message `{full_name}`");
        let origin = self.origin(file, message.path(), tag::MESSAGE_NAME, what, None);
        values.claim(naming::DESCRIPTOR_VALUE, origin);

        let mut record = Namespace::default();
        let mut fields = Vec::new();
        let mut oneofs = Vec::new();
        let mut oneofs_seen = BTreeSet::new();

        for field in declared_fields(message) {
            if let Some(oneof) = field
                .containing_oneof()
                .filter(|oneof| !oneof.is_synthetic())
            {
                if !oneofs_seen.insert(oneof.name().to_owned()) {
                    continue;
                }
                let Some(elm_field_name) =
                    self.field_name(file, message, oneof.name(), oneof.path(), tag::ONEOF_NAME)
                else {
                    continue;
                };
                let what = format!("oneof `{}`", oneof.name());
                let origin = self.origin(
                    file,
                    oneof.path(),
                    tag::ONEOF_NAME,
                    what,
                    Some(oneof.full_name()),
                );
                if let Some(Clash {
                    first,
                    second,
                    rename,
                    renamed,
                }) = record.claim(&elm_field_name, origin)
                {
                    self.diagnostics.push(Problem::field_collision(
                        full_name,
                        &elm_field_name,
                        first,
                        second,
                        &self.rename_of(rename.as_deref()),
                        self.renamed_by(renamed.as_ref()).as_deref(),
                    ));
                }

                // A renamed oneof's type is named from its new field name.
                let type_from = self
                    .renames
                    .get(oneof.full_name())
                    .map_or(oneof.name(), String::as_str);
                let elm_type_name = naming::oneof_type_name(&elm_name, type_from);
                let unset_ctor = naming::oneof_unset_constructor(&elm_type_name);
                let what = format!("oneof `{}` of `{full_name}`", oneof.name());
                let origin = self.origin(
                    file,
                    oneof.path(),
                    tag::ONEOF_NAME,
                    what.clone(),
                    Some(oneof.full_name()),
                );
                self.claim_type(types, package, &elm_type_name, origin);
                let origin = self.origin(
                    file,
                    oneof.path(),
                    tag::ONEOF_NAME,
                    format!("the unset case of {what}"),
                    Some(oneof.full_name()),
                );
                self.claim_constructor(constructors, package, &unset_ctor, origin);

                // prost-reflect lists a oneof's members in declaration
                // order, so the variants follow the file as the fields do.
                let mut variants = Vec::new();
                for member in oneof.fields() {
                    let elm_ctor = match self.renames.get(member.full_name()) {
                        Some(given) => given.clone(),
                        None => naming::oneof_variant_constructor(&elm_type_name, member.name()),
                    };
                    let what = format!("oneof field `{}` of `{full_name}`", member.name());
                    let origin = self.origin(
                        file,
                        member.path(),
                        tag::FIELD_NAME,
                        what,
                        Some(member.full_name()),
                    );
                    self.claim_constructor(constructors, package, &elm_ctor, origin);
                    let elm_name = match self.field_value(&member) {
                        Ok(name) => name,
                        Err(error) => {
                            let converted = match error {
                                NameError::WrongStart { converted } => converted,
                                _ => String::new(),
                            };
                            let path = [member.path(), &[tag::FIELD_NAME]].concat();
                            let site = self.site(file, &path, "this name".into());
                            self.diagnostics.push(Problem::invalid_member_value(
                                full_name,
                                member.name(),
                                &converted,
                                site,
                            ));
                            continue;
                        }
                    };
                    let what = format!("oneof field `{}`", member.name());
                    let origin = self.origin(file, member.path(), tag::FIELD_NAME, what, None);
                    self.claim_field_value(&mut values, full_name, &elm_name, origin);
                    if let Some(ty) = self.resolve(file, message, &member, member.kind()) {
                        let holding = self.holding_of(&member, &ty);
                        let annotations = annotations(&member);
                        let doc = self.field_doc(file, &member, &annotations);
                        variants.push(OneofVariant {
                            proto_name: member.name().to_owned(),
                            json_name: member.json_name().to_owned(),
                            number: member.number(),
                            elm_ctor,
                            elm_name,
                            ty,
                            cyclic: false,
                            holding,
                            annotations,
                            doc,
                        });
                    }
                }
                let doc = self.doc(file, oneof.path(), declaration::oneof(&oneof), false);
                oneofs.push(Oneof {
                    proto_name: oneof.name().to_owned(),
                    elm_field_name,
                    elm_type_name,
                    unset_ctor,
                    position: fields.len(),
                    variants,
                    doc,
                });
                continue;
            }

            let Some(elm_field_name) =
                self.field_name(file, message, field.name(), field.path(), tag::FIELD_NAME)
            else {
                continue;
            };
            let what = format!("field `{}`", field.name());
            let origin = self.origin(
                file,
                field.path(),
                tag::FIELD_NAME,
                what.clone(),
                Some(field.full_name()),
            );
            if let Some(Clash {
                first,
                second,
                rename,
                renamed,
            }) = record.claim(&elm_field_name, origin)
            {
                self.diagnostics.push(Problem::field_collision(
                    full_name,
                    &elm_field_name,
                    first,
                    second,
                    &self.rename_of(rename.as_deref()),
                    self.renamed_by(renamed.as_ref()).as_deref(),
                ));
            } else {
                // Two record fields of one name were reported as such; their
                // descriptor values clash too, which is the same problem.
                // The record field's name was found, so its value is too.
                if let Ok(value) = self.field_value(&field) {
                    let origin = self.origin(
                        file,
                        field.path(),
                        tag::FIELD_NAME,
                        what,
                        Some(field.full_name()),
                    );
                    self.claim_field_value(&mut values, full_name, &value, origin);
                }
            }
            if let Some((cardinality, ty)) = self.field_type(file, message, &field) {
                let holding = self.holding_of(&field, &ty);
                let annotations = annotations(&field);
                let doc = self.field_doc(file, &field, &annotations);
                fields.push(Field {
                    proto_name: field.name().to_owned(),
                    json_name: field.json_name().to_owned(),
                    number: field.number(),
                    elm_name: elm_field_name,
                    cardinality,
                    ty,
                    cyclic: false,
                    recursive: false,
                    holding,
                    unpacked: unpacked(&field),
                    annotations,
                    doc,
                });
            }
        }

        let deprecated = message
            .descriptor_proto()
            .options
            .as_ref()
            .is_some_and(|options| options.deprecated());
        let doc = self.doc(
            file,
            message.path(),
            declaration::message(message),
            deprecated,
        );
        Some(Message {
            proto_full_name: full_name.to_owned(),
            elm_name,
            fields,
            oneofs,
            wrapper: None,
            recursive: false,
            unknown_fields: self.setting(full_name, package, None),
            doc,
        })
    }

    /// How `field`, whose values are of type `ty`, holds the scalars the
    /// options govern: each option resolved for it, `int64` with its
    /// `jstype`. `bytes` has no proto annotation.
    fn holding_of(&mut self, field: &FieldDescriptor, ty: &TypeRef) -> Holding {
        Holding {
            int64: self.field_setting(field, ty, jstype(field).int64()),
            bytes: self.field_setting(field, ty, None),
        }
    }

    /// The Elm record field name for a field or oneof, or `None` after
    /// reporting why there is none.
    fn field_name(
        &mut self,
        file: &FileDescriptor,
        message: &MessageDescriptor,
        proto_name: &str,
        element: &[i32],
        name_tag: i32,
    ) -> Option<String> {
        let renamed = self
            .renames
            .get(&format!("{}.{proto_name}", message.full_name()));
        let name = match renamed {
            Some(given) => Ok(given.clone()),
            None => naming::field_name(proto_name),
        };
        match name {
            Ok(name) => Some(name),
            Err(error) => {
                let converted = match error {
                    NameError::WrongStart { converted } => converted,
                    _ => String::new(),
                };
                let path = [element, &[name_tag]].concat();
                let site = self.site(file, &path, "this name".into());
                self.diagnostics.push(Problem::invalid_field(
                    message.full_name(),
                    proto_name,
                    &converted,
                    site,
                    &self
                        .spelling
                        .rename(&format!("{}.{proto_name}", message.full_name())),
                ));
                None
            }
        }
    }

    fn field_type(
        &mut self,
        file: &FileDescriptor,
        message: &MessageDescriptor,
        field: &FieldDescriptor,
    ) -> Option<(Cardinality, TypeRef)> {
        if field.is_map() {
            let Kind::Message(entry) = field.kind() else {
                return None;
            };
            let key_kind = entry.map_entry_key_field().kind();
            let key = map_key(&key_kind)?;
            let value = entry.map_entry_value_field();
            let ty = self.resolve(file, message, field, value.kind())?;
            return Some((Cardinality::Map(key), ty));
        }
        let cardinality = if field.is_list() {
            Cardinality::Repeated
        } else if field.field_descriptor_proto().proto3_optional() {
            Cardinality::Optional
        } else {
            Cardinality::Singular
        };
        let ty = self.resolve(file, message, field, field.kind())?;
        Some((cardinality, ty))
    }

    /// The type of `kind`, the value type of `field`; `None` after
    /// reporting why it has no Elm form.
    fn resolve(
        &mut self,
        file: &FileDescriptor,
        message: &MessageDescriptor,
        field: &FieldDescriptor,
        kind: Kind,
    ) -> Option<TypeRef> {
        let referrer = Referrer::Field {
            message: message.full_name().to_owned(),
            field: field.name().to_owned(),
        };
        let type_path = [field.path(), &[tag::FIELD_TYPE_NAME]].concat();
        self.resolve_type(file, &referrer, &type_path, kind)
    }

    /// The type of `kind`, which `referrer` refers to at `type_path` of
    /// `file`; `None` after reporting why it has no Elm form.
    fn resolve_type(
        &mut self,
        file: &FileDescriptor,
        referrer: &Referrer,
        type_path: &[i32],
        kind: Kind,
    ) -> Option<TypeRef> {
        // For an enum, the name of its zero value.
        let (full_name, package, defining_file, enum_zero) = match kind {
            Kind::Double => return Some(TypeRef::Scalar(ScalarKind::Double)),
            Kind::Float => return Some(TypeRef::Scalar(ScalarKind::Float)),
            Kind::Int32 => return Some(TypeRef::Scalar(ScalarKind::Int32)),
            Kind::Int64 => return Some(TypeRef::Scalar(ScalarKind::Int64)),
            Kind::Uint32 => return Some(TypeRef::Scalar(ScalarKind::UInt32)),
            Kind::Uint64 => return Some(TypeRef::Scalar(ScalarKind::UInt64)),
            Kind::Sint32 => return Some(TypeRef::Scalar(ScalarKind::SInt32)),
            Kind::Sint64 => return Some(TypeRef::Scalar(ScalarKind::SInt64)),
            Kind::Fixed32 => return Some(TypeRef::Scalar(ScalarKind::Fixed32)),
            Kind::Fixed64 => return Some(TypeRef::Scalar(ScalarKind::Fixed64)),
            Kind::Sfixed32 => return Some(TypeRef::Scalar(ScalarKind::SFixed32)),
            Kind::Sfixed64 => return Some(TypeRef::Scalar(ScalarKind::SFixed64)),
            Kind::Bool => return Some(TypeRef::Scalar(ScalarKind::Bool)),
            Kind::String => return Some(TypeRef::Scalar(ScalarKind::String)),
            Kind::Bytes => return Some(TypeRef::Scalar(ScalarKind::Bytes)),
            Kind::Message(target) => (
                target.full_name().to_owned(),
                target.package_name().to_owned(),
                target.parent_file().name().to_owned(),
                None,
            ),
            Kind::Enum(target) => {
                // Proto3 compilers reject an enum without values.
                let zero = declared_values(&target).first()?.name().to_owned();
                (
                    target.full_name().to_owned(),
                    target.package_name().to_owned(),
                    target.parent_file().name().to_owned(),
                    Some(zero),
                )
            }
        };
        let is_message = enum_zero.is_none();

        if package == WELL_KNOWN_PACKAGE {
            let name = full_name
                .strip_prefix("google.protobuf.")
                .unwrap_or(&full_name);
            if let Some(well_known) =
                WellKnown::from_name(name).filter(|known| known.is_enum() != is_message)
            {
                return Some(TypeRef::WellKnown(well_known));
            }
            let site = self.site(file, type_path, format!("`{full_name}` here"));
            self.diagnostics
                .push(Problem::unsupported_well_known(referrer, &full_name, site));
            return None;
        }

        if !self.generated.contains(&package) {
            let site = self.site(file, type_path, format!("`{package}` is not generated"));
            self.diagnostics.push(Problem::not_generated(
                referrer,
                &full_name,
                &package,
                &defining_file,
                site,
            ));
            return None;
        }

        // A type in a generated package with no name, or whose package has
        // no module name, was reported already.
        let name = self.types.get(&full_name)?.clone();
        let zero_ctor = enum_zero
            .map(|zero_value| self.enum_constructor(&full_name, &name.name, &package, &zero_value));
        let site = self.site(
            file,
            type_path,
            format!("`{}` refers to `{package}` here", file.package_name()),
        );
        self.references.push(Reference {
            from_package: file.package_name().to_owned(),
            to_package: package,
            site,
        });
        Some(match zero_ctor {
            None => TypeRef::Message(name),
            Some(zero_ctor) => TypeRef::Enum { zero_ctor, name },
        })
    }

    /// Reports every cycle of references between generated packages.
    fn check_import_cycles(&mut self, by_package: &BTreeMap<String, Vec<FileDescriptor>>) {
        let names: Vec<&String> = self.modules.keys().collect();
        let position: HashMap<&str, usize> = names
            .iter()
            .enumerate()
            .map(|(i, name)| (name.as_str(), i))
            .collect();
        let mut edges = vec![BTreeSet::new(); names.len()];
        let mut first_site: HashMap<(usize, usize), &Site> = HashMap::new();
        for reference in &self.references {
            let Some(&from) = position.get(reference.from_package.as_str()) else {
                continue;
            };
            let Some(&to) = position.get(reference.to_package.as_str()) else {
                continue;
            };
            if from != to {
                edges[from].insert(to);
                first_site.entry((from, to)).or_insert(&reference.site);
            }
        }
        let edges: Vec<Vec<usize>> = edges
            .into_iter()
            .map(|set| set.into_iter().collect())
            .collect();
        let mut components: Vec<Vec<usize>> = strongly_connected(&edges)
            .into_iter()
            .filter(|component| component.len() > 1)
            .collect();
        components.sort();
        let mut problems = Vec::new();
        for component in components {
            let cycle: Vec<(String, Vec<String>)> = component
                .iter()
                .map(|&i| {
                    let files = by_package[names[i]]
                        .iter()
                        .map(|file| file.name().to_owned())
                        .collect();
                    (names[i].clone(), files)
                })
                .collect();
            let sites = component
                .iter()
                .filter_map(|&from| {
                    edges[from]
                        .iter()
                        .find(|to| component.contains(to))
                        .and_then(|&to| first_site.get(&(from, to)))
                        .map(|&site| site.clone())
                })
                .collect();
            problems.push(Problem::import_cycle(&cycle, sites));
        }
        for problem in problems {
            self.diagnostics.push(problem);
        }
    }
}
