//! Checking an option's targets (design §6) against the descriptors before
//! anything is built, and resolving the option for each element it is a
//! property of as that element is built.
//! A target is matched as a `rename` is (`renames.rs`): by the same
//! resolution of a proto full name (`ir/rename.rs`), reaching only the
//! generated packages. A package target names a generated package
//! exactly; a wildcard, `notes.*`, matches when a generated package is
//! below its prefix.

use std::collections::{BTreeMap, BTreeSet};

use prost_reflect::{
    DescriptorPool, FieldDescriptor, FileDescriptor, Kind, MessageDescriptor, MethodDescriptor,
};

use super::Builder;
use crate::diagnostics::{Instead, Problem, closest, tag};
use crate::ir::rename::{self, Role};
use crate::ir::{Holding, TypeRef};
use crate::options::{
    Bytes, Codec, Int64, StreamingMethods, TargetKind, Targetable, Targeted, UnboundMethods,
    UnknownEnums, UnknownFields, wildcard,
};

/// Whether the package `package` is below `name` by its name: whether it
/// extends `name` by one or more whole dot-separated parts. `notes.v1` is
/// below `notes`; `notes` and `notesy` are not.
fn below(package: &str, name: &str) -> bool {
    package
        .strip_prefix(name)
        .is_some_and(|rest| rest.starts_with('.'))
}

/// The kind of target an element of `role` is, if it can be one.
fn kind_of(role: Role) -> Option<TargetKind> {
    match role {
        Role::Package => Some(TargetKind::Package),
        Role::Service => Some(TargetKind::Service),
        Role::Method => Some(TargetKind::Method),
        Role::Message => Some(TargetKind::Message),
        Role::Enum => Some(TargetKind::Enum),
        Role::Field | Role::OneofMember => Some(TargetKind::Field),
        Role::Oneof | Role::EnumValue | Role::EnumAlias => None,
    }
}

/// The kind of element that holds an element of `role`, when it is a
/// member of one: a message holds its fields and oneofs, an enum its
/// values, a service its methods.
fn holder_of(role: Role) -> Option<TargetKind> {
    match role {
        Role::Field | Role::OneofMember | Role::Oneof => Some(TargetKind::Message),
        Role::EnumValue | Role::EnumAlias => Some(TargetKind::Enum),
        Role::Method => Some(TargetKind::Service),
        Role::Package | Role::Service | Role::Message | Role::Enum => None,
    }
}

/// The kinds an option takes, as alternatives: "field, message or
/// package".
fn kinds<T: Targetable>() -> String {
    let nouns: Vec<&str> = T::KINDS.iter().map(|kind| kind.noun()).collect();
    match nouns.as_slice() {
        [] => String::new(),
        [only] => (*only).to_owned(),
        [init @ .., last] => format!("{} or {last}", init.join(", ")),
    }
}

impl Builder {
    /// Checks every target of `option` against what it names among the
    /// packages of `by_package`, reporting each that names nothing
    /// generated or names a kind of element the option does not take.
    pub(super) fn check_targets<T: Targetable>(
        &mut self,
        pool: &DescriptorPool,
        option: &Targeted<T>,
        by_package: &BTreeMap<String, Vec<FileDescriptor>>,
    ) {
        for (name, value) in option.targets() {
            if let Some(prefix) = wildcard(name) {
                match self.wildcard_problem(pool, name, prefix, *value, by_package) {
                    Some(problem) => self.diagnostics.push(problem),
                    None if !T::KINDS.contains(&TargetKind::Package) => {
                        self.diagnostics.push(Problem::invalid_target_kind(
                            T::KEY,
                            name,
                            "a wildcard over packages",
                            &kinds::<T>(),
                            None,
                            None,
                            self.spelling,
                        ));
                    }
                    None => {}
                }
                continue;
            }
            let (role, site) = match rename::resolve(pool, name) {
                Some(target) if target.role == Role::Package && by_package.contains_key(name) => {
                    (Role::Package, None)
                }
                Some(target)
                    if target.role != Role::Package && by_package.contains_key(&target.package) =>
                {
                    let label = format!("the {} here", target.role.noun());
                    let site = self.site(&target.file, &target.path, label);
                    (target.role, Some(site))
                }
                _ => {
                    let problem = self.unknown_target(pool, name, *value, by_package);
                    self.diagnostics.push(problem);
                    continue;
                }
            };
            if !kind_of(role).is_some_and(|kind| T::KINDS.contains(&kind)) {
                let suggestion = Suggestion::of::<T>(pool, name, role, by_package);
                self.diagnostics.push(Problem::invalid_target_kind(
                    T::KEY,
                    name,
                    role.what(),
                    &kinds::<T>(),
                    suggestion.as_ref().map(|it| it.instead(*value)),
                    site,
                    self.spelling,
                ));
            }
        }
    }

    /// The problem with the wildcard target `name`, of prefix `prefix`
    /// and giving `value`, if it covers no generated package: that its
    /// prefix is an element but a package, that the packages below its
    /// prefix are not generated, that it leaves out the generated package
    /// its prefix names, or else what [`Self::unknown_target`] says.
    fn wildcard_problem<T: Targetable>(
        &mut self,
        pool: &DescriptorPool,
        name: &str,
        prefix: &str,
        value: T,
        by_package: &BTreeMap<String, Vec<FileDescriptor>>,
    ) -> Option<Problem> {
        if by_package.keys().any(|package| below(package, prefix)) {
            return None;
        }
        if let Some(target) = rename::resolve(pool, prefix)
            && target.role != Role::Package
        {
            let after = Some((prefix, target.role.what()));
            let problem =
                Problem::wildcard_form(T::KEY, name, value.written(), after, self.spelling);
            return Some(problem);
        }
        let mut lower: Vec<FileDescriptor> = pool
            .files()
            .filter(|file| below(file.package_name(), prefix))
            .collect();
        lower.sort_by(|a, b| (a.package_name(), a.name()).cmp(&(b.package_name(), b.name())));
        if let Some(file) = lower.first() {
            return Some(Problem::target_not_generated(
                T::KEY,
                name,
                name,
                "a wildcard",
                file.package_name(),
                file.name(),
            ));
        }
        if by_package.contains_key(prefix) {
            let packages: Vec<String> = by_package.keys().cloned().collect();
            return Some(Problem::empty_wildcard(
                T::KEY,
                name,
                prefix,
                value.written(),
                &packages,
                self.spelling,
            ));
        }
        Some(self.unknown_target(pool, name, value, by_package))
    }

    /// The problem with the target `name`, giving `value`, which names
    /// nothing generated: what it names in a package that is not
    /// generated, if it or a prefix of it names anything there, or else
    /// that it names nothing, with the packages below it by name when it
    /// is a prefix of theirs, or the generated name it most nearly spells.
    fn unknown_target<T: Targetable>(
        &mut self,
        pool: &DescriptorPool,
        name: &str,
        value: T,
        by_package: &BTreeMap<String, Vec<FileDescriptor>>,
    ) -> Problem {
        if let Some((element, target)) = rename::resolve_prefix(pool, name)
            && !by_package.contains_key(&target.package)
        {
            return Problem::target_not_generated(
                T::KEY,
                name,
                &element,
                target.role.what(),
                &target.package,
                target.file.name(),
            );
        }
        // A map field's entry message is protobuf's, not one elm-connect
        // generates: a map is a `Dict` in its message's record.
        if let Some(entry) = pool.get_message_by_name(name)
            && entry.is_map_entry()
            && let Some(holder) = entry.parent_message()
            && let Some(map) = holder
                .fields()
                .find(|field| field.is_map() && field.kind().as_message() == Some(&entry))
        {
            let instead = if T::KINDS.contains(&TargetKind::Field) {
                Some((map.full_name().to_owned(), "map field"))
            } else if T::KINDS.contains(&TargetKind::Message) {
                Some((holder.full_name().to_owned(), "message that holds it"))
            } else if T::KINDS.contains(&TargetKind::Enum) {
                held_enum(&map).map(|held| (held, "enum of its values"))
            } else {
                None
            };
            return Problem::map_entry_target(
                T::KEY,
                name,
                map.full_name(),
                instead.as_ref().map(|(name, noun)| (name.as_str(), *noun)),
                value.written(),
                self.spelling,
            );
        }
        let lower: BTreeSet<String> = pool
            .files()
            .map(|file| file.package_name().to_owned())
            .filter(|package| below(package, name))
            .collect();
        let lower: Vec<&str> = lower.iter().map(String::as_str).collect();
        let names = rename::names(by_package.values().flatten());
        let suggestion = if lower.is_empty() {
            closest(name, names.iter().map(String::as_str))
        } else {
            None
        };
        let packages: Vec<String> = by_package.keys().cloned().collect();
        Problem::unknown_target(
            T::KEY,
            name,
            value.written(),
            &kinds::<T>(),
            T::ELEMENT,
            &packages,
            &lower,
            suggestion.as_deref(),
            self.spelling,
        )
    }

    /// The value of the option `T` for the element of the kind
    /// [`Targetable::ELEMENT`] whose proto full name is `name`, declared in
    /// the package `package`, with `annotation` its proto annotation for
    /// the option, if it has one: the most specific setting covering it
    /// ([`Targeted::resolve`]). Every option resolves its elements here.
    pub(super) fn setting<T: ElementOption>(
        &self,
        name: &str,
        package: &str,
        annotation: Option<T>,
    ) -> T {
        T::option(self).resolve(name, package, annotation)
    }

    /// The value of the option `T` for `field`, whose values are of type
    /// `ty` and whose proto annotation for the option is `annotation`
    /// ([`Self::setting`]). A target naming the field is reported when
    /// the option does not change the field's generated code
    /// ([`changes`]).
    pub(super) fn field_setting<T: FieldOption>(
        &mut self,
        field: &FieldDescriptor,
        ty: &TypeRef,
        annotation: Option<T>,
    ) -> T {
        let file = field.parent_file();
        let value = self.setting(field.full_name(), file.package_name(), annotation);
        if let Some(given) = T::option(self).targets().get(field.full_name()).copied()
            && !changes::<T>(ty)
        {
            let path = [field.path(), &[tag::FIELD_NAME]].concat();
            let site = self.site(&field.parent_file(), &path, "the field here".into());
            self.diagnostics.push(Problem::inapplicable_target(
                T::KEY,
                field.full_name(),
                given.written(),
                T::VALUES,
                &kinds::<T>(),
                site,
                self.spelling,
            ));
        }
        value
    }

    /// The value of the option `T` for `method`, declared in `file`
    /// ([`Self::setting`]). A target naming the method is reported when
    /// the option says nothing about it ([`MethodOption::applies`]).
    pub(super) fn method_setting<T: MethodOption>(
        &mut self,
        file: &FileDescriptor,
        method: &MethodDescriptor,
    ) -> T {
        let value = self.setting(method.full_name(), file.package_name(), None);
        if let Some(given) = T::option(self).targets().get(method.full_name()).copied()
            && !T::applies(method)
        {
            let path = [method.path(), &[tag::METHOD_NAME]].concat();
            let site = self.site(file, &path, "the method here".into());
            self.diagnostics.push(Problem::inapplicable_method_target(
                T::KEY,
                method.full_name(),
                given.written(),
                T::IS,
                T::DECIDES,
                T::BECAUSE,
                T::MEANT,
                site,
                self.spelling,
            ));
        }
        value
    }
}

/// What to name in place of a target that names a kind of element its
/// option does not take, when that is plain: the element holding it, when
/// that is what the option is a property of (a message for a field, under
/// an option of messages; an enum for an enum value, under an option of
/// enums); for an option of enums, the enum a field holds or the enums a
/// message nests; and for an option of methods, the methods that take or
/// return a message.
enum Suggestion {
    /// The full name of the element holding the one named.
    Holder(String),
    /// The full name of the element the field named holds.
    Held(String),
    /// The full name of the first element the one named nests, and how
    /// many it nests.
    Nested(String, usize),
    /// The full name of the first generated method that takes or returns
    /// the message named, and how many do.
    Using(String, usize),
}

impl Suggestion {
    /// The suggestion for the target `name` of the option `T`, which names
    /// an element of `role`, among the packages of `by_package`.
    fn of<T: Targetable>(
        pool: &DescriptorPool,
        name: &str,
        role: Role,
        by_package: &BTreeMap<String, Vec<FileDescriptor>>,
    ) -> Option<Self> {
        if holder_of(role) == Some(T::ELEMENT) {
            return name
                .rsplit_once('.')
                .map(|(outer, _)| Suggestion::Holder(outer.to_owned()));
        }
        if T::ELEMENT == TargetKind::Method && role == Role::Message {
            let using: Vec<String> = by_package
                .values()
                .flatten()
                .flat_map(|file| file.services())
                .flat_map(|service| service.methods().collect::<Vec<_>>())
                .filter(|method| {
                    method.input().full_name() == name || method.output().full_name() == name
                })
                .map(|method| method.full_name().to_owned())
                .collect();
            let first = using.first()?.clone();
            return Some(Suggestion::Using(first, using.len()));
        }
        if T::ELEMENT != TargetKind::Enum {
            return None;
        }
        match role {
            Role::Field | Role::OneofMember => {
                let (message, field) = name.rsplit_once('.')?;
                let field = pool
                    .get_message_by_name(message)?
                    .get_field_by_name(field)?;
                held_enum(&field).map(Suggestion::Held)
            }
            Role::Message => {
                let nested = nested_enums(&pool.get_message_by_name(name)?);
                let first = nested.first()?.clone();
                Some(Suggestion::Nested(first, nested.len()))
            }
            _ => None,
        }
    }

    /// The suggestion as the problem takes it, for the option `T` and the
    /// value `value` the target gave.
    fn instead<T: Targetable>(&self, value: T) -> Instead<'_> {
        let noun = T::ELEMENT.noun();
        let value = value.written();
        match self {
            Suggestion::Holder(element) => Instead::Holder {
                element,
                noun,
                value,
            },
            Suggestion::Held(element) => Instead::Held {
                element,
                noun,
                value,
            },
            Suggestion::Nested(first, count) => Instead::Nested {
                first,
                count: *count,
                noun,
            },
            Suggestion::Using(first, count) => Instead::Using {
                first,
                count: *count,
                noun,
            },
        }
    }
}

/// The full name of the enum `field` holds: its type, or for a map field
/// its values' type.
fn held_enum(field: &FieldDescriptor) -> Option<String> {
    let kind = if field.is_map() {
        match field.kind() {
            Kind::Message(entry) => entry.map_entry_value_field().kind(),
            other => other,
        }
    } else {
        field.kind()
    };
    kind.as_enum().map(|held| held.full_name().to_owned())
}

/// The full names of the enums `message` nests, at any depth, each
/// message's own before those of the messages nested in it, in
/// declaration order.
fn nested_enums(message: &MessageDescriptor) -> Vec<String> {
    message
        .child_enums()
        .map(|nested| nested.full_name().to_owned())
        .chain(
            message
                .child_messages()
                .filter(|child| !child.is_map_entry())
                .flat_map(|child| nested_enums(&child)),
        )
        .collect()
}

/// An option that takes targets, as the builder was given it, so that
/// [`Builder::setting`] resolves it for each element it is a property of.
pub(super) trait ElementOption: Targetable {
    /// The option as the builder was given it.
    fn option(builder: &Builder) -> &Targeted<Self>;
}

/// An option of fields that decides how a field holds its values, so that
/// the IR resolves it for each field into the field's [`Holding`].
pub(super) trait FieldOption: ElementOption {
    /// `holding` with the option's value `self`.
    fn hold(self, holding: Holding) -> Holding;
}

impl ElementOption for Int64 {
    fn option(builder: &Builder) -> &Targeted<Self> {
        &builder.int64
    }
}

impl ElementOption for Bytes {
    fn option(builder: &Builder) -> &Targeted<Self> {
        &builder.bytes
    }
}

impl ElementOption for UnknownFields {
    fn option(builder: &Builder) -> &Targeted<Self> {
        &builder.unknown_fields
    }
}

impl ElementOption for UnknownEnums {
    fn option(builder: &Builder) -> &Targeted<Self> {
        &builder.unknown_enums
    }
}

impl ElementOption for StreamingMethods {
    fn option(builder: &Builder) -> &Targeted<Self> {
        &builder.streaming_methods
    }
}

impl ElementOption for UnboundMethods {
    fn option(builder: &Builder) -> &Targeted<Self> {
        &builder.unbound_methods
    }
}

impl ElementOption for Codec {
    fn option(builder: &Builder) -> &Targeted<Self> {
        &builder.codec
    }
}

/// An option of methods that decides what a method of one shape gets, so
/// that a target naming a method of another shape is refused: it would
/// change nothing.
pub(super) trait MethodOption: ElementOption {
    /// What a method the option says nothing about is: "a method that
    /// does not stream".
    const IS: &'static str;
    /// What the option decides: "what a streaming method gets".
    const DECIDES: &'static str;
    /// Why that is not such a method: "this method is unary".
    const BECAUSE: &'static str;
    /// What a reader naming such a method may have meant.
    const MEANT: &'static str;

    /// Whether the option decides anything for `method`.
    fn applies(method: &MethodDescriptor) -> bool;
}

impl MethodOption for StreamingMethods {
    const IS: &'static str = "a method that does not stream";
    const DECIDES: &'static str = "what a client, server or bidirectional streaming method gets";
    const BECAUSE: &'static str = "this method is unary";
    const MEANT: &'static str = "streaming method, service or package";

    fn applies(method: &MethodDescriptor) -> bool {
        method.is_client_streaming() || method.is_server_streaming()
    }
}

impl MethodOption for UnboundMethods {
    const IS: &'static str = "a method with a `google.api.http` rule";
    const DECIDES: &'static str = "what a method without a `google.api.http` rule gets";
    const BECAUSE: &'static str = "this method has one";
    const MEANT: &'static str = "method without a rule, service or package";

    fn applies(method: &MethodDescriptor) -> bool {
        super::http_rule(method).is_none()
    }
}

impl FieldOption for Int64 {
    fn hold(self, holding: Holding) -> Holding {
        Holding {
            int64: self,
            ..holding
        }
    }
}

impl FieldOption for Bytes {
    fn hold(self, holding: Holding) -> Holding {
        Holding {
            bytes: self,
            ..holding
        }
    }
}

/// Whether the option `T` changes the generated code of a field whose
/// values are of type `ty`: whether the code differs between any two of
/// its values ([`crate::emit::changes`]).
fn changes<T: FieldOption>(ty: &TypeRef) -> bool {
    let mut held = T::VALUES
        .iter()
        .filter_map(|value| value.parse::<T>().ok())
        .map(|value| value.hold(Holding::default()));
    let first = held.next().expect("an option takes a value");
    held.any(|other| crate::emit::changes(ty, first, other))
}
