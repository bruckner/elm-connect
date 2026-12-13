//! The typed intermediate representation between protobuf descriptors and
//! Elm: one [`Package`] per proto package, holding the messages and enums
//! the Elm module for that package will define.
//!
//! The IR holds the type layer (messages, enums, oneofs) and the method
//! layer (services, their methods, and each method's `google.api.http`
//! rule). It keeps proto kinds (scalar kinds, map key kinds, well-known types)
//! and leaves their Elm spelling to the emitter, but every Elm *name* is
//! decided here, by [`crate::naming`] or the rename map
//! ([`crate::Options::rename`], design §3.7), so the emitter never invents
//! one.
//!
//! Invariants a built IR upholds:
//!
//! - Every Elm name is a valid Elm identifier, and names that share an Elm
//!   namespace are unique: record fields within a message, types within a
//!   module, constructors within a module, method values within a service,
//!   and module names across the build (every package's and every
//!   service's). A clash is a diagnostic from `build`, never a silent
//!   rename.
//! - Nested messages and enums are flattened into their package, their Elm
//!   names prefixed by the enclosing message's (`Outer.Inner` becomes
//!   `OuterInner`, or `ShellInner` when `Outer` is renamed `Shell`).
//! - Proto3 `optional` fields are [`Cardinality::Optional`] fields, never
//!   [`Oneof`]s; only real oneofs appear as oneofs.
//! - Every cycle of message references is marked: each field that closes
//!   a cycle of record fields is [`Field::cyclic`], its target has a
//!   [`Message::wrapper`], and each oneof member that closes any other
//!   cycle is [`OneofVariant::cyclic`]. Cycles never cross packages, since
//!   packages that refer to each other in a cycle are a diagnostic.
//! - Every [`TypeName`] refers to a type in a package of the same build,
//!   and the packages' references to each other form no cycle.
//! - `google.protobuf` is never a package; its supported types appear as
//!   [`TypeRef::WellKnown`].
//! - Every message, field, oneof and member, enum and enum value, service
//!   and method carries its [`Doc`]: its comment, its one-line declaration
//!   and whether it is deprecated, for the documentation of what it
//!   becomes in Elm.

mod build;
pub mod comments;
mod counted;
mod cycles;
pub mod declaration;
mod graph;
pub mod nesting;
mod reach;
mod rename;

use std::fmt;

use crate::options::{Bytes, Int64, Options, UnknownEnums, UnknownFields};

pub(crate) use build::declared_fields;
pub use build::{Built, build, build_with, build_with_imports, name_site, unbound_methods};
pub use counted::Counted;
pub use reach::AnyReach;

/// Everything generated from one proto package, across all of its files:
/// the content of one Elm module.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Package {
    /// The proto package name, such as `notes.v1`.
    pub proto_name: String,
    /// The Elm module the package becomes, such as `Notes.V1`.
    pub module: ModuleName,
    /// The generated files that declare this package, sorted by name.
    pub files: Vec<String>,
    /// The package's comments, one per file in [`Package::files`] order
    /// and each written once: a file's leading comment on its `package`
    /// statement or, without one, on its `syntax` statement, cleaned as
    /// [`comments::clean`] cleans it.
    pub comments: Vec<String>,
    /// Every message of the package, nested ones included, in declaration
    /// order (files by name, an enclosing message before its nested ones).
    /// Map entry messages are not messages here; they are
    /// [`Cardinality::Map`] fields.
    pub messages: Vec<Message>,
    /// Every enum of the package, nested ones included, in the same order.
    pub enums: Vec<Enum>,
    /// Every service of the package, in declaration order (files by name).
    pub services: Vec<Service>,
}

/// A proto element that declares an Elm type or constructor, by the
/// names that find it in the descriptor pool the IR was built from: what
/// a problem found after building names to point at its source, since the
/// IR itself keeps no source positions.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Element {
    /// The message of this full name.
    Message(String),
    /// The oneof `name` of the message `message`.
    Oneof { message: String, name: String },
    /// The field `name` of the message `message`, a oneof member included.
    Field { message: String, name: String },
    /// The enum of this full name.
    Enum(String),
    /// The value `name` of the enum `enumeration`.
    EnumValue { enumeration: String, name: String },
}

/// What the proto says about an element for the documentation of what it
/// becomes: its comment, its declaration and its deprecation.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Doc {
    /// The element's leading comment, then its trailing one as a paragraph,
    /// each line without the space after `//` and without trailing
    /// whitespace ([`comments::comment`]); `None` when it has neither.
    pub comment: Option<String>,
    /// The element's one-line declaration, such as `string name = 1;`
    /// ([`declaration`]).
    pub declaration: String,
    /// Whether the element sets the standard `deprecated` option.
    pub deprecated: bool,
}

/// A service: a group of methods, and an Elm module of its own holding
/// one value per method. Its full name is part of each method's Connect
/// path.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Service {
    /// The fully-qualified proto name, such as `notes.v1.Notes`.
    pub proto_full_name: String,
    /// What the proto says about the service.
    pub doc: Doc,
    /// The Elm module of its methods, inside its package's, such as
    /// `Notes.V1.Notes`. No other service's or package's module has this
    /// name.
    pub module: ModuleName,
    /// The methods, in declaration order. Streaming methods are
    /// diagnostics, or under `streaming_methods=skip` left out, so every method
    /// here is unary.
    pub methods: Vec<Method>,
    /// The codec its methods' calls are typed at (`codec=`), which decides
    /// the codecs they carry and whether they have routes: none under
    /// `binary`, as a route takes the request's JSON.
    pub codec: crate::options::Codec,
}

/// A unary RPC method: one Elm value in its service's module (design §4).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Method {
    /// The proto method name, such as `GetNote`; the last segment of its
    /// Connect path.
    pub proto_name: String,
    /// The Elm value of its call, such as `getNote`, unique among the
    /// calls and descriptors of its service's methods.
    pub elm_name: String,
    /// The request type: a [`TypeRef::Message`] or a
    /// [`TypeRef::WellKnown`] message type, never a scalar or an enum.
    pub input: TypeRef,
    /// The response type, under the same rule as [`Method::input`].
    pub output: TypeRef,
    /// The method's declared `idempotency_level`.
    pub idempotency: Idempotency,
    /// The method's `google.api.http` rule, if it has one.
    pub http: Option<HttpRule>,
    /// What the method gets without a rule (`unbound_methods=`), as
    /// resolved for it: a call on the implicit route, or a diagnostic.
    pub unbound_methods: crate::options::UnboundMethods,
    /// One route per HTTP binding: the rule's own first, then each
    /// additional binding's. Empty without a rule.
    pub routes: Vec<crate::route::Route>,
    /// What the proto says about the method.
    pub doc: Doc,
}

impl Method {
    /// The Elm name of the method's descriptor in its service's module,
    /// such as `descriptorGetNote`.
    pub fn descriptor_name(&self) -> String {
        crate::naming::method_descriptor_name(&self.elm_name)
    }
}

/// A method's `idempotency_level` option, as `descriptor.proto` declares
/// it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum Idempotency {
    /// `IDEMPOTENCY_UNKNOWN`, or no option: the method may have side
    /// effects.
    #[default]
    Unknown,
    /// `NO_SIDE_EFFECTS`: Connect may call it with GET, and an
    /// idempotent-only retry policy may retry it.
    NoSideEffects,
    /// `IDEMPOTENT`: an idempotent-only retry policy may retry it.
    Idempotent,
}

/// A `google.api.http` rule as written: the verb and path template, the
/// body and response body field names, and the additional bindings.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HttpRule {
    /// The HTTP method.
    pub verb: HttpVerb,
    /// The path template, such as `/v1/{name=notes/*}`.
    pub template: String,
    /// The `body` field: empty for none, `*` for every field not in the
    /// path, or a top-level field name.
    pub body: String,
    /// The `response_body` field: empty for the whole response, or a
    /// top-level field name of the response.
    pub response_body: String,
    /// The `additional_bindings`, each with no bindings of its own.
    pub additional_bindings: Vec<HttpRule>,
}

/// The HTTP method of a rule.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum HttpVerb {
    /// `get`
    Get,
    /// `put`
    Put,
    /// `post`
    Post,
    /// `delete`
    Delete,
    /// `patch`
    Patch,
    /// `custom`, with its `kind`, such as `HEAD`.
    Custom(String),
}

impl HttpVerb {
    /// The method as sent on the wire: `GET`, or a custom kind as written.
    pub fn as_str(&self) -> &str {
        match self {
            HttpVerb::Get => "GET",
            HttpVerb::Put => "PUT",
            HttpVerb::Post => "POST",
            HttpVerb::Delete => "DELETE",
            HttpVerb::Patch => "PATCH",
            HttpVerb::Custom(kind) => kind,
        }
    }
}

/// An Elm module name, such as `Notes.V1`.
///
/// Every segment is a valid Elm module segment: an ASCII uppercase letter
/// followed by ASCII letters, digits or underscores; [`ModuleName::new`]
/// checks it, and [`crate::naming::module_name`] derives one from a proto
/// package.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ModuleName {
    segments: Vec<String>,
}

impl ModuleName {
    /// A module name from its segments, outermost first, or `None` if
    /// there are none or one is not a valid Elm module segment.
    pub fn new(segments: Vec<String>) -> Option<Self> {
        let valid = |segment: &String| {
            let mut chars = segment.chars();
            chars.next().is_some_and(|c| c.is_ascii_uppercase())
                && chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
        };
        (!segments.is_empty() && segments.iter().all(valid)).then_some(ModuleName { segments })
    }

    /// A module name written dot-separated, such as `Api.Notes`, or
    /// `None` as for [`ModuleName::new`].
    pub fn parse(dotted: &str) -> Option<Self> {
        ModuleName::new(dotted.split('.').map(str::to_owned).collect())
    }

    /// This module name inside `prefix`: `Notes.V1` under `Api` is
    /// `Api.Notes.V1`.
    pub fn under(&self, prefix: &ModuleName) -> ModuleName {
        ModuleName {
            segments: [prefix.segments(), self.segments()].concat(),
        }
    }

    /// The dot-separated segments, outermost first.
    pub fn segments(&self) -> &[String] {
        &self.segments
    }
}

impl fmt::Display for ModuleName {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.segments.join("."))
    }
}

/// A reference to a generated Elm type: the module that defines it and its
/// unqualified name. The emitter qualifies it when `module` is not the
/// module being emitted.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct TypeName {
    /// The module that defines the type.
    pub module: ModuleName,
    /// The type's name within that module, such as `OuterInner`.
    pub name: String,
    /// The type's fully-qualified proto name, such as
    /// `notes.v1.Outer.Inner`, which descriptors refer to it by.
    pub proto_full_name: String,
}

impl TypeName {
    /// The module of the type's descriptor, such as `Notes.V1.Note`
    /// ([`crate::naming::descriptor_module`]).
    pub fn descriptor_module(&self) -> ModuleName {
        crate::naming::descriptor_module(&self.module, &self.name)
    }

    /// The Elm name of the type's JSON encoder, such as `encodeNote`.
    pub fn encoder_name(&self) -> String {
        crate::naming::encoder_name(&self.name)
    }

    /// The Elm name of the type's JSON decoder, such as `decodeNote`.
    pub fn decoder_name(&self) -> String {
        crate::naming::decoder_name(&self.name)
    }

    /// The Elm name of the JSON decoder of the enum this names that gives
    /// `Nothing` for a value it does not know, such as `decodeMaybeStatus`.
    pub fn maybe_decoder_name(&self) -> String {
        crate::naming::maybe_decoder_name(&self.name)
    }

    /// The Elm name of the conversion of the enum this names to its
    /// number, such as `numberOfStatus`.
    pub fn number_of_name(&self) -> String {
        crate::naming::number_of_name(&self.name)
    }

    /// The Elm name of the conversion of a number to the enum this names,
    /// such as `numberToStatus`.
    pub fn number_to_name(&self) -> String {
        crate::naming::number_to_name(&self.name)
    }

    /// The Elm name of the typed value of the message this names, such
    /// as `messageNote`.
    pub fn message_value_name(&self) -> String {
        crate::naming::message_value_name(&self.name)
    }
}

/// A message: one Elm record type alias.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Message {
    /// The fully-qualified proto name, such as `notes.v1.Outer.Inner`.
    pub proto_full_name: String,
    /// The Elm type name, such as `OuterInner`. A record alias also defines
    /// a constructor of this name, which counts against the module's
    /// constructor namespace.
    pub elm_name: String,
    /// The fields outside any real oneof, in declaration order. Proto3
    /// `optional` fields are here, as [`Cardinality::Optional`].
    pub fields: Vec<Field>,
    /// The real oneofs, in declaration order; each records its
    /// [`Oneof::position`] among `fields`.
    pub oneofs: Vec<Oneof>,
    /// The wrapper of a recursive message: `Some` when the message reaches itself through singular, optional,
    /// repeated or map-value message fields, directly or through other
    /// messages. Elm rejects a recursive type alias, so the fields that
    /// close such a cycle ([`Field::cyclic`]) hold the message wrapped in
    /// a one-constructor custom type (design §3.2).
    /// References through a oneof do not count: a oneof is a custom type,
    /// which already breaks an Elm alias cycle.
    pub wrapper: Option<Wrapper>,
    /// Whether the message is on a cycle of references, through fields or
    /// oneof members: it can nest without bound, so its binary merge
    /// carries the nesting depth (design §5.5).
    pub recursive: bool,
    /// Whether the message keeps the fields protobuf binary carries and
    /// its schema does not know, in a record field `unknownFields_`
    /// (`unknown_fields`, resolved for the message).
    pub unknown_fields: UnknownFields,
    /// What the proto says about the message.
    pub doc: Doc,
}

/// The wrapper of a recursive message: `type Node_ = Node_ Node`, a custom
/// type whose one constructor has the type's name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Wrapper {
    /// The Elm name of the type and of its constructor, such as `Node_`.
    pub elm_name: String,
}

impl Wrapper {
    /// The Elm name of the wrapper's JSON encoder, such as `encodeNode_`.
    pub fn encoder_name(&self) -> String {
        crate::naming::encoder_name(&self.elm_name)
    }

    /// The Elm name of the wrapper's JSON decoder, such as `decodeNode_`.
    pub fn decoder_name(&self) -> String {
        crate::naming::decoder_name(&self.elm_name)
    }
}

impl Message {
    /// Whether the message keeps its unknown fields
    /// ([`Message::unknown_fields`]).
    pub fn keeps_unknown(&self) -> bool {
        self.unknown_fields == UnknownFields::Keep
    }

    /// The Elm name of the message's JSON encoder, such as `encodeNote`.
    pub fn encoder_name(&self) -> String {
        crate::naming::encoder_name(&self.elm_name)
    }

    /// The Elm name of the message's JSON decoder, such as `decodeNote`.
    pub fn decoder_name(&self) -> String {
        crate::naming::decoder_name(&self.elm_name)
    }

    /// The Elm name of the message's default value, such as
    /// `defaultNote`.
    pub fn default_name(&self) -> String {
        crate::naming::default_name(&self.elm_name)
    }

    /// The Elm name of the message's typed value, such as
    /// `messageNote`.
    pub fn value_name(&self) -> String {
        crate::naming::message_value_name(&self.elm_name)
    }

    /// The module of the message's descriptor inside `package`, its
    /// package's module: `Notes.V1.Note`.
    pub fn descriptor_module(&self, package: &ModuleName) -> ModuleName {
        crate::naming::descriptor_module(package, &self.elm_name)
    }
}

/// A message field outside any real oneof: one Elm record field.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Field {
    /// The proto field name, such as `display_name`.
    pub proto_name: String,
    /// The JSON name on the wire, such as `displayName` (proto's
    /// `json_name`, defaulted or explicit). It never shapes Elm names.
    pub json_name: String,
    /// The field number.
    pub number: u32,
    /// The Elm record field name, such as `displayName`; reserved words
    /// carry a trailing underscore (`type_`).
    pub elm_name: String,
    /// How many values the field holds.
    pub cardinality: Cardinality,
    /// The type of each value: the element type of a repeated field, the
    /// value type of a map.
    pub ty: TypeRef,
    /// Whether the field closes a cycle of record fields: its message type
    /// reaches back to the message holding it through fields alone. Such a
    /// field holds that type's [`Message::wrapper`] rather than its record,
    /// and its values decode lazily.
    pub cyclic: bool,
    /// Whether the field's message type is on the same cycle of references
    /// as the message holding it, through fields or oneof members: a read
    /// of it counts one level of nesting.
    pub recursive: bool,
    /// How the field holds the scalars the options govern: each such
    /// option resolved for it, from its targets, a proto annotation and the
    /// option's value for everything (design §6).
    pub holding: Holding,
    /// Whether the field is a repeated scalar or enum declared
    /// `[packed = false]`, whose elements protobuf binary writes one per
    /// field key rather than as one packed run.
    pub unpacked: bool,
    /// What the field's options say about it beyond its type.
    pub annotations: Annotations,
    /// What the proto says about the field.
    pub doc: Doc,
}

impl Field {
    /// The Elm value of the field's descriptor in its message's
    /// descriptor module: its record field name, `descriptor_` for
    /// `descriptor` ([`crate::naming::field_value_name`]).
    pub fn value_name(&self) -> String {
        crate::naming::field_value_name(&self.elm_name)
    }
}

/// What a field's options say about it that the descriptor carries:
/// its `google.api.field_behavior` values in order, and whether it is
/// `deprecated`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Annotations {
    /// The `google.api.field_behavior` values, in the order the proto
    /// gives them; empty when the extension is not in the descriptor pool.
    pub behavior: Vec<FieldBehavior>,
    /// The standard `deprecated` option.
    pub deprecated: bool,
}

/// One value of `google.api.FieldBehavior`, but its unspecified zero.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum FieldBehavior {
    /// `OPTIONAL`.
    Optional,
    /// `REQUIRED`.
    Required,
    /// `OUTPUT_ONLY`.
    OutputOnly,
    /// `INPUT_ONLY`.
    InputOnly,
    /// `IMMUTABLE`.
    Immutable,
    /// `UNORDERED_LIST`.
    UnorderedList,
    /// `NON_EMPTY_DEFAULT`.
    NonEmptyDefault,
    /// `IDENTIFIER`.
    Identifier,
    /// A number this release does not name, kept as the proto gives it.
    Unknown(i32),
}

impl FieldBehavior {
    /// The value of this number, [`FieldBehavior::Unknown`] for a number
    /// this release does not name, or `None` for the unspecified zero.
    pub fn from_number(number: i32) -> Option<Self> {
        Some(match number {
            1 => FieldBehavior::Optional,
            2 => FieldBehavior::Required,
            3 => FieldBehavior::OutputOnly,
            4 => FieldBehavior::InputOnly,
            5 => FieldBehavior::Immutable,
            6 => FieldBehavior::UnorderedList,
            7 => FieldBehavior::NonEmptyDefault,
            8 => FieldBehavior::Identifier,
            0 => return None,
            other => FieldBehavior::Unknown(other),
        })
    }
}

/// The standard field option `jstype` of a 64-bit integer field, which
/// overrides the generator's `int64` option for that field but for a
/// target naming the field (design §3.4, §6).
/// Only fields whose values are 64-bit integer scalars carry anything but
/// [`JsType::Normal`]; the option is ignored elsewhere.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum JsType {
    /// No override (`JS_NORMAL`, or unset): the `int64` option decides.
    #[default]
    Normal,
    /// `JS_STRING`: the field is a decimal `String`.
    String,
    /// `JS_NUMBER`: the field is an `Int`, range-checked when decoded.
    Number,
}

impl JsType {
    /// How the `jstype` holds 64-bit integers, or `None` when it leaves
    /// that to the `int64` option.
    pub fn int64(self) -> Option<Int64> {
        match self {
            JsType::Normal => None,
            JsType::String => Some(Int64::String),
            JsType::Number => Some(Int64::Int),
        }
    }
}

/// How a field holds the scalars the generator's options govern, each
/// option resolved for the field (design §6); outside any field, such as a
/// method's request or response type, each option's value for everything.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Holding {
    /// How 64-bit integers are held (`int64`). It matters only where the
    /// values hold 64-bit integers.
    pub int64: Int64,
    /// How `bytes` are held (`bytes`). It matters only where the values
    /// hold `bytes`.
    pub bytes: Bytes,
}

impl Holding {
    /// Each option's value for everything: how a value outside any field,
    /// which no target names, is held.
    pub fn of(options: &Options) -> Self {
        Holding {
            int64: options.int64.global(),
            bytes: options.bytes.global(),
        }
    }
}

/// How many values a field holds. The value type is the field's
/// [`Field::ty`].
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Cardinality {
    /// A plain proto3 field. Scalars and enums read as their zero value
    /// when absent; message-typed fields are still `Singular` here, and
    /// the emitter gives them `Maybe`.
    Singular,
    /// A proto3 `optional` field, with explicit presence.
    Optional,
    /// A `repeated` field.
    Repeated,
    /// A `map<K, V>` field, with this key kind; `V` is [`Field::ty`].
    Map(MapKey),
}

/// The type of a field's values.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum TypeRef {
    /// A proto scalar.
    Scalar(ScalarKind),
    /// A generated message.
    Message(TypeName),
    /// A generated enum.
    Enum {
        /// The enum's type.
        name: TypeName,
        /// The constructor of its zero value, which a field of the enum
        /// reads as when absent: [`Enum::zero`]'s, in the enum's module.
        zero_ctor: String,
    },
    /// A supported `google.protobuf` type.
    WellKnown(WellKnown),
}

/// The fifteen proto scalar types, kept as proto spells them; the Elm
/// mapping is the emitter's (design §3.4).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ScalarKind {
    /// `double`
    Double,
    /// `float`
    Float,
    /// `int32`
    Int32,
    /// `int64`
    Int64,
    /// `uint32`
    UInt32,
    /// `uint64`
    UInt64,
    /// `sint32`
    SInt32,
    /// `sint64`
    SInt64,
    /// `fixed32`
    Fixed32,
    /// `fixed64`
    Fixed64,
    /// `sfixed32`
    SFixed32,
    /// `sfixed64`
    SFixed64,
    /// `bool`
    Bool,
    /// `string`
    String,
    /// `bytes`
    Bytes,
}

/// The key kinds of a `map<K, V>`: every key proto allows, which is every
/// scalar but the floating-point ones and `bytes`. The emitter maps these
/// onto a `Dict` keyed by `String` or `Int`, or, for `bool`, which is not
/// `comparable` in Elm, an association list (design §3.2).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum MapKey {
    /// `int32`
    Int32,
    /// `int64`
    Int64,
    /// `uint32`
    UInt32,
    /// `uint64`
    UInt64,
    /// `sint32`
    SInt32,
    /// `sint64`
    SInt64,
    /// `fixed32`
    Fixed32,
    /// `fixed64`
    Fixed64,
    /// `sfixed32`
    SFixed32,
    /// `sfixed64`
    SFixed64,
    /// `string`
    String,
    /// `bool`
    Bool,
}

/// The `google.protobuf` types elm-connect maps (design §3.5): messages,
/// and the enum `NullValue`. Every other `google.protobuf` type is a
/// diagnostic instead.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum WellKnown {
    /// `google.protobuf.Timestamp`
    Timestamp,
    /// `google.protobuf.Duration`
    Duration,
    /// `google.protobuf.FieldMask`
    FieldMask,
    /// `google.protobuf.Empty`
    Empty,
    /// `google.protobuf.Any`
    Any,
    /// `google.protobuf.Struct`
    Struct,
    /// `google.protobuf.Value`
    Value,
    /// `google.protobuf.ListValue`
    ListValue,
    /// `google.protobuf.DoubleValue`
    DoubleValue,
    /// `google.protobuf.FloatValue`
    FloatValue,
    /// `google.protobuf.Int64Value`
    Int64Value,
    /// `google.protobuf.UInt64Value`
    UInt64Value,
    /// `google.protobuf.Int32Value`
    Int32Value,
    /// `google.protobuf.UInt32Value`
    UInt32Value,
    /// `google.protobuf.BoolValue`
    BoolValue,
    /// `google.protobuf.StringValue`
    StringValue,
    /// `google.protobuf.BytesValue`
    BytesValue,
    /// `google.protobuf.NullValue`, an enum
    NullValue,
}

impl WellKnown {
    /// The type's fully-qualified proto name, such as
    /// `google.protobuf.Timestamp`.
    pub fn proto_full_name(self) -> &'static str {
        match self {
            WellKnown::Timestamp => "google.protobuf.Timestamp",
            WellKnown::Duration => "google.protobuf.Duration",
            WellKnown::FieldMask => "google.protobuf.FieldMask",
            WellKnown::Empty => "google.protobuf.Empty",
            WellKnown::Any => "google.protobuf.Any",
            WellKnown::Struct => "google.protobuf.Struct",
            WellKnown::Value => "google.protobuf.Value",
            WellKnown::ListValue => "google.protobuf.ListValue",
            WellKnown::DoubleValue => "google.protobuf.DoubleValue",
            WellKnown::FloatValue => "google.protobuf.FloatValue",
            WellKnown::Int64Value => "google.protobuf.Int64Value",
            WellKnown::UInt64Value => "google.protobuf.UInt64Value",
            WellKnown::Int32Value => "google.protobuf.Int32Value",
            WellKnown::UInt32Value => "google.protobuf.UInt32Value",
            WellKnown::BoolValue => "google.protobuf.BoolValue",
            WellKnown::StringValue => "google.protobuf.StringValue",
            WellKnown::BytesValue => "google.protobuf.BytesValue",
            WellKnown::NullValue => "google.protobuf.NullValue",
        }
    }

    /// Whether the type is an enum, which only `NullValue` is; the rest
    /// are messages.
    pub fn is_enum(self) -> bool {
        self == WellKnown::NullValue
    }

    /// The well-known type with this unqualified name in
    /// `google.protobuf`, if elm-connect supports it.
    pub fn from_name(name: &str) -> Option<Self> {
        Some(match name {
            "Timestamp" => WellKnown::Timestamp,
            "Duration" => WellKnown::Duration,
            "FieldMask" => WellKnown::FieldMask,
            "Empty" => WellKnown::Empty,
            "Any" => WellKnown::Any,
            "Struct" => WellKnown::Struct,
            "Value" => WellKnown::Value,
            "ListValue" => WellKnown::ListValue,
            "DoubleValue" => WellKnown::DoubleValue,
            "FloatValue" => WellKnown::FloatValue,
            "Int64Value" => WellKnown::Int64Value,
            "UInt64Value" => WellKnown::UInt64Value,
            "Int32Value" => WellKnown::Int32Value,
            "UInt32Value" => WellKnown::UInt32Value,
            "BoolValue" => WellKnown::BoolValue,
            "StringValue" => WellKnown::StringValue,
            "BytesValue" => WellKnown::BytesValue,
            "NullValue" => WellKnown::NullValue,
            _ => return None,
        })
    }
}

/// A real (not synthetic) oneof: an Elm custom type whose unset case is a
/// constructor of the type itself, held in one record field of the message
/// (design §3.6).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Oneof {
    /// The proto oneof name, such as `kind`.
    pub proto_name: String,
    /// The record field of the message that holds the oneof, such as
    /// `kind`. It shares the message's field namespace.
    pub elm_field_name: String,
    /// The Elm custom type, such as `NoteEventKind`.
    pub elm_type_name: String,
    /// The constructor for the unset case, such as `NoteEventKindNotSet`.
    pub unset_ctor: String,
    /// Where the oneof sits among the message's record fields: the number
    /// of [`Message::fields`] declared before its first member. Oneofs
    /// with the same position keep their declaration order.
    pub position: usize,
    /// One constructor per member field, in declaration order.
    pub variants: Vec<OneofVariant>,
    /// What the proto says about the oneof.
    pub doc: Doc,
}

impl Oneof {
    /// The Elm name of the oneof's JSON encoder, such as
    /// `encodeNoteEventKind`.
    pub fn encoder_name(&self) -> String {
        crate::naming::encoder_name(&self.elm_type_name)
    }

    /// The Elm name of the oneof's JSON decoder, such as
    /// `decodeNoteEventKind`.
    pub fn decoder_name(&self) -> String {
        crate::naming::decoder_name(&self.elm_type_name)
    }
}

/// One member field of a oneof: one constructor of the oneof's custom type,
/// carrying the field's value. Oneof members are always single values.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OneofVariant {
    /// The proto field name, such as `created`.
    pub proto_name: String,
    /// The JSON name on the wire.
    pub json_name: String,
    /// The field number.
    pub number: u32,
    /// The constructor, such as `NoteEventKindCreated`.
    pub elm_ctor: String,
    /// The Elm value of the member's descriptor in its message's
    /// descriptor module, such as `created`: the ending of its derived
    /// constructor, converted as a field name is
    /// ([`crate::naming::member_value_name`]).
    pub elm_name: String,
    /// The type of the value the constructor carries.
    pub ty: TypeRef,
    /// Whether the member closes a cycle: its message type reaches back to
    /// the message holding the oneof, through fields or oneof members. The
    /// types need nothing (a oneof is a custom type), but the decoders
    /// would define each other directly, so this member decodes lazily.
    pub cyclic: bool,
    /// How the member holds the scalars the options govern, as for
    /// [`Field::holding`].
    pub holding: Holding,
    /// What the member's options say about it, as for
    /// [`Field::annotations`].
    pub annotations: Annotations,
    /// What the proto says about the member.
    pub doc: Doc,
}

/// An enum: one Elm custom type with a constructor per number.
///
/// Proto3 requires the first value to be number 0; it is the value unknown
/// numbers decode to (design §3.3), so it is held apart as [`Enum::zero`].
/// With `allow_alias`, the values sharing a number are one [`EnumValue`],
/// named for the first declared, holding the others as aliases.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Enum {
    /// The fully-qualified proto name, such as `notes.v1.Status`.
    pub proto_full_name: String,
    /// The proto name within its package, such as `Status` or
    /// `Note.Visibility`, which a decoding error names.
    pub proto_name: String,
    /// The Elm type name, such as `Status`.
    pub elm_name: String,
    /// What the proto says about the enum.
    pub doc: Doc,
    /// Whether the enum holds the number of a value it does not declare,
    /// in a last constructor `<Enum>Unrecognized` (`unknown_enums`,
    /// resolved for the enum). Every place the enum is used follows it.
    pub unknown_enums: UnknownEnums,
    zero: EnumValue,
    rest: Vec<EnumValue>,
    /// Every value name in declaration order, aliases included.
    declared: Vec<String>,
    /// The value names, aliases included, marked `deprecated`.
    deprecated: Vec<String>,
    /// What the proto says about each value name, aliases included.
    value_docs: Vec<(String, Doc)>,
}

impl Enum {
    /// An enum from its zero value and the values after it, or `None` if
    /// `zero`'s number is not 0.
    pub fn new(
        proto_full_name: String,
        proto_name: String,
        elm_name: String,
        zero: EnumValue,
        rest: Vec<EnumValue>,
    ) -> Option<Self> {
        let declared = std::iter::once(&zero)
            .chain(&rest)
            .flat_map(|value| std::iter::once(&value.proto_name).chain(&value.aliases))
            .cloned()
            .collect();
        (zero.number == 0).then_some(Enum {
            proto_full_name,
            proto_name,
            elm_name,
            doc: Doc::default(),
            unknown_enums: UnknownEnums::Drop,
            zero,
            rest,
            declared,
            deprecated: Vec::new(),
            value_docs: Vec::new(),
        })
    }

    /// The enum with what the proto says about each value name (each a
    /// value's or an alias's).
    pub fn with_value_docs(mut self, docs: Vec<(String, Doc)>) -> Self {
        self.value_docs = docs;
        self
    }

    /// What the proto says about the value name `name`, a value's or an
    /// alias's; `None` for a name the enum does not declare or before
    /// [`Enum::with_value_docs`].
    pub fn value_doc(&self, name: &str) -> Option<&Doc> {
        self.value_docs
            .iter()
            .find(|(declared, _)| declared == name)
            .map(|(_, doc)| doc)
    }

    /// The enum with these value names (each a value's or an alias's)
    /// marked `deprecated`.
    pub fn with_deprecated(mut self, names: Vec<String>) -> Self {
        self.deprecated = names;
        self
    }

    /// Whether the value name `name` is marked `deprecated`.
    pub fn is_deprecated(&self, name: &str) -> bool {
        self.deprecated.iter().any(|deprecated| deprecated == name)
    }

    /// The enum with its value names in this declaration order: each
    /// value's name and each alias, once each. Without it,
    /// [`Enum::declared`] gives each value's name followed by its aliases.
    pub fn with_declaration_order(mut self, names: Vec<String>) -> Self {
        debug_assert!({
            let (mut given, mut own) = (names.clone(), self.declared.clone());
            given.sort();
            own.sort();
            given == own
        });
        self.declared = names;
        self
    }

    /// Every value name in declaration order, aliases included, each with
    /// the value it names: an alias names the value of the first name
    /// declared with its number.
    pub fn declared(&self) -> impl Iterator<Item = (&str, &EnumValue)> {
        self.declared.iter().filter_map(|name| {
            self.values()
                .find(|value| value.proto_name == *name || value.aliases.contains(name))
                .map(|value| (name.as_str(), value))
        })
    }

    /// The first value, whose number is 0.
    pub fn zero(&self) -> &EnumValue {
        &self.zero
    }

    /// Every constructor in declaration order of its first value, the zero
    /// value first. No two share a number.
    pub fn values(&self) -> impl Iterator<Item = &EnumValue> {
        std::iter::once(&self.zero).chain(&self.rest)
    }
}

impl Enum {
    /// Whether the enum holds a number it does not declare
    /// ([`Enum::unknown_enums`]).
    pub fn keeps_numbers(&self) -> bool {
        self.unknown_enums == UnknownEnums::Keep
    }

    /// The Elm name of the enum's JSON encoder, such as `encodeStatus`.
    pub fn encoder_name(&self) -> String {
        crate::naming::encoder_name(&self.elm_name)
    }

    /// The Elm name of the enum's JSON decoder, such as `decodeStatus`.
    pub fn decoder_name(&self) -> String {
        crate::naming::decoder_name(&self.elm_name)
    }

    /// The Elm name of the enum's JSON decoder that gives `Nothing` for a
    /// value it does not know, such as `decodeMaybeStatus`.
    pub fn maybe_decoder_name(&self) -> String {
        crate::naming::maybe_decoder_name(&self.elm_name)
    }

    /// The Elm name of the enum's conversion to its number, such as
    /// `numberOfStatus`.
    pub fn number_of_name(&self) -> String {
        crate::naming::number_of_name(&self.elm_name)
    }

    /// The Elm name of the enum's conversion from a number, such as
    /// `numberToStatus`.
    pub fn number_to_name(&self) -> String {
        crate::naming::number_to_name(&self.elm_name)
    }

    /// The Elm name of the enum's typed value, such as `enumStatus`.
    pub fn value_name(&self) -> String {
        crate::naming::enum_value_name(&self.elm_name)
    }

    /// The module of the enum's descriptor inside `package`, its
    /// package's module: `Notes.V1.Visibility`.
    pub fn descriptor_module(&self, package: &ModuleName) -> ModuleName {
        crate::naming::descriptor_module(package, &self.elm_name)
    }
}

/// One number of an enum: one constructor of the enum's custom type.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EnumValue {
    /// The name of the first value declared with the number, such as
    /// `STATUS_ACTIVE`; the JSON wire form.
    pub proto_name: String,
    /// The value's number.
    pub number: i32,
    /// The constructor, named for `proto_name`, such as `StatusActive`.
    pub elm_ctor: String,
    /// The names of the values declared after it with the same number,
    /// under `allow_alias`, in declaration order. They decode to this
    /// constructor and are never written.
    pub aliases: Vec<String>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn module_names_hold_only_valid_segments() {
        let new = |segments: &[&str]| {
            ModuleName::new(segments.iter().map(|s| s.to_string()).collect())
                .map(|module| module.to_string())
        };
        assert_eq!(new(&["Notes", "V1"]).as_deref(), Some("Notes.V1"));
        assert_eq!(new(&["A_b2"]).as_deref(), Some("A_b2"));
        assert_eq!(new(&[]), None);
        assert_eq!(new(&["notes"]), None);
        assert_eq!(new(&["1V"]), None);
        assert_eq!(new(&["No-tes"]), None);
        assert_eq!(new(&[""]), None);
        let parse = |dotted| ModuleName::parse(dotted).map(|module| module.to_string());
        assert_eq!(parse("Api.Notes").as_deref(), Some("Api.Notes"));
        assert_eq!(parse(""), None);
        assert_eq!(parse("Api."), None);
        assert_eq!(parse("api.Notes"), None);
        let under = ModuleName::parse("Notes.V1")
            .zip(ModuleName::parse("Api"))
            .map(|(module, prefix)| module.under(&prefix).to_string());
        assert_eq!(under.as_deref(), Some("Api.Notes.V1"));
    }

    #[test]
    fn an_enum_starts_at_zero() {
        let value = |number| EnumValue {
            proto_name: format!("V{number}"),
            number,
            elm_ctor: format!("EV{number}"),
            aliases: Vec::new(),
        };
        let e = Enum::new(
            "t.E".into(),
            "E".into(),
            "E".into(),
            value(0),
            vec![value(1), value(2)],
        )
        .expect("zero first");
        let numbers: Vec<_> = e.values().map(|v| v.number).collect();
        assert_eq!(numbers, [0, 1, 2]);
        assert_eq!(e.zero().number, 0);
        assert_eq!(
            Enum::new("t.E".into(), "E".into(), "E".into(), value(1), vec![]),
            None
        );
    }
}
