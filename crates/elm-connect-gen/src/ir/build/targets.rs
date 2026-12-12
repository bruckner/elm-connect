//! Checking an option's targets (design §6) against the descriptors before
//! anything is built, and resolving the option for each field as it is.
//! A target is matched as a `rename` is (`renames.rs`): by the same
//! resolution of a proto full name (`ir/rename.rs`), reaching only the
//! generated packages; and a package target also matches every package
//! whose name extends it by whole dot-separated parts.

use std::collections::BTreeMap;

use prost_reflect::{DescriptorPool, FieldDescriptor, FileDescriptor};

use super::Builder;
use crate::diagnostics::{Problem, closest, tag};
use crate::ir::rename::{self, Role};
use crate::options::{TargetKind, Targetable, Targeted};

/// Whether the package `package` is `name` or extends it by whole
/// dot-separated parts: `notes.v1` extends `notes`, `notesy` does not.
fn within(package: &str, name: &str) -> bool {
    package
        .strip_prefix(name)
        .is_some_and(|rest| rest.is_empty() || rest.starts_with('.'))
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
        for name in option.targets().keys() {
            let generated_within = by_package.keys().any(|package| within(package, name));
            let (role, site) = match rename::resolve(pool, name) {
                Some(target) if target.role == Role::Package && generated_within => {
                    (Role::Package, None)
                }
                Some(target)
                    if target.role != Role::Package && by_package.contains_key(&target.package) =>
                {
                    let label = format!("the {} here", target.role.noun());
                    let site = self.site(&target.file, &target.path, label);
                    (target.role, Some(site))
                }
                _ if generated_within => (Role::Package, None),
                _ => {
                    let problem = self.unknown_target::<T>(pool, name, by_package);
                    self.diagnostics.push(problem);
                    continue;
                }
            };
            if !kind_of(role).is_some_and(|kind| T::KINDS.contains(&kind)) {
                self.diagnostics.push(Problem::invalid_target_kind(
                    T::KEY,
                    name,
                    role.what(),
                    &kinds::<T>(),
                    site,
                    self.spelling,
                ));
            }
        }
    }

    /// The problem with the target `name`, which names nothing generated:
    /// what it names in a package that is not generated, if it or a prefix
    /// of it names anything there, or else that it names nothing, with
    /// the generated name it most nearly spells.
    fn unknown_target<T: Targetable>(
        &mut self,
        pool: &DescriptorPool,
        name: &str,
        by_package: &BTreeMap<String, Vec<FileDescriptor>>,
    ) -> Problem {
        let mut held: Vec<FileDescriptor> = pool
            .files()
            .filter(|file| within(file.package_name(), name))
            .collect();
        held.sort_by(|a, b| (a.package_name(), a.name()).cmp(&(b.package_name(), b.name())));
        if let Some(file) = held.first() {
            return Problem::target_not_generated(
                T::KEY,
                name,
                name,
                "a package",
                file.package_name(),
                file.name(),
            );
        }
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
        let names = rename::names(by_package.values().flatten());
        let prefixes = by_package
            .keys()
            .flat_map(|package| crate::options::enclosing(package).skip(1));
        let mut candidates: Vec<&str> = names.iter().map(String::as_str).chain(prefixes).collect();
        candidates.sort_unstable();
        candidates.dedup();
        let suggestion = closest(name, candidates);
        let packages: Vec<String> = by_package.keys().cloned().collect();
        Problem::unknown_target(
            T::KEY,
            name,
            &kinds::<T>(),
            &packages,
            suggestion.as_deref(),
            self.spelling,
        )
    }

    /// The value of `option` for `field`, whose proto annotation for it is
    /// `annotation` ([`Targeted::resolve`]). A target naming the field when
    /// `applies` is false, when the option does not change the field's
    /// generated code, is reported.
    pub(super) fn field_setting<T: Targetable>(
        &mut self,
        option: fn(&Self) -> &Targeted<T>,
        field: &FieldDescriptor,
        annotation: Option<T>,
        applies: bool,
    ) -> T {
        let value = option(self).resolve(field.full_name(), annotation);
        if let Some(given) = option(self).targets().get(field.full_name()).copied()
            && !applies
        {
            let path = [field.path(), &[tag::FIELD_NAME]].concat();
            let site = self.site(&field.parent_file(), &path, "the field here".into());
            self.diagnostics.push(Problem::inapplicable_target(
                T::KEY,
                field.full_name(),
                given.written(),
                T::VALUES,
                site,
                self.spelling,
            ));
        }
        value
    }
}
