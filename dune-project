(lang dune 3.18)
(using mdx 0.4)
(name graphql-select)
(generate_opam_files true)
(license ISC)
(authors "Jérôme Vouillon")
(maintainers "Jérôme Vouillon <jerome.vouillon@gmail.com>")
(source (github ocaml-sdks/graphql-gen))
(documentation https://ocaml-sdks.github.io/graphql-gen/)
(maintenance_intent "(latest)")

(package
 (name graphql-select)
 (synopsis "Typed GraphQL selections, printed as documents and decoded from responses")
 (description "Typed GraphQL queries: build them from typed selections of fields, print them as one GraphQL document with its variables, and decode the response into an OCaml value, with each error attached to the field it concerns. No I/O: graphql-select-openapi sends the queries. Depends only on jsont and ptime.")
 (tags (graphql json))
 (depends (ocaml (>= 4.14)) dune (jsont (>= 0.4.0)) (ptime (>= 1.2.0)) (bytesrw (and (>= 0.1.0) :with-test))))

(package
 (name graphql-select-openapi)
 (synopsis "GraphQL requests and graphql-select's queries as openapi-runtime operations")
 (description "Makes GraphQL requests, written by hand or built with graphql-select, into openapi-runtime operations, so that the runners of openapi-gen (openapi-lwt, openapi-eio, openapi-async) send them with their retries and pacing. It handles responses with errors and no data, rate limits that GitHub reports with status 200, and the pages of connections.")
 (tags (graphql openapi http github))
 (depends (ocaml (>= 4.14)) dune (graphql-select (= :version)) (openapi-runtime (>= 0.1.0)) (jsont (>= 0.4.0)) (bytesrw (and (>= 0.1.0) :with-test)) (ptime (and (>= 1.2.0) :with-test))))

(package
 (name graphql-gen)
 (synopsis "OCaml modules for graphql-select from a GraphQL schema")
 (description "Reads a GraphQL schema, as an introspection query returns it, and writes one OCaml module per type for graphql-select: phantom types, one value per field, enums as polymorphic variants, input object builders, with the schema's descriptions as documentation. Profiles map an API's custom scalars, such as GitHub's or Cloudflare's.")
 (tags (graphql codegen))
 (depends (ocaml (>= 4.14)) dune (openapi-gen (>= 0.1.0)) (yojson (>= 2.0.0)) (graphql-select (and (= :version) :with-test)) (jsont (and (>= 0.4.0) :with-test)) (bytesrw (and (>= 0.1.0) :with-test)) (ptime (and (>= 1.2.0) :with-test))))
