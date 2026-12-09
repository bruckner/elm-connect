//! An enum's declarations: its custom type, its encoder, its decoder and,
//! for an enum a placement can drop a value of, its decoder giving
//! `Nothing` for that value (design §3.3). Under `enum_unknown=keep` the
//! type ends in a constructor holding a number the enum does not declare
//! (`StatusUnrecognized (Proto.Enum.Unrecognized Status)`), the encoder
//! writes it as a JSON integer, and the decoders read a number through the
//! enum's binary conversion from a number, which holds it.

use super::binary::binary_name;
use super::{Emitter, JSON_DECODE, JSON_ENCODE, PROTO_ENUM, PROTO_JSON_DECODE, docs};
use crate::elm::ast::{Decl, Expr, Pattern, Type, Variant};
use crate::elm::build::{apply, case, int, list, pctor, pvar, string, ty, var};
use crate::ir::{Enum, ModuleName};
use crate::naming::{ENCODER_ARGUMENT, UNRECOGNIZED_VALUE, enum_unrecognized_constructor};
use crate::options::{EnumUnknown, JsonUnknown};

impl Emitter {
    /// `type Status = StatusUnspecified | ...`, one constructor per number,
    /// the zero value first; under `enum_unknown=keep`, then
    /// `StatusUnrecognized (Proto.Enum.Unrecognized Status)`.
    pub(super) fn enum_type(&mut self, package: &ModuleName, enumeration: &Enum) -> Decl {
        let descriptors = docs::page(&enumeration.descriptor_module(package));
        let mut variants: Vec<_> = enumeration
            .values()
            .map(|value| Variant {
                name: value.elm_ctor.clone(),
                args: Vec::new(),
            })
            .collect();
        let unrecognized = self.keeps_numbers().then(|| {
            let held = self.library_type(
                PROTO_ENUM,
                "Unrecognized",
                [ty(enumeration.elm_name.clone(), [])],
            );
            variants.push(Variant {
                name: enum_unrecognized_constructor(&enumeration.elm_name),
                args: vec![held],
            });
            enum_unrecognized_constructor(&enumeration.elm_name)
        });
        Decl::CustomType {
            doc: Some(docs::enumeration(
                enumeration,
                &descriptors,
                unrecognized.as_deref(),
            )),
            name: enumeration.elm_name.clone(),
            type_params: Vec::new(),
            variants,
        }
    }

    /// Whether every enum holds a number it does not declare
    /// (`enum_unknown=keep`).
    pub(super) fn keeps_numbers(&self) -> bool {
        self.enum_unknown == EnumUnknown::Keep
    }

    /// Under `enum_unknown=keep`, the `case` branch of an enum's encoder
    /// for its unrecognized constructor: the number held, given to
    /// `write` (`Json.Encode.int`, or nothing for the binary number).
    pub(super) fn unrecognized_branch(
        &mut self,
        enumeration: &Enum,
        write: Option<Expr>,
    ) -> Option<(Pattern, Expr)> {
        if !self.keeps_numbers() {
            return None;
        }
        let number = apply(
            self.reference((PROTO_ENUM, "number")),
            [var(UNRECOGNIZED_VALUE)],
        );
        Some((
            pctor(
                enum_unrecognized_constructor(&enumeration.elm_name),
                [pvar(UNRECOGNIZED_VALUE)],
            ),
            match write {
                Some(write) => apply(write, [number]),
                None => number,
            },
        ))
    }

    /// `encodeStatus : Status -> Json.Encode.Value`: a `case` giving each
    /// constructor its proto name as a JSON string, the first declared
    /// name for an aliased number, and under `enum_unknown=keep` the
    /// unrecognized constructor its number as a JSON integer.
    pub(super) fn enum_encoder(&mut self, enumeration: &Enum) -> Decl {
        let mut branches: Vec<_> = enumeration
            .values()
            .map(|value| {
                let encode = self.reference((JSON_ENCODE, "string"));
                (
                    pctor(value.elm_ctor.clone(), []),
                    apply(encode, [string(value.proto_name.clone())]),
                )
            })
            .collect();
        let write_int = self.reference((JSON_ENCODE, "int"));
        branches.extend(self.unrecognized_branch(enumeration, Some(write_int)));
        let value_type = self.library_type(JSON_ENCODE, "Value", []);
        Decl::Value {
            doc: Some(format!(
                "Encodes {} as proto3 JSON.",
                docs::a_local(&enumeration.elm_name)
            )),
            name: enumeration.encoder_name(),
            annotation: Type::Function(
                Box::new(ty(enumeration.elm_name.clone(), [])),
                Box::new(value_type),
            ),
            params: vec![pvar(ENCODER_ARGUMENT)],
            body: case(var(ENCODER_ARGUMENT), branches),
        }
    }

    /// `decodeStatus : Json.Decode.Decoder Status`:
    /// `Proto.Json.Decode.enumOrZero`, or `Proto.Json.Decode.enum` under
    /// `json_unknown=reject`, with the enum's proto name, the zero value and
    /// its [`rows`]; under `enum_unknown=keep`, `enumOrZeroKeeping` or
    /// `enumKeeping`, with the enum's binary conversion from a number
    /// (`decodeStatusBinary`) in place of the zero value.
    pub(super) fn enum_decoder(&mut self, enumeration: &Enum) -> Decl {
        let decoder = match (self.json_unknown, self.keeps_numbers()) {
            (JsonUnknown::Ignore, false) => "enumOrZero",
            (JsonUnknown::Reject, false) => "enum",
            (JsonUnknown::Ignore, true) => "enumOrZeroKeeping",
            (JsonUnknown::Reject, true) => "enumKeeping",
        };
        let decode = self.reference((PROTO_JSON_DECODE, decoder));
        let second = if self.keeps_numbers() {
            var(binary_name(enumeration.decoder_name()))
        } else {
            var(enumeration.zero().elm_ctor.clone())
        };
        let body = apply(
            decode,
            [
                string(enumeration.proto_name.clone()),
                second,
                list(rows(enumeration)),
            ],
        );
        let annotation = self.library_type(
            JSON_DECODE,
            "Decoder",
            [ty(enumeration.elm_name.clone(), [])],
        );
        Decl::Value {
            doc: Some(format!(
                "Decodes {} from proto3 JSON.",
                docs::a_local(&enumeration.elm_name)
            )),
            name: enumeration.decoder_name(),
            annotation,
            params: Vec::new(),
            body,
        }
    }

    /// `maybeStatus : Json.Decode.Decoder (Maybe Status)`:
    /// `Proto.Json.Decode.enumOrNothing`, or `Proto.Json.Decode.enumMaybe`
    /// under `json_unknown=reject`, with the enum's proto name and its
    /// [`rows`]: `Nothing` for a value the decoder drops, which the
    /// `optional`, repeated, map and oneof placements leave out. Under
    /// `enum_unknown=keep`, `enumOrNothingKeeping` or `enumMaybeKeeping`,
    /// also given the enum's binary conversion from a number, which holds
    /// a number within `int32` the enum does not declare.
    pub(super) fn enum_maybe_decoder(&mut self, enumeration: &Enum) -> Decl {
        let (decoder, unknown) = match (self.json_unknown, self.keeps_numbers()) {
            (JsonUnknown::Ignore, false) => ("enumOrNothing", "a name or number it does not know"),
            (JsonUnknown::Reject, false) => ("enumMaybe", "a number it does not know"),
            (JsonUnknown::Ignore, true) => (
                "enumOrNothingKeeping",
                "a name it does not know or a number outside `int32`",
            ),
            (JsonUnknown::Reject, true) => ("enumMaybeKeeping", "a number outside `int32`"),
        };
        let decode = self.reference((PROTO_JSON_DECODE, decoder));
        let mut args = vec![string(enumeration.proto_name.clone())];
        if self.keeps_numbers() {
            args.push(var(binary_name(enumeration.decoder_name())));
        }
        args.push(list(rows(enumeration)));
        let body = apply(decode, args);
        let maybe = ty(self.core("Maybe"), [ty(enumeration.elm_name.clone(), [])]);
        let annotation = self.library_type(JSON_DECODE, "Decoder", [maybe]);
        Decl::Value {
            doc: Some(format!(
                "Decodes {} from proto3 JSON, or `Nothing` for {unknown}.",
                docs::a_local(&enumeration.elm_name)
            )),
            name: enumeration.maybe_decoder_name(),
            annotation,
            params: Vec::new(),
            body,
        }
    }
}

/// A `( name, number, constructor )` row per value name of `enumeration`,
/// an alias's row after its constructor's own.
fn rows(enumeration: &Enum) -> Vec<Expr> {
    enumeration
        .values()
        .flat_map(|value| {
            std::iter::once(&value.proto_name)
                .chain(&value.aliases)
                .map(|name| {
                    Expr::Tuple(vec![
                        string(name.clone()),
                        int(value.number.into()),
                        var(value.elm_ctor.clone()),
                    ])
                })
        })
        .collect()
}
