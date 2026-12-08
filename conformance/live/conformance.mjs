#!/usr/bin/env node
// The client under test for the Connect conformance suite
// (github.com/connectrpc/conformance, `connectconformance --mode client`):
// reads ClientCompatRequest messages from stdin, makes each call with the
// runtime through the live runner (run.mjs), and writes a
// ClientCompatResponse for each to stdout. Both streams are protobuf binary,
// each message prefixed by its length as a 4-byte big-endian integer.
//
//   connectconformance --mode client --conf conformance.yaml \
//     --known-failing @known-failing.txt -- node conformance.mjs [--send MODE] [--elm PATH]
//
// A request for Connect's `proto` codec is sent with the envelope's `codec: "proto"`,
// and one over gRPC-Web with `protocol: "grpcweb"` as well; the runner's
// bindings, generated with the default `codec=both`, carry binary codecs.
// MODE is how the runner sends each call (an envelope's `send`): `halves`,
// the default, through the runtime's pure halves (Rpc.toRequest, elm/http,
// Rpc.readStringResponse), which give an application the answer's status and headers;
// `sendTraced`, which gives them in the Rpc.Trace, its headers and trailers
// already split; or `send` or `task`, which give the response or the error
// only. What is reported is what the mode gives an application: the decoded
// response or the `Rpc.Error`, and with `halves` or `sendTraced` the answer's
// status, headers and trailers. A call the suite cancels after it is sent is
// cancelled with Rpc.cancel, which `sendTraced` and `task` cannot be. The
// runner's `wire` log is never read. What the runtime cannot do is in
// known-failing.txt, and what only the halves (and `send`) can in
// known-failing-send.txt.
//
// Formats and the reasoning: conformance/README.md, "The Connect conformance
// suite"; design section 7.

import { create, fromBinary, fromJson, toBinary, toJson, createRegistry } from "@bufbuild/protobuf";
import { anyUnpack, AnySchema } from "@bufbuild/protobuf/wkt";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { createRunner } from "./run.mjs";
import {
  ClientCompatRequestSchema,
  ClientCompatResponseSchema,
  file_connectrpc_conformance_v1_client_compat,
} from "./suite/js/connectrpc/conformance/v1/client_compat_pb.js";
import { Code, Codec, Compression, HTTPVersion, Protocol } from "./suite/js/connectrpc/conformance/v1/config_pb.js";
import {
  ConformancePayloadSchema,
  IdempotentUnaryRequestSchema,
  IdempotentUnaryResponseSchema,
  UnaryRequestSchema,
  UnaryResponseSchema,
  UnimplementedRequestSchema,
  UnimplementedResponseSchema,
  file_connectrpc_conformance_v1_service,
} from "./suite/js/connectrpc/conformance/v1/service_pb.js";

const here = path.dirname(fileURLToPath(import.meta.url));

const service = "connectrpc.conformance.v1.ConformanceService";

// The unary methods, which are the ones elm-connect generates, with their
// request and response types.
const methods = {
  Unary: { request: UnaryRequestSchema, response: UnaryResponseSchema },
  IdempotentUnary: { request: IdempotentUnaryRequestSchema, response: IdempotentUnaryResponseSchema },
  Unimplemented: { request: UnimplementedRequestSchema, response: UnimplementedResponseSchema },
};

// Every message an Any in a request or an answer may hold: the suite's own,
// and the well-known types they import.
const registry = createRegistry(file_connectrpc_conformance_v1_service, file_connectrpc_conformance_v1_client_compat);

// The ClientCompatResponse for one request.
async function answer(runner, send, request) {
  const unsupported = refusal(request);
  if (unsupported) return failed(request, unsupported);
  const types = methods[request.method];

  const packed = request.requestMessages[0];
  const message = anyUnpack(packed, types.request);
  if (message === undefined) {
    return failed(request, `request message is a ${packed.typeUrl}, not a ${types.request.typeName}`);
  }

  const headers = request.requestHeaders.flatMap((h) => h.value.map((v) => [h.name, v]));
  const config = {
    baseUrl: `http://${request.host.includes(":") ? `[${request.host}]` : request.host}:${request.port}`,
    headers,
    timeout: request.timeoutMs ?? null,
    useGet: request.useGetHttpMethod,
    // 0, the default, is no limit, as in connect-go.
    readMaxBytes: request.messageReceiveLimit || null,
    codec: request.codec === Codec.PROTO ? "proto" : "json",
    // The suite's messages hold Anys of its own types, which a JSON call
    // writes and reads through the client's registry, as an application
    // configures one.
    registry: "build",
  };
  // A unary call's request is sent whole, so `afterCloseSendMs` counts from
  // the call being sent; refusal turns away the streaming-only timings.
  const timing = request.cancel?.cancelTiming;
  const cancelAfterMs = timing?.case === "afterCloseSendMs" ? timing.value : null;
  const outcome = await runner.call({
    id: request.testName,
    service,
    method: request.method,
    request: toJson(types.request, message, { registry }),
    protocol: request.protocol === Protocol.GRPC_WEB ? "grpcweb" : "connect",
    config,
    send,
    cancelAfterMs,
  });

  const result = outcome.result;
  if (result.runner !== undefined) return failed(request, `the runner refused the call: ${result.runner}`);

  const { responseHeaders, responseTrailers } = outcome.trace ? traced(outcome.trace) : metadata(outcome.response);
  const response = {
    responseHeaders,
    responseTrailers,
    payloads: [],
    httpStatusCode: outcome.trace ? (outcome.trace.httpStatus ?? undefined) : outcome.response?.status,
  };
  if (result.ok !== undefined) {
    let decoded;
    try {
      // Under Connect's `proto` codec the runtime's response is read back from the
      // binary it re-encodes, which holds an Any's packed bytes as they came.
      decoded =
        config.codec === "proto" && result.okBinary !== undefined
          ? fromBinary(types.response, Buffer.from(result.okBinary, "base64"))
          : fromJson(types.response, result.ok, { registry });
    } catch (e) {
      return failed(request, `the runtime's response does not read back as ${types.response.typeName}: ${e.message}`);
    }
    response.payloads = [decoded.payload ?? create(ConformancePayloadSchema)];
  } else if (result.badStatus !== undefined) {
    response.error = {
      code: codeOf(result.badStatus.code),
      message: result.badStatus.message,
      details:
        config.codec === "proto"
          ? (result.badStatus.detailsBinary ?? []).map((b64) => fromBinary(AnySchema, Buffer.from(b64, "base64")))
          : result.badStatus.details.map(detail),
    };
  } else if (result.canceled !== undefined) {
    response.error = { code: Code.CANCELED, message: "" };
  } else if (result.badResponse !== undefined) {
    response.error = { code: codeOf(result.badResponse.code), message: `BadResponse ${result.badResponse.message}` };
  } else {
    response.error = clientFailure(result);
  }
  return create(ClientCompatResponseSchema, {
    testName: request.testName,
    result: { case: "response", value: response },
  });
}

// Why a request asks for something the runtime does not do, or nothing.
// conformance.yaml keeps the runner from sending such requests.
function refusal(request) {
  if (request.service !== service) return `no service ${request.service}`;
  if (!Object.hasOwn(methods, request.method ?? "")) return `no unary method ${request.method}`;
  if (request.protocol !== Protocol.CONNECT && request.protocol !== Protocol.GRPC_WEB) {
    return `protocol ${Protocol[request.protocol]} is not supported`;
  }
  if (request.protocol === Protocol.GRPC_WEB && request.codec !== Codec.PROTO) return "gRPC-Web is sent as protobuf binary alone";
  if (request.codec !== Codec.JSON && request.codec !== Codec.PROTO) return `codec ${Codec[request.codec]} is not supported`;
  if (request.compression !== Compression.IDENTITY && request.compression !== Compression.UNSPECIFIED) {
    return `compression ${Compression[request.compression]} is not supported`;
  }
  if (request.httpVersion !== HTTPVersion.HTTP_VERSION_1) {
    return `HTTP version ${HTTPVersion[request.httpVersion]} is not supported`;
  }
  if (request.serverTlsCert.length > 0) return "TLS is not supported";
  if (request.rawRequest !== undefined) return "raw requests are not supported";
  if (request.requestMessages.length !== 1) return `a unary call takes one request, not ${request.requestMessages.length}`;
  const timing = request.cancel?.cancelTiming?.case;
  if (timing !== undefined && timing !== "afterCloseSendMs") return `cancelling ${timing} is for streams`;
  return null;
}

// An answer's headers, split as the Connect protocol sends a unary call's
// metadata: its trailers as headers prefixed `trailer-`, its headers as the
// rest. elm/http gives one value per name, a repeated header's values joined
// with ", ", which the suite reads as the list it was.
function metadata(answer) {
  const responseHeaders = [];
  const responseTrailers = [];
  for (const [name, value] of answer?.headers ?? []) {
    const lower = name.toLowerCase();
    if (lower.startsWith("trailer-")) responseTrailers.push({ name: lower.slice("trailer-".length), value: [value] });
    else responseHeaders.push({ name: lower, value: [value] });
  }
  return { responseHeaders, responseTrailers };
}

// A trace's headers and trailers, which Rpc.Trace has split as metadata()
// does, each value one as elm/http gives it.
function traced(trace) {
  const list = (pairs) => Object.entries(pairs).map(([name, value]) => ({ name, value: [value] }));
  return { responseHeaders: list(trace.headers), responseTrailers: list(trace.trailers) };
}

// A Connect code name (`not_found`) as the suite's Code (CODE_NOT_FOUND).
function codeOf(name) {
  const code = Code[name.toUpperCase()];
  return code === undefined ? Code.UNKNOWN : code;
}

// An error detail as the runner writes it (Live.Call.detailWith): proto3 JSON
// with "@type", or {"type", "value"} for a detail of a type the runner has no
// codecs for, whose base64 value is the Any's bytes as they came.
function detail(json) {
  if (json["@type"] === undefined && typeof json.type === "string") {
    const typeUrl = json.type.includes("/") ? json.type : `type.googleapis.com/${json.type}`;
    return create(AnySchema, { typeUrl, value: Buffer.from(json.value ?? "", "base64") });
  }
  return fromJson(AnySchema, json, { registry });
}

// The error of a call that got no answer: the client's own deadline passing
// is deadline_exceeded, a network failure unavailable, and a call that could
// not be made carries its own code, as `Rpc.Error.toString` writes it
// (`resource_exhausted: message size … writeMaxBytes …` for a request over
// the send limit); a code the suite does not name is unknown.
function clientFailure(result) {
  if (result.timeout) return { code: Code.DEADLINE_EXCEEDED, message: "Timeout" };
  if (result.networkError) return { code: Code.UNAVAILABLE, message: "NetworkError" };
  const text = result.badCall ?? "";
  if (text.startsWith("resource_exhausted:")) return { code: Code.RESOURCE_EXHAUSTED, message: text };
  return { code: Code.UNKNOWN, message: text };
}

function failed(request, message) {
  return create(ClientCompatResponseSchema, {
    testName: request.testName,
    result: { case: "error", value: { message } },
  });
}

// The length-prefixed messages of a stream, as they arrive.
async function* frames(stream) {
  let buffered = Buffer.alloc(0);
  for await (const chunk of stream) {
    buffered = Buffer.concat([buffered, chunk]);
    while (buffered.length >= 4) {
      const size = buffered.readUInt32BE(0);
      if (buffered.length < 4 + size) break;
      yield buffered.subarray(4, 4 + size);
      buffered = buffered.subarray(4 + size);
    }
  }
  if (buffered.length > 0) throw new Error(`stdin ended inside a message (${buffered.length} bytes left)`);
}

function write(message) {
  const bytes = toBinary(ClientCompatResponseSchema, message);
  const prefix = Buffer.alloc(4);
  prefix.writeUInt32BE(bytes.length);
  return new Promise((resolve, reject) =>
    process.stdout.write(Buffer.concat([prefix, bytes]), (e) => (e ? reject(e) : resolve())),
  );
}

async function main(argv) {
  let send = "halves";
  let elm = path.join(here, "build", "elm.js");
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--send") send = argv[++i];
    else if (argv[i] === "--elm") elm = path.resolve(argv[++i]);
    else {
      console.error("usage: conformance.mjs [--send halves|sendTraced|send|task] [--elm PATH]");
      process.exit(2);
    }
  }
  process.on("SIGTERM", () => process.exit(1));
  const runner = await createRunner({ elm });
  // The runner makes one call at a time, so requests are answered in order.
  for await (const bytes of frames(process.stdin)) {
    const request = fromBinary(ClientCompatRequestSchema, bytes);
    let response;
    try {
      response = await answer(runner, send, request);
    } catch (e) {
      response = failed(request, `conformance.mjs: ${e.stack ?? e}`);
    }
    await write(response);
  }
  process.exit(0);
}

await main(process.argv.slice(2));
