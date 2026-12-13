//! The codec round trips (design §7, `conformance/codec/`): every
//! construct the generated proto3 JSON codecs handle, run against
//! prost-reflect.
//!
//! This test samples each message of `codec.proto` from a fixed seed (the
//! sampler in `common/sample.rs`, which the route properties share) and
//! has prost-reflect write each sample's proto3 JSON in three forms:
//!
//! - `canonical`: defaults left out, JSON names;
//! - `defaults`: every default written, JSON names;
//! - `proto names, unknown fields`: defaults left out, proto field names,
//!   and a field no message declares added to every message object.
//!
//! What a generated encoder must write back after its decoder reads a
//! form is prost-reflect's canonical form, but for the differences the
//! design allows ([`allowed_differences`]) and for an `Any`'s packed
//! message, which the runtime holds as the JSON it received and writes
//! back as it is (§3.5).
//!
//! It writes the samples as Elm data (`Generated.Codec.Data`, and
//! `Generated.Codec.DataInt64Int` with 64-bit values an Elm `Int` holds),
//! the modules generated from `codec.proto` under each option set
//! (`Generated.Codec.<Set>.*`), and a table of each set's codecs
//! (`Generated.Codec.Codecs`), all under `tests/Generated/Codec/`. That
//! tree is gitignored and rewritten by every run of this test, which
//! `just tests-gen` runs with the depth test: nothing generated is
//! committed, so a generator change shows in review once, in the
//! conformance corpus, and the fixed seed keeps the samples the same from
//! run to run.
//! `tests/Codec/RoundTripTest.elm` decodes every form with the generated
//! decoder, re-encodes it with the generated encoder and compares the
//! JSON with the expected, structurally and numbers by value.
//!
//! The binary oracle: each sample's protobuf binary too, written
//! deterministically ([`encode_sorted`] of [`canonical_message`]), which
//! prost-reflect must read back as the sample, under the binary sets
//! (`codec=both`, also with `int64=int`, with `int64=int` and targets
//! holding some fields as strings, with `bytes=bytes`, and with
//! `bytes=bytes` and targets holding some fields as strings,
//! `codec=binary`, and `unknown_fields=keep`, also with targets dropping
//! some messages' unknown fields); `tests/Codec/BinaryRoundTripTest.elm`
//! decodes it with the generated binary decoder and must re-encode the
//! same bytes.
//!
//! It also writes the corpus case `unknown_enums_targets_default`, a kept
//! and a dropped enum in every placement, under its options and the module
//! prefix `Generated.EnumTargets`, for
//! `tests/Codec/UnknownEnumsTargetsTest.elm`.

use std::fs;

use elm_connect_gen::elm::ast::{BinOp, Decl, Exposing, Expr, Import, Module, ModuleName, Type};
use elm_connect_gen::elm::build::{
    apply, binop, list, qualified, record, string, tuple2, ty, ty_qualified, var,
};
use elm_connect_gen::{Options, generate};
use prost::Message as _;
use prost_reflect::{
    DescriptorPool, DeserializeOptions, DynamicMessage, FieldDescriptor, Kind, MapKey,
    MessageDescriptor, ReflectMessage, SerializeOptions, Value,
};
use serde_json::Value as Json;

mod common;
use common::{files_under, repo_root, write_case};
#[path = "common/sample.rs"]
mod sample;
use sample::{Profile, Rng, sample_message, sample_value};

/// The proto files, under `conformance/codec/`.
const PROTOS: [&str; 2] = ["codec.proto", "other.proto"];

/// The seed of the sampling and the number of samples per message under
/// [`WIDE`]; [`NARROW`] takes half as many, since only its 64-bit values
/// differ. Changing either re-samples every message, which rewrites the
/// data modules. `ELM_CONNECT_CODEC_SAMPLES` overrides the number for a
/// deeper run (`conformance/README.md`).
const SEED: u64 = 0x2026_1020;
const PER_MESSAGE: usize = 8;

fn per_message(profile: &Profile) -> usize {
    let n = match std::env::var("ELM_CONNECT_CODEC_SAMPLES") {
        Ok(n) => n
            .parse()
            .unwrap_or_else(|_| panic!("ELM_CONNECT_CODEC_SAMPLES={n} is not a number")),
        Err(_) => PER_MESSAGE,
    };
    if profile.wide { n } else { n.div_ceil(2) }
}

/// Strings of what JSON and an Elm literal must escape (C0 controls
/// included), reserved characters and multi-byte UTF-8; 64-bit integers
/// over their whole range.
const WIDE: Profile = Profile {
    chars: "azAZ09-_.~/?#&=% +:@!$'()*,;[]<>\"\\\n\r\t\u{0}\u{1}\u{8}\u{C}\u{1F}\u{7F}\u{2028}éßΩ中✓😀\u{10348}",
    wide: true,
    depth: 1,
    items: 3,
};

/// As [`WIDE`], with 64-bit values within ±(2^53 − 1), which `int64=int`
/// holds.
const NARROW: Profile = Profile {
    wide: false,
    ..WIDE
};

/// An option set the modules are generated under: the module prefix's
/// last part, the protoc parameter, and the name of its codec table in
/// `Generated.Codec.Codecs`.
struct OptionSet {
    prefix: &'static str,
    parameter: &'static str,
    table: &'static str,
    /// Whether the set's messages get proto3 JSON codecs, and binary ones.
    json: bool,
    binary: bool,
}

const SETS: [OptionSet; 14] = [
    OptionSet {
        prefix: "Default",
        parameter: "",
        table: "default",
        json: true,
        binary: false,
    },
    OptionSet {
        prefix: "Int64Int",
        parameter: "int64=int",
        table: "int64Int",
        json: true,
        binary: false,
    },
    OptionSet {
        prefix: "BytesBytes",
        parameter: "bytes=bytes",
        table: "bytesBytes",
        json: true,
        binary: false,
    },
    OptionSet {
        prefix: "Both",
        parameter: "codec=both",
        table: "both",
        json: true,
        binary: true,
    },
    OptionSet {
        prefix: "BothInt64Int",
        parameter: "codec=both,int64=int",
        table: "bothInt64Int",
        json: true,
        binary: true,
    },
    // Mixed shapes: `int64=int`, with targets holding a field, a message,
    // a map's values, a oneof member and a wrapper as strings.
    OptionSet {
        prefix: "Mixed",
        parameter: "codec=both,int64=int,int64=codec.v1.Scalars.int64:string,\
                    int64=codec.v1.Scalars.fixed64:string,int64=codec.v1.Repeated:string,\
                    int64=codec.v1.Maps.uint32_int64:string,int64=codec.v1.Choice.big:string,\
                    int64=codec.v1.Wrappers.int64:string",
        table: "mixed",
        json: true,
        binary: true,
    },
    OptionSet {
        prefix: "BothBytesBytes",
        parameter: "codec=both,bytes=bytes",
        table: "bothBytesBytes",
        json: true,
        binary: true,
    },
    // Mixed shapes: `bytes=bytes`, with targets holding a field, a
    // message, a map's values, a oneof member and a wrapper as strings.
    OptionSet {
        prefix: "MixedBytes",
        parameter: "codec=both,bytes=bytes,bytes=codec.v1.Scalars.bytes:string,\
                    bytes=codec.v1.Repeated:string,bytes=codec.v1.Maps.sfixed32_bytes:string,\
                    bytes=codec.v1.Choice.data:string,bytes=codec.v1.Wrappers.bytes:string",
        table: "mixedBytes",
        json: true,
        binary: true,
    },
    OptionSet {
        prefix: "Binary",
        parameter: "codec=binary",
        table: "binary",
        json: false,
        binary: true,
    },
    OptionSet {
        prefix: "Keep",
        parameter: "codec=both,unknown_fields=keep",
        table: "keep",
        json: true,
        binary: true,
    },
    // A mixed tree: `unknown_fields=keep`, with targets dropping a
    // message, a package and a message held by a kept one, and keeping a
    // message nested in a dropped one.
    OptionSet {
        prefix: "MixedKeep",
        parameter: "codec=both,unknown_fields=keep,unknown_fields=codec.v1.Outer:drop,\
                    unknown_fields=codec.v1.Outer.Inner:keep,unknown_fields=codec.v1.Leaf:drop,\
                    unknown_fields=codec.other.v1:drop",
        table: "mixedKeep",
        json: true,
        binary: true,
    },
    OptionSet {
        prefix: "Reject",
        parameter: "unknown_json_fields=reject",
        table: "reject",
        json: true,
        binary: true,
    },
    OptionSet {
        prefix: "EnumKeep",
        parameter: "codec=both,unknown_enums=keep",
        table: "enumKeep",
        json: true,
        binary: true,
    },
    OptionSet {
        prefix: "EnumKeepReject",
        parameter: "unknown_enums=keep,unknown_json_fields=reject",
        table: "enumKeepReject",
        json: true,
        binary: true,
    },
];

/// The module prefix of the older schema's modules: `codec.proto` with
/// about half its fields removed ([`older_pool`]), generated under
/// `unknown_fields=keep`, so that every sample read under it has unknown
/// fields of every kind.
const OLDER: &str = "OlderKeep";

/// `pool` with `codec.proto` made an older version of itself: every field
/// of an odd number left out of every message but map entries, except a
/// oneof's last remaining member, so each oneof keeps one. Its samples,
/// read under the older schema, carry the left-out fields as unknown.
fn older_pool(pool: &DescriptorPool) -> DescriptorPool {
    fn strip(message: &mut prost_types::DescriptorProto) {
        let is_entry = message
            .options
            .as_ref()
            .is_some_and(|o| o.map_entry.unwrap_or(false));
        if !is_entry {
            let mut kept = Vec::new();
            let fields = std::mem::take(&mut message.field);
            for (i, field) in fields.iter().enumerate() {
                let odd = field.number.unwrap_or(0) % 2 == 1;
                let last_of_oneof = field.oneof_index.is_some_and(|o| {
                    !kept
                        .iter()
                        .any(|k: &prost_types::FieldDescriptorProto| k.oneof_index == Some(o))
                        && !fields[i + 1..].iter().any(|f| f.oneof_index == Some(o))
                });
                if !odd || last_of_oneof {
                    kept.push(field.clone());
                }
            }
            message.field = kept;
        }
        for nested in &mut message.nested_type {
            strip(nested);
        }
    }
    let files = pool
        .file_descriptor_protos()
        .cloned()
        .map(|mut file| {
            file.source_code_info = None;
            if file.name() == "codec.proto" {
                for message in &mut file.message_type {
                    strip(message);
                }
            }
            file
        })
        .collect();
    DescriptorPool::from_file_descriptor_set(prost_types::FileDescriptorSet { file: files })
        .expect("the older schema is valid")
}

impl OptionSet {
    fn options(&self) -> Options {
        let prefix = format!("module_prefix=Generated.Codec.{}", self.prefix);
        let parameter = if self.parameter.is_empty() {
            prefix
        } else {
            format!("{},{prefix}", self.parameter)
        };
        Options::from_parameter(&parameter).expect("valid options")
    }
}

fn pool() -> DescriptorPool {
    let dir = repo_root().join("conformance/codec");
    let mut compiler =
        protox::Compiler::with_file_resolver(elm_connect_gen::googleapis::resolver([dir]));
    compiler.include_imports(true).include_source_info(true);
    compiler
        .open_files(PROTOS)
        .unwrap_or_else(|e| panic!("conformance/codec does not compile: {e:?}"));
    compiler.descriptor_pool()
}

/// The messages sampled: every top-level message of `codec.proto`, in
/// declaration order. Nested and other-package messages are reached
/// through them.
fn messages(pool: &DescriptorPool) -> Vec<MessageDescriptor> {
    pool.get_file_by_name("codec.proto")
        .expect("codec.proto")
        .messages()
        .collect()
}

// The oracle.

fn serialize(message: &DynamicMessage, skip_defaults: bool, proto_names: bool) -> Json {
    message
        .serialize_with_options(
            serde_json::value::Serializer,
            &SerializeOptions::new()
                .skip_default_fields(skip_defaults)
                .use_proto_field_name(proto_names),
        )
        .unwrap_or_else(|e| panic!("prost-reflect cannot write {message:?}: {e}"))
}

/// A message type whose JSON this test walks into: one of the protos',
/// not a well-known type, whose JSON forms are the runtime's own (§3.5).
fn walked(kind: &Kind) -> Option<&MessageDescriptor> {
    match kind {
        Kind::Message(m) if !m.full_name().starts_with("google.protobuf.") => Some(m),
        _ => None,
    }
}

/// The value of `field` in `json`, a message's object, under its JSON or
/// its proto name.
fn member<'a>(json: &'a Json, field: &FieldDescriptor) -> Option<&'a Json> {
    json.get(field.json_name())
        .or_else(|| json.get(field.name()))
}

/// The JSON object key of a map key.
fn key_text(key: &MapKey) -> String {
    match key {
        MapKey::Bool(b) => b.to_string(),
        MapKey::I32(n) => n.to_string(),
        MapKey::I64(n) => n.to_string(),
        MapKey::U32(n) => n.to_string(),
        MapKey::U64(n) => n.to_string(),
        MapKey::String(s) => s.clone(),
    }
}

/// Calls `each` with every value of `field` in `target` and the same
/// value in `source`, two forms of a message's object, each keyed by
/// either name: the field's value, each element, or each map value.
fn each_value(
    field: &FieldDescriptor,
    target: &mut Json,
    source: &Json,
    each: &mut dyn FnMut(&Kind, &mut Json, &Json),
) {
    let key = if target.get(field.json_name()).is_some() {
        field.json_name()
    } else {
        field.name()
    };
    let (Some(target), Some(source)) = (target.get_mut(key), member(source, field)) else {
        return;
    };
    if field.is_map() {
        let Kind::Message(entry) = field.kind() else {
            unreachable!()
        };
        let kind = entry.map_entry_value_field().kind();
        if let Json::Object(entries) = target {
            for (key, value) in entries.iter_mut() {
                if let Some(from) = source.get(key) {
                    each(&kind, value, from);
                }
            }
        }
    } else if field.is_list() {
        if let (Json::Array(items), Json::Array(from)) = (target, source) {
            for (value, from) in items.iter_mut().zip(from) {
                each(&field.kind(), value, from);
            }
        }
    } else {
        each(&field.kind(), target, source);
    }
}

/// The key the `unknown` form adds to every message object.
const UNKNOWN: &str = "zzUnknownField";

/// `json`, a message of type `descriptor`, with [`UNKNOWN`] added to it
/// and to every message within it, but those inside an `Any`, which the
/// runtime passes through.
fn add_unknown(descriptor: &MessageDescriptor, json: &mut Json) {
    let copy = json.clone();
    for field in descriptor.fields() {
        each_value(&field, json, &copy, &mut |kind, value, _| {
            if let Some(inner) = walked(kind) {
                add_unknown(inner, value);
            }
        });
    }
    if let Json::Object(object) = json {
        object.insert(
            UNKNOWN.into(),
            serde_json::json!({ "a": [1, null, "x", { "b": true }] }),
        );
    }
}

/// The differences between what prost-reflect writes and what the
/// generated encoders write that the design allows, applied to `json`,
/// `message`'s canonical JSON, for the encoder that decoded `input`, the
/// form it read, at every level but inside an `Any`:
///
/// - A float or double field without presence that the input holds as
///   `-0` is written as `0` (§3.4: only `0` is left out, and JavaScript's
///   JSON writer has no negative zero); prost-reflect's canonical form
///   leaves it out as a default. (A form without it decodes as `0`, which
///   the encoder leaves out too.)
///
/// Everything else must match; `-0` written elsewhere as `0` does, since
/// numbers compare by value.
fn allowed_differences(message: &DynamicMessage, json: &mut Json, input: &Json) {
    for field in message.descriptor().fields() {
        let kind = field.kind();
        let singular = !field.is_list() && !field.is_map();
        if singular && !field.supports_presence() {
            let negative_zero = match message.get_field(&field).as_ref() {
                Value::F64(x) => *x == 0.0 && x.is_sign_negative(),
                Value::F32(x) => *x == 0.0 && x.is_sign_negative(),
                _ => false,
            };
            if negative_zero && member(input, &field).is_some() {
                json[field.json_name()] = serde_json::json!(0);
            }
        }
        if walked(&kind).is_none() || !message.has_field(&field) {
            continue;
        }
        let (Some(value), Some(input)) = (json.get_mut(field.json_name()), member(input, &field))
        else {
            continue;
        };
        match message.get_field(&field).as_ref() {
            Value::Message(inner) => allowed_differences(inner, value, input),
            Value::List(items) => {
                let inputs = input.as_array().expect("an array");
                for ((item, json), input) in items
                    .iter()
                    .zip(value.as_array_mut().expect("an array"))
                    .zip(inputs)
                {
                    if let Value::Message(inner) = item {
                        allowed_differences(inner, json, input);
                    }
                }
            }
            Value::Map(entries) => {
                for (key, item) in entries {
                    let key = key_text(key);
                    if let (Value::Message(inner), Some(json), Some(input)) =
                        (item, value.get_mut(&key), input.get(&key))
                    {
                        allowed_differences(inner, json, input);
                    }
                }
            }
            _ => {}
        }
    }
}

/// One sampled message, as the Elm tests take it.
struct Sample {
    name: String,
    message: DynamicMessage,
    canonical: Json,
    /// What the encoder writes after decoding the canonical form, when
    /// that is not the canonical form itself ([`allowed_differences`]).
    expected: Option<Json>,
    /// The other forms.
    forms: Vec<Form>,
    /// The protobuf binary of [`canonical_message`] of the sample, written
    /// deterministically ([`encode_sorted`]): what a generated binary
    /// encoder must write after its decoder reads it.
    binary: Vec<u8>,
    /// What the generated JSON encoder writes after the binary decoder
    /// reads [`Sample::binary`], when that is not what prost-reflect
    /// writes: an `Any` is written as its packed message's canonical JSON,
    /// through the registry, whichever form it was read from.
    binary_json: Option<Json>,
}

struct Form {
    form: &'static str,
    input: Json,
    /// What the encoder writes after decoding this form, when that is not
    /// what it writes after decoding the canonical form (an `Any` written
    /// with its defaults or under proto names).
    expected: Option<Json>,
}

impl Sample {
    /// Every form: the canonical, then the others.
    fn inputs(&self) -> impl Iterator<Item = (&str, &Json)> {
        std::iter::once(("canonical", &self.canonical))
            .chain(self.forms.iter().map(|f| (f.form, &f.input)))
    }
}

fn sample(name: String, message: DynamicMessage) -> Sample {
    let descriptor = message.descriptor();
    let binary_message = canonical_message(&message);
    let binary = encode_sorted(&binary_message);
    let viewed = serialize(&binary_message, true, false);
    let canonical = serialize(&message, true, false);
    let mut expected = canonical.clone();
    allowed_differences(&message, &mut expected, &canonical);
    let mut unknown = serialize(&message, true, true);
    add_unknown(&descriptor, &mut unknown);
    let forms = [
        ("defaults", serialize(&message, false, false)),
        ("proto names, unknown fields", unknown),
    ]
    .into_iter()
    .map(|(form, input)| {
        let mut own = canonical.clone();
        allowed_differences(&message, &mut own, &input);
        Form {
            form,
            input,
            expected: (own != expected).then_some(own),
        }
    })
    .collect();
    let binary_json = (viewed != expected).then_some(viewed);
    Sample {
        name,
        message,
        expected: (expected != canonical).then_some(expected),
        canonical,
        forms,
        binary,
        binary_json,
    }
}

// The binary oracle.

/// `message` as the generated binary codecs hold it, so that the bytes
/// [`encode_sorted`] writes for it are what they write back: every
/// `Any`'s packed message re-encoded with [`encode_sorted`], since the
/// runtime keeps an `Any`'s bytes as they arrive; and every
/// `google.protobuf.Value` that sets no kind given `null_value`, which
/// prost-reflect leaves unset when it reads JSON's `null`, and which is
/// the null the runtime reads it as and writes. At every level, inside an
/// `Any`'s message too.
fn canonical_message(message: &DynamicMessage) -> DynamicMessage {
    let descriptor = message.descriptor();
    let mut out = message.clone();
    if descriptor.full_name() == "google.protobuf.Value"
        && !descriptor.fields().any(|field| out.has_field(&field))
    {
        out.set_field_by_name("null_value", Value::EnumNumber(0));
    }
    if descriptor.full_name() == "google.protobuf.Any" {
        let url = message
            .get_field_by_name("type_url")
            .and_then(|v| v.as_str().map(str::to_owned))
            .unwrap_or_default();
        if let Some(name) = url.rsplit('/').next().filter(|n| !n.is_empty()) {
            let inner_descriptor = descriptor
                .parent_pool()
                .get_message_by_name(name)
                .unwrap_or_else(|| panic!("an Any of {name}, which the pool lacks"));
            let bytes = message
                .get_field_by_name("value")
                .and_then(|v| v.as_bytes().cloned())
                .unwrap_or_default();
            let inner = DynamicMessage::decode(inner_descriptor, bytes).expect("an Any's message");
            let canonical = encode_sorted(&canonical_message(&inner));
            out.set_field_by_name("value", Value::Bytes(canonical.into()));
        }
        return out;
    }
    for field in descriptor.fields() {
        if !out.has_field(&field) || !matches!(field.kind(), Kind::Message(_)) {
            continue;
        }
        let updated = match out.get_field(&field).as_ref() {
            Value::Message(inner) => Value::Message(canonical_message(inner)),
            Value::List(items) => Value::List(
                items
                    .iter()
                    .map(|item| match item {
                        Value::Message(inner) => Value::Message(canonical_message(inner)),
                        other => other.clone(),
                    })
                    .collect(),
            ),
            Value::Map(entries) => Value::Map(
                entries
                    .iter()
                    .map(|(key, item)| {
                        let item = match item {
                            Value::Message(inner) => Value::Message(canonical_message(inner)),
                            other => other.clone(),
                        };
                        (key.clone(), item)
                    })
                    .collect(),
            ),
            other => other.clone(),
        };
        out.set_field(&field, updated);
    }
    out
}

/// The protobuf binary of `message`, deterministic where prost-reflect's
/// is not: fields in number order, as prost-reflect writes them, but a
/// map's entries in the order of the Elm container that holds them
/// ([`elm_key_order`]) rather than a `HashMap`'s. Each scalar or packed
/// field and each map entry's scalar key or value is written by
/// prost-reflect itself, from a message holding it alone.
fn encode_sorted(message: &DynamicMessage) -> Vec<u8> {
    let descriptor = message.descriptor();
    let mut fields: Vec<(FieldDescriptor, Value)> = message
        .fields()
        .map(|(field, value)| (field, value.clone()))
        .collect();
    fields.sort_by_key(|(field, _)| field.number());
    let mut out = Vec::new();
    for (field, value) in fields {
        match (&value, field.kind()) {
            (Value::Map(entries), Kind::Message(entry)) => {
                let mut entries: Vec<(&MapKey, &Value)> = entries.iter().collect();
                entries.sort_by(|(a, _), (b, _)| elm_key_order(a, b));
                let key_field = entry.map_entry_key_field();
                let value_field = entry.map_entry_value_field();
                for (key, item) in entries {
                    let mut body = alone(&entry, &key_field, key.clone().into());
                    match item {
                        Value::Message(inner) => delimited(&mut body, 2, &encode_sorted(inner)),
                        item => body.extend(alone(&entry, &value_field, item.clone())),
                    }
                    delimited(&mut out, field.number(), &body);
                }
            }
            (Value::Message(inner), _) => {
                delimited(&mut out, field.number(), &encode_sorted(inner));
            }
            (Value::List(items), Kind::Message(_)) => {
                for item in items {
                    if let Value::Message(inner) = item {
                        delimited(&mut out, field.number(), &encode_sorted(inner));
                    }
                }
            }
            (value, _) => out.extend(alone(&descriptor, &field, value.clone())),
        }
    }
    out
}

/// What prost-reflect writes for `field` of a `descriptor` message
/// holding `value` and nothing else: the field's key and value, or nothing
/// for a default without presence.
fn alone(descriptor: &MessageDescriptor, field: &FieldDescriptor, value: Value) -> Vec<u8> {
    let mut message = DynamicMessage::new(descriptor.clone());
    message.set_field(field, value);
    message.encode_to_vec()
}

/// Field `number`, length-delimited, holding `body`.
fn delimited(out: &mut Vec<u8>, number: u32, body: &[u8]) {
    prost::encoding::encode_key(number, prost::encoding::WireType::LengthDelimited, out);
    prost::encoding::encode_varint(body.len() as u64, out);
    out.extend_from_slice(body);
}

/// The order of a map's keys in the Elm container the generated code
/// holds them in: a `Dict` sorts strings by UTF-16 code unit, 32-bit
/// integers by value and 64-bit integers, held as decimal text, by their
/// text; a `bool` map writes `False` first.
fn elm_key_order(a: &MapKey, b: &MapKey) -> std::cmp::Ordering {
    fn text(key: &MapKey) -> Vec<u16> {
        key_text(key).encode_utf16().collect()
    }
    match (a, b) {
        (MapKey::I32(x), MapKey::I32(y)) => x.cmp(y),
        (MapKey::U32(x), MapKey::U32(y)) => x.cmp(y),
        (MapKey::Bool(x), MapKey::Bool(y)) => x.cmp(y),
        _ => text(a).cmp(&text(b)),
    }
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// The messages given [`EDGES`] samples as well as random ones.
const EDGED: [&str; 2] = ["codec.v1.Scalars", "codec.v1.Wrappers"];

/// The number of edge samples of each of [`EDGED`]: the longest list of
/// [`edge`]'s.
const EDGES: usize = 10;

/// The `n`th edge value of kind `kind`, cycling through the bounds and
/// special values of each: what a random sample reaches only by chance.
fn edge(kind: &Kind, profile: &Profile, n: usize) -> Value {
    fn nth<T: Clone>(items: &[T], n: usize) -> T {
        items[n % items.len()].clone()
    }
    const SAFE: i64 = (1 << 53) - 1;
    match kind {
        Kind::Double => Value::F64(nth(
            &[
                f64::NAN,
                f64::INFINITY,
                f64::NEG_INFINITY,
                -0.0,
                f64::MAX,
                f64::MIN,
                f64::MIN_POSITIVE,
                5e-324,
                1e21,
                1e-7,
            ],
            n,
        )),
        Kind::Float => Value::F32(nth(
            &[
                f32::NAN,
                f32::INFINITY,
                f32::NEG_INFINITY,
                -0.0,
                f32::MAX,
                f32::MIN,
                f32::MIN_POSITIVE,
                1e-45,
                0.1,
            ],
            n,
        )),
        Kind::Int32 | Kind::Sint32 | Kind::Sfixed32 => {
            Value::I32(nth(&[i32::MIN, i32::MAX, -1, 1], n))
        }
        Kind::Uint32 | Kind::Fixed32 => Value::U32(nth(&[u32::MAX, 1], n)),
        Kind::Int64 | Kind::Sint64 | Kind::Sfixed64 if profile.wide => {
            Value::I64(nth(&[i64::MIN, i64::MAX, SAFE + 1, -SAFE - 2, SAFE, -1], n))
        }
        Kind::Int64 | Kind::Sint64 | Kind::Sfixed64 => Value::I64(nth(&[SAFE, -SAFE, -1], n)),
        Kind::Uint64 | Kind::Fixed64 if profile.wide => {
            Value::U64(nth(&[u64::MAX, 1 << 63, (1 << 53) + 1], n))
        }
        Kind::Uint64 | Kind::Fixed64 => Value::U64(nth(&[SAFE as u64, 1], n)),
        Kind::Bool => Value::Bool(true),
        Kind::String => Value::String(
            nth(
                &[
                    "\u{0}\u{1}\u{1F}\u{7F}\"\\/",
                    "😀\u{10348}中é",
                    " ",
                    "\u{2028}\n\r\t",
                ],
                n,
            )
            .to_owned(),
        ),
        // `+` and `/`, which the URL-safe alphabet writes as `-` and `_`,
        // and each length of padding.
        Kind::Bytes => Value::Bytes(
            nth(
                &[
                    &[0xFB, 0xFF][..],
                    &[0xFF, 0xFE, 0xFD],
                    &[0],
                    &[0x3E, 0x3F, 0xFF, 0x00],
                ],
                n,
            )
            .to_vec()
            .into(),
        ),
        Kind::Enum(e) => {
            let values: Vec<i32> = e.values().map(|v| v.number()).collect();
            Value::EnumNumber(nth(&values, n))
        }
        // A wrapper, finite: prost-reflect writes a `DoubleValue` or
        // `FloatValue` holding NaN or an infinity as `null`.
        Kind::Message(m) => {
            let mut message = DynamicMessage::new(m.clone());
            let field = m.get_field_by_name("value").expect("a wrapper");
            let value = match edge(&field.kind(), profile, n) {
                Value::F64(x) if x.is_nan() => Value::F64(-0.0),
                Value::F32(x) if x.is_nan() => Value::F32(-0.0),
                Value::F64(x) if x.is_infinite() => Value::F64(x.clamp(f64::MIN, f64::MAX)),
                Value::F32(x) if x.is_infinite() => Value::F32(x.clamp(f32::MIN, f32::MAX)),
                value => value,
            };
            message.set_field(&field, value);
            Value::Message(message)
        }
    }
}

/// The `n`th edge sample of `descriptor`: each singular field at its
/// `n`th [`edge`] value.
fn edge_message(descriptor: &MessageDescriptor, profile: &Profile, n: usize) -> DynamicMessage {
    let mut message = DynamicMessage::new(descriptor.clone());
    for field in descriptor.fields().filter(|f| !f.is_list() && !f.is_map()) {
        message.set_field(&field, edge(&field.kind(), profile, n));
    }
    message
}

/// The samples of every message of `codec.proto` drawn under `profile`:
/// [`per_message`] of each; for each oneof of each, one with each member
/// set, so that every member is sampled whatever the seed; and [`EDGES`]
/// of each of [`EDGED`].
fn samples(pool: &DescriptorPool, profile: &Profile) -> Vec<Sample> {
    let mut rng = Rng(SEED);
    let mut samples = Vec::new();
    for descriptor in messages(pool) {
        let name = descriptor.full_name();
        if EDGED.contains(&name) {
            for n in 0..EDGES {
                let message = edge_message(&descriptor, profile, n);
                samples.push(sample(format!("{name} edge #{n}"), message));
            }
        }
        for n in 0..per_message(profile) {
            let message = sample_message(&mut rng, profile, &descriptor, 0);
            samples.push(sample(format!("{name} #{n}"), message));
        }
        for oneof in descriptor.oneofs().filter(|o| !o.is_synthetic()) {
            for field in oneof.fields() {
                let mut message = sample_message(&mut rng, profile, &descriptor, 0);
                let value = sample_value(&mut rng, profile, &field.kind(), 0);
                message.set_field(&field, value);
                samples.push(sample(format!("{name} {}", field.name()), message));
            }
        }
    }
    samples
}

/// Each form is proto3 JSON that prost-reflect reads back as the sample it
/// was written from.
#[test]
fn every_form_reads_back_as_its_sample() {
    let pool = pool();
    let lenient = DeserializeOptions::new().deny_unknown_fields(false);
    let mut failures = Vec::new();
    for profile in [WIDE, NARROW] {
        for sample in samples(&pool, &profile) {
            let want = serialize(&sample.message, true, false);
            for (form, input) in sample.inputs() {
                match DynamicMessage::deserialize_with_options(
                    sample.message.descriptor(),
                    input.clone(),
                    &lenient,
                ) {
                    Ok(read) if serialize(&read, true, false) == want => {}
                    Ok(read) => failures.push(format!(
                        "{} ({form}): reads back as {}, not {want}",
                        sample.name,
                        serialize(&read, true, false)
                    )),
                    Err(e) => failures.push(format!("{} ({form}): {e}", sample.name)),
                }
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// Each sample's binary is protobuf that prost-reflect reads back as the
/// sample as the binary codecs hold it ([`canonical_message`]). The
/// generated encoders must write these bytes exactly
/// (`tests/Codec/BinaryRoundTripTest.elm`), so prost-reflect reads what
/// they write. Prints how many samples prost-reflect's own encoding writes
/// byte for byte the same: all but those whose maps hold two or more
/// entries, which it writes in `HashMap` order, and those the canonical
/// form changes.
#[test]
fn every_binary_reads_back_as_its_sample() {
    let pool = pool();
    let mut failures = Vec::new();
    let (mut total, mut same) = (0, 0);
    for profile in [WIDE, NARROW] {
        for sample in samples(&pool, &profile) {
            total += 1;
            let want = canonical_message(&sample.message);
            if sample.message.encode_to_vec() == sample.binary {
                same += 1;
            }
            match DynamicMessage::decode(sample.message.descriptor(), sample.binary.as_slice()) {
                Ok(read) if serialize(&read, false, false) == serialize(&want, false, false) => {}
                Ok(read) => failures.push(format!(
                    "{}: reads back as {}, not {}",
                    sample.name,
                    serialize(&read, false, false),
                    serialize(&want, false, false)
                )),
                Err(e) => failures.push(format!("{}: {e}", sample.name)),
            }
            if encode_sorted(&want) != sample.binary {
                failures.push(format!("{}: not deterministic", sample.name));
            }
        }
    }
    eprintln!("binary oracle: {total} samples, {same} byte for byte prost-reflect's own encoding");
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// The constructs the layer is for each appear in the pinned samples, so
/// a change of seed, count or sampler cannot quietly drop one.
#[test]
fn the_samples_cover_every_construct() {
    let pool = pool();
    let text: String = samples(&pool, &WIDE)
        .iter()
        .flat_map(|s| {
            s.inputs()
                .map(|(_, input)| input.to_string())
                .collect::<Vec<_>>()
        })
        .collect::<Vec<_>>()
        .join("\n");
    let missing: Vec<&str> = COVERED
        .iter()
        .filter(|(_, needle)| !text.contains(needle))
        .map(|(construct, _)| *construct)
        .collect();
    assert!(missing.is_empty(), "not sampled: {missing:?}");
}

/// Each construct, and a piece of JSON only a sample holding it writes.
const COVERED: &[(&str, &str)] = &[
    ("json_name override", "\"overridden\":"),
    ("json_name override on a message field", "\"leafy\":{"),
    ("json_name override on a oneof member", "\"memberJson\":"),
    ("oneof message member", "\"leaf\":{"),
    ("oneof Empty member", "\"nothing\":{}"),
    ("singular Empty field", "\"empty\":{}"),
    ("oneof Value member", "\"json\":"),
    ("oneof int64 member", "\"big\":\""),
    ("oneof enum member", "\"kind\":\"KIND_"),
    ("oneof member under its proto name", "\"two_words\":"),
    ("Any of a message", "\"@type\":\"type.googleapis.com/codec."),
    (
        "Any of a well-known type",
        "\"@type\":\"type.googleapis.com/google.protobuf.",
    ),
    ("Struct", "\"struct\":{"),
    ("ListValue", "\"list\":["),
    ("nested enum", "\"MODE_"),
    ("other package", "\"SHADE_"),
    ("recursion", "\"left\":{"),
    ("recursion through a oneof", "\"next\":{"),
    ("bool map key", "\"true\":"),
    ("int32 map key", "\"int32Kind\":{\""),
    ("uint64 map key", "\"uint64String\":{\""),
    ("NaN", "\"NaN\""),
    ("-Infinity", "\"-Infinity\""),
    ("C0 control", "\\u0000"),
    ("wrapper", "\"int64\":\""),
];

// The Elm data.

/// The generated tree, under the repository.
const GENERATED: &str = "tests/Generated/Codec";

/// Writes `content` to the file at `path` under the repository unless it
/// holds it already, so a run that changes nothing leaves the Elm
/// compiler's cache valid.
fn write(path: &str, content: &str) {
    let file = repo_root().join(path);
    if fs::read_to_string(&file).is_ok_and(|have| have == content) {
        return;
    }
    fs::create_dir_all(file.parent().expect("a parent")).expect("create");
    fs::write(&file, content).unwrap_or_else(|e| panic!("write {}: {e}", file.display()));
}

fn import(name: &str) -> Import {
    Import {
        module: ModuleName::new(name),
        alias: None,
        exposing: None,
    }
}

fn maybe_json(json: &Option<Json>) -> Expr {
    match json {
        None => var("Nothing"),
        Some(json) => apply(var("Just"), [string(json.to_string())]),
    }
}

/// The samples as an Elm module `name` of `Codec.RoundTrip.Sample`s.
fn data_module(name: &str, profile: &str, samples: &[Sample]) -> Module {
    let items = samples.iter().map(|sample| {
        let forms = sample.forms.iter().map(|form| {
            record([
                ("form", string(form.form)),
                ("input", string(form.input.to_string())),
                ("expected", maybe_json(&form.expected)),
            ])
        });
        record([
            ("name", string(sample.name.clone())),
            (
                "message",
                string(sample.message.descriptor().full_name().to_owned()),
            ),
            ("canonical", string(sample.canonical.to_string())),
            ("expected", maybe_json(&sample.expected)),
            ("forms", list(forms)),
            ("binary", string(hex(&sample.binary))),
            ("binaryJson", maybe_json(&sample.binary_json)),
        ])
    });
    Module {
        header: Some(format!(
            "Generated by the codec test (crates/elm-connect-gen/tests/codec.rs): the messages \
             of conformance/codec/codec.proto sampled {profile}, as prost-reflect writes them, \
             and what the generated encoders write back. Do not edit; `just tests-gen` \
             rewrites it."
        )),
        name: ModuleName::new(name),
        doc: None,
        exposing: Exposing::All,
        imports: vec![import("Codec.RoundTrip")],
        decls: vec![Decl::Value {
            doc: None,
            name: "samples".into(),
            annotation: ty("List", [ty_qualified("Codec.RoundTrip", "Sample", [])]),
            params: Vec::new(),
            body: Expr::List(items.collect()),
        }],
    }
}

/// Each option set's codecs of every sampled message, by full name: the
/// JSON codecs of the sets that have them (`default`, ...), and the binary
/// codecs of those that have them (`bothBinary`, ...), beside the JSON
/// codecs where the set has both.
fn codecs_module(pool: &DescriptorPool) -> Module {
    let mut imports = vec![
        import("Codec.RoundTrip"),
        import("Codec.BinaryRoundTrip"),
        import("Json.Encode"),
        import("Proto.Json.Encode"),
        import("Proto.Registry"),
        import("Proto.WellKnown"),
    ];
    let mut decls = Vec::new();
    for set in &SETS {
        let module = format!("Generated.Codec.{}.Codec.V1", set.prefix);
        imports.push(import(&module));
        let value = |name: String| qualified(module.as_str(), name);
        let other = format!("Generated.Codec.{}.Codec.Other.V1", set.prefix);
        imports.push(import(&other));
        // A message that reaches an `Any` has JSON codecs taking a
        // registry: here both packages' and the well-known types', which
        // every packed sample's type is in. Its encoder can fail; `null`
        // stands for an `Err`, which no sample expects.
        let types = || {
            apply(
                qualified("Proto.Registry", "unionAll"),
                [list([
                    value("registry".to_owned()),
                    qualified(other.as_str(), "registry"),
                    qualified("Proto.WellKnown", "registry"),
                ])],
            )
        };
        let encoder = |descriptor: &MessageDescriptor| {
            let name = descriptor.name();
            binop(
                BinOp::ComposeR,
                value(format!("encode{name}")),
                binop(
                    BinOp::ComposeR,
                    apply(qualified("Proto.Json.Encode", "encodeWith"), [types()]),
                    apply(
                        qualified("Result", "withDefault"),
                        [qualified("Json.Encode", "null")],
                    ),
                ),
            )
        };
        let decoder = |descriptor: &MessageDescriptor| {
            let name = descriptor.name();
            if reaches_any(descriptor, &mut Vec::new()) {
                apply(value(format!("decode{name}With")), [types()])
            } else {
                value(format!("decode{name}"))
            }
        };
        if set.json {
            let rows = messages(pool).into_iter().map(|descriptor| {
                tuple2(
                    string(descriptor.full_name().to_owned()),
                    apply(
                        qualified("Codec.RoundTrip", "codec"),
                        [decoder(&descriptor), encoder(&descriptor)],
                    ),
                )
            });
            decls.push(table(set.table.to_owned(), "Codec.RoundTrip", list(rows)));
        }
        if set.binary {
            let rows = messages(pool).into_iter().map(|descriptor| {
                let name = descriptor.name();
                let row = if set.json {
                    apply(
                        qualified("Codec.BinaryRoundTrip", "both"),
                        [
                            value(format!("decode{name}Binary")),
                            value(format!("encode{name}Binary")),
                            decoder(&descriptor),
                            encoder(&descriptor),
                        ],
                    )
                } else {
                    apply(
                        qualified("Codec.BinaryRoundTrip", "binaryOnly"),
                        [
                            value(format!("decode{name}Binary")),
                            value(format!("encode{name}Binary")),
                        ],
                    )
                };
                tuple2(string(descriptor.full_name().to_owned()), row)
            });
            decls.push(table(
                format!("{}Binary", set.table),
                "Codec.BinaryRoundTrip",
                list(rows),
            ));
        }
    }
    // Each message under the older schema beside the full one, for the
    // round trip through a schema that does not know every field.
    let older = format!("Generated.Codec.{OLDER}.Codec.V1");
    imports.push(import(&older));
    imports.push(import("Codec.UnknownRoundTrip"));
    let rows = messages(pool).into_iter().map(|descriptor| {
        let name = descriptor.name();
        tuple2(
            string(descriptor.full_name().to_owned()),
            apply(
                qualified("Codec.UnknownRoundTrip", "codec"),
                [
                    qualified(older.as_str(), format!("decode{name}Binary")),
                    qualified(older.as_str(), format!("encode{name}Binary")),
                    qualified(
                        "Generated.Codec.Both.Codec.V1",
                        format!("decode{name}Binary"),
                    ),
                    qualified(
                        "Generated.Codec.Both.Codec.V1",
                        format!("encode{name}Binary"),
                    ),
                ],
            ),
        )
    });
    decls.push(table(
        "olderKeep".to_owned(),
        "Codec.UnknownRoundTrip",
        list(rows),
    ));
    Module {
        header: Some(
            "Generated by the codec test (crates/elm-connect-gen/tests/codec.rs): the codecs of \
             each message of conformance/codec/codec.proto under each option set. Do not edit; \
             `just tests-gen` rewrites it."
                .into(),
        ),
        name: ModuleName::new("Generated.Codec.Codecs"),
        doc: None,
        exposing: Exposing::All,
        imports,
        decls,
    }
}

/// `name : List ( String, <module>.Codec )` holding `rows`.
/// Whether `descriptor` holds a `google.protobuf.Any`, in a field, a map
/// value or a oneof member, or a message that does; `seen` holds the
/// messages on the way, so that a cycle ends.
fn reaches_any(descriptor: &MessageDescriptor, seen: &mut Vec<String>) -> bool {
    if seen.iter().any(|name| name == descriptor.full_name()) {
        return false;
    }
    seen.push(descriptor.full_name().to_owned());
    descriptor.fields().any(|field| match field.kind() {
        Kind::Message(entry) if field.is_map() => match entry.map_entry_value_field().kind() {
            Kind::Message(value) => {
                value.full_name() == "google.protobuf.Any" || reaches_any(&value, seen)
            }
            _ => false,
        },
        Kind::Message(message) => {
            message.full_name() == "google.protobuf.Any" || reaches_any(&message, seen)
        }
        _ => false,
    })
}

fn table(name: String, module: &str, rows: Expr) -> Decl {
    Decl::Value {
        doc: None,
        name,
        annotation: ty(
            "List",
            [Type::Tuple(vec![
                ty("String", []),
                ty_qualified(module, "Codec", []),
            ])],
        ),
        params: Vec::new(),
        body: rows,
    }
}

#[test]
fn the_unknown_enums_targets_are_written() {
    write_case("unknown_enums_targets_default", "Generated.EnumTargets");
}

#[test]
fn the_codec_round_trips_are_written() {
    let pool = pool();
    let print = elm_connect_gen::elm::print::print_module;
    let mut written = Vec::new();
    let mut emit = |path: String, content: &str| {
        write(&path, content);
        written.push(path);
    };
    for set in &SETS {
        let generated = generate(&pool, &PROTOS, &set.options()).unwrap_or_else(|d| {
            panic!("{}", elm_connect_gen::diagnostics::render_narrow(&d.errors))
        });
        for module in &generated.files {
            let path = format!("tests/{}", module.path);
            assert!(
                path.starts_with(&format!("{GENERATED}/{}/", set.prefix)),
                "{path} is outside {GENERATED}/{}",
                set.prefix
            );
            emit(path, &module.content);
        }
    }
    let older = Options::from_parameter(&format!(
        "codec=binary,unknown_fields=keep,module_prefix=Generated.Codec.{OLDER}"
    ))
    .expect("valid options");
    let generated = generate(&older_pool(&pool), &PROTOS, &older)
        .unwrap_or_else(|d| panic!("{}", elm_connect_gen::diagnostics::render_narrow(&d.errors)));
    for module in &generated.files {
        emit(format!("tests/{}", module.path), &module.content);
    }
    let data = [
        (
            "Generated.Codec.Data",
            "with 64-bit integers over their whole range",
            WIDE,
        ),
        (
            "Generated.Codec.DataInt64Int",
            "with 64-bit integers within ±(2^53 − 1), for int64=int",
            NARROW,
        ),
    ];
    for (name, profile_text, profile) in data {
        let module = data_module(name, profile_text, &samples(&pool, &profile));
        emit(
            format!("tests/{}.elm", name.replace('.', "/")),
            &print(&module),
        );
    }
    emit(
        format!("{GENERATED}/Codecs.elm"),
        &print(&codecs_module(&pool)),
    );
    // A module this run did not write is left from an earlier generator
    // or proto, and would still compile into the Elm tests.
    let root = repo_root().join(GENERATED);
    for stale in files_under(&root)
        .into_iter()
        .filter(|path| !written.contains(&format!("{GENERATED}/{path}")))
    {
        fs::remove_file(root.join(&stale)).expect("remove a stale module");
    }
}
