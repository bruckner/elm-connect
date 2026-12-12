//! An enum's declarations: its custom type, its encoder, its decoder and,
//! for an enum a placement can drop a value of, its decoder giving
//! `Nothing` for that value (design §3.3). The decoders read a JSON number
//! through the enum's number conversions, as binary reads one. Under
//! `unknown_enums=keep` the type ends in a constructor holding a number the
//! enum does not declare (`StatusUnrecognized (Proto.Enum.Unrecognized
//! Status)`), which the conversion from a number gives and the encoder
//! writes as a JSON integer.

use super::{Emitter, JSON_DECODE, JSON_ENCODE, PROTO_ENUM, PROTO_JSON_DECODE, docs};
use crate::elm::ast::{Decl, Expr, Pattern, Type, Variant};
use crate::elm::build::{apply, case, list, pctor, pvar, string, ty, var};
use crate::ir::{Enum, ModuleName};
use crate::naming::{ENCODER_ARGUMENT, UNRECOGNIZED_VALUE, enum_unrecognized_constructor};
use crate::options::{UnknownEnums, UnknownJsonFields};

impl Emitter {
    /// `type Status = StatusUnspecified | ...`, one constructor per number,
    /// the zero value first; under `unknown_enums=keep`, then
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
    /// (`unknown_enums=keep`).
    pub(super) fn keeps_numbers(&self) -> bool {
        self.unknown_enums == UnknownEnums::Keep
    }

    /// Under `unknown_enums=keep`, the `case` branch of an enum's encoder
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
    /// name for an aliased number, and under `unknown_enums=keep` the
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
    /// `Proto.Json.Decode.enum`, or `Proto.Json.Decode.enumRejecting` under
    /// `unknown_json_fields=reject`, with the enum's proto name, its conversion
    /// from a number (`numberToStatus`) and its [`rows`].
    pub(super) fn enum_decoder(&mut self, enumeration: &Enum) -> Decl {
        let decoder = match self.unknown_json_fields {
            UnknownJsonFields::Ignore => "enum",
            UnknownJsonFields::Reject => "enumRejecting",
        };
        let decode = self.reference((PROTO_JSON_DECODE, decoder));
        let body = apply(
            decode,
            [
                string(enumeration.proto_name.clone()),
                var(enumeration.number_to_name()),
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

    /// `decodeMaybeStatus : Json.Decode.Decoder (Maybe Status)`, which every
    /// enum gets:
    /// `Proto.Json.Decode.enumMaybe`, or
    /// `Proto.Json.Decode.enumMaybeRejecting` under `unknown_json_fields=reject`,
    /// with the enum's proto name, its conversions to and from a number
    /// and its [`rows`]: `Nothing` for a value the decoder drops,
    /// which the `optional`, repeated, map and oneof placements leave out.
    /// A number is dropped unless it converts back to itself, which under
    /// `unknown_enums=keep` every number within `int32` does.
    pub(super) fn enum_maybe_decoder(&mut self, enumeration: &Enum) -> Decl {
        let (decoder, unknown) = match (self.unknown_json_fields, self.keeps_numbers()) {
            (UnknownJsonFields::Ignore, false) => {
                ("enumMaybe", "a name or number it does not know")
            }
            (UnknownJsonFields::Reject, false) => {
                ("enumMaybeRejecting", "a number it does not know")
            }
            (UnknownJsonFields::Ignore, true) => (
                "enumMaybe",
                "a name it does not know or a number outside `int32`",
            ),
            (UnknownJsonFields::Reject, true) => ("enumMaybeRejecting", "a number outside `int32`"),
        };
        let decode = self.reference((PROTO_JSON_DECODE, decoder));
        let body = apply(
            decode,
            [
                string(enumeration.proto_name.clone()),
                var(enumeration.number_of_name()),
                var(enumeration.number_to_name()),
                list(rows(enumeration)),
            ],
        );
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

/// A `( name, constructor )` row per value name of `enumeration`, an
/// alias's row after its constructor's own.
fn rows(enumeration: &Enum) -> Vec<Expr> {
    enumeration
        .values()
        .flat_map(|value| {
            std::iter::once(&value.proto_name)
                .chain(&value.aliases)
                .map(|name| Expr::Tuple(vec![string(name.clone()), var(value.elm_ctor.clone())]))
        })
        .collect()
}
