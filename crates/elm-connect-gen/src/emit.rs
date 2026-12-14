//! The emitter: one IR [`Package`] to one Elm [`Module`] of types and
//! their proto3 JSON codecs (design §2, §3), and each of its services to a
//! module of calls (design §4).
//!
//! Invariant: every name comes from the IR, every layout from the printer.
//! The emitter chooses which declarations exist and what their bodies say;
//! the Elm names of types, fields, constructors and codecs come from
//! [`crate::ir`] (which takes them from [`crate::naming`]), and the text is
//! [`crate::elm::print`]'s. The only names written here are those of the
//! libraries generated code calls: elm/core, elm/json, elm/time and the
//! runtime package.
//!
//! The rules the emitter applies:
//!
//! - A module opens with a generated-file notice naming the generator's
//!   version, imports exactly the modules its code refers to (beyond those
//!   Elm imports by default), and defines `elmConnectVersion_`, the
//!   `Proto.Version` value of the release it was generated for, which the
//!   compiler refuses unless the runtime package is of a compatible
//!   release (design §8). A package's module then holds its sections in
//!   order: types, defaults, typed values, registry (the package's
//!   descriptors and its registry of codecs), enum numbers (each enum's
//!   conversions to and from its number, which the JSON and the binary
//!   codecs both read through), encoders, decoders, binary encoders,
//!   binary decoders.
//!   Each section has the enums, then the messages, each followed by its
//!   recursion wrapper and its oneofs; the defaults and binary sections
//!   have the messages alone and the enum numbers section the enums
//!   alone, each left out when there are none, and the typed
//!   values section has each enum's and message's typed value. A package
//!   without types has the registry section alone.
//! - Each message and enum has a descriptor module of its own inside its
//!   package's, `Notes.V1.Note` (design §3.1): what the proto says about
//!   it, while the package's module holds the values a program sends and
//!   receives. It imports the runtime and the descriptor modules of the
//!   enums its fields hold, never a package's module, so the package's
//!   module can import it.
//! - A service's module, `Notes.V1.NotesService`, holds three sections:
//!   calls, routes, then descriptors (routes only when a method has one).
//!   Each method's call is a function from its request to an `Rpc.Call`,
//!   written point-free as `Rpc.call` of the method's
//!   `Proto.Method.Method`, built by `Proto.Method.initJson` from its
//!   service's full name and its own, the encoder of its request and the
//!   decoder of its response (`Notes.V1.encodeGetNoteRequest`, or the
//!   runtime's for a well-known type), then piped through
//!   `Proto.Method.withIdempotency` when the proto declares one and
//!   `Proto.Method.withRoutes` with its route functions. Each route
//!   function, `routeGetNote0 : GetNoteRequest -> Proto.Route.Route`,
//!   builds one binding's path, query and body from the typed request
//!   ([`route_fn`]); a method with a body that holds a value a JSON
//!   write can refuse (an `Any`, or a well-known value with no JSON form)
//!   takes route functions of the request and its JSON instead
//!   (`Proto.Method.withJsonRoutes`). A binding's `response_body` is not
//!   in its route but piped after the routes as
//!   `Proto.Method.withResponseBody n "field"`. Each method's descriptor,
//!   `descriptorGetNote : Proto.Method.Descriptor`, is built by
//!   `Proto.Method.descriptor` from its service, name, idempotency, type
//!   names and bindings, the bindings its HTTP rule's own
//!   and then its additional ones, as data (`Proto.Http.binding`), each
//!   path variable and query parameter the path of field descriptors from
//!   the request down to its field (`[ Notes.V1.GetNoteRequest.name ]`),
//!   from the descriptor modules the service's module then imports. The
//!   call does not refer to the descriptor, so Elm's dead-code
//!   elimination drops it, the binding data and the field descriptors from
//!   a program that does not name it. A method without a rule has no
//!   routes, and the runtime calls it over the implicit route. The
//!   builders put one argument per line however short, so every method
//!   reads alike.
//!   Every library name the module refers to is qualified, so a method's
//!   name cannot shadow or clash with one.
//! - A message's descriptor, `descriptor : Proto.Message.Descriptor` in
//!   its descriptor module, is built with `Proto.Message.descriptor` from
//!   its full name and the module's field values, one
//!   `Proto.Field.descriptor` per field named as its record field
//!   (`title`), faithful to the proto: its
//!   names, number, cardinality and kind (an enum by its descriptor
//!   value, a message by its full name), then
//!   a modifier only for what it has beyond those (`inOneof`,
//!   `withBehavior`, `withDeprecated`); the builder derives the oneofs.
//!   An enum's, `descriptor : Proto.Enum.Descriptor`, holds every
//!   declared name with its number (`Proto.EnumValue.descriptor`), each
//!   deprecated one marked (`withDeprecated`). Each type's typed value,
//!   in the package's module, is `messageFoo : Proto.Message.Message Foo`,
//!   built by `Proto.Message.init` from its full name and both its codecs
//!   (`initWith`, with the JSON codecs taking the registry, for a message
//!   that reaches an `Any`), and `enumBar :
//!   Proto.Enum.Enum Bar`, built by `Proto.Enum.enum` from its codecs, zero
//!   value and descriptor. The package's `descriptors` holds its own descriptors (the
//!   descriptor modules' values, so a program using it keeps no codecs),
//!   then those of the packages its module imports and the well-known
//!   types', so it is transitive.
//! - A declaration a proto element becomes is documented with what the
//!   proto says about it: its comment and its one-line declaration, as
//!   [`docs`] lays them out; a method's call with its Connect path and
//!   HTTP bindings too, a service's in its module's documentation; codecs,
//!   defaults, typed values and method descriptors with one sentence.
//! - A message is a record type alias, a default value (`defaultFoo :
//!   Foo`, every field at its proto3 default and every oneof unset), an
//!   encoder (`Foo -> Json.Encode.Value`) and a decoder
//!   (`Json.Decode.Decoder Foo`). When `unknown_fields` resolves to
//!   `keep` for the message the record ends in `unknownFields_ :
//!   Proto.Unknown.Fields`, empty in the default and in whatever JSON
//!   decodes, and left out of the JSON encoding.
//! - Encoders are `Proto.Json.Encode.object` over one `( jsonName, Maybe Value )`
//!   pair per field, and leave out every field at its default, as
//!   protobuf-go's `protojson` does: a field without presence at its zero
//!   value, a `Maybe` when `Nothing`, a list or map when empty (design
//!   §3.4). A parser reads a missing field as its default.
//! - Decoders are `Proto.Json.Decode.message` of a pipeline of
//!   `Proto.Json.Decode.field` steps from `Json.Decode.succeed`, so they
//!   read the same at any field count (design §8); `message` checks once
//!   that the JSON is an object, and the steps trust it. A missing or `null`
//!   field reads as its proto3 zero value. A field whose JSON name differs
//!   from its proto name uses `Proto.Json.Decode.fieldEither`, which accepts
//!   both keys (design §3.4). These steps read a key as given; a field
//!   either of whose names is a property every JavaScript object inherits
//!   ([`inherited`]) reads through the `Own` form of its step (`fieldOwn`),
//!   which looks the key up among the object's own keys, and a message
//!   with a `__proto__` key is written with `objectWithProto` or
//!   `checkedObjectWithProto`, which keep it.
//! - A field with presence (proto3 `optional`, or message-typed) is a
//!   `Maybe`: `Nothing` is left out, and an absent or `null` field
//!   decodes as `Nothing`. A repeated field is a `List`, encoded as an
//!   array unless empty; absent or `null` decodes as `[]`. Both reuse the one
//!   `Proto.Json.Decode.field` step with `Nothing` or `[]` as its zero value.
//! - Scalars follow design §3.4: 32-bit integers are range-checked `Int`s;
//!   64-bit integers are decimal `String`s, or range-checked `Int`s encoded
//!   as strings under [`Int64::Int`](crate::options::Int64::Int), a
//!   field's `jstype` overriding the option either way. `bytes` is a
//!   `String` of base64, or elm/bytes' `Bytes` under
//!   [`Bytes::Bytes`](crate::options::Bytes::Bytes), whose default is left
//!   out by its width (`Proto.Json.Encode.implicitBytes`) since Elm's `==` finds
//!   any two `Bytes` equal.
//! - A map field is a `Dict`, keyed by `String` (string and 64-bit integer
//!   keys) or `Int` (32-bit integer keys), encoded with
//!   `Proto.Json.Encode.dict` and decoded by the key's kind
//!   (`Json.Decode.dict`, `Proto.Json.Decode.int32Dict`, `uint32Dict`,
//!   `int64Dict`, `uint64Dict`); absent or `null` decodes as `Dict.empty`. A map
//!   with `bool` keys, which Elm cannot put in a `Dict`, is a
//!   `List ( Bool, v )` read and written by `Proto.Json.Decode.boolMap` and
//!   `Proto.Json.Encode.boolMap`; absent or `null` decodes as `[]`.
//! - An enum is a custom type, its zero value first, with an encoder that
//!   writes each constructor's proto name and a decoder that reads a name
//!   by its rows and a number through the enum's conversion from a
//!   number, `numberToFoo`: `Proto.Json.Decode.enum`, which reads an
//!   unknown name or number as the zero value, or under
//!   [`UnknownJsonFields::Reject`] `Proto.Json.Decode.enumRejecting`, which fails
//!   on an unknown name (design §3.3). A field without presence reads
//!   the enum with that decoder, since dropping its value leaves the zero
//!   value. Every enum also gets `decodeMaybeFoo`, a
//!   `Proto.Json.Decode.enumMaybe` decoder (`enumMaybeRejecting` under
//!   [`UnknownJsonFields::Reject`]), also given `numberOfFoo`, giving
//!   `Nothing` for what it drops (a number that does not convert back to
//!   itself), which the `optional`, repeated, map and oneof placements
//!   read it with, leaving that out: an `optional` field reads as
//!   `Nothing` (`decodeMaybeFoo` itself), a list skips the element
//!   (`Proto.Json.Decode.filteredList`), a map the entry (`filteredDict`,
//!   `filteredBoolMap`), and a oneof does not count the member as present
//!   (`Proto.Json.Decode.filteredMembers`, every member's value in a
//!   `Maybe`). Their binary reads do the same for a number the enum does
//!   not declare (`Proto.Binary.enumField`, `enumRepeated`,
//!   `enumMapEntry`). For an enum that keeps unknown numbers
//!   (`unknown_enums=keep`, resolved for the enum) the type ends in
//!   `FooUnrecognized (Proto.Enum.Unrecognized Foo)`, `numberToFoo`
//!   is `Proto.Enum.orUnrecognized` of the declared numbers and that
//!   constructor, so it holds any other number, and the JSON decoders,
//!   which read a number through it, drop nothing but an unknown name and
//!   a JSON integer outside `int32`; the encoders write a held number back.
//! - A oneof is a custom type whose first constructor is the unset case,
//!   held in one record field where its first member was declared. Its
//!   encoder gives the set member's key and value for the message's
//!   object; its decoder is `Proto.Json.Decode.members`, which reads the one
//!   member present, unset when none is, and fails on a malformed member,
//!   on two members present, and on a member written under both its names
//!   (design §3.6).
//! - A field or member whose JSON name differs from its proto name is
//!   read under either, and an object holding both fails (design §3.4).
//! - The well-known types map to `Proto.Timestamp.Timestamp`,
//!   `Proto.Duration.Duration`,
//!   `Proto.FieldMask.FieldMask` (the paths, a `List String`), `()`
//!   (`Empty`), `Proto.Any.Any`, holding
//!   its message's binary,
//!   `Proto.Value.Struct` (a `Dict String Proto.Value.Value`),
//!   `Proto.Value.ListValue` (a `List Proto.Value.Value`),
//!   `Proto.Value.Value` (`Value`), every runtime type
//!   written qualified so that none reserves a name, and the wrappers'
//!   scalars (design §3.5).
//!   A singular field of any of them is held with presence, a `Value`'s
//!   `Nothing` being absent and `Just ValueNull` a JSON `null`, and an
//!   `Empty`'s `Maybe ()` its presence alone; a oneof member of `Empty` is
//!   a constructor without an argument.
//! - A recursive message also gets a wrapper, `type Node_ = Node_ Node`,
//!   with an encoder and a decoder; a field that closes a cycle of record
//!   fields holds the wrapper, and the wrapper's decoder reads the message
//!   through `Json.Decode.lazy`. A oneof member that closes a cycle decodes
//!   through `Json.Decode.lazy` too (design §3.2).
//! - Each message, oneof and recursion wrapper also gets protobuf
//!   binary codecs, in two sections after the decoders ([`binary`]),
//!   which read and write an enum through its number conversions,
//!   whatever the `codec` option, which decides only which halves the
//!   methods carry: `Proto.Method.initJson` (JSON), `initBinary` (binary;
//!   no routes, which take JSON) or `init` (both). A call's type carries
//!   its codec: `Rpc.Call Rpc.Json`, `Rpc.Call Rpc.Binary`, or free in it
//!   under `codec=both`.
//! - An `Any` holds its message's binary, and its proto3
//!   JSON goes through a registry ([`crate::ir::AnyReach`]): each message,
//!   oneof and wrapper that reaches one has a JSON decoder taking it,
//!   `decodeFooWith`, and no `decodeFoo`. The package's `registry` holds
//!   its own messages' typed values and nothing else; a method's JSON
//!   codecs take the client's registry, and a route whose body reaches an
//!   `Any` is read from its binding.
//! - Every message has one JSON encoder, `encodeFoo`, which
//!   `Proto.Json.Encode.encode` or `encodeWith` runs. A message whose write
//!   nothing it holds can refuse (no `Any`, and no `Timestamp`, `Duration`,
//!   `FieldMask`, `Struct`, `ListValue` or `Value`, at any depth;
//!   [`crate::ir::AnyReach::refusable`]) gets `Foo -> Proto.Json.Encode.Encoder x`,
//!   plain code wrapped once, which works for any refusal type, so its
//!   plain parents unwrap it with `Proto.Json.Encode.encodeTotal`; the others get
//!   `Foo -> Proto.Json.Encode.Encoder Proto.Error.Error`, built from
//!   `Proto.Json.Encode.checkedObject` of their fields in declaration order, in runs
//!   of plain fields and of fields that can be refused ([`field`]). A field
//!   of a message that nests, counting a level and reaching an `Any`, is
//!   written one level deeper (`Proto.Json.Encode.deeper`), so an `Any`
//!   written as JSON counts the messages around it as a read does.
//! - A message that the request of a generated method's binding puts in the
//!   query gets a query encoder in its package's module, in a last
//!   section, `queryOfListNotesRequest : ListNotesRequest -> List ( String,
//!   String )`: the parameters of every field any such binding puts there,
//!   by the `Proto.Query` helper of its kind, which leaves out a field at
//!   its default ([`route_fn`]).

mod binary;
mod descriptor;
mod docs;
mod enumeration;
mod field;
mod message;
mod method;
mod oneof;
mod recursion;
mod route_fn;

pub use self::route_fn::{Queries, queries};
mod scalar;

use std::collections::{BTreeMap, BTreeSet, HashMap};

use crate::diagnostics::{Problem, Site};
use crate::elm::ast::{Decl, Exposed, Exposing, Expr, Import, Module, ModuleName, Type};
use crate::elm::build::{apply, qualified, ty, ty_qualified, var};
use crate::ir::{
    AnyReach, Counted, Element, Field, Message, Method, ModuleName as IrModule, Oneof,
    OneofVariant, Package, Service, TypeName,
};
use crate::naming::VERSION_VALUE;
use crate::options::{Codec, Options, UnknownJsonFields};
use crate::{DEFAULT_OPTIONS, HEADER_PREFIX, OPTIONS_PREFIX, SENTINEL, VERSION};

pub(crate) use self::field::changes;
use self::field::{FieldShape, ValueShape};
use self::scalar::Holding;

/// elm/json's decoders.
const JSON_DECODE: &str = "Json.Decode";
/// elm/json's encoders.
const JSON_ENCODE: &str = "Json.Encode";
/// The runtime package's proto3 JSON encoders. Every reference generated code
/// makes to it goes through this constant, so that the module is named, or
/// given an import alias, in one place.
const PROTO_JSON_ENCODE: &str = "Proto.Json.Encode";
/// The runtime package's proto3 JSON decoders, referenced only through this
/// constant, as [`PROTO_JSON_ENCODE`] is.
const PROTO_JSON_DECODE: &str = "Proto.Json.Decode";
/// The runtime package's error type, what a JSON encoder that can refuse
/// refuses with.
const PROTO_ERROR: &str = "Proto.Error";
/// The type variable of a JSON encoder that cannot refuse,
/// `Proto.Json.Encode.Encoder x`.
const TOTAL_ERROR_VAR: &str = "x";
/// The end of the doc sentence of a JSON encoder that can refuse.
const FAILS: &str = ", or fails if the input contains a bad value";
/// elm/core's `Dict`, imported as `import Dict exposing (Dict)` so the
/// type reads `Dict String V`, as Elm code conventionally writes it.
const CORE_DICT: &str = "Dict";
/// elm/core's `String`, which every Elm module imports by default.
const CORE_STRING: &str = "String";
/// elm/bytes' `Bytes`, for `Bytes.Bytes` under `bytes=bytes`.
const ELM_BYTES: &str = "Bytes";
/// The runtime package's bytes conversions, home of `Proto.Bytes.empty`.
const PROTO_BYTES: &str = "Proto.Bytes";
/// The runtime's unknown fields, held under `unknown_fields=keep`.
const PROTO_UNKNOWN: &str = "Proto.Unknown";
/// The runtime package's `Duration`, written `Proto.Duration.Duration`.
const PROTO_DURATION: &str = "Proto.Duration";
/// The runtime package's `FieldMask`, written `Proto.FieldMask.FieldMask`,
/// and its conversions, whose `toString` prints a mask into a route.
const PROTO_FIELD_MASK: &str = "Proto.FieldMask";
/// The runtime package's `Timestamp`, written `Proto.Timestamp.Timestamp`.
const PROTO_TIMESTAMP: &str = "Proto.Timestamp";
/// The runtime's `google.protobuf.Value`, `Struct` and `ListValue` as Elm data.
const PROTO_VALUE: &str = "Proto.Value";
/// The runtime package's calls, home of `Rpc.Call`.
const RPC: &str = "Rpc";
/// The runtime package's HTTP bindings, which a method's descriptor holds.
const PROTO_HTTP: &str = "Proto.Http";
/// The runtime package's messages: typed values and descriptors.
const PROTO_MESSAGE: &str = "Proto.Message";
/// The runtime package's fields: descriptors and the unions they hold.
const PROTO_FIELD: &str = "Proto.Field";
/// The runtime package's methods: typed values and descriptors.
const PROTO_METHOD: &str = "Proto.Method";
/// The runtime package's enums: typed values and descriptors.
const PROTO_ENUM: &str = "Proto.Enum";
/// The runtime package's enum values' descriptors.
const PROTO_ENUM_VALUE: &str = "Proto.EnumValue";
/// The runtime package's descriptors by full name.
const PROTO_DESCRIPTORS: &str = "Proto.Descriptors";
/// The runtime package's registry of codecs, which an `Any` resolves
/// through.
const PROTO_REGISTRY: &str = "Proto.Registry";
/// The runtime package's `google.protobuf.Any`.
const PROTO_ANY: &str = "Proto.Any";
/// The runtime package's typed values of the well-known types, home of
/// `Proto.WellKnown.nullValue`, which a descriptor of a `NullValue` field
/// names.
const PROTO_WELL_KNOWN: &str = "Proto.WellKnown";
/// The runtime package's release names, which `elmConnectVersion_` uses.
const PROTO_VERSION: &str = "Proto.Version";

/// The names of elm/core's default imports that generated code uses
/// unqualified, each with its module and its kind: a type or constructor
/// of the same name and kind in a generated module would take its place.
const DEFAULT_IMPORTS: [(&str, &str, Kind); 11] = [
    ("Int", "Basics", Kind::Type),
    ("Float", "Basics", Kind::Type),
    ("Bool", "Basics", Kind::Type),
    ("False", "Basics", Kind::Constructor),
    ("String", "String", Kind::Type),
    ("List", "List", Kind::Type),
    ("Maybe", "Maybe", Kind::Type),
    ("Just", "Maybe", Kind::Constructor),
    ("Nothing", "Maybe", Kind::Constructor),
    ("Result", "Result", Kind::Type),
    ("Ok", "Result", Kind::Constructor),
];

/// Elm's two namespaces of capitalized names, which do not meet: a type
/// `Just` would not hide `Maybe.Just`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Kind {
    Type,
    Constructor,
}

impl Kind {
    fn as_str(self) -> &'static str {
        match self {
            Kind::Type => "type",
            Kind::Constructor => "constructor",
        }
    }
}

/// The documentation of `elmConnectVersion_`, for a reader who meets the
/// compile error without the runtime's source at hand.
const VERSION_VALUE_DOC: &str = "The elm-connect release this module was generated for: a compile \
                                 error here means the runtime package is from another release.";

/// The Elm module for `package`, or, when it declares a type or
/// constructor under a name its code also uses unqualified for a
/// library's, every such name.
pub fn emit(package: &Package, options: &Options) -> Result<Module, Vec<ReservedName>> {
    emit_with_queries(package, options, &[], &Queries::new())
}

/// [`emit`], with a query encoder for each message `queries` holds
/// parameters of, reading fields of the messages of `packages`.
pub fn emit_with_queries(
    package: &Package,
    options: &Options,
    packages: &[Package],
    queries: &Queries,
) -> Result<Module, Vec<ReservedName>> {
    let messages = all_messages(package, packages);
    let mut emitter = Emitter::new(&package.module, options);
    emitter.reach = AnyReach::of(packages.iter().chain(std::iter::once(package)));
    emitter.counted = Counted::of(packages.iter().chain(std::iter::once(package)));
    emitter.write_reach = AnyReach::refusable(packages.iter().chain(std::iter::once(package)));
    let mut decls = emitter.package(package);
    let mut encoders = Vec::new();
    for message in &package.messages {
        if let Some(params) = queries.get(&message.proto_full_name)
            && let Some(decl) = emitter.query_encoder(&messages, message, params)
        {
            encoders.push(decl);
        }
    }
    if !encoders.is_empty() {
        decls.push(Decl::Comment("QUERY ENCODERS".into()));
        decls.extend(encoders);
    }
    let reserved = emitter.reserved_names(package, options);
    if !reserved.is_empty() {
        return Err(reserved);
    }
    let mut module = emitter.module(package, decls);
    module.doc = docs::package(package);
    Ok(module)
}

/// A type or constructor a package declares under a name its module's
/// code also uses unqualified for a library's. The emitter finds these
/// only once it has written the code, after the IR is built; the IR keeps
/// no source positions, so the caller, which holds the descriptor pool,
/// finds the site of [`ReservedName::element`] and makes the problem.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReservedName {
    /// The proto element that declares it.
    pub element: Element,
    /// The element, as a problem names it: "message `notes.v1.Dict`".
    pub what: String,
    /// "type" or "constructor".
    pub kind: &'static str,
    /// The Elm name.
    pub name: String,
    /// The library module whose name it takes.
    pub home: &'static str,
    /// The `rename` option that would rename the element, as its reader
    /// writes it.
    pub rename: String,
    /// The `rename` option's name, as its reader writes it, when a rename
    /// gave the element this name.
    pub renamed_by: Option<&'static str>,
    /// That rename, as its reader wrote it, when one gave the name.
    pub renamed: Option<String>,
}

impl ReservedName {
    /// The label of the element's name: "message `notes.v1.Dict` becomes
    /// `Dict`", or "... is renamed to `String` by `rename`".
    pub fn label(&self) -> String {
        let name = &self.name;
        match self.renamed_by {
            Some(option) => format!("{} is renamed to `{name}` by {option}", self.what),
            None => format!("{} becomes `{name}`", self.what),
        }
    }

    /// The `naming::reserved_name` problem, at `site` when it is known.
    pub fn problem(&self, site: Option<Site>) -> Problem {
        Problem::reserved_name(
            &self.what,
            self.kind,
            &self.name,
            self.home,
            &self.rename,
            self.renamed.as_deref(),
            site,
        )
    }
}

/// The descriptor modules of `package`: one per enum, then one per
/// message, each in declaration order.
pub fn emit_descriptor_modules(package: &Package, options: &Options) -> Vec<Module> {
    let by_name = messages_by_name(package);
    let mut modules = Vec::new();
    for enumeration in &package.enums {
        let mut emitter = Emitter::new(&enumeration.descriptor_module(&package.module), options);
        let decls = emitter.enum_descriptor_module(&package.module, enumeration);
        let mut module = emitter.module(package, decls);
        module.doc = Some(docs::enum_descriptor_module(enumeration));
        modules.push(module);
    }
    for message in &package.messages {
        let shape = message_shape(message, &by_name);
        let mut emitter = Emitter::new(&message.descriptor_module(&package.module), options);
        let decls = emitter.message_descriptor_module(&package.module, &shape);
        let mut module = emitter.module(package, decls);
        module.doc = Some(docs::message_descriptor_module(
            message,
            !shape.record().is_empty(),
        ));
        modules.push(module);
    }
    modules
}

/// Every message of `package` by its Elm name, for the wrappers of cyclic
/// fields.
fn messages_by_name(package: &Package) -> HashMap<&str, &Message> {
    package
        .messages
        .iter()
        .map(|message| (message.elm_name.as_str(), message))
        .collect()
}

/// A binding the route resolver accepted but the emitter cannot write a
/// route function for. Resolver and emitter are meant to agree on every
/// binding, so this is a bug in the generator, reported as the
/// `internal::untyped_route` problem rather than generated wrong.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UntypedRoute {
    /// The method's full name, `notes.v1.NotesService.GetNote`.
    pub method: String,
    /// The binding's number: 0 for the rule's own, then each additional
    /// binding's.
    pub binding: usize,
    /// The binding's HTTP method, `GET`.
    pub verb: String,
    /// The binding's path template, as written.
    pub template: String,
}

impl UntypedRoute {
    /// The `internal::untyped_route` problem.
    pub fn problem(&self) -> Problem {
        Problem::untyped_route(&self.method, self.binding, &self.verb, &self.template)
    }
}

/// The Elm module of `service`, one of `package`'s: a call and a
/// descriptor per method, in two sections, the calls a program uses
/// first; or, when a method has a binding the emitter cannot type, every
/// such binding.
pub fn emit_service(
    package: &Package,
    service: &Service,
    options: &Options,
    packages: &[Package],
    queries: &Queries,
) -> Result<Module, Vec<UntypedRoute>> {
    let messages = all_messages(package, packages);
    let mut emitter = Emitter::new(&service.module, options);
    emitter.codec = service.codec;
    emitter.reach = AnyReach::of(packages.iter().chain(std::iter::once(package)));
    emitter.counted = Counted::of(packages.iter().chain(std::iter::once(package)));
    emitter.write_reach = AnyReach::refusable(packages.iter().chain(std::iter::once(package)));
    let mut decls = Vec::new();
    if !service.methods.is_empty() {
        let mut calls = Vec::new();
        let mut routes = Vec::new();
        let mut untyped = Vec::new();
        for method in &service.methods {
            match emitter.method_routes(&messages, queries, method) {
                Ok((functions, taken)) => {
                    calls.push(emitter.method(&service.proto_full_name, method, &taken));
                    routes.extend(functions);
                }
                Err(bindings) => untyped.extend(
                    bindings
                        .into_iter()
                        .map(|binding| untyped_route(service, method, binding)),
                ),
            }
        }
        if !untyped.is_empty() {
            return Err(untyped);
        }
        decls.push(Decl::Comment("CALLS".into()));
        decls.extend(calls);
        if !routes.is_empty() {
            decls.push(Decl::Comment("ROUTES".into()));
            decls.extend(routes);
        }
        decls.push(Decl::Comment("DESCRIPTORS".into()));
        for method in &service.methods {
            decls.push(emitter.method_descriptor(&service.proto_full_name, method));
        }
    }
    let mut module = emitter.module(package, decls);
    module.doc = Some(docs::service(service));
    Ok(module)
}

/// The [`UntypedRoute`] of `method`'s binding number `binding`, named by
/// its rule (the rule's own for 0, then each additional binding's).
fn untyped_route(service: &Service, method: &Method, binding: usize) -> UntypedRoute {
    let rule = method.http.as_ref().and_then(|rule| match binding {
        0 => Some(rule),
        n => rule.additional_bindings.get(n - 1),
    });
    let route = &method.routes[binding];
    UntypedRoute {
        method: format!("{}.{}", service.proto_full_name, method.proto_name),
        binding,
        verb: route.verb.as_str().to_owned(),
        template: rule.map_or_else(|| route.shape(), |rule| rule.template.clone()),
    }
}

/// Every message of `packages` and `package` by full proto name.
fn all_messages<'p>(package: &'p Package, packages: &'p [Package]) -> route_fn::Messages<'p> {
    packages
        .iter()
        .chain(std::iter::once(package))
        .flat_map(|p| {
            p.messages
                .iter()
                .map(move |m| (m.proto_full_name.as_str(), (m, &p.module)))
        })
        .collect()
}

/// A message whose every field and oneof member has a shape.
struct MessageShape<'m> {
    message: &'m Message,
    fields: Vec<(&'m Field, FieldShape<'m>)>,
    oneofs: Vec<OneofShape<'m>>,
}

impl<'m> MessageShape<'m> {
    /// The record's fields in declaration order: each oneof where its
    /// first member was declared, among the plain fields.
    fn record(&self) -> Vec<RecordField<'_, 'm>> {
        let mut oneofs = self.oneofs.iter().peekable();
        let mut record = Vec::new();
        for (index, &(field, shape)) in self.fields.iter().enumerate() {
            while let Some(oneof) = oneofs.next_if(|oneof| oneof.oneof.position <= index) {
                record.push(RecordField::Oneof(oneof));
            }
            record.push(RecordField::Field(field, shape));
        }
        record.extend(oneofs.map(RecordField::Oneof));
        record
    }
}

/// One field of a message's record: a proto field, or a oneof.
enum RecordField<'s, 'm> {
    Field(&'m Field, FieldShape<'m>),
    Oneof(&'s OneofShape<'m>),
}

/// A oneof whose every member has a shape.
struct OneofShape<'m> {
    oneof: &'m Oneof,
    variants: Vec<(&'m OneofVariant, ValueShape<'m>)>,
}

/// `message` with the shape of each of its fields and oneof members.
/// `by_name` holds every message of the package, for the wrappers of
/// cyclic fields.
fn message_shape<'m>(
    message: &'m Message,
    by_name: &HashMap<&str, &'m Message>,
) -> MessageShape<'m> {
    let fields = message
        .fields
        .iter()
        .map(|field| (field, field::field_shape(field, by_name)))
        .collect();
    let oneofs = message
        .oneofs
        .iter()
        .map(|oneof| OneofShape {
            oneof,
            variants: oneof
                .variants
                .iter()
                .map(|variant| (variant, field::value_shape(&variant.ty, variant.holding)))
                .collect(),
        })
        .collect();
    MessageShape {
        message,
        fields,
        oneofs,
    }
}

/// The state of emitting one module: the modules its code refers to so
/// far.
#[derive(Clone)]
struct Emitter {
    module: IrModule,
    /// Each module imported, with the types its import exposes.
    imports: BTreeMap<String, BTreeSet<String>>,
    /// Every name of a library the code refers to unqualified, a default
    /// import's or `Dict`, with the module it comes from.
    unqualified: BTreeMap<(Kind, String), &'static str>,
    /// How the scalars the options govern are held where a field does not
    /// say.
    holding: Holding,
    /// Whether JSON decoders fail on an object key naming no field and an
    /// enum value name the enum does not declare.
    unknown_json_fields: UnknownJsonFields,
    /// The codec the calls of the service whose module is written are
    /// typed at, and so which codecs they carry; package modules emit both
    /// whatever any service's is.
    codec: Codec,
    /// The messages of the build that reach a `google.protobuf.Any`, whose
    /// JSON decoders take the registry.
    reach: AnyReach,
    /// The messages of the build that nest, whose codecs take the nesting
    /// depth.
    counted: Counted,
    /// The messages whose JSON write can be refused, whose encoders are
    /// built with `Proto.Json.Encode.checkedObject`; the others are written by plain
    /// code and wrapped once.
    write_reach: AnyReach,
    /// The options as the header's second line records them.
    recorded: String,
    /// While the JSON decoder of a message whose codecs take the depth is
    /// written: how its values on its own cycle are read one level deeper.
    deep: Option<Deep>,
    /// Whether the value whose decoder is being written is on that cycle.
    deep_value: bool,
    /// While the binary merge of a message whose codecs take the depth is
    /// written: its `Struct`, `Value` and `ListValue` fields read at the
    /// merge's depth.
    binary_depth: bool,
}

/// How the JSON decoder of a message whose codecs take the depth is made
/// for each depth.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Deep {
    /// Once for every depth, by `Proto.Json.Decode.memo` (`decodeNestedNode`):
    /// a message on a cycle.
    Memo,
    /// When asked for, by a function of the depth (`decodeNestedNote
    /// depth`): a message on no cycle, whose depth the schema bounds.
    Called,
    /// When asked for, by a function of the registry and the depth
    /// (`decodeNestedNodeWith types depth`): a message that takes the
    /// registry, whose decoders cannot be made before it is given.
    Built,
}

impl Emitter {
    fn new(module: &IrModule, options: &Options) -> Self {
        Emitter {
            module: module.clone(),
            imports: BTreeMap::new(),
            unqualified: BTreeMap::new(),
            holding: Holding::of(options),
            unknown_json_fields: options.unknown_json_fields,
            codec: Codec::default(),
            reach: AnyReach::default(),
            counted: Counted::default(),
            write_reach: AnyReach::default(),
            recorded: match options.recorded() {
                pairs if pairs.is_empty() => DEFAULT_OPTIONS.to_owned(),
                pairs => pairs.join(", "),
            },
            deep: None,
            deep_value: false,
            binary_depth: false,
        }
    }

    /// The module of `decls`, generated from `package`'s files, importing
    /// what they refer to.
    fn module(mut self, package: &Package, mut decls: Vec<Decl>) -> Module {
        decls.insert(0, self.version_value());
        Module {
            header: Some(format!(
                "{HEADER_PREFIX}{VERSION} from {}. Do not edit; regenerate instead.\n\
                 {OPTIONS_PREFIX}{}",
                package.files.join(", "),
                self.recorded,
            )),
            name: ModuleName::new(self.module.to_string()),
            doc: None,
            exposing: Exposing::All,
            imports: self
                .imports
                .into_iter()
                .map(|(module, types)| Import {
                    module: ModuleName::new(module),
                    alias: None,
                    exposing: (!types.is_empty()).then(|| {
                        Exposing::Explicit(types.into_iter().map(Exposed::Type).collect())
                    }),
                })
                .collect(),
            decls,
        }
    }

    /// `elmConnectVersion_`, naming the `Proto.Version` value of this
    /// release.
    fn version_value(&mut self) -> Decl {
        Decl::Value {
            doc: Some(VERSION_VALUE_DOC.to_owned()),
            name: VERSION_VALUE.to_owned(),
            annotation: self.library_type(PROTO_VERSION, "Generated", []),
            params: Vec::new(),
            body: self.reference((PROTO_VERSION, SENTINEL)),
        }
    }

    /// The declarations of `package`, by section.
    fn package(&mut self, package: &Package) -> Vec<Decl> {
        let by_name = messages_by_name(package);
        let messages: Vec<_> = package
            .messages
            .iter()
            .map(|message| message_shape(message, &by_name))
            .collect();
        let mut registry = vec![Decl::Comment("REGISTRY".into()), self.descriptors(package)];
        if !messages.is_empty() || !package.enums.is_empty() {
            registry.push(self.registry(package));
        }
        if messages.is_empty() && package.enums.is_empty() {
            return registry;
        }
        let mut types = vec![Decl::Comment("TYPES".into())];
        let mut defaults = vec![Decl::Comment("DEFAULTS".into())];
        let mut values = vec![Decl::Comment("TYPED VALUES".into())];
        let mut numbers = vec![Decl::Comment("ENUM NUMBERS".into())];
        let mut encoders = vec![Decl::Comment("ENCODERS".into())];
        let mut decoders = vec![Decl::Comment("DECODERS".into())];
        let mut binary_encoders = vec![Decl::Comment("BINARY ENCODERS".into())];
        let mut binary_decoders = vec![Decl::Comment("BINARY DECODERS".into())];
        for enumeration in &package.enums {
            types.push(self.enum_type(&package.module, enumeration));
            values.push(self.enum_record(&package.module, enumeration));
            numbers.push(self.enum_number_of(enumeration));
            numbers.push(self.enum_number_to(enumeration));
            encoders.push(self.enum_encoder(enumeration));
            decoders.push(self.enum_decoder(enumeration));
            decoders.push(self.enum_maybe_decoder(enumeration));
        }
        for shape in &messages {
            types.push(self.message_alias(&package.module, shape));
            defaults.push(self.message_default(shape));
            values.push(self.message_record(&package.module, shape));
            encoders.extend(self.message_encoder(shape));
            decoders.extend(self.message_decoder(shape));
            binary_encoders.push(self.message_encoder_binary(shape));
            binary_decoders.extend(self.message_merge_binary(shape));
            binary_decoders.push(self.message_decoder_binary(shape));
            if let Some(wrapper) = &shape.message.wrapper {
                types.push(self.wrapper_type(shape.message, wrapper));
                encoders.push(self.wrapper_encoder(shape.message, wrapper));
                decoders.push(self.wrapper_decoder(shape.message, wrapper));
                binary_encoders.push(self.wrapper_encoder_binary(shape.message, wrapper));
                binary_decoders.extend(self.wrapper_decoder_binary(shape.message, wrapper));
            }
            let counts = self.counts(shape.message);
            for oneof in &shape.oneofs {
                types.push(self.oneof_type(&package.module, shape.message, oneof));
                encoders.push(self.oneof_encoder(oneof, counts));
                decoders.extend(self.oneof_decoder(oneof, counts));
                binary_encoders.push(self.oneof_encoder_binary(oneof));
            }
        }
        // A package of enums alone has no defaults and no binary codecs,
        // and one of messages alone no enum numbers.
        if messages.is_empty() {
            defaults.clear();
            binary_encoders.clear();
            binary_decoders.clear();
        }
        if package.enums.is_empty() {
            numbers.clear();
        }
        types
            .into_iter()
            .chain(defaults)
            .chain(values)
            .chain(registry)
            .chain(numbers)
            .chain(encoders)
            .chain(decoders)
            .chain(binary_encoders)
            .chain(binary_decoders)
            .collect()
    }

    /// A generated type, qualified (and its module imported) when it is
    /// defined in another module than the one being emitted.
    fn generated_type(&mut self, name: &TypeName) -> Type {
        if name.module == self.module {
            ty(name.name.clone(), [])
        } else {
            self.imports.entry(name.module.to_string()).or_default();
            ty_qualified(
                ModuleName::new(name.module.to_string()),
                name.name.clone(),
                [],
            )
        }
    }

    /// A generated value, qualified (and its module imported) when it is
    /// defined in another module than the one being emitted.
    fn generated_value(&mut self, module: &IrModule, name: String) -> Expr {
        if *module == self.module {
            var(name)
        } else {
            self.imports.entry(module.to_string()).or_default();
            qualified(ModuleName::new(module.to_string()), name)
        }
    }

    /// A reference to `name` in the library module `module`, which the
    /// module then imports.
    fn reference(&mut self, (module, name): (&'static str, &str)) -> Expr {
        self.imports.entry(module.to_owned()).or_default();
        qualified(module, name)
    }

    /// elm/core's `Dict key value`, unqualified, exposed by the module's
    /// import of `Dict`. It is the one type generated code imports
    /// exposed; every runtime type is written qualified, so that none
    /// reserves a name in a generated module.
    fn dict(&mut self, key: Type, value: Type) -> Type {
        self.imports
            .entry(CORE_DICT.to_owned())
            .or_default()
            .insert("Dict".to_owned());
        self.unqualified
            .insert((Kind::Type, "Dict".to_owned()), CORE_DICT);
        ty("Dict", [key, value])
    }

    /// `name`, one of elm/core's [`DEFAULT_IMPORTS`], which the code then
    /// refers to unqualified.
    fn core(&mut self, name: &'static str) -> &'static str {
        let (_, module, kind) = DEFAULT_IMPORTS
            .iter()
            .find(|(default, ..)| *default == name)
            .expect("a default import");
        self.unqualified.insert((*kind, name.to_owned()), module);
        name
    }

    /// Every type or constructor `package` declares under a name its
    /// module's code also uses unqualified for a library's.
    fn reserved_names(&self, package: &Package, options: &Options) -> Vec<ReservedName> {
        // Each declaration: its Elm name and kind, how a problem names it,
        // the proto full name a rename takes, and the element.
        let mut declared: Vec<(&str, Kind, String, String, Element)> = Vec::new();
        for message in &package.messages {
            let full = &message.proto_full_name;
            let what = format!("message `{full}`");
            let element = Element::Message(full.clone());
            let mut names = vec![&message.elm_name];
            names.extend(message.wrapper.as_ref().map(|wrapper| &wrapper.elm_name));
            for name in names {
                for kind in [Kind::Type, Kind::Constructor] {
                    declared.push((name, kind, what.clone(), full.clone(), element.clone()));
                }
            }
            for oneof in &message.oneofs {
                let what = format!("oneof `{}` of `{full}`", oneof.proto_name);
                let proto = format!("{full}.{}", oneof.proto_name);
                let element = Element::Oneof {
                    message: full.clone(),
                    name: oneof.proto_name.clone(),
                };
                declared.push((
                    &oneof.elm_type_name,
                    Kind::Type,
                    what.clone(),
                    proto.clone(),
                    element.clone(),
                ));
                declared.push((&oneof.unset_ctor, Kind::Constructor, what, proto, element));
                for variant in &oneof.variants {
                    let what = format!("oneof field `{}` of `{full}`", variant.proto_name);
                    let proto = format!("{full}.{}", variant.proto_name);
                    let element = Element::Field {
                        message: full.clone(),
                        name: variant.proto_name.clone(),
                    };
                    declared.push((&variant.elm_ctor, Kind::Constructor, what, proto, element));
                }
            }
        }
        for enumeration in &package.enums {
            let full = &enumeration.proto_full_name;
            let what = format!("enum `{full}`");
            let element = Element::Enum(full.clone());
            declared.push((
                &enumeration.elm_name,
                Kind::Type,
                what,
                full.clone(),
                element,
            ));
            for value in enumeration.values() {
                let what = format!("enum value `{}` of `{full}`", value.proto_name);
                let proto = format!("{full}.{}", value.proto_name);
                let element = Element::EnumValue {
                    enumeration: full.clone(),
                    name: value.proto_name.clone(),
                };
                declared.push((&value.elm_ctor, Kind::Constructor, what, proto, element));
            }
        }
        let mut reserved = Vec::new();
        for (name, kind, what, proto, element) in declared {
            if let Some(home) = self.unqualified.get(&(kind, name.to_owned())) {
                let renamed = options
                    .rename
                    .get(&proto)
                    .is_some_and(|given| given == name);
                reserved.push(ReservedName {
                    element,
                    what,
                    kind: kind.as_str(),
                    name: name.to_owned(),
                    home,
                    rename: options.spelling.rename(&proto),
                    renamed_by: renamed.then(|| options.spelling.rename_key()),
                    renamed: renamed.then(|| options.spelling.rename_to(&proto, name)),
                });
            }
        }
        reserved
    }

    /// `Proto.Json.Encode.Encoder Proto.Error.Error` for an encoder that can refuse
    /// (`refusable`), else `Proto.Json.Encode.Encoder x`, which works for any
    /// refusal type, `Never` included.
    fn json_encoder_type(&mut self, refusable: bool) -> Type {
        let error = if refusable {
            self.library_type(PROTO_ERROR, "Error", [])
        } else {
            Type::Var(TOTAL_ERROR_VAR.to_owned())
        };
        self.library_type(PROTO_JSON_ENCODE, "Encoder", [error])
    }

    /// The library type `module.name args`, which the module then imports.
    fn library_type(
        &mut self,
        module: &'static str,
        name: &str,
        args: impl IntoIterator<Item = Type>,
    ) -> Type {
        self.imports.entry(module.to_owned()).or_default();
        ty_qualified(module, name, args)
    }
}

/// Whether `name` is a property every JavaScript object inherits from
/// `Object.prototype`, which `Json.Decode.field` would find with `in` in
/// any object: a field read under such a name takes the `Own` form of its
/// runtime step, which looks it up among the object's own keys. The list
/// is `Proto.Json.Decode.isInherited`'s, and the test
/// `the_inherited_names_are_the_runtimes` fails when the two differ.
const INHERITED: [&str; 12] = [
    "__proto__",
    "__defineGetter__",
    "__defineSetter__",
    "__lookupGetter__",
    "__lookupSetter__",
    "constructor",
    "hasOwnProperty",
    "isPrototypeOf",
    "propertyIsEnumerable",
    "toLocaleString",
    "toString",
    "valueOf",
];

/// Whether `name` is one of [`INHERITED`].
fn inherited(name: &str) -> bool {
    INHERITED.contains(&name)
}

/// The runtime step for a field or member read under `json_name` and
/// `proto_name`: `one` or `either` (when the names differ), with the suffix
/// `Own` when either name is [`inherited`].
fn json_step(one: &str, either: &str, json_name: &str, proto_name: &str) -> String {
    let step = if json_name == proto_name { one } else { either };
    if inherited(json_name) || inherited(proto_name) {
        format!("{step}Own")
    } else {
        step.to_owned()
    }
}

/// The runtime's object writer for a message with these keys: `object`
/// (or `checkedObject`), or its `WithProto` form when one of them is
/// `__proto__`, which only that form keeps.
fn object_writer<'k>(checked: bool, mut keys: impl Iterator<Item = &'k str>) -> &'static str {
    match (checked, keys.any(|key| key == "__proto__")) {
        (false, false) => "object",
        (false, true) => "objectWithProto",
        (true, false) => "checkedObject",
        (true, true) => "checkedObjectWithProto",
    }
}

/// `f args`, where `f` may already be a partial application: the
/// arguments join it (`Json.Encode.list Json.Encode.int` applied to `xs`
/// is `Json.Encode.list Json.Encode.int xs`, not a parenthesized call).
fn call(f: Expr, args: impl IntoIterator<Item = Expr>) -> Expr {
    match f {
        Expr::Apply(f, mut first) => {
            first.extend(args);
            Expr::Apply(f, first)
        }
        f => apply(f, args),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::diagnostics::Code;
    use crate::ir::{Cardinality, ScalarKind, TypeRef, WellKnown};
    use crate::options::Int64;

    #[test]
    fn a_field_is_read_among_own_keys_when_a_name_is_inherited() {
        assert_eq!(json_step("field", "fieldEither", "title", "title"), "field");
        assert_eq!(
            json_step("field", "fieldEither", "displayName", "display_name"),
            "fieldEither"
        );
        assert_eq!(
            json_step("field", "fieldEither", "constructor", "constructor"),
            "fieldOwn"
        );
        // Either name inherited takes the own-keys step.
        assert_eq!(
            json_step("field", "fieldEither", "toString", "to_string"),
            "fieldEitherOwn"
        );
        assert_eq!(
            json_step("member", "memberEither", "__proto__", "key"),
            "memberEitherOwn"
        );
        assert_eq!(
            json_step("nullMember", "nullMemberEither", "note", "note"),
            "nullMember"
        );
        // Only the exact property names are inherited.
        assert!(!inherited("Constructor") && !inherited("proto") && !inherited("to_string"));
    }

    /// The names `Proto.Json.Decode.isInherited` matches: each `"name" ->`
    /// branch of its `case` that gives `True`.
    fn runtime_inherited_names() -> Vec<String> {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../src/Proto/Json/Decode.elm");
        let text = std::fs::read_to_string(&path)
            .unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
        let start = text
            .find("\nisInherited name =")
            .expect("Proto.Json.Decode defines isInherited");
        let body = &text[start..];
        let end = body.find("\n\n\n").unwrap_or(body.len());
        body[..end]
            .lines()
            .filter_map(|line| {
                line.trim()
                    .strip_prefix('"')?
                    .strip_suffix("\" ->")
                    .map(str::to_owned)
            })
            .collect()
    }

    #[test]
    fn the_inherited_names_are_the_runtimes() {
        let mut runtime = runtime_inherited_names();
        let mut generator: Vec<String> = INHERITED.iter().map(|name| (*name).to_owned()).collect();
        runtime.sort();
        generator.sort();
        assert_eq!(
            generator, runtime,
            "the generator's INHERITED and Proto.Json.Decode.isInherited list different names"
        );
    }

    #[test]
    fn a_message_with_a_proto_key_is_written_keeping_it() {
        assert_eq!(
            object_writer(false, ["a", "constructor"].into_iter()),
            "object"
        );
        assert_eq!(
            object_writer(true, ["toString"].into_iter()),
            "checkedObject"
        );
        assert_eq!(
            object_writer(false, ["a", "__proto__"].into_iter()),
            "objectWithProto"
        );
        assert_eq!(
            object_writer(true, ["__proto__"].into_iter()),
            "checkedObjectWithProto"
        );
    }

    fn package(messages: Vec<Message>) -> Package {
        Package {
            proto_name: "t.v1".into(),
            module: IrModule::new(vec!["T".into(), "V1".into()]).expect("valid"),
            files: vec!["a.proto".into(), "b.proto".into()],
            comments: Vec::new(),
            messages,
            enums: Vec::new(),
            services: Vec::new(),
        }
    }

    fn message(name: &str, fields: Vec<Field>) -> Message {
        Message {
            proto_full_name: format!("t.v1.{name}"),
            elm_name: name.into(),
            fields,
            oneofs: Vec::new(),
            wrapper: None,
            recursive: false,
            unknown_fields: crate::options::UnknownFields::Drop,
            doc: crate::ir::Doc::default(),
        }
    }

    fn field(name: &str, cardinality: Cardinality, ty: TypeRef) -> Field {
        Field {
            proto_name: name.into(),
            json_name: name.into(),
            number: 1,
            elm_name: name.into(),
            cardinality,
            ty,
            cyclic: false,
            recursive: false,
            holding: crate::ir::Holding::default(),
            unpacked: false,
            annotations: crate::ir::Annotations::default(),
            doc: crate::ir::Doc::default(),
        }
    }

    #[test]
    fn header_names_the_package_files_and_the_options() {
        let module = emit(&package(Vec::new()), &Options::default()).expect("emits");
        assert_eq!(
            module.header.as_deref(),
            Some(&*format!(
                "Generated by elm-connect {VERSION} from a.proto, b.proto. Do not edit; \
                 regenerate instead.\nOptions: defaults"
            ))
        );
        assert_eq!(module.name.as_str(), "T.V1");
        let options = Options::from_parameter("streaming_methods=skip,int64=int").expect("valid");
        let module = emit(&package(Vec::new()), &options).expect("emits");
        assert_eq!(
            module
                .header
                .as_deref()
                .and_then(|header| header.lines().nth(1)),
            Some("Options: int64=int, streaming_methods=skip")
        );
    }

    #[test]
    fn every_module_names_its_release_first() {
        let expected = format!(
            "\n\n\n{{-| {VERSION_VALUE_DOC}\n-}}\nelmConnectVersion_ : \
             Proto.Version.Generated\nelmConnectVersion_ =\n    Proto.Version.{SENTINEL}\n\n\n\n-- TYPES\n"
        );
        let one = package(vec![message("A", Vec::new())]);
        let module = emit(&one, &Options::default());
        let printed = crate::elm::print::print_module(&module.expect("emits"));
        assert!(printed.contains(&expected), "{printed}");
        let descriptors = emit_descriptor_modules(&one, &Options::default());
        assert!(matches!(
            descriptors[0].decls.as_slice(),
            [Decl::Value { name, .. }, ..] if name == VERSION_VALUE
        ));

        let service = Service {
            proto_full_name: "t.v1.S".into(),
            module: IrModule::new(vec!["T".into(), "V1".into(), "S".into()]).expect("valid"),
            methods: Vec::new(),
            doc: crate::ir::Doc::default(),
            codec: Codec::Both,
        };
        let module = emit_service(
            &package(Vec::new()),
            &service,
            &Options::default(),
            &[],
            &Queries::new(),
        )
        .expect("emits");
        assert!(matches!(
            module.decls.as_slice(),
            [Decl::Value { name, .. }] if name == VERSION_VALUE
        ));
    }

    /// A package of the enum `Status` and the message `Task`, which holds
    /// it in `fields` and in a oneof `state` with a `string` member.
    fn status_package(fields: Vec<Field>, oneof: bool) -> Package {
        let status = TypeName {
            module: IrModule::new(vec!["T".into(), "V1".into()]).expect("valid"),
            name: "Status".into(),
            proto_full_name: "t.v1.Status".into(),
        };
        let value = |proto: &str, number, ctor: &str| crate::ir::EnumValue {
            proto_name: proto.into(),
            number,
            elm_ctor: ctor.into(),
            aliases: Vec::new(),
        };
        let enumeration = crate::ir::Enum::new(
            "t.v1.Status".into(),
            "Status".into(),
            "Status".into(),
            value("STATUS_UNSPECIFIED", 0, "StatusUnspecified"),
            vec![value("STATUS_ACTIVE", 1, "StatusActive")],
        )
        .expect("zero first");
        let mut task = message("Task", fields);
        if oneof {
            let variant = |name: &str, number, ctor: &str, ty| OneofVariant {
                proto_name: name.into(),
                json_name: name.into(),
                number,
                elm_ctor: ctor.into(),
                elm_name: name.into(),
                ty,
                cyclic: false,
                holding: crate::ir::Holding::default(),
                annotations: crate::ir::Annotations::default(),
                doc: crate::ir::Doc::default(),
            };
            task.oneofs.push(Oneof {
                proto_name: "state".into(),
                elm_field_name: "state".into(),
                elm_type_name: "TaskState".into(),
                unset_ctor: "TaskStateNotSet".into(),
                position: task.fields.len(),
                variants: vec![
                    variant(
                        "settled",
                        6,
                        "TaskStateSettled",
                        TypeRef::Enum {
                            name: status,
                            zero_ctor: "StatusUnspecified".into(),
                        },
                    ),
                    variant(
                        "note",
                        7,
                        "TaskStateNote",
                        TypeRef::Scalar(ScalarKind::String),
                    ),
                ],
                doc: crate::ir::Doc::default(),
            });
        }
        let mut package = package(vec![task]);
        package.enums.push(enumeration);
        package
    }

    fn status_field(name: &str, cardinality: Cardinality) -> Field {
        field(
            name,
            cardinality,
            TypeRef::Enum {
                name: TypeName {
                    module: IrModule::new(vec!["T".into(), "V1".into()]).expect("valid"),
                    name: "Status".into(),
                    proto_full_name: "t.v1.Status".into(),
                },
                zero_ctor: "StatusUnspecified".into(),
            },
        )
    }

    /// `package` emitted under `parameter`, each enum given the parameter's
    /// `unknown_enums`, as the IR builder gives it.
    fn printed(package: &Package, parameter: &str) -> String {
        let options = Options::from_parameter(parameter).expect("valid");
        let mut package = package.clone();
        for enumeration in &mut package.enums {
            enumeration.unknown_enums = options.unknown_enums.global();
        }
        crate::elm::print::print_module(&emit(&package, &options).expect("emits"))
    }

    #[test]
    fn an_enum_without_presence_reads_as_it_did_and_still_gets_a_maybe_decoder() {
        let one = status_package(vec![status_field("status", Cardinality::Singular)], false);
        for (parameter, decoder) in [
            ("", "enum"),
            ("unknown_json_fields=reject", "enumRejecting"),
        ] {
            let printed = printed(&one, parameter);
            assert!(
                printed.contains(&format!(
                    "decodeStatus =\n    Proto.Json.Decode.{decoder} \"Status\"\n        \
                     numberToStatus\n        [ ( \"STATUS_UNSPECIFIED\", StatusUnspecified )\n"
                )),
                "{printed}"
            );
            assert!(
                printed
                    .contains(r#"Proto.Json.Decode.field "status" StatusUnspecified decodeStatus"#),
                "{printed}"
            );
            assert!(
                printed.contains("(Proto.Binary.enum numberOfStatus numberToStatus)"),
                "{printed}"
            );
            // Every enum gets both decoders, whatever its fields hold.
            assert!(
                printed.contains("decodeMaybeStatus : Json.Decode.Decoder (Maybe Status)\n"),
                "{printed}"
            );
            assert!(!printed.contains("Proto.Binary.enumField"), "{printed}");
        }
    }

    #[test]
    fn an_optional_enum_reads_an_unknown_value_as_absent() {
        let one = status_package(vec![status_field("previous", Cardinality::Optional)], false);
        for (parameter, decoder) in [
            ("", "enumMaybe"),
            ("unknown_json_fields=reject", "enumMaybeRejecting"),
        ] {
            let printed = printed(&one, parameter);
            assert!(
                printed.contains(&format!(
                    "decodeMaybeStatus : Json.Decode.Decoder (Maybe Status)\ndecodeMaybeStatus =\n    \
                     Proto.Json.Decode.{decoder} \"Status\"\n        numberOfStatus\n        \
                     numberToStatus\n"
                )),
                "{printed}"
            );
            assert!(
                printed.contains(r#"Proto.Json.Decode.field "previous" Nothing decodeMaybeStatus"#),
                "{printed}"
            );
            assert!(
                printed.contains(
                    "Proto.Binary.enumField\n                        numberOfStatus\n                        numberToStatus"
                ),
                "{printed}"
            );
        }
    }

    #[test]
    fn a_repeated_enum_skips_an_unknown_element() {
        let one = status_package(vec![status_field("history", Cardinality::Repeated)], false);
        let printed = printed(&one, "");
        assert!(
            printed.contains(
                r#"Proto.Json.Decode.field "history" [] (Proto.Json.Decode.filteredList decodeMaybeStatus)"#
            ),
            "{printed}"
        );
        assert!(
            printed.contains(
                "Proto.Binary.enumRepeated\n                        numberOfStatus\n                        numberToStatus"
            ),
            "{printed}"
        );
        assert!(
            printed.contains("history = List.reverse value.history"),
            "{printed}"
        );
    }

    #[test]
    fn a_map_of_enums_skips_an_entry_with_an_unknown_value() {
        let one = status_package(
            vec![
                status_field("owners", Cardinality::Map(crate::ir::MapKey::String)),
                status_field("flags", Cardinality::Map(crate::ir::MapKey::Bool)),
            ],
            false,
        );
        let printed = printed(&one, "unknown_json_fields=reject");
        assert!(
            printed.contains(
                "(Proto.Json.Decode.filteredDict (Proto.Json.Decode.stringDict decodeMaybeStatus))"
            ),
            "{printed}"
        );
        assert!(
            printed.contains(
                "(Proto.Json.Decode.filteredBoolMap (Proto.Json.Decode.boolMap decodeMaybeStatus))"
            ),
            "{printed}"
        );
        assert_eq!(
            printed
                .matches("Proto.Binary.enumMapEntry\n                        Proto.Binary.")
                .count(),
            2,
            "{printed}"
        );
    }

    #[test]
    fn a_oneof_with_an_enum_member_reads_every_member_as_a_maybe() {
        let one = status_package(Vec::new(), true);
        let printed = printed(&one, "");
        assert!(
            printed.contains("Proto.Json.Decode.filteredMembers \"state\""),
            "{printed}"
        );
        assert!(
            printed.contains(
                r#"Proto.Json.Decode.member "settled" (Json.Decode.map (Maybe.map TaskStateSettled) decodeMaybeStatus)"#
            ),
            "{printed}"
        );
        assert!(
            printed.contains(
                r#"Proto.Json.Decode.member "note" (Json.Decode.map (TaskStateNote >> Just) Proto.Json.Decode.string)"#
            ),
            "{printed}"
        );
        assert!(
            printed.contains(
                "Proto.Binary.enumField\n                        numberOfStatus\n                        numberToStatus"
            ),
            "{printed}"
        );
        assert!(!printed.contains("import Maybe"), "{printed}");
    }

    /// The JSON decoders' names under `unknown_enums=keep`, by
    /// `unknown_json_fields` value: the field without presence's, the other
    /// placements'. They are the names without the option: a JSON number
    /// goes through the binary conversion either way.
    const KEEPING: [(&str, &str, &str); 2] = [
        ("unknown_enums=keep", "enum", "enumMaybe"),
        (
            "unknown_enums=keep,unknown_json_fields=reject",
            "enumRejecting",
            "enumMaybeRejecting",
        ),
    ];

    #[test]
    fn keep_gives_every_enum_a_constructor_holding_its_unknown_number() {
        let one = status_package(vec![status_field("status", Cardinality::Singular)], false);
        for (parameter, decoder, _) in KEEPING {
            let printed = printed(&one, parameter);
            assert!(
                printed
                    .lines()
                    .any(|line| line.starts_with("-- Options: ")
                        && line.ends_with("unknown_enums=keep")),
                "{printed}"
            );
            assert!(
                printed.contains("    | StatusUnrecognized (Proto.Enum.Unrecognized Status)\n"),
                "{printed}"
            );
            // Written back as the number: a JSON integer, a binary varint.
            assert!(
                printed.contains(
                    "        StatusUnrecognized unrecognized ->\n            \
                     Json.Encode.int (Proto.Enum.number unrecognized)\n"
                ),
                "{printed}"
            );
            assert!(
                printed.contains(
                    "        StatusUnrecognized unrecognized ->\n            \
                     Proto.Enum.number unrecognized\n"
                ),
                "{printed}"
            );
            // Read through the binary conversion, which holds the number.
            assert!(
                printed.contains(
                    "numberToStatus : Int -> Status\nnumberToStatus =\n    \
                     Proto.Enum.orUnrecognized\n        (\\number ->\n            \
                     case number of\n                0 ->\n                    \
                     Just StatusUnspecified\n"
                ),
                "{printed}"
            );
            assert!(
                printed.contains("        StatusUnrecognized\n"),
                "{printed}"
            );
            assert!(
                printed.contains(&format!(
                    "decodeStatus =\n    Proto.Json.Decode.{decoder} \"Status\"\n        \
                     numberToStatus\n"
                )),
                "{printed}"
            );
            assert!(printed.contains("decodeMaybeStatus ="), "{printed}");
        }
    }

    #[test]
    fn keep_reads_every_placement_without_dropping_a_number() {
        let fields = vec![
            status_field("previous", Cardinality::Optional),
            status_field("history", Cardinality::Repeated),
            status_field("owners", Cardinality::Map(crate::ir::MapKey::String)),
            status_field("flags", Cardinality::Map(crate::ir::MapKey::Bool)),
        ];
        let one = status_package(fields, true);
        for (parameter, _, decoder) in KEEPING {
            let printed = printed(&one, parameter);
            // An unknown name is still dropped (or fails), so the placements
            // read the maybe decoder, now given the binary conversion.
            assert!(
                printed.contains(&format!(
                    "decodeMaybeStatus =\n    Proto.Json.Decode.{decoder} \"Status\"\n        \
                     numberOfStatus\n        numberToStatus\n"
                )),
                "{printed}"
            );
            assert!(
                printed.contains(r#"Proto.Json.Decode.field "previous" Nothing decodeMaybeStatus"#),
                "{printed}"
            );
            assert!(
                printed.contains("(Proto.Json.Decode.filteredList decodeMaybeStatus)"),
                "{printed}"
            );
            assert!(
                printed.contains("Proto.Json.Decode.filteredMembers \"state\""),
                "{printed}"
            );
            // From binary the dropping builders read it, given the
            // conversion that holds every number, so none is dropped.
            let numbers = "numberOfStatus\n                        numberToStatus";
            for builder in ["enumField", "enumRepeated"] {
                assert!(
                    printed.contains(&format!(
                        "Proto.Binary.{builder}\n                        {numbers}"
                    )),
                    "{builder}: {printed}"
                );
            }
            assert_eq!(
                printed
                    .matches("Proto.Binary.enumMapEntry\n                        Proto.Binary.")
                    .count(),
                2,
                "{printed}"
            );
        }
    }

    #[test]
    fn keep_tests_a_negative_number_in_the_conversion_fallback() {
        let one = status_package(vec![status_field("status", Cardinality::Singular)], false);
        let mut negative = one.clone();
        let status = negative.enums.last_mut().expect("an enum");
        *status = crate::ir::Enum::new(
            status.proto_full_name.clone(),
            status.proto_name.clone(),
            status.elm_name.clone(),
            status.zero().clone(),
            vec![crate::ir::EnumValue {
                proto_name: "STATUS_GONE".into(),
                number: -1,
                elm_ctor: "StatusGone".into(),
                aliases: Vec::new(),
            }],
        )
        .expect("zero first");
        let printed = printed(&negative, "unknown_enums=keep");
        assert!(
            printed.contains(
                "                _ ->\n                    if number == -1 then\n                        \
                 Just StatusGone\n\n                    else\n                        Nothing\n"
            ),
            "{printed}"
        );
    }

    #[test]
    fn imports_only_what_the_code_uses() {
        let only_ints = package(vec![message(
            "A",
            vec![field(
                "n",
                Cardinality::Singular,
                TypeRef::Scalar(ScalarKind::Int32),
            )],
        )]);
        let module = emit(&only_ints, &Options::default()).expect("emits");
        let imports: Vec<&str> = module.imports.iter().map(|i| i.module.as_str()).collect();
        assert_eq!(
            imports,
            [
                "Bytes.Encode",
                "Json.Decode",
                "Json.Encode",
                "Proto.Binary",
                "Proto.Descriptors",
                "Proto.Json.Decode",
                "Proto.Json.Encode",
                "Proto.Message",
                "Proto.Registry",
                "Proto.Version",
                "Proto.WellKnown",
                "T.V1.A"
            ]
        );
        let descriptors = emit_descriptor_modules(&only_ints, &Options::default());
        let imports: Vec<&str> = descriptors[0]
            .imports
            .iter()
            .map(|i| i.module.as_str())
            .collect();
        assert_eq!(imports, ["Proto.Field", "Proto.Message", "Proto.Version"]);

        // An empty message's decoder is `Proto.Json.Decode.emptyMessage` and
        // its encoder `Proto.Json.Encode.object []`; it has no fields to
        // describe, so no `Proto.Field`, and writes no elm/json value, so no
        // `Json.Encode`.
        let empty = package(vec![message("E", Vec::new())]);
        let module = emit(&empty, &Options::default()).expect("emits");
        let imports: Vec<&str> = module.imports.iter().map(|i| i.module.as_str()).collect();
        assert_eq!(
            imports,
            [
                "Bytes.Encode",
                "Json.Decode",
                "Proto.Binary",
                "Proto.Descriptors",
                "Proto.Json.Decode",
                "Proto.Json.Encode",
                "Proto.Message",
                "Proto.Registry",
                "Proto.Version",
                "Proto.WellKnown",
                "T.V1.E"
            ]
        );
        let descriptors = emit_descriptor_modules(&empty, &Options::default());
        let imports: Vec<&str> = descriptors[0]
            .imports
            .iter()
            .map(|i| i.module.as_str())
            .collect();
        assert_eq!(imports, ["Proto.Message", "Proto.Version"]);
    }

    #[test]
    fn descriptors_hold_the_fields_and_the_package_s_types() {
        let one = package(vec![message(
            "A",
            vec![field(
                "n",
                Cardinality::Map(crate::ir::MapKey::Bool),
                TypeRef::Scalar(ScalarKind::SFixed64),
            )],
        )]);
        let descriptors = emit_descriptor_modules(&one, &Options::default());
        assert_eq!(descriptors[0].name.as_str(), "T.V1.A");
        let a = crate::elm::print::print_module(&descriptors[0]);
        assert!(
            a.contains(
                "descriptor =\n    Proto.Message.descriptor \"t.v1.A\"\n        [ n\n        ]"
            ),
            "{a}"
        );
        assert!(
            a.contains(
                "n : Proto.Field.Descriptor\nn =\n    Proto.Field.descriptor \"n\" \"n\" 1 \
                 (Proto.Field.CardinalityMap Proto.Field.ScalarBool) \
                 (Proto.Field.KindScalar Proto.Field.ScalarSfixed64)"
            ),
            "{a}"
        );
        let on = crate::elm::print::print_module(&emit(&one, &Options::default()).expect("emits"));
        assert!(
            on.contains(
                "descriptors =\n    Proto.Descriptors.union\n        \
                 (Proto.Descriptors.fromDescriptors\n            \
                 [ T.V1.A.descriptor\n            ]\n            []\n        \
                 )\n        Proto.WellKnown.descriptors"
            ),
            "{on}"
        );
        assert!(
            on.contains(
                "messageA =\n    Proto.Message.init \"t.v1.A\" encodeA decodeA encodeABinary decodeABinary"
            ),
            "{on}"
        );
        let nothing = package(Vec::new());
        let printed =
            crate::elm::print::print_module(&emit(&nothing, &Options::default()).expect("emits"));
        assert!(
            printed.contains("descriptors =\n    Proto.WellKnown.descriptors"),
            "{printed}"
        );
    }

    #[test]
    fn sections_come_in_order_and_defaults_only_with_messages() {
        let sections = |package: &Package| -> Vec<String> {
            emit(package, &Options::default())
                .expect("emits")
                .decls
                .into_iter()
                .filter_map(|decl| match decl {
                    Decl::Comment(text) => Some(text),
                    _ => None,
                })
                .collect()
        };
        let one = package(vec![message("A", Vec::new())]);
        assert_eq!(
            sections(&one),
            [
                "TYPES",
                "DEFAULTS",
                "TYPED VALUES",
                "REGISTRY",
                "ENCODERS",
                "DECODERS",
                "BINARY ENCODERS",
                "BINARY DECODERS"
            ]
        );
        let printed = crate::elm::print::print_module(&emit(&one, &Options::default()).unwrap());
        assert!(
            printed.contains("defaultA : A\ndefaultA =\n    {}"),
            "{printed}"
        );

        let mut enums_only = package(Vec::new());
        let value = |name: &str, number| crate::ir::EnumValue {
            proto_name: name.into(),
            number,
            elm_ctor: name.into(),
            aliases: Vec::new(),
        };
        enums_only.enums.push(
            crate::ir::Enum::new(
                "t.v1.E".into(),
                "E".into(),
                "E".into(),
                value("EZero", 0),
                Vec::new(),
            )
            .expect("zero first"),
        );
        assert_eq!(
            sections(&enums_only),
            [
                "TYPES",
                "TYPED VALUES",
                "REGISTRY",
                "ENUM NUMBERS",
                "ENCODERS",
                "DECODERS"
            ]
        );
        assert_eq!(sections(&package(Vec::new())), ["REGISTRY"]);
    }

    #[test]
    fn other_modules_are_qualified_and_imported() {
        let elsewhere = TypeName {
            module: IrModule::new(vec!["Other".into(), "V1".into()]).expect("valid"),
            name: "B".into(),
            proto_full_name: "other.v1.B".into(),
        };
        let module = emit(
            &package(vec![message(
                "A",
                vec![field(
                    "b",
                    Cardinality::Singular,
                    TypeRef::Message(elsewhere),
                )],
            )]),
            &Options::default(),
        )
        .expect("emits");
        let imports: Vec<&str> = module.imports.iter().map(|i| i.module.as_str()).collect();
        assert_eq!(
            imports,
            [
                "Bytes.Encode",
                "Json.Decode",
                "Other.V1",
                "Proto.Binary",
                "Proto.Descriptors",
                "Proto.Json.Decode",
                "Proto.Json.Encode",
                "Proto.Message",
                "Proto.Registry",
                "Proto.Version",
                "Proto.WellKnown",
                "T.V1.A"
            ]
        );
        let printed = crate::elm::print::print_module(&module);
        assert!(printed.contains("b : Maybe Other.V1.B"), "{printed}");
        assert!(
            printed.contains(
                "(Proto.Descriptors.union Other.V1.descriptors Proto.WellKnown.descriptors)"
            ),
            "{printed}"
        );
        assert!(
            printed.contains("Proto.Json.Encode.totalOptional Other.V1.encodeB value.b"),
            "{printed}"
        );
        assert!(
            printed.contains("(Json.Decode.map Just Other.V1.decodeB)"),
            "{printed}"
        );
    }

    #[test]
    fn an_enum_from_another_module_reads_absence_as_its_qualified_zero() {
        let elsewhere = TypeName {
            module: IrModule::new(vec!["Other".into(), "V1".into()]).expect("valid"),
            name: "Level".into(),
            proto_full_name: "other.v1.Level".into(),
        };
        let one = package(vec![message(
            "A",
            vec![field(
                "level",
                Cardinality::Singular,
                TypeRef::Enum {
                    name: elsewhere,
                    zero_ctor: "LevelNone".into(),
                },
            )],
        )]);
        let module = emit(&one, &Options::default()).expect("emits");
        let printed = crate::elm::print::print_module(&module);
        assert!(printed.contains("level : Other.V1.Level"), "{printed}");
        assert!(
            printed.contains(
                r#"Proto.Json.Decode.field "level" Other.V1.LevelNone Other.V1.decodeLevel"#
            ),
            "{printed}"
        );
        let descriptors = emit_descriptor_modules(&one, &Options::default());
        let printed = crate::elm::print::print_module(&descriptors[0]);
        assert!(
            printed.contains("(Proto.Field.KindEnum Other.V1.Level.descriptor)"),
            "{printed}"
        );
        assert!(printed.contains("import Other.V1.Level\n"), "{printed}");
    }

    #[test]
    fn a_method_carries_codecs_not_typed_records() {
        let a = TypeName {
            module: IrModule::new(vec!["T".into(), "V1".into()]).expect("valid"),
            name: "A".into(),
            proto_full_name: "t.v1.A".into(),
        };
        let method = |name: &str, input: TypeRef, output: TypeRef| crate::ir::Method {
            proto_name: name.into(),
            elm_name: name.to_lowercase(),
            input,
            output,
            idempotency: crate::ir::Idempotency::Unknown,
            http: None,
            unbound_methods: Default::default(),
            routes: Vec::new(),
            doc: crate::ir::Doc::default(),
        };
        let service = Service {
            proto_full_name: "t.v1.S".into(),
            module: IrModule::new(vec!["T".into(), "V1".into(), "S".into()]).expect("valid"),
            methods: vec![
                method(
                    "Get",
                    TypeRef::Message(a.clone()),
                    TypeRef::Message(a.clone()),
                ),
                method(
                    "Identity",
                    TypeRef::WellKnown(WellKnown::Value),
                    TypeRef::WellKnown(WellKnown::Empty),
                ),
                method(
                    "Ticks",
                    TypeRef::WellKnown(WellKnown::Int64Value),
                    TypeRef::WellKnown(WellKnown::Any),
                ),
            ],
            doc: crate::ir::Doc::default(),
            codec: Codec::Json,
        };
        let options = Options {
            int64: crate::options::Targeted::new(Int64::Int),
            ..Options::default()
        };
        let module = emit_service(
            &package(Vec::new()),
            &service,
            &options,
            &[],
            &Queries::new(),
        )
        .expect("emits");
        let imports: Vec<&str> = module.imports.iter().map(|i| i.module.as_str()).collect();
        assert_eq!(
            imports,
            [
                "Proto.Any",
                "Proto.Json.Decode",
                "Proto.Json.Encode",
                "Proto.Method",
                "Proto.Value",
                "Proto.Version",
                "Rpc",
                "T.V1"
            ]
        );
        let sections: Vec<&str> = module
            .decls
            .iter()
            .filter_map(|decl| match decl {
                Decl::Comment(section) => Some(section.as_str()),
                _ => None,
            })
            .collect();
        // No method has a rule, so the module has no route functions.
        assert_eq!(sections, ["CALLS", "DESCRIPTORS"]);
        let printed = crate::elm::print::print_module(&module);
        for expected in [
            "(Proto.Method.initJson \"t.v1.S\"\n            \"Get\"\n            \
             T.V1.encodeA\n            \
             (\\_ -> T.V1.decodeA)\n        )\n",
            "\n            Proto.Json.Encode.value\n            (\\_ -> Proto.Json.Decode.empty)\n",
            "\n            \"Ticks\"\n            \
             (Proto.Json.Encode.succeed << Proto.Json.Encode.int64AsInt)\n            Proto.Json.Decode.any\n",
            "descriptorGet : Proto.Method.Descriptor\ndescriptorGet =\n    \
             Proto.Method.descriptor \"t.v1.S\"\n        \"Get\"\n        \
             Proto.Method.IdempotencyUnknown\n        \"t.v1.A\"\n        \"t.v1.A\"\n        []\n",
        ] {
            assert!(printed.contains(expected), "{expected}\n{printed}");
        }
    }

    #[test]
    fn a_typed_value_is_built_by_what_the_message_reaches() {
        let printed = |ty: TypeRef| {
            let one = package(vec![message(
                "A",
                vec![field("x", Cardinality::Singular, ty)],
            )]);
            crate::elm::print::print_module(&emit(&one, &Options::default()).expect("emits"))
        };
        let builder = |printed: &str| {
            printed
                .lines()
                .skip_while(|line| *line != "messageA =")
                .nth(1)
                .map(str::trim)
                .map(str::to_owned)
        };

        // A message that does not nest: its plain decoder.
        let plain = printed(TypeRef::Scalar(ScalarKind::Int32));
        assert_eq!(
            builder(&plain).as_deref(),
            Some("Proto.Message.init \"t.v1.A\" encodeA decodeA encodeABinary decodeABinary"),
            "{plain}"
        );

        // One that nests and reaches no `Any`: its decoder taking the depth.
        let nests = printed(TypeRef::WellKnown(WellKnown::Struct));
        assert_eq!(
            builder(&nests).as_deref(),
            Some(
                "Proto.Message.initNested \"t.v1.A\" encodeA decodeNestedA encodeABinary \
                 decodeABinary"
            ),
            "{nests}"
        );

        // One that reaches an `Any`: its decoder taking the registry.
        let holds_any = printed(TypeRef::WellKnown(WellKnown::Any));
        assert_eq!(
            builder(&holds_any).as_deref(),
            Some(
                "Proto.Message.initWith \"t.v1.A\" encodeA decodeAWith encodeABinary \
                 decodeABinary"
            ),
            "{holds_any}"
        );
    }

    #[test]
    fn a_binding_the_emitter_cannot_type_is_reported() {
        // A path variable on a well-known request, which the route resolver
        // refuses, stands for any binding resolver and emitter disagree on.
        let variable = crate::route::PathSegment::Variable {
            field: crate::route::FieldPath {
                proto: vec!["x".into()],
                json: vec!["x".into()],
            },
            template: Vec::new(),
            fields: Vec::new(),
        };
        let route = |segments| crate::route::Route {
            verb: crate::ir::HttpVerb::Get,
            segments,
            custom_verb: None,
            body: crate::route::Body::None,
            response_body: None,
            query: Vec::new(),
        };
        let rule = |template: &str, additional_bindings| crate::ir::HttpRule {
            verb: crate::ir::HttpVerb::Get,
            template: template.into(),
            body: String::new(),
            response_body: String::new(),
            additional_bindings,
        };
        let method = crate::ir::Method {
            proto_name: "Get".into(),
            elm_name: "get".into(),
            input: TypeRef::WellKnown(WellKnown::Empty),
            output: TypeRef::WellKnown(WellKnown::Empty),
            idempotency: crate::ir::Idempotency::Unknown,
            http: Some(rule("/v1/all", vec![rule("/v1/{x}", Vec::new())])),
            unbound_methods: Default::default(),
            routes: vec![
                route(vec![
                    crate::route::PathSegment::Literal("v1".into()),
                    crate::route::PathSegment::Literal("all".into()),
                ]),
                route(vec![
                    crate::route::PathSegment::Literal("v1".into()),
                    variable,
                ]),
            ],
            doc: crate::ir::Doc::default(),
        };
        let service = Service {
            proto_full_name: "t.v1.S".into(),
            module: IrModule::new(vec!["T".into(), "V1".into(), "S".into()]).expect("valid"),
            methods: vec![method],
            doc: crate::ir::Doc::default(),
            codec: Codec::Both,
        };
        let untyped = emit_service(
            &package(Vec::new()),
            &service,
            &Options::default(),
            &[],
            &Queries::new(),
        )
        .expect_err("binding 1 cannot be typed");
        assert_eq!(
            untyped,
            [UntypedRoute {
                method: "t.v1.S.Get".into(),
                binding: 1,
                verb: "GET".into(),
                template: "/v1/{x}".into(),
            }]
        );
        let problem = untyped[0].problem();
        assert_eq!(problem.code(), Code::UntypedRoute);
        assert!(!problem.is_warning());
        assert!(
            problem
                .message()
                .contains("binding 1 of `t.v1.S.Get` (`GET /v1/{x}`)"),
            "{}",
            problem.message()
        );
    }
}
