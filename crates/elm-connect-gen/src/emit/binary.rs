//! Protobuf binary codecs, under every `codec` option: per
//! message `encodeFooBinary : Foo -> Bytes.Encode.Encoder`,
//! `mergeFooBinary : Foo -> Proto.Binary.Decoder Foo` (reading into a value
//! read before, as protobuf merges a message arriving twice) and
//! `decodeFooBinary : Proto.Binary.Decoder Foo` (`mergeFooBinary` of the
//! default), per enum its number conversions `numberOfBar : Bar -> Int`
//! and `numberToBar : Int -> Bar` (which the JSON decoders use too, so
//! they go in a section of their own rather than with the codecs), per
//! oneof an encoder of its set member, and per recursion wrapper a pair
//! that unwraps and wraps.
//!
//! An encoder is `Bytes.Encode.sequence` of one `Proto.Binary` field
//! helper per field in field-number order, each oneof's encoder where its
//! first member's number falls; a oneof whose members' numbers have
//! another field's between them is written instead as one `case` per run
//! of members with no other field between them, each where its run falls,
//! so the set member is in field-number order too. A merge is `Proto.Binary.merge` of the
//! message's full name, which a decoding failure's path names it by, a step
//! that `case`s on the field number into a record update (an unknown
//! number skipped by its wire type) and a finishing function that reverses
//! the lists the step built front-first. A singular message field, and a
//! oneof's message member, is read into the message read before it
//! (`Proto.Binary.fieldInto`). An enum's `optional` field, repeated field,
//! map values and oneof member are read by `Proto.Binary.enumField`,
//! `enumRepeated` and `enumMapEntry` from its number conversions, which
//! drop a number the enum does not declare; for an enum that keeps unknown
//! numbers (`unknown_enums=keep`, resolved for it) the conversion from a
//! number holds every number, so they drop none. Every value's codec is a
//! `Proto.Binary.Codec`: the runtime's for a scalar or well-known type,
//! `Proto.Binary.enum` of an enum's conversions (for
//! `google.protobuf.NullValue`, conversions to and from `()`),
//! `Proto.Binary.embedded` of a message's encoder, merge and default.
//!
//! For a message that keeps its unknown fields (`unknown_fields=keep`,
//! resolved for it) the merge is `Proto.Binary.mergeKeep`, also
//! given which wire types each field number takes and how to get and set
//! the record's `unknownFields_`, and the encoder's sequence ends in
//! `Proto.Binary.unknown` of that field.

use super::field::{FieldShape, Present, ValueShape};
use super::oneof;
use super::scalar::Holding;
use super::{Emitter, MessageShape, OneofShape, RecordField, docs};
use crate::elm::ast::{BinOp, Decl, Expr, Pattern, Type};
use crate::elm::build::{
    access, apply, binop, case, if_then_else, int, lambda, list, pctor, pvar, qualified, record,
    string, ty, var,
};
use crate::ir::{
    Cardinality, Enum, Field, MapKey, Message, OneofVariant, ScalarKind, TypeName, TypeRef,
    WellKnown, Wrapper,
};
use crate::naming::{self, ENCODER_ARGUMENT, ONEOF_MEMBER, UNKNOWN_FIELDS, default_name, nested};
use crate::options::Int64;

/// elm/bytes' encoders.
pub(super) const BYTES_ENCODE: &str = "Bytes.Encode";
/// The runtime package's wire format.
pub(super) const PROTO_BINARY: &str = "Proto.Binary";

/// The locals a binary decoder binds: the field number and wire type its
/// step is given, and the key and value a field helper hands its update.
/// Like `ENCODER_ARGUMENT`, none is the name of a generated top-level
/// value: those all start with a prefix or are a method's, and a method's
/// lives in its service's module.
const NUMBER: &str = "number";
const WIRE: &str = "wire";
const ITEM: &str = "v";
const KEY: &str = "k";
/// The nesting depth a recursive message's merge is given, counted in
/// reads of fields on its cycle.
const DEPTH: &str = "depth";

/// The binary codec's name beside a JSON codec's: `encodeNote` becomes
/// `encodeNoteBinary` ([`naming::BINARY_SUFFIX`]).
pub(super) fn binary_name(json_name: String) -> String {
    format!("{json_name}{}", naming::BINARY_SUFFIX)
}

/// The binary merge beside a decoder's name: `decodeNote` becomes
/// `mergeNoteBinary`. `merge` is a prefix like the others
/// (`crate::naming::default_name`), none of which it begins or ends.
fn merge_name(decoder_name: String) -> String {
    let type_name = decoder_name
        .strip_prefix("decode")
        .expect("a decoder's name starts with decode");
    format!("merge{type_name}{}", naming::BINARY_SUFFIX)
}

/// The runtime codec of a scalar of `kind`, held as `holding` says.
fn scalar_codec(kind: ScalarKind, holding: Holding) -> &'static str {
    let int = holding.int64 == Int64::Int;
    match kind {
        ScalarKind::Double => "double",
        ScalarKind::Float => "float",
        ScalarKind::Int32 => "int32",
        ScalarKind::SInt32 => "sint32",
        ScalarKind::SFixed32 => "sfixed32",
        ScalarKind::UInt32 => "uint32",
        ScalarKind::Fixed32 => "fixed32",
        ScalarKind::Int64 if int => "int64AsInt",
        ScalarKind::Int64 => "int64",
        ScalarKind::SInt64 if int => "sint64AsInt",
        ScalarKind::SInt64 => "sint64",
        ScalarKind::SFixed64 if int => "sfixed64AsInt",
        ScalarKind::SFixed64 => "sfixed64",
        ScalarKind::UInt64 if int => "uint64AsInt",
        ScalarKind::UInt64 => "uint64",
        ScalarKind::Fixed64 if int => "fixed64AsInt",
        ScalarKind::Fixed64 => "fixed64",
        ScalarKind::Bool => "bool",
        ScalarKind::String => "string",
        ScalarKind::Bytes => match holding.bytes {
            crate::options::Bytes::String => "bytes",
            crate::options::Bytes::Bytes => "bytesAsBytes",
        },
    }
}

/// The runtime codec of a value of type `ty`, a scalar or a well-known
/// message type, held as `holding` says; `None` for a type whose codec is
/// generated, and for `NullValue`, an enum.
pub(super) fn value_codec(ty: &TypeRef, holding: Holding) -> Option<&'static str> {
    match ty {
        TypeRef::Scalar(kind) => Some(scalar_codec(*kind, holding)),
        TypeRef::WellKnown(WellKnown::NullValue) => None,
        TypeRef::WellKnown(known) => Some(well_known_codec(*known, holding)),
        TypeRef::Enum { .. } | TypeRef::Message(_) => None,
    }
}

/// The runtime codec of a well-known message type.
pub(super) fn well_known_codec(known: WellKnown, holding: Holding) -> &'static str {
    let int = holding.int64 == Int64::Int;
    match known {
        WellKnown::Value => "value",
        WellKnown::Struct => "struct",
        WellKnown::ListValue => "listValue",
        WellKnown::Timestamp => "timestamp",
        WellKnown::Duration => "duration",
        WellKnown::FieldMask => "fieldMask",
        WellKnown::Empty => "empty",
        WellKnown::Any => "any",
        WellKnown::DoubleValue => "doubleValue",
        WellKnown::FloatValue => "floatValue",
        WellKnown::Int64Value if int => "int64ValueAsInt",
        WellKnown::Int64Value => "int64Value",
        WellKnown::UInt64Value if int => "uint64ValueAsInt",
        WellKnown::UInt64Value => "uint64Value",
        WellKnown::Int32Value => "int32Value",
        WellKnown::UInt32Value => "uint32Value",
        WellKnown::BoolValue => "boolValue",
        WellKnown::StringValue => "stringValue",
        WellKnown::BytesValue => match holding.bytes {
            crate::options::Bytes::String => "bytesValue",
            crate::options::Bytes::Bytes => "bytesValueAsBytes",
        },
        WellKnown::NullValue => unreachable!("NullValue is an enum, with no runtime codec"),
    }
}

/// The codec of a map's keys: 64-bit keys are held as text under either
/// `int64` option, as the JSON codecs hold them.
fn key_codec(key: MapKey) -> &'static str {
    match key {
        MapKey::Int32 => "int32",
        MapKey::Int64 => "int64",
        MapKey::UInt32 => "uint32",
        MapKey::UInt64 => "uint64",
        MapKey::SInt32 => "sint32",
        MapKey::SInt64 => "sint64",
        MapKey::Fixed32 => "fixed32",
        MapKey::Fixed64 => "fixed64",
        MapKey::SFixed32 => "sfixed32",
        MapKey::SFixed64 => "sfixed64",
        MapKey::Bool => "bool",
        MapKey::String => "string",
    }
}

/// The wrapper a field's values are held in, when it closes a cycle.
fn wrapper_of<'m>(shape: FieldShape<'m>) -> Option<&'m Wrapper> {
    let value = match shape {
        FieldShape::Maybe(value)
        | FieldShape::List(value)
        | FieldShape::Dict(_, value)
        | FieldShape::BoolMap(value) => value,
        FieldShape::Plain(_) | FieldShape::Json => return None,
    };
    match value {
        ValueShape::Present(Present::Wrapped(wrapper, _)) => Some(wrapper),
        _ => None,
    }
}

/// The wire type a value of type `ty` is written with.
fn type_wire(ty: &TypeRef) -> u32 {
    match ty {
        TypeRef::Scalar(kind) => match kind {
            ScalarKind::Double | ScalarKind::Fixed64 | ScalarKind::SFixed64 => 1,
            ScalarKind::Float | ScalarKind::Fixed32 | ScalarKind::SFixed32 => 5,
            ScalarKind::String | ScalarKind::Bytes => 2,
            _ => 0,
        },
        TypeRef::Enum { .. } | TypeRef::WellKnown(WellKnown::NullValue) => 0,
        TypeRef::Message(_) | TypeRef::WellKnown(_) => 2,
    }
}

/// The wire types a field's decoder reads, as bits: its values' wire type,
/// and for a repeated scalar a packed run too; a map's entries are
/// length-delimited.
fn field_wires(field: &Field, shape: FieldShape) -> u32 {
    match shape {
        FieldShape::Dict(..) | FieldShape::BoolMap(_) => 1 << 2,
        FieldShape::List(_) => {
            let wire = type_wire(&field.ty);
            (1 << wire) | (1 << 2)
        }
        _ => 1 << type_wire(&field.ty),
    }
}

/// The most fields a record may have for a merge step to set one of them by
/// writing the whole record out. Elm compiles a record update to a copy of
/// every field through a `for…in` loop, so a message of n fields read field
/// by field costs n such copies; a record literal reads each field straight
/// into a new object, five to seven times faster on a 32- or 64-field
/// message. Its cost is source: each step names every field, so a message's
/// merge grows with n², about 0.8 KB gzipped and 27 KB minified for 64
/// fields but 2.8 KB and 154 KB for the 120 of protobuf's
/// `TestAllTypesProto3`, which every program holding the message parses.
/// Wider records keep the update (docs/decisions.md, "Binary codecs,
/// faster within elm/bytes").
const RECORD_LITERAL_MAX: usize = 64;

/// The cap in force: `ELM_CONNECT_RECORD_LITERAL_MAX` when it is set to a
/// number (a measuring spike's switch, so one build serves every cap),
/// else [`RECORD_LITERAL_MAX`].
fn record_literal_max() -> usize {
    std::env::var("ELM_CONNECT_RECORD_LITERAL_MAX")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(RECORD_LITERAL_MAX)
}

/// Which form a generated binary merge takes above the literal cap: a
/// measuring spike's switch, read from `ELM_CONNECT_MERGE`. `grouped` holds
/// the decoder state of a message over `ELM_CONNECT_GROUPED_MAX` fields
/// (default 32) as a record of group records of `ELM_CONNECT_GROUP` fields
/// each (default the square root of the field count, rounded up); anything
/// else keeps the record update above the cap. A message that keeps unknown
/// fields or whose codecs take the depth is never grouped.
fn merge_grouped() -> bool {
    std::env::var("ELM_CONNECT_MERGE").as_deref() == Ok("grouped")
}

fn grouped_max() -> usize {
    std::env::var("ELM_CONNECT_GROUPED_MAX")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(32)
}

fn group_size(fields: usize) -> usize {
    match std::env::var("ELM_CONNECT_GROUP")
        .ok()
        .and_then(|v| v.parse::<usize>().ok())
    {
        Some(g) if g > 0 => g,
        _ => (1..=fields).find(|g| g * g >= fields).unwrap_or(1),
    }
}

/// How a merge step sets fields of the value it is given: `{ value | name
/// = update }`; for a record of at most [`RECORD_LITERAL_MAX`] fields, the
/// whole record with `name` replaced and every other field copied; or, in
/// the grouped form, the decoder's state, a record of group records
/// (`{ g1 = { a = …, b = … }, g2 = … }`), with the field's group written out
/// with the field replaced and the record of groups with that group
/// replaced. The record's fields include `unknownFields_` when it keeps
/// unknown fields, and so count towards the cap.
struct Setter {
    names: Option<Vec<String>>,
    /// The groups' field names, in field-number order, for the grouped form.
    groups: Option<Vec<Vec<String>>>,
}

/// A grouped merge's parameter, the value read into: not `value`, which the
/// step and the build bind inside it.
const GIVEN: &str = "given_";

/// The name of the `index`-th group in a grouped state, counted from 1.
fn group_name(index: usize) -> String {
    format!("g{}", index + 1)
}

/// The record's field names, in its declaration order.
fn record_names(shape: &MessageShape) -> Vec<String> {
    shape
        .record()
        .into_iter()
        .map(|field| match field {
            RecordField::Field(field, _) => field.elm_name.clone(),
            RecordField::Oneof(oneof) => oneof.oneof.elm_field_name.clone(),
        })
        .collect()
}

/// The record's field names in field-number order, a oneof at its lowest
/// member's number.
fn number_ordered_names(shape: &MessageShape) -> Vec<String> {
    let mut numbered: Vec<(u32, String)> = shape
        .fields
        .iter()
        .map(|(field, _)| (field.number, field.elm_name.clone()))
        .chain(shape.oneofs.iter().map(|oneof| {
            let lowest = oneof
                .variants
                .iter()
                .map(|(variant, _)| variant.number)
                .min()
                .unwrap_or(0);
            (lowest, oneof.oneof.elm_field_name.clone())
        }))
        .collect();
    numbered.sort();
    numbered.into_iter().map(|(_, name)| name).collect()
}

impl Setter {
    fn new(shape: &MessageShape, keeps_unknown: bool, deep: bool) -> Self {
        let mut names = record_names(shape);
        if merge_grouped() && !keeps_unknown && !deep && names.len() > grouped_max() {
            let ordered = number_ordered_names(shape);
            let size = group_size(ordered.len());
            return Setter {
                names: None,
                groups: Some(ordered.chunks(size).map(<[String]>::to_vec).collect()),
            };
        }
        if keeps_unknown {
            names.push(UNKNOWN_FIELDS.to_owned());
        }
        Setter {
            names: (names.len() <= record_literal_max()).then_some(names),
            groups: None,
        }
    }

    fn group_of(&self, name: &str) -> Option<usize> {
        self.groups
            .as_ref()
            .and_then(|groups| groups.iter().position(|g| g.iter().any(|n| n == name)))
    }

    /// A field of the value a step is given: `value.name`, or in the grouped
    /// form `value.g2.name`.
    fn get(&self, name: &str) -> Expr {
        match self.group_of(name) {
            Some(group) => access(access(var(ENCODER_ARGUMENT), group_name(group)), name),
            None => access(var(ENCODER_ARGUMENT), name),
        }
    }

    fn update(&self, name: &str, value: Expr) -> Expr {
        if let Some(groups) = &self.groups {
            let at = self.group_of(name).expect("a grouped field is in a group");
            let outer = groups
                .iter()
                .enumerate()
                .map(|(index, group)| {
                    let group_value = if index == at {
                        let mut value = Some(value.clone());
                        record(
                            group
                                .iter()
                                .map(|other| {
                                    if other == name {
                                        (other.clone(), value.take().expect("one field set"))
                                    } else {
                                        (other.clone(), self.get(other))
                                    }
                                })
                                .collect::<Vec<_>>(),
                        )
                    } else {
                        access(var(ENCODER_ARGUMENT), group_name(index))
                    };
                    (group_name(index), group_value)
                })
                .collect::<Vec<_>>();
            return record(outer);
        }
        self.update_all(vec![(name.to_owned(), value)])
    }

    fn update_all(&self, mut fields: Vec<(String, Expr)>) -> Expr {
        match &self.names {
            Some(names) => {
                let whole: Vec<(String, Expr)> = names
                    .iter()
                    .map(
                        |other| match fields.iter().position(|(name, _)| name == other) {
                            Some(at) => (other.clone(), fields.swap_remove(at).1),
                            None => (other.clone(), access(var(ENCODER_ARGUMENT), other.clone())),
                        },
                    )
                    .collect();
                debug_assert!(
                    fields.is_empty(),
                    "a merge step sets a field the record lacks"
                );
                record(whole)
            }
            None => Expr::RecordUpdate {
                record: ENCODER_ARGUMENT.to_owned(),
                fields,
            },
        }
    }
}

impl Emitter {
    fn binary(&mut self, name: &str) -> Expr {
        self.reference((PROTO_BINARY, name))
    }

    /// The `Proto.Binary.Codec` of one value of type `ty`, held as
    /// `holding` says; in `wrapped`, when the field closes a cycle. A
    /// message whose codecs take the depth, held by one that does (`deep`),
    /// is read one level deeper than the merge's depth, by
    /// `Proto.Binary.recursive`.
    fn binary_codec(
        &mut self,
        ty: &TypeRef,
        holding: Holding,
        wrapped: Option<&Wrapper>,
        deep: bool,
    ) -> Expr {
        match (ty, wrapped) {
            (TypeRef::Message(name), Some(wrapper)) if deep => {
                let default = self.generated_value(&name.module, default_name(&name.name));
                let recursive = self.binary("recursive");
                apply(
                    recursive,
                    [
                        var(DEPTH),
                        var(binary_name(wrapper.encoder_name())),
                        var(nested(merge_name(wrapper.decoder_name()))),
                        apply(var(wrapper.elm_name.clone()), [default]),
                    ],
                )
            }
            (TypeRef::Message(name), None) if deep => {
                let encode = self.generated_value(&name.module, binary_name(name.encoder_name()));
                let decode =
                    self.generated_value(&name.module, nested(merge_name(name.decoder_name())));
                let default = self.generated_value(&name.module, default_name(&name.name));
                let recursive = self.binary("recursive");
                apply(recursive, [var(DEPTH), encode, decode, default])
            }
            (TypeRef::Message(name), Some(wrapper)) => {
                let default = self.generated_value(&name.module, default_name(&name.name));
                let embedded = self.binary("embedded");
                apply(
                    embedded,
                    [
                        var(binary_name(wrapper.encoder_name())),
                        var(merge_name(wrapper.decoder_name())),
                        apply(var(wrapper.elm_name.clone()), [default]),
                    ],
                )
            }
            (TypeRef::Scalar(kind), _) => self.binary(scalar_codec(*kind, holding)),
            (TypeRef::Enum { name, .. }, _) => {
                let (encode, decode) = self.enum_numbers(name);
                let codec = self.binary("enum");
                apply(codec, [encode, decode])
            }
            (TypeRef::Message(name), None) => {
                let encode = self.generated_value(&name.module, binary_name(name.encoder_name()));
                let decode = self.generated_value(&name.module, merge_name(name.decoder_name()));
                let default = self.generated_value(&name.module, default_name(&name.name));
                let embedded = self.binary("embedded");
                apply(embedded, [encode, decode, default])
            }
            (TypeRef::WellKnown(WellKnown::NullValue), _) => {
                // Its one value, `NULL_VALUE`, is the number 0.
                let codec = self.binary("enum");
                let to_number = lambda([Pattern::Wildcard], int(0));
                let from_number = lambda([Pattern::Wildcard], Expr::Unit);
                apply(codec, [to_number, from_number])
            }
            (
                TypeRef::WellKnown(
                    known @ (WellKnown::Struct | WellKnown::ListValue | WellKnown::Value),
                ),
                _,
            ) if self.binary_depth => {
                let nested = match known {
                    WellKnown::Struct => "nestedStruct",
                    WellKnown::ListValue => "nestedListValue",
                    _ => "nestedValue",
                };
                apply(self.binary(nested), [var(DEPTH)])
            }
            (TypeRef::WellKnown(known), _) => self.binary(well_known_codec(*known, holding)),
        }
    }

    /// The number conversions of the enum `name`, `numberOfStatus` and
    /// `numberToStatus`.
    fn enum_numbers(&mut self, name: &TypeName) -> (Expr, Expr) {
        let encode = self.generated_value(&name.module, name.number_of_name());
        let decode = self.generated_value(&name.module, name.number_to_name());
        (encode, decode)
    }

    /// The codec of a field's values; `deep` when its message's merge
    /// takes the depth.
    fn field_codec(&mut self, field: &Field, shape: FieldShape, deep: bool) -> Expr {
        let counted = field.recursive || self.counted.type_ref(&field.ty);
        self.binary_codec(&field.ty, field.holding, wrapper_of(shape), deep && counted)
    }

    fn bytes_encoder_type(&mut self) -> Type {
        self.library_type(BYTES_ENCODE, "Encoder", [])
    }

    fn bytes_decoder_type(&mut self, of: Type) -> Type {
        self.library_type(PROTO_BINARY, "Decoder", [of])
    }

    /// `Foo -> Proto.Binary.Decoder Foo`.
    fn bytes_merge_type(&mut self, of: Type) -> Type {
        let decoder = self.bytes_decoder_type(of.clone());
        Type::Function(Box::new(of), Box::new(decoder))
    }

    /// `encodeFooBinary : Foo -> Bytes.Encode.Encoder`.
    pub(super) fn message_encoder_binary(&mut self, shape: &MessageShape) -> Decl {
        let mut items: Vec<(u32, Expr)> = Vec::new();
        for &(field, field_shape) in &shape.fields {
            let value = access(var(ENCODER_ARGUMENT), field.elm_name.clone());
            let number = int(field.number.into());
            let codec = self.field_codec(field, field_shape, false);
            let encoded = match field_shape {
                FieldShape::Plain(_) => apply(self.binary("implicit"), [codec, number, value]),
                FieldShape::Maybe(_) | FieldShape::Json => {
                    apply(self.binary("optional"), [codec, number, value])
                }
                FieldShape::List(_) if field.unpacked => {
                    apply(self.binary("listUnpacked"), [codec, number, value])
                }
                FieldShape::List(_) => apply(self.binary("list"), [codec, number, value]),
                FieldShape::Dict(..) => {
                    let Cardinality::Map(key) = field.cardinality else {
                        unreachable!("a Dict field is a map")
                    };
                    let key = self.binary(key_codec(key));
                    apply(self.binary("dict"), [key, codec, number, value])
                }
                FieldShape::BoolMap(_) => apply(self.binary("boolMap"), [codec, number, value]),
            };
            items.push((field.number, encoded));
        }
        for (index, oneof) in shape.oneofs.iter().enumerate() {
            let value = || access(var(ENCODER_ARGUMENT), oneof.oneof.elm_field_name.clone());
            // The numbers of every other field and oneof member.
            let others: Vec<u32> = shape
                .fields
                .iter()
                .map(|(field, _)| field.number)
                .chain(
                    shape
                        .oneofs
                        .iter()
                        .enumerate()
                        .filter(|&(other, _)| other != index)
                        .flat_map(|(_, other)| other.variants.iter().map(|(v, _)| v.number)),
                )
                .collect();
            let mut members = oneof.variants.clone();
            members.sort_by_key(|(variant, _)| variant.number);
            let mut runs: Vec<Vec<(&OneofVariant, ValueShape)>> = Vec::new();
            for member in members {
                let split = runs.last().and_then(|run| run.last()).is_some_and(|last| {
                    others
                        .iter()
                        .any(|&n| last.0.number < n && n < member.0.number)
                });
                match runs.last_mut() {
                    Some(run) if !split => run.push(member),
                    _ => runs.push(vec![member]),
                }
            }
            if runs.len() <= 1 {
                let first = runs
                    .first()
                    .and_then(|run| run.first())
                    .map_or(0, |(variant, _)| variant.number);
                items.push((
                    first,
                    apply(var(binary_name(oneof.oneof.encoder_name())), [value()]),
                ));
                continue;
            }
            for run in runs {
                let first = run[0].0.number;
                let nothing = apply(self.reference((BYTES_ENCODE, "sequence")), [list([])]);
                let arms: Vec<(Pattern, Expr)> = run
                    .into_iter()
                    .map(|(variant, member)| self.oneof_member_binary(variant, member))
                    .chain(std::iter::once((Pattern::Wildcard, nothing)))
                    .collect();
                items.push((first, case(value(), arms)));
            }
        }
        items.sort_by_key(|(number, _)| *number);
        if shape.message.keeps_unknown() {
            // After the known fields, as protobuf's runtimes write them.
            let unknown = apply(
                self.binary("unknown"),
                [access(var(ENCODER_ARGUMENT), UNKNOWN_FIELDS)],
            );
            items.push((u32::MAX, unknown));
        }
        let param = if items.is_empty() {
            Pattern::Wildcard
        } else {
            pvar(ENCODER_ARGUMENT)
        };
        let sequence = self.reference((BYTES_ENCODE, "sequence"));
        let encoder = self.bytes_encoder_type();
        Decl::Value {
            doc: Some(format!(
                "Encodes {} as protobuf binary.",
                docs::a_local(&shape.message.elm_name)
            )),
            name: binary_name(shape.message.encoder_name()),
            annotation: Type::Function(
                Box::new(ty(shape.message.elm_name.clone(), [])),
                Box::new(encoder),
            ),
            params: vec![param],
            body: apply(
                sequence,
                [list(
                    items.into_iter().map(|(_, item)| item).collect::<Vec<_>>(),
                )],
            ),
        }
    }

    /// `decodeFooBinary : Proto.Binary.Decoder Foo`, `mergeFooBinary` of the
    /// default.
    pub(super) fn message_decoder_binary(&mut self, shape: &MessageShape) -> Decl {
        let annotation = self.bytes_decoder_type(ty(shape.message.elm_name.clone(), []));
        Decl::Value {
            doc: Some(format!(
                "Decodes {} from protobuf binary.",
                docs::a_local(&shape.message.elm_name)
            )),
            name: binary_name(shape.message.decoder_name()),
            annotation,
            params: Vec::new(),
            body: apply(
                var(merge_name(shape.message.decoder_name())),
                [var(shape.message.default_name())],
            ),
        }
    }

    /// `mergeFooBinary : Foo -> Proto.Binary.Decoder Foo`: a `Foo` read
    /// into the one given, as protobuf merges a message arriving twice. A
    /// merge of a message that nests is `mergeNestedFooBinary 1`, and
    /// `mergeNestedFooBinary : Int -> Foo -> Proto.Binary.Decoder Foo` is
    /// given the nesting depth, which the messages it holds that nest read
    /// at one more: for a message on a cycle `Proto.Binary.memo (\depth ->
    /// merge)`, which makes the merge for each depth once, and for one on
    /// no cycle a function of the depth, `mergeNestedNoteBinary depth =
    /// merge`, made when a holder reads it.
    pub(super) fn message_merge_binary(&mut self, shape: &MessageShape) -> Vec<Decl> {
        self.binary_depth = self.counts(shape.message);
        let decls = self.message_merge_bytes_body(shape);
        self.binary_depth = false;
        decls
    }

    fn message_merge_bytes_body(&mut self, shape: &MessageShape) -> Vec<Decl> {
        let mut branches: Vec<(u32, Expr)> = Vec::new();
        let mut wires: Vec<(u32, u32)> = Vec::new();
        let mut reversed: Vec<String> = Vec::new();
        let deep = self.counts(shape.message);
        let setter = Setter::new(shape, shape.message.keeps_unknown(), deep);
        let update = |name: &str, value: Expr| setter.update(name, value);
        let wire = || var(WIRE);
        let record = || var(ENCODER_ARGUMENT);
        for &(field, field_shape) in &shape.fields {
            let name = field.elm_name.as_str();
            let current = setter.get(name);
            let codec = self.field_codec(field, field_shape, deep);
            let enum_numbers = match &field.ty {
                TypeRef::Enum { name, .. } => Some(self.enum_numbers(name)),
                _ => None,
            };
            let step = match (field_shape, enum_numbers) {
                // A number the enum does not declare leaves the field,
                // list or map as it was (design §3.3).
                (FieldShape::Maybe(_), Some((encode, decode))) => {
                    let just = apply(var(self.core("Just")), [var(ITEM)]);
                    let set = lambda([pvar(ITEM)], update(name, just));
                    apply(
                        self.binary("enumField"),
                        [encode, decode, set, wire(), record()],
                    )
                }
                (FieldShape::List(_), Some((encode, decode))) => {
                    reversed.push(name.to_owned());
                    let set = lambda([pvar(ITEM)], update(name, var(ITEM)));
                    apply(
                        self.binary("enumRepeated"),
                        [encode, decode, set, current, wire(), record()],
                    )
                }
                (FieldShape::Dict(..), Some((encode, decode))) => {
                    let Cardinality::Map(key) = field.cardinality else {
                        unreachable!("a Dict field is a map")
                    };
                    let key = self.binary(key_codec(key));
                    let insert = self.reference((super::CORE_DICT, "insert"));
                    let inserted = apply(insert, [var(KEY), var(ITEM), current]);
                    let set = lambda([pvar(KEY), pvar(ITEM)], update(name, inserted));
                    apply(
                        self.binary("enumMapEntry"),
                        [key, encode, decode, set, wire(), record()],
                    )
                }
                (FieldShape::BoolMap(_), Some((encode, decode))) => {
                    reversed.push(name.to_owned());
                    let key = self.binary("bool");
                    let insert = self.binary("insertBool");
                    let inserted = apply(insert, [var(KEY), var(ITEM), current]);
                    let set = lambda([pvar(KEY), pvar(ITEM)], update(name, inserted));
                    apply(
                        self.binary("enumMapEntry"),
                        [key, encode, decode, set, wire(), record()],
                    )
                }
                (FieldShape::Plain(_), _) => {
                    let set = lambda([pvar(ITEM)], update(name, var(ITEM)));
                    apply(self.binary("field"), [codec, set, wire(), record()])
                }
                (FieldShape::Maybe(_), _) if matches!(field.ty, TypeRef::Message(_)) => {
                    let just = apply(var(self.core("Just")), [var(ITEM)]);
                    let set = lambda([pvar(ITEM)], update(name, just));
                    apply(
                        self.binary("fieldInto"),
                        [codec, current, set, wire(), record()],
                    )
                }
                (FieldShape::Maybe(_) | FieldShape::Json, _) => {
                    let just = apply(var(self.core("Just")), [var(ITEM)]);
                    let set = lambda([pvar(ITEM)], update(name, just));
                    apply(self.binary("field"), [codec, set, wire(), record()])
                }
                (FieldShape::List(_), _) => {
                    reversed.push(name.to_owned());
                    let set = lambda([pvar(ITEM)], update(name, var(ITEM)));
                    apply(
                        self.binary("repeated"),
                        [codec, set, current, wire(), record()],
                    )
                }
                (FieldShape::Dict(..), _) => {
                    let Cardinality::Map(key) = field.cardinality else {
                        unreachable!("a Dict field is a map")
                    };
                    let key = self.binary(key_codec(key));
                    let insert = self.reference((super::CORE_DICT, "insert"));
                    let inserted = apply(insert, [var(KEY), var(ITEM), current]);
                    let set = lambda([pvar(KEY), pvar(ITEM)], update(name, inserted));
                    apply(self.binary("mapEntry"), [key, codec, set, wire(), record()])
                }
                (FieldShape::BoolMap(_), _) => {
                    reversed.push(name.to_owned());
                    let key = self.binary("bool");
                    let insert = self.binary("insertBool");
                    let inserted = apply(insert, [var(KEY), var(ITEM), current]);
                    let set = lambda([pvar(KEY), pvar(ITEM)], update(name, inserted));
                    apply(self.binary("mapEntry"), [key, codec, set, wire(), record()])
                }
            };
            branches.push((field.number, step));
            wires.push((field.number, field_wires(field, field_shape)));
        }
        for oneof in &shape.oneofs {
            let name = oneof.oneof.elm_field_name.as_str();
            for &(variant, value) in &oneof.variants {
                let counted = variant.cyclic || self.counted.type_ref(&variant.ty);
                let codec = self.binary_codec(&variant.ty, variant.holding, None, deep && counted);
                let set = if oneof::is_empty(value) {
                    lambda(
                        [Pattern::Wildcard],
                        update(name, var(variant.elm_ctor.clone())),
                    )
                } else {
                    let member = apply(var(variant.elm_ctor.clone()), [var(ITEM)]);
                    lambda([pvar(ITEM)], update(name, member))
                };
                let step = if matches!(variant.ty, TypeRef::Message(_)) {
                    // The member read before, when it is this one.
                    let just = apply(var(self.core("Just")), [var(ONEOF_MEMBER)]);
                    let nothing = var(self.core("Nothing"));
                    let existing = case(
                        setter.get(name),
                        [
                            (pctor(variant.elm_ctor.clone(), [pvar(ONEOF_MEMBER)]), just),
                            (Pattern::Wildcard, nothing),
                        ],
                    );
                    apply(
                        self.binary("fieldInto"),
                        [codec, existing, set, wire(), record()],
                    )
                } else if let TypeRef::Enum { name, .. } = &variant.ty {
                    // A number the enum does not declare leaves the
                    // member read before it set.
                    let (encode, decode) = self.enum_numbers(name);
                    apply(
                        self.binary("enumField"),
                        [encode, decode, set, wire(), record()],
                    )
                } else {
                    apply(self.binary("field"), [codec, set, wire(), record()])
                };
                branches.push((variant.number, step));
                wires.push((variant.number, 1 << type_wire(&variant.ty)));
            }
        }
        branches.sort_by_key(|(number, _)| *number);
        let skip = apply(self.binary("skip"), [wire(), var(ENCODER_ARGUMENT)]);
        let step = if branches.is_empty() {
            lambda(
                [Pattern::Wildcard, pvar(WIRE), pvar(ENCODER_ARGUMENT)],
                skip,
            )
        } else {
            let arms = branches
                .into_iter()
                .map(|(number, step)| (Pattern::Int(number.into()), step))
                .chain([(Pattern::Wildcard, skip)]);
            lambda(
                [pvar(NUMBER), pvar(WIRE), pvar(ENCODER_ARGUMENT)],
                case(var(NUMBER), arms),
            )
        };
        let finish = if reversed.is_empty() {
            var("identity")
        } else {
            let reverse = qualified("List", "reverse");
            let fields = reversed
                .iter()
                .cloned()
                .map(|name| {
                    let current = access(var(ENCODER_ARGUMENT), name.clone());
                    (name, apply(reverse.clone(), [current]))
                })
                .collect();
            lambda([pvar(ENCODER_ARGUMENT)], setter.update_all(fields))
        };
        let annotation = self.bytes_merge_type(ty(shape.message.elm_name.clone(), []));
        let full_name = string(shape.message.proto_full_name.clone());
        if let Some(groups) = &setter.groups {
            return vec![self.grouped_merge(shape, groups, &reversed, full_name, step, annotation)];
        }
        let body = if shape.message.keeps_unknown() {
            // The wire types each field number takes, as bits; 0 for a
            // number the message does not declare.
            wires.sort_by_key(|(number, _)| *number);
            let wires = if wires.is_empty() {
                lambda([Pattern::Wildcard], int(0))
            } else {
                let arms = wires
                    .into_iter()
                    .map(|(number, mask)| (Pattern::Int(number.into()), int(mask.into())))
                    .chain([(Pattern::Wildcard, int(0))]);
                lambda([pvar(NUMBER)], case(var(NUMBER), arms))
            };
            let get = lambda(
                [pvar(ENCODER_ARGUMENT)],
                access(var(ENCODER_ARGUMENT), UNKNOWN_FIELDS),
            );
            let set = lambda(
                [pvar(ITEM), pvar(ENCODER_ARGUMENT)],
                update(UNKNOWN_FIELDS, var(ITEM)),
            );
            apply(
                self.binary("mergeKeep"),
                [full_name, wires, get, set, step, finish],
            )
        } else {
            apply(self.binary("merge"), [full_name, step, finish])
        };
        let doc = Some(format!(
            "Decodes {} from protobuf binary into the one given, as protobuf merges a message that arrives twice.",
            docs::a_local(&shape.message.elm_name)
        ));
        let name = merge_name(shape.message.decoder_name());
        if !deep {
            return vec![Decl::Value {
                doc,
                name,
                annotation,
                params: Vec::new(),
                body,
            }];
        }
        let int_type = ty(self.core("Int"), []);
        let nested_type = Type::Function(Box::new(int_type), Box::new(annotation.clone()));
        let nested_merge = nested(name.clone());
        // A message on a cycle makes its merge for each depth once; one on
        // no cycle when asked for, as a holder reads it.
        let memoised = if shape.message.recursive {
            (
                Vec::new(),
                apply(self.binary("memo"), [lambda([pvar(DEPTH)], body)]),
            )
        } else {
            (vec![pvar(DEPTH)], body)
        };
        vec![
            Decl::Value {
                doc,
                name: name.clone(),
                annotation,
                params: Vec::new(),
                body: apply(var(nested_merge.clone()), [int(1)]),
            },
            Decl::Value {
                doc: Some(docs::nested(&name, &shape.message.elm_name)),
                name: nested_merge,
                annotation: nested_type,
                params: memoised.0,
                body: memoised.1,
            },
        ]
    }

    /// A merge whose decoder state is grouped: `mergeFooBinary given_ =
    /// Proto.Binary.map build (Proto.Binary.merge name step identity (split
    /// given_))`, where `split` writes the value given as groups (the lists the
    /// step builds front-first reversed, as a finishing function would) and
    /// `build` writes the record from the groups once every field is read.
    fn grouped_merge(
        &mut self,
        shape: &MessageShape,
        groups: &[Vec<String>],
        reversed: &[String],
        full_name: Expr,
        step: Expr,
        annotation: Type,
    ) -> Decl {
        let reverse = qualified("List", "reverse");
        let flip = |name: &str, value: Expr| {
            if reversed.iter().any(|r| r == name) {
                apply(reverse.clone(), [value])
            } else {
                value
            }
        };
        let split = record(
            groups
                .iter()
                .enumerate()
                .map(|(index, group)| {
                    let inner = group
                        .iter()
                        .map(|name| (name.clone(), flip(name, access(var(GIVEN), name.clone()))))
                        .collect::<Vec<_>>();
                    (group_name(index), record(inner))
                })
                .collect::<Vec<_>>(),
        );
        let group_of = |name: &str| {
            groups
                .iter()
                .position(|g| g.iter().any(|n| n == name))
                .expect("grouped")
        };
        let build = lambda(
            [pvar(ENCODER_ARGUMENT)],
            record(
                record_names(shape)
                    .into_iter()
                    .map(|name| {
                        let value = access(
                            access(var(ENCODER_ARGUMENT), group_name(group_of(&name))),
                            name.clone(),
                        );
                        let value = flip(&name, value);
                        (name, value)
                    })
                    .collect::<Vec<_>>(),
            ),
        );
        let map = self.binary("map");
        let merge = self.binary("merge");
        let body = apply(
            map,
            [
                build,
                apply(merge, [full_name, step, var("identity"), split]),
            ],
        );
        Decl::Value {
            doc: Some(format!(
                "Decodes {} from protobuf binary into the one given, as protobuf merges a message that arrives twice.",
                docs::a_local(&shape.message.elm_name)
            )),
            name: merge_name(shape.message.decoder_name()),
            annotation,
            params: vec![pvar(GIVEN)],
            body,
        }
    }

    /// The `case` arm that writes a oneof's member: its field, written
    /// whatever its value.
    fn oneof_member_binary(
        &mut self,
        variant: &OneofVariant,
        value: ValueShape,
    ) -> (Pattern, Expr) {
        let codec = self.binary_codec(&variant.ty, variant.holding, None, false);
        let number = int(variant.number.into());
        let present = self.binary("present");
        if oneof::is_empty(value) {
            (
                pctor(variant.elm_ctor.clone(), []),
                apply(present, [codec, number, Expr::Unit]),
            )
        } else {
            (
                pctor(variant.elm_ctor.clone(), [pvar(ONEOF_MEMBER)]),
                apply(present, [codec, number, var(ONEOF_MEMBER)]),
            )
        }
    }

    /// `encodeFooKindBinary : FooKind -> Bytes.Encode.Encoder`: the set
    /// member, written whatever its value, or nothing when unset.
    pub(super) fn oneof_encoder_binary(&mut self, shape: &OneofShape) -> Decl {
        let sequence = self.reference((BYTES_ENCODE, "sequence"));
        let unset = (
            pctor(shape.oneof.unset_ctor.clone(), []),
            apply(sequence, [list([])]),
        );
        let members: Vec<(Pattern, Expr)> = shape
            .variants
            .iter()
            .map(|&(variant, value)| self.oneof_member_binary(variant, value))
            .collect();
        let encoder = self.bytes_encoder_type();
        Decl::Value {
            doc: Some(format!(
                "Encodes {} as protobuf binary: its set member's field.",
                docs::a_local(&shape.oneof.elm_type_name)
            )),
            name: binary_name(shape.oneof.encoder_name()),
            annotation: Type::Function(
                Box::new(ty(shape.oneof.elm_type_name.clone(), [])),
                Box::new(encoder),
            ),
            params: vec![pvar(ENCODER_ARGUMENT)],
            body: case(var(ENCODER_ARGUMENT), std::iter::once(unset).chain(members)),
        }
    }

    /// `encodeNode_Binary (Node_ value) = encodeNodeBinary value`.
    pub(super) fn wrapper_encoder_binary(&mut self, message: &Message, wrapper: &Wrapper) -> Decl {
        let encoder = self.bytes_encoder_type();
        Decl::Value {
            doc: Some(format!(
                "Encodes {} as protobuf binary.",
                docs::a_local(&wrapper.elm_name)
            )),
            name: binary_name(wrapper.encoder_name()),
            annotation: Type::Function(
                Box::new(ty(wrapper.elm_name.clone(), [])),
                Box::new(encoder),
            ),
            params: vec![pctor(wrapper.elm_name.clone(), [pvar(ENCODER_ARGUMENT)])],
            body: apply(
                var(binary_name(message.encoder_name())),
                [var(ENCODER_ARGUMENT)],
            ),
        }
    }

    /// `mergeNode_Binary (Node_ value) = Proto.Binary.map Node_
    /// (mergeNodeBinary value)`: a function, so the merges of a cycle refer
    /// to each other through functions only.
    pub(super) fn wrapper_decoder_binary(
        &mut self,
        message: &Message,
        wrapper: &Wrapper,
    ) -> Vec<Decl> {
        let map = self.binary("map");
        let annotation = self.bytes_merge_type(ty(wrapper.elm_name.clone(), []));
        let int_type = ty(self.core("Int"), []);
        let nested_decl = Decl::Value {
            doc: Some(docs::nested(
                &merge_name(wrapper.decoder_name()),
                &wrapper.elm_name,
            )),
            name: nested(merge_name(wrapper.decoder_name())),
            annotation: Type::Function(Box::new(int_type), Box::new(annotation.clone())),
            params: vec![
                pvar(DEPTH),
                pctor(wrapper.elm_name.clone(), [pvar(ENCODER_ARGUMENT)]),
            ],
            body: apply(
                map.clone(),
                [
                    var(wrapper.elm_name.clone()),
                    apply(
                        var(nested(merge_name(message.decoder_name()))),
                        [var(DEPTH), var(ENCODER_ARGUMENT)],
                    ),
                ],
            ),
        };
        let plain = Decl::Value {
            doc: Some(format!(
                "Decodes {} from protobuf binary into the one given.",
                docs::a_local(&wrapper.elm_name)
            )),
            name: merge_name(wrapper.decoder_name()),
            annotation,
            params: vec![pctor(wrapper.elm_name.clone(), [pvar(ENCODER_ARGUMENT)])],
            body: apply(
                map,
                [
                    var(wrapper.elm_name.clone()),
                    apply(
                        var(merge_name(message.decoder_name())),
                        [var(ENCODER_ARGUMENT)],
                    ),
                ],
            ),
        };
        vec![plain, nested_decl]
    }

    /// `numberOfStatus : Status -> Int`: each constructor's number, the
    /// first declared for an aliased number, and for an enum that keeps
    /// unknown numbers the number the unrecognized constructor holds.
    pub(super) fn enum_number_of(&mut self, enumeration: &Enum) -> Decl {
        let mut branches: Vec<(Pattern, Expr)> = enumeration
            .values()
            .map(|value| (pctor(value.elm_ctor.clone(), []), int(value.number.into())))
            .collect();
        branches.extend(self.unrecognized_branch(enumeration, None));
        Decl::Value {
            doc: Some(format!(
                "The number of {} in its proto.",
                docs::a_local(&enumeration.elm_name)
            )),
            name: enumeration.number_of_name(),
            annotation: Type::Function(
                Box::new(ty(enumeration.elm_name.clone(), [])),
                Box::new(ty(self.core("Int"), [])),
            ),
            params: vec![pvar(ENCODER_ARGUMENT)],
            body: case(var(ENCODER_ARGUMENT), branches),
        }
    }

    /// `numberToStatus : Int -> Status`: an unknown number reads as the
    /// zero value, as the JSON decoder reads one. Elm has no negative
    /// literal patterns, so negative numbers are tested in the fallback.
    /// For an enum that keeps unknown numbers it is
    /// [`Self::enum_number_to_keep`].
    pub(super) fn enum_number_to(&mut self, enumeration: &Enum) -> Decl {
        if enumeration.keeps_numbers() {
            return self.enum_number_to_keep(enumeration);
        }
        let zero = var(enumeration.zero().elm_ctor.clone());
        let negatives = enumeration
            .values()
            .filter(|value| value.number < 0)
            .collect::<Vec<_>>();
        let fallback = negatives.into_iter().rev().fold(zero, |otherwise, value| {
            if_then_else(
                binop(BinOp::Eq, var(NUMBER), int(value.number.into())),
                var(value.elm_ctor.clone()),
                otherwise,
            )
        });
        let arms: Vec<(Pattern, Expr)> = enumeration
            .values()
            .filter(|value| value.number > 0)
            .map(|value| {
                (
                    Pattern::Int(value.number as u64),
                    var(value.elm_ctor.clone()),
                )
            })
            .chain([(Pattern::Wildcard, fallback)])
            .collect();
        Decl::Value {
            doc: Some(format!(
                "{} from its number, or the zero value from a number the enum does not declare.",
                docs::a_local_capital(&enumeration.elm_name)
            )),
            name: enumeration.number_to_name(),
            annotation: Type::Function(
                Box::new(ty(self.core("Int"), [])),
                Box::new(ty(enumeration.elm_name.clone(), [])),
            ),
            params: vec![pvar(NUMBER)],
            body: case(var(NUMBER), arms),
        }
    }

    /// `numberToStatus : Int -> Status` for an enum that keeps unknown
    /// numbers:
    /// `Proto.Enum.orUnrecognized` of a function giving `Just` each declared
    /// number's constructor, zero included, and `Nothing` for any other,
    /// and of the unrecognized constructor, which holds that number.
    fn enum_number_to_keep(&mut self, enumeration: &Enum) -> Decl {
        let just = |emitter: &mut Self, ctor: &str| apply(var(emitter.core("Just")), [var(ctor)]);
        let nothing = var(self.core("Nothing"));
        let negatives = enumeration
            .values()
            .filter(|value| value.number < 0)
            .collect::<Vec<_>>();
        let mut fallback = nothing;
        for value in negatives.into_iter().rev() {
            fallback = if_then_else(
                binop(BinOp::Eq, var(NUMBER), int(value.number.into())),
                just(self, &value.elm_ctor),
                fallback,
            );
        }
        let mut arms: Vec<(Pattern, Expr)> = Vec::new();
        for value in enumeration.values().filter(|value| value.number >= 0) {
            let found = just(self, &value.elm_ctor);
            arms.push((Pattern::Int(value.number as u64), found));
        }
        arms.push((Pattern::Wildcard, fallback));
        let known = lambda([pvar(NUMBER)], case(var(NUMBER), arms));
        let body = apply(
            self.reference((super::PROTO_ENUM, "orUnrecognized")),
            [
                known,
                var(crate::naming::enum_unrecognized_constructor(
                    &enumeration.elm_name,
                )),
            ],
        );
        Decl::Value {
            doc: Some(format!(
                "{} from its number.",
                docs::a_local_capital(&enumeration.elm_name)
            )),
            name: enumeration.number_to_name(),
            annotation: Type::Function(
                Box::new(ty(self.core("Int"), [])),
                Box::new(ty(enumeration.elm_name.clone(), [])),
            ),
            params: Vec::new(),
            body,
        }
    }

    /// The binary encoder of a method's request type: the generated
    /// `encodeFooBinary`, or a well-known type's runtime codec's.
    pub(super) fn request_encoder_binary(&mut self, ty: &TypeRef) -> Expr {
        match ty {
            TypeRef::Message(name) => {
                self.generated_value(&name.module, binary_name(name.encoder_name()))
            }
            TypeRef::WellKnown(known) => {
                let codec = self.binary(well_known_codec(*known, self.holding));
                apply(self.binary("messageEncoder"), [codec])
            }
            TypeRef::Scalar(_) | TypeRef::Enum { .. } => {
                unreachable!("a method type that is not a message")
            }
        }
    }

    /// The binary decoder of a method's response type, as
    /// [`Self::request_encoder_binary`] finds the encoder.
    pub(super) fn response_decoder_binary(&mut self, ty: &TypeRef) -> Expr {
        match ty {
            TypeRef::Message(name) => {
                self.generated_value(&name.module, binary_name(name.decoder_name()))
            }
            TypeRef::WellKnown(known) => {
                let codec = self.binary(well_known_codec(*known, self.holding));
                apply(self.binary("messageDecoder"), [codec])
            }
            TypeRef::Scalar(_) | TypeRef::Enum { .. } => {
                unreachable!("a method type that is not a message")
            }
        }
    }
}
