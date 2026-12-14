//! A oneof's three declarations: its custom type, its encoder and its
//! decoder (design §3.6).

use super::Deep;
use super::field::{Present, ValueShape, Zeroed};
use super::recursion::DEPTH;
use super::{
    Emitter, FAILS, JSON_DECODE, JSON_ENCODE, OneofShape, PROTO_ERROR, PROTO_JSON_DECODE,
    PROTO_JSON_ENCODE, docs, json_step,
};
use crate::elm::ast::{BinOp, Decl, Expr, Pattern, Type, Variant};
use crate::elm::build::{
    apply, binop, case, lambda, list, pctor, pvar, qualified, string, ty, ty_fn, var,
};
use crate::ir::{Message, ModuleName};
use crate::naming::{ENCODER_ARGUMENT, ONEOF_MEMBER, REGISTRY_ARGUMENT, with_registry};

impl Emitter {
    /// `type FooKind = FooKindNotSet | FooKindBar Bar | ...`: the unset case
    /// first, then a constructor per member carrying its value, or nothing
    /// for a member of `google.protobuf.Empty` or `google.protobuf.NullValue`.
    /// `message` holds it, and
    /// `package` is its package's module.
    pub(super) fn oneof_type(
        &mut self,
        package: &ModuleName,
        message: &Message,
        shape: &OneofShape,
    ) -> Decl {
        let descriptors = docs::page(&message.descriptor_module(package));
        let unset = Variant {
            name: shape.oneof.unset_ctor.clone(),
            args: Vec::new(),
        };
        let members = shape.variants.iter().map(|&(variant, value)| Variant {
            name: variant.elm_ctor.clone(),
            args: if is_empty(value) {
                Vec::new()
            } else {
                vec![self.value_type(value)]
            },
        });
        Decl::CustomType {
            doc: Some(docs::oneof(
                &message.proto_full_name,
                shape.oneof,
                &descriptors,
            )),
            name: shape.oneof.elm_type_name.clone(),
            type_params: Vec::new(),
            variants: std::iter::once(unset)
                .chain(members.collect::<Vec<_>>())
                .collect(),
        }
    }

    /// `encodeFooKind : FooKind -> List ( String, Maybe Json.Encode.Value )`:
    /// the set member under its JSON name, or nothing when unset, for the
    /// message's encoder to add to its `Proto.Json.Encode.object`. The set member
    /// is always `Just`, even at its type's default: being set is what a
    /// oneof says. A member of `google.protobuf.Empty` encodes as `{}`, one
    /// of `google.protobuf.NullValue` as `null`.
    ///
    /// A oneof with a member whose write can be refused gives each member
    /// as a `Proto.Json.Encode.Field Proto.Error.Error` instead, for a run of
    /// `Proto.Json.Encode.checkedFields`: `Proto.Json.Encode.member` of a message's
    /// encoder or of a member that can be refused, else of its JSON in
    /// `Proto.Json.Encode.succeed`. A member that counts a level, of a message
    /// whose codecs take the depth (`counts`), and reaches an `Any` is
    /// written one level deeper, as the message's fields are.
    pub(super) fn oneof_encoder(&mut self, shape: &OneofShape, counts: bool) -> Decl {
        let with = self.oneof_write_reaches(shape);
        let unset = (pctor(shape.oneof.unset_ctor.clone(), []), list([]));
        let members: Vec<_> = shape
            .variants
            .iter()
            .map(|&(variant, value)| {
                let (pattern, encoded) = if matches!(value, ValueShape::Present(Present::Empty)) {
                    let object = self.reference((JSON_ENCODE, "object"));
                    (
                        pctor(variant.elm_ctor.clone(), []),
                        apply(object, [list([])]),
                    )
                } else if matches!(value, ValueShape::Zeroed(Zeroed::Null)) {
                    let null = self.reference((JSON_ENCODE, "null"));
                    (pctor(variant.elm_ctor.clone(), []), null)
                } else {
                    let encoded = self.encode_value(value, var(ONEOF_MEMBER));
                    (
                        pctor(variant.elm_ctor.clone(), [pvar(ONEOF_MEMBER)]),
                        encoded,
                    )
                };
                let json = if !with {
                    let just = var(self.core("Just"));
                    apply(just, [encoded])
                } else {
                    let encoder = if self.write_reaches(value) {
                        encoded
                    } else if let Some(encoder) = self.total_message_encoder(value) {
                        // A message that cannot refuse is an encoder for
                        // any refusal type already.
                        apply(encoder, [var(ONEOF_MEMBER)])
                    } else {
                        apply(self.reference((PROTO_JSON_ENCODE, "succeed")), [encoded])
                    };
                    let member = apply(self.reference((PROTO_JSON_ENCODE, "member")), [encoder]);
                    let counted = variant.cyclic || self.counted.type_ref(&variant.ty);
                    let reaches = self.reaches(value);
                    self.deeper_if_counted(counts && counted, reaches, member)
                };
                (
                    pattern,
                    list([Expr::Tuple(vec![string(variant.json_name.clone()), json])]),
                )
            })
            .collect();
        let member = if with {
            let problem = self.library_type(PROTO_ERROR, "Error", []);
            self.library_type(PROTO_JSON_ENCODE, "Field", [problem])
        } else {
            let value_type = self.library_type(JSON_ENCODE, "Value", []);
            ty(self.core("Maybe"), [value_type])
        };
        let pair = Type::Tuple(vec![ty(self.core("String"), []), member]);
        let oneof = ty(shape.oneof.elm_type_name.clone(), []);
        let members_type = ty(self.core("List"), [pair]);
        Decl::Value {
            doc: Some(format!(
                "Encodes {} as the members of its message's JSON object{}.",
                docs::a_local(&shape.oneof.elm_type_name),
                if with { FAILS } else { "" }
            )),
            name: shape.oneof.encoder_name(),
            annotation: ty_fn([oneof], members_type),
            params: vec![pvar(ENCODER_ARGUMENT)],
            body: case(var(ENCODER_ARGUMENT), std::iter::once(unset).chain(members)),
        }
    }

    /// Whether a member of a oneof has a write that can be refused.
    pub(super) fn oneof_write_reaches(&self, shape: &OneofShape) -> bool {
        shape
            .variants
            .iter()
            .any(|&(_, value)| self.write_reaches(value))
    }

    /// Whether a member of a oneof reaches an `Any`.
    pub(super) fn oneof_reaches(&self, shape: &OneofShape) -> bool {
        shape.variants.iter().any(|&(_, value)| self.reaches(value))
    }

    /// `decodeFooKind : Json.Decode.Decoder FooKind`:
    /// `Proto.Json.Decode.members "kind" FooKindNotSet [ ... ]`, a member step per
    /// member in declaration order, which reads the one member present
    /// (absent or `null` being not present), unset when none is, and fails
    /// on a malformed member or on more than one present (design §3.6).
    ///
    /// Each step is `Proto.Json.Decode.member`, or `memberEither` when the JSON
    /// and proto names differ, with the member's decoder mapped onto its
    /// constructor; a member that closes a cycle decodes through
    /// `Json.Decode.lazy`. A member of `google.protobuf.Empty`, whose
    /// constructor carries nothing, maps `Proto.Json.Decode.empty` onto it, so it
    /// is set when its key holds an object. A member of
    /// `google.protobuf.Value` is a `nullMember` step (`nullMemberEither`),
    /// for which `null` is set, as protobuf's parsers read it, mapping
    /// `Proto.Json.Decode.nestedValue depth` onto its constructor; its message
    /// nests, so the oneof's decoders always take the depth. A member of
    /// `google.protobuf.NullValue` is a `nullMember` step mapping
    /// `Proto.Json.Decode.nullValue`, for which `null` is set likewise. A oneof
    /// with a member that reaches an `Any` gets
    /// `decodeFooKindWith`, taking the registry. A oneof with an enum
    /// member is `Proto.Json.Decode.filteredMembers` instead, every member's
    /// value in a `Maybe` (`Json.Decode.map (FooKindBar >> Just)`) and the
    /// enum's read by its `decodeMaybeColor` decoder
    /// (`Json.Decode.map (Maybe.map FooKindColor) decodeMaybeColor`), so that a
    /// value the enum drops leaves the member not present.
    /// For a oneof of a message whose codecs take the depth (`counts`)
    /// with a member that counts on from it ([`Self::oneof_counts`]), the
    /// decoders take the depth as the message's do, and a message member is
    /// read one level deeper.
    pub(super) fn oneof_decoder(&mut self, shape: &OneofShape, counts: bool) -> Vec<Decl> {
        let deep = self.oneof_counts(counts, shape).then(|| {
            if self.oneof_reaches(shape) {
                Deep::Built
            } else {
                Deep::Memo
            }
        });
        self.deep = deep;
        // A oneof with an enum member reads every member's value as a
        // `Maybe`, so that the enum's can be dropped (`filteredMembers`).
        let dropping = shape
            .variants
            .iter()
            .any(|&(_, value)| matches!(value, ValueShape::Zeroed(Zeroed::Enum(..))));
        let steps: Vec<Expr> = shape
            .variants
            .iter()
            .map(|&(variant, value)| {
                let ctor = if dropping && !matches!(value, ValueShape::Zeroed(Zeroed::Enum(..))) {
                    let just = var(self.core("Just"));
                    if is_empty(value) {
                        apply(just, [var(variant.elm_ctor.clone())])
                    } else {
                        binop(BinOp::ComposeR, var(variant.elm_ctor.clone()), just)
                    }
                } else {
                    var(variant.elm_ctor.clone())
                };
                let (helper, arg) = match value {
                    ValueShape::Zeroed(Zeroed::Enum(name, _)) => {
                        let map = self.reference((JSON_DECODE, "map"));
                        let maybe_map = qualified("Maybe", "map");
                        let maybe = self.enum_maybe(name);
                        ("member", apply(map, [apply(maybe_map, [ctor]), maybe]))
                    }
                    ValueShape::Present(Present::Empty) => {
                        let map = self.reference((JSON_DECODE, "map"));
                        let empty = self.empty_decoder();
                        ("member", apply(map, [lambda([Pattern::Unit], ctor), empty]))
                    }
                    ValueShape::Zeroed(Zeroed::Json) if deep.is_some() => {
                        let map = self.reference((JSON_DECODE, "map"));
                        let nested = self.reference((PROTO_JSON_DECODE, "nestedValue"));
                        ("nullMember", apply(map, [ctor, apply(nested, [var(DEPTH)])]))
                    }
                    ValueShape::Zeroed(Zeroed::Json) => unreachable!(
                        "a message with a google.protobuf.Value member nests, so its oneof's decoder takes the depth"
                    ),
                    ValueShape::Zeroed(Zeroed::Null) => {
                        let map = self.reference((JSON_DECODE, "map"));
                        let null = self.reference((PROTO_JSON_DECODE, "nullValue"));
                        ("nullMember", apply(map, [lambda([Pattern::Unit], ctor), null]))
                    }
                    _ => {
                        self.deep_value = variant.cyclic;
                        let mut decode = self.value_decoder(value);
                        self.deep_value = false;
                        if variant.cyclic && deep.is_none() {
                            decode = self.lazy(decode);
                        }
                        let map = self.reference((JSON_DECODE, "map"));
                        ("member", apply(map, [ctor, decode]))
                    }
                };
                let names = if variant.json_name == variant.proto_name {
                    vec![string(variant.json_name.clone())]
                } else {
                    vec![
                        string(variant.json_name.clone()),
                        string(variant.proto_name.clone()),
                    ]
                };
                let helper = json_step(
                    helper,
                    &format!("{helper}Either"),
                    &variant.json_name,
                    &variant.proto_name,
                );
                let step = self.reference((PROTO_JSON_DECODE, &helper));
                apply(step, names.into_iter().chain([arg]))
            })
            .collect();
        self.deep = None;
        let members = self.reference((
            PROTO_JSON_DECODE,
            if dropping {
                "filteredMembers"
            } else {
                "members"
            },
        ));
        let body = apply(
            members,
            [
                string(shape.oneof.proto_name.clone()),
                var(shape.oneof.unset_ctor.clone()),
                list(steps),
            ],
        );
        let doc = format!(
            "Decodes {} from the members of its message's JSON object.",
            docs::a_local(&shape.oneof.elm_type_name)
        );
        if let Some(deep) = deep {
            let elm_name = shape.oneof.elm_type_name.clone();
            return self.nested_oneof_decoders(
                deep,
                &elm_name,
                shape.oneof.decoder_name(),
                doc,
                body,
            );
        }
        let oneof = ty(shape.oneof.elm_type_name.clone(), []);
        let (name, annotation, params) = if self.oneof_reaches(shape) {
            (
                with_registry(shape.oneof.decoder_name()),
                self.decoder_with_type(oneof),
                vec![pvar(REGISTRY_ARGUMENT)],
            )
        } else {
            (
                shape.oneof.decoder_name(),
                self.library_type(JSON_DECODE, "Decoder", [oneof]),
                Vec::new(),
            )
        };
        vec![Decl::Value {
            doc: Some(doc),
            name,
            annotation,
            params,
            body,
        }]
    }
}

/// Whether a member is of `google.protobuf.Empty` or
/// `google.protobuf.NullValue`, whose constructor takes no argument: an
/// `Empty` member's case is all it carries, and `NullValue`'s one value
/// carries nothing.
pub(super) fn is_empty(value: ValueShape) -> bool {
    matches!(
        value,
        ValueShape::Present(Present::Empty) | ValueShape::Zeroed(Zeroed::Null)
    )
}
