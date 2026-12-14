//! A message's four declarations: its record type alias, its default
//! value, its encoder and its decoder.

use super::Deep;
use super::recursion::DEPTH;
use super::{
    Emitter, FAILS, JSON_DECODE, MessageShape, PROTO_JSON_DECODE, PROTO_JSON_ENCODE,
    PROTO_REGISTRY, PROTO_UNKNOWN, RecordField, call, docs, json_step, object_writer,
};
use crate::elm::ast::{BinOp, Decl, Expr, Pattern, Type};
use crate::elm::build::{
    access, apply, binop, lambda, list, pipeline, pvar, record, string, tuple2, ty, ty_fn, var,
};
use crate::ir::ModuleName;
use crate::naming::{ENCODER_ARGUMENT, REGISTRY_ARGUMENT, UNKNOWN_FIELDS, nested, with_registry};
use crate::options::UnknownJsonFields;

impl Emitter {
    /// `type alias Foo = { ... }`, one record field per proto field and per
    /// oneof, in declaration order.
    pub(super) fn message_alias(&mut self, package: &ModuleName, shape: &MessageShape) -> Decl {
        let record = shape.record();
        let descriptors = docs::page(&shape.message.descriptor_module(package));
        let mut items: Vec<String> = record
            .iter()
            .map(|field| match field {
                RecordField::Field(field, _) => docs::field_item(
                    &field.elm_name,
                    &format!("{descriptors}#{}", field.value_name()),
                    &field.doc,
                    &field.annotations.behavior,
                ),
                RecordField::Oneof(oneof) => docs::oneof_item(oneof.oneof),
            })
            .collect();
        if shape.message.keeps_unknown() {
            items.push(docs::unknown_fields_item());
        }
        let doc = docs::message(shape.message, &descriptors, items);
        let mut body: Vec<(String, Type)> = record
            .iter()
            .map(|field| match field {
                RecordField::Field(field, value) => {
                    (field.elm_name.clone(), self.field_type(*value))
                }
                RecordField::Oneof(oneof) => (
                    oneof.oneof.elm_field_name.clone(),
                    ty(oneof.oneof.elm_type_name.clone(), []),
                ),
            })
            .collect();
        if shape.message.keeps_unknown() {
            body.push((
                UNKNOWN_FIELDS.to_owned(),
                self.library_type(PROTO_UNKNOWN, "Fields", []),
            ));
        }
        Decl::TypeAlias {
            doc: Some(doc),
            name: shape.message.elm_name.clone(),
            type_params: Vec::new(),
            body: Type::Record(body),
        }
    }

    /// `defaultFoo : Foo`: every field at its proto3 default, the value it
    /// reads as when absent (design §3.2), and every oneof unset. A field
    /// that closes a cycle is a `Maybe`, `List` or `Dict` of the wrapper,
    /// whose default is empty, so a recursive message's default needs no
    /// laziness and its wrapper no default of its own.
    pub(super) fn message_default(&mut self, shape: &MessageShape) -> Decl {
        let mut fields: Vec<(String, Expr)> = shape
            .record()
            .into_iter()
            .map(|field| match field {
                RecordField::Field(field, value) => {
                    (field.elm_name.clone(), self.field_default(value))
                }
                RecordField::Oneof(oneof) => (
                    oneof.oneof.elm_field_name.clone(),
                    var(oneof.oneof.unset_ctor.clone()),
                ),
            })
            .collect();
        if shape.message.keeps_unknown() {
            fields.push((
                UNKNOWN_FIELDS.to_owned(),
                self.reference((PROTO_UNKNOWN, "empty")),
            ));
        }
        Decl::Value {
            doc: Some(format!(
                "{} with every field at its default and every oneof unset.",
                docs::a_local_capital(&shape.message.elm_name)
            )),
            name: shape.message.default_name(),
            annotation: ty(shape.message.elm_name.clone(), []),
            params: Vec::new(),
            body: record(fields),
        }
    }

    /// A message's JSON encoder, `encodeFoo : Foo -> Proto.Json.Encode.Encoder x`
    /// for a message whose write nothing it holds can refuse:
    /// `Proto.Json.Encode.object` of every field
    /// under its JSON name, each as a `Maybe Json.Encode.Value` that is
    /// `Nothing` when the field is left out
    /// ([`encode_field`](Self::encode_field)), followed by the members
    /// each oneof's encoder gives (none when it is unset). Key order means
    /// nothing in JSON, so the fields come first, whatever the declaration
    /// order. It works for any refusal type `x`, so its parents unwrap it
    /// with `Proto.Json.Encode.encodeTotal` and stay plain code with no tag per
    /// field.
    pub(super) fn message_encoder(&mut self, shape: &MessageShape) -> Vec<Decl> {
        if self.message_write_reaches(shape) {
            return self.message_encoder_with(shape);
        }
        let pairs: Vec<Expr> = shape
            .fields
            .iter()
            .map(|&(field, value)| {
                let field_value = access(var(ENCODER_ARGUMENT), field.elm_name.clone());
                tuple2(
                    string(field.json_name.clone()),
                    self.encode_field(value, field_value),
                )
            })
            .collect();
        let oneofs: Vec<Expr> = shape
            .oneofs
            .iter()
            .map(|oneof| {
                let field_value = access(var(ENCODER_ARGUMENT), oneof.oneof.elm_field_name.clone());
                apply(var(oneof.oneof.encoder_name()), [field_value])
            })
            .collect();
        // A message without fields or oneofs has nothing to read from its
        // argument.
        let nothing = pairs.is_empty() && oneofs.is_empty();
        let param = if nothing {
            Pattern::Wildcard
        } else {
            pvar(ENCODER_ARGUMENT)
        };
        // The fields' list, then each oneof's, joined with `++`.
        let parts = (!pairs.is_empty() || oneofs.is_empty())
            .then(|| list(pairs))
            .into_iter()
            .chain(oneofs);
        let members = parts
            .rev()
            .reduce(|right, left| binop(BinOp::Append, left, right))
            .expect("at least the fields' list");
        let object = self.reference((PROTO_JSON_ENCODE, object_writer(false, message_keys(shape))));
        let encoder_type = self.json_encoder_type(false);
        vec![Decl::Value {
            doc: Some(format!(
                "Encodes {} as proto3 JSON.",
                docs::a_local(&shape.message.elm_name)
            )),
            name: shape.message.encoder_name(),
            annotation: Type::Function(
                Box::new(ty(shape.message.elm_name.clone(), [])),
                Box::new(encoder_type),
            ),
            params: vec![param],
            body: apply(object, [members]),
        }]
    }

    /// Whether a message reaches an `Any`: one of its
    /// fields' or oneofs' values does.
    pub(super) fn message_reaches(&self, shape: &MessageShape) -> bool {
        shape
            .fields
            .iter()
            .any(|&(_, value)| self.field_reaches(value))
            || shape.oneofs.iter().any(|oneof| self.oneof_reaches(oneof))
    }

    /// Whether a message's JSON write can be refused.
    pub(super) fn message_write_reaches(&self, shape: &MessageShape) -> bool {
        self.write_reach.message(&shape.message.proto_full_name)
    }

    /// `encodeFoo : Foo -> Proto.Json.Encode.Encoder Proto.Error.Error` for a
    /// message whose write can be refused: `Proto.Json.Encode.checkedObject` of its
    /// fields in declaration order, grouped into runs, each consecutive
    /// group of fields that cannot be refused a `Proto.Json.Encode.fields` of
    /// their plain JSON ([`Self::encode_field`]) and each group of those
    /// that can a `Proto.Json.Encode.checkedFields` of their `Proto.Json.Encode.Field`s
    /// ([`Self::write_field`]); then each oneof's members as a run of its
    /// own. The output keeps the order the plain encoder writes. A field of
    /// a message whose codecs take the depth that counts a level and reaches
    /// an `Any` is written one level deeper (`Proto.Json.Encode.deeper`).
    fn message_encoder_with(&mut self, shape: &MessageShape) -> Vec<Decl> {
        let counts = self.counts(shape.message);
        // Each run: whether it holds fields that can be refused, and its
        // pairs.
        let mut runs: Vec<(bool, Vec<Expr>)> = Vec::new();
        for &(field, value) in &shape.fields {
            let field_value = access(var(ENCODER_ARGUMENT), field.elm_name.clone());
            let checked = self.field_write_reaches(value);
            let encoded = if checked {
                let encoded = self.write_field(value, field_value);
                let counted = field.recursive || self.counted.type_ref(&field.ty);
                let reaches = self.field_reaches(value);
                self.deeper_if_counted(counts && counted, reaches, encoded)
            } else {
                self.encode_field(value, field_value)
            };
            let pair = tuple2(string(field.json_name.clone()), encoded);
            match runs.last_mut() {
                Some((kind, pairs)) if *kind == checked => pairs.push(pair),
                _ => runs.push((checked, vec![pair])),
            }
        }
        let mut parts: Vec<Expr> = runs
            .into_iter()
            .map(|(checked, pairs)| {
                let run = if checked { "checkedFields" } else { "fields" };
                apply(self.reference((PROTO_JSON_ENCODE, run)), [list(pairs)])
            })
            .collect();
        for oneof in &shape.oneofs {
            let field_value = access(var(ENCODER_ARGUMENT), oneof.oneof.elm_field_name.clone());
            let members = apply(var(oneof.oneof.encoder_name()), [field_value]);
            let run = if self.oneof_write_reaches(oneof) {
                "checkedFields"
            } else {
                "fields"
            };
            parts.push(apply(self.reference((PROTO_JSON_ENCODE, run)), [members]));
        }
        let object = self.reference((PROTO_JSON_ENCODE, object_writer(true, message_keys(shape))));
        let encoder_type = self.json_encoder_type(true);
        let body = apply(object, [list(parts)]);
        vec![Decl::Value {
            doc: Some(format!(
                "Encodes {} as proto3 JSON{FAILS}.",
                docs::a_local(&shape.message.elm_name)
            )),
            name: shape.message.encoder_name(),
            annotation: Type::Function(
                Box::new(ty(shape.message.elm_name.clone(), [])),
                Box::new(encoder_type),
            ),
            params: vec![pvar(ENCODER_ARGUMENT)],
            body,
        }]
    }

    /// `Proto.Registry.Registry -> Json.Decode.Decoder of`: the type of a
    /// decoder taking the registry.
    pub(super) fn decoder_with_type(&mut self, of: Type) -> Type {
        let registry = self.library_type(PROTO_REGISTRY, "Registry", []);
        let decoder = self.library_type(JSON_DECODE, "Decoder", [of]);
        ty_fn([registry], decoder)
    }

    /// A decoding pipeline step reading the field `json_name`, also
    /// accepted under `proto_name` as proto3 JSON requires:
    /// `Proto.Json.Decode.<one> json_name ...` when the two are equal, else
    /// `Proto.Json.Decode.<either> json_name proto_name ...`, followed by `args`,
    /// where `(one, either)` is `helpers`.
    fn field_step(
        &mut self,
        helpers: (&'static str, &'static str),
        json_name: &str,
        proto_name: &str,
        args: impl IntoIterator<Item = Expr>,
    ) -> Expr {
        let (one, either) = helpers;
        let field = self.reference((
            PROTO_JSON_DECODE,
            &json_step(one, either, json_name, proto_name),
        ));
        let step = if json_name == proto_name {
            apply(field, [string(json_name)])
        } else {
            apply(field, [string(json_name), string(proto_name)])
        };
        call(step, args)
    }

    /// `decodeFoo : Json.Decode.Decoder Foo`: `Proto.Json.Decode.message` of
    /// `Json.Decode.succeed Foo` with one step per record field, in record
    /// order: an [`Emitter::field_step`] per proto field
    /// (`Proto.Json.Decode.field`, or `Proto.Json.Decode.nullField` of
    /// `Proto.Json.Decode.nestedValue depth` for a singular `google.protobuf.Value`,
    /// for which `null` is set, read at the depth, which its message takes
    /// since holding one it nests), a `Proto.Json.Decode.oneof` per
    /// oneof;
    /// `Proto.Json.Decode.emptyMessage` for a message without fields.
    /// `Proto.Json.Decode.message` checks once that the JSON is an object, and the
    /// field steps trust it rather than each checking again; a message of
    /// oneofs alone is not wrapped, since a oneof step checks for itself.
    ///
    /// A message that reaches an `Any` gets `decodeFooWith :
    /// Proto.Registry.Registry -> Json.Decode.Decoder Foo`, whose steps
    /// read each `Any` with the registry, and no `decodeFoo`: one bound to
    /// the package's `registry` would read only that package's `Any`s.
    pub(super) fn message_decoder(&mut self, shape: &MessageShape) -> Vec<Decl> {
        let name = &shape.message.elm_name;
        let counts = self.counts(shape.message);
        let deep = counts.then(|| {
            if self.message_reaches(shape) {
                Deep::Built
            } else if shape.message.recursive {
                Deep::Memo
            } else {
                Deep::Called
            }
        });
        self.deep = deep;
        let body = if shape.fields.is_empty() && shape.oneofs.is_empty() {
            // An empty message decodes to the empty record, from a JSON
            // object only, as a message with fields does.
            let empty = self.reference((PROTO_JSON_DECODE, "emptyMessage"));
            if self.rejects_unknown() {
                let succeed = self.reference((JSON_DECODE, "succeed"));
                let value = if shape.message.keeps_unknown() {
                    var(shape.message.default_name())
                } else {
                    record(Vec::<(String, Expr)>::new())
                };
                self.message_rejecting(shape, apply(succeed, [value]))
            } else if shape.message.keeps_unknown() {
                // The record is not empty: its one field holds no unknown
                // fields, as JSON carries none.
                let map = self.reference((JSON_DECODE, "map"));
                let default = lambda([Pattern::Wildcard], var(shape.message.default_name()));
                apply(map, [default, empty])
            } else {
                empty
            }
        } else {
            let succeed = self.reference((JSON_DECODE, "succeed"));
            let mut steps: Vec<Expr> = shape
                .record()
                .into_iter()
                .map(|field| match field {
                    RecordField::Field(field, value) => match self.deep_field_decoder(field, value)
                    {
                        Some((decoder, zero)) => self.field_step(
                            ("field", "fieldEither"),
                            &field.json_name,
                            &field.proto_name,
                            [zero, decoder],
                        ),
                        None if self.deep.is_some() => {
                            let nested = self.reference((PROTO_JSON_DECODE, "nestedValue"));
                            self.field_step(
                                ("nullField", "nullFieldEither"),
                                &field.json_name,
                                &field.proto_name,
                                [apply(nested, [var(DEPTH)])],
                            )
                        }
                        None => unreachable!(
                            "a message holding a google.protobuf.Value nests, so its decoder takes the depth"
                        ),
                    },
                    RecordField::Oneof(oneof) => {
                        let step = self.reference((PROTO_JSON_DECODE, "oneof"));
                        let decoder = if self.oneof_counts(counts, oneof) {
                            if self.oneof_reaches(oneof) {
                                apply(
                                    var(nested(with_registry(oneof.oneof.decoder_name()))),
                                    [var(REGISTRY_ARGUMENT), var(DEPTH)],
                                )
                            } else {
                                apply(var(nested(oneof.oneof.decoder_name())), [var(DEPTH)])
                            }
                        } else if self.oneof_reaches(oneof) {
                            apply(
                                var(with_registry(oneof.oneof.decoder_name())),
                                [var(REGISTRY_ARGUMENT)],
                            )
                        } else {
                            var(oneof.oneof.decoder_name())
                        };
                        apply(step, [decoder])
                    }
                })
                .collect();
            if shape.message.keeps_unknown() {
                // JSON carries no unknown fields: the record's last field
                // is always empty.
                let map = self.reference((JSON_DECODE, "map"));
                let empty = self.reference((PROTO_UNKNOWN, "empty"));
                steps.push(apply(
                    map,
                    [lambda(
                        [pvar(ENCODER_ARGUMENT)],
                        apply(var(ENCODER_ARGUMENT), [empty]),
                    )],
                ));
            }
            let decoder = pipeline(apply(succeed, [var(name.clone())]), steps);
            if self.rejects_unknown() {
                self.message_rejecting(shape, decoder)
            } else if shape.fields.is_empty() {
                // Each oneof step checks the object itself, so a message of
                // oneofs alone needs no check of its own.
                decoder
            } else {
                let message = self.reference((PROTO_JSON_DECODE, "message"));
                apply(message, [decoder])
            }
        };
        self.deep = None;
        let doc = format!(
            "Decodes {} from proto3 JSON.",
            docs::a_local(&shape.message.elm_name)
        );
        if let Some(deep) = deep {
            let doc = if deep == Deep::Built {
                format!(
                    "Decodes {} from proto3 JSON, reading each `Any` it holds with the \
                     registry: one of a type the registry lacks fails.",
                    docs::a_local(&shape.message.elm_name)
                )
            } else {
                doc
            };
            return self.nested_decoders(deep, name, shape.message.decoder_name(), doc, body);
        }
        if !self.message_reaches(shape) {
            let annotation = self.library_type(JSON_DECODE, "Decoder", [ty(name.clone(), [])]);
            return vec![Decl::Value {
                doc: Some(doc),
                name: shape.message.decoder_name(),
                annotation,
                params: Vec::new(),
                body,
            }];
        }
        let with = with_registry(shape.message.decoder_name());
        let annotation = self.decoder_with_type(ty(name.clone(), []));
        vec![Decl::Value {
            doc: Some(format!(
                "Decodes {} from proto3 JSON, reading each `Any` it holds with the \
                 registry: one of a type the registry lacks fails.",
                docs::a_local(&shape.message.elm_name)
            )),
            name: with,
            annotation,
            params: vec![pvar(REGISTRY_ARGUMENT)],
            body,
        }]
    }

    /// A field's decoder ([`Self::field_decoder`]), its values read one
    /// level deeper when the field is on its message's cycle.
    fn deep_field_decoder(
        &mut self,
        field: &crate::ir::Field,
        value: super::field::FieldShape,
    ) -> Option<(Expr, Expr)> {
        self.deep_value = field.recursive;
        let decoder = self.field_decoder(value);
        self.deep_value = false;
        decoder
    }

    /// Whether message decoders fail on a key naming no field
    /// (`unknown_json_fields=reject`).
    pub(super) fn rejects_unknown(&self) -> bool {
        self.unknown_json_fields == UnknownJsonFields::Reject
    }

    /// `Proto.Json.Decode.messageRejecting "<full name>" [ <keys> ] decoder`:
    /// `decoder` run once the JSON is known to be an object holding no key
    /// but the JSON name or the proto name of one of the message's fields
    /// or oneof members.
    fn message_rejecting(&mut self, shape: &MessageShape, decoder: Expr) -> Expr {
        let mut names: Vec<Expr> = Vec::new();
        let mut add = |json: &str, proto: &str| {
            names.push(string(json));
            if json != proto {
                names.push(string(proto));
            }
        };
        for field in shape.record() {
            match field {
                RecordField::Field(field, _) => add(&field.json_name, &field.proto_name),
                RecordField::Oneof(oneof) => {
                    for (variant, _) in &oneof.variants {
                        add(&variant.json_name, &variant.proto_name);
                    }
                }
            }
        }
        let rejecting = self.reference((PROTO_JSON_DECODE, "messageRejecting"));
        apply(
            rejecting,
            [
                string(shape.message.proto_full_name.clone()),
                list(names),
                decoder,
            ],
        )
    }

    /// The decoder of a `google.protobuf.Empty`: `Proto.Json.Decode.empty`,
    /// or under `unknown_json_fields=reject` `Proto.Json.Decode.emptyRejecting`,
    /// which fails on any key.
    pub(super) fn empty_decoder(&mut self) -> Expr {
        let name = if self.rejects_unknown() {
            "emptyRejecting"
        } else {
            "empty"
        };
        self.reference((PROTO_JSON_DECODE, name))
    }

    /// `decoder`, an `Any`'s, as it is, or under `unknown_json_fields=reject`
    /// given to `Proto.Json.Decode.anyRejecting`, which fails on a key
    /// beside `"@type"` and `"value"` when the `Any` holds a well-known
    /// type in its `"value"` form.
    pub(super) fn any_decoder(&mut self, decoder: Expr) -> Expr {
        if self.rejects_unknown() {
            let rejecting = self.reference((PROTO_JSON_DECODE, "anyRejecting"));
            apply(rejecting, [decoder])
        } else {
            decoder
        }
    }
}

/// The keys a message's JSON object may hold: its fields' and its oneof
/// members' JSON names.
fn message_keys<'s>(shape: &'s MessageShape) -> impl Iterator<Item = &'s str> + 's {
    shape
        .fields
        .iter()
        .map(|(field, _)| field.json_name.as_str())
        .chain(shape.oneofs.iter().flat_map(|oneof| {
            oneof
                .variants
                .iter()
                .map(|(variant, _)| variant.json_name.as_str())
        }))
}
