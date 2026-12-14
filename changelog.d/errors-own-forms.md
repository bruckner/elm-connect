- Changed: each protocol reads only its own forms of a failed answer's
  status. Connect reads a Connect error body; transcoding a
  `google.rpc.Status` body or `grpc-status` headers; gRPC-Web its
  trailers and `grpc-status` headers. A status in another form (a
  `google.rpc.Status` body or `grpc-status` headers on a Connect answer,
  a Connect body over transcoding or gRPC-Web) is no longer read: the
  code comes from the HTTP status, as the Connect protocol says, and a
  retry policy judges that code. If something in front of your server
  answers in another protocol's form, give the protocol
  `Rpc.Protocol.withForeignErrors`, which reads every form as before. A
  Connect client that does not is 0.4 to 0.7 KB smaller gzipped.
- A failed gRPC-Web answer that states its status in `grpc-status`
  headers, as Envoy's gRPC-Web filter does for its own errors, now has
  its `grpc-status-details-bin` read too, as a trailers-only answer's
  is.
