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
 (description "An applicative over the fields of a GraphQL type, indexed by a phantom type, from which code generated from a schema builds queries that are valid by construction: documents printed with fields merged or aliased and every argument a variable, responses decoded by response key with errors attributed by path. No I/O; depends only on jsont and ptime (dates and times). graphql-select-openapi sends documents as openapi-runtime operations.")
 (tags (graphql json))
 (depends (ocaml (>= 4.14)) dune (jsont (>= 0.4.0)) (ptime (>= 1.2.0)) (bytesrw (and (>= 0.1.0) :with-test))))

(package
 (name graphql-select-openapi)
 (synopsis "GraphQL requests and graphql-select's queries as openapi-runtime operations")
 (description "GraphQL over HTTP (GitHub's API v4, or another) as openapi-runtime operations, so that every runner of openapi-gen (openapi-lwt, openapi-eio, openapi-async; fetch), retry rule and pacing applies: documents written by hand or graphql-select's typed queries, errors without data, GitHub's rate limits in a 200, connections followed.")
 (tags (graphql openapi http github))
 (depends (ocaml (>= 4.14)) dune (graphql-select (= :version)) (openapi-runtime (>= 0.1.0)) (jsont (>= 0.4.0)) (bytesrw (and (>= 0.1.0) :with-test)) (ptime (and (>= 1.2.0) :with-test))))

(package
 (name graphql-gen)
 (synopsis "OCaml modules for graphql-select from a GraphQL schema")
 (description "Reads a GraphQL schema, as an introspection query returns it, and writes one OCaml module per type for graphql-select: phantom types, one value per field, enums as polymorphic variants, input object builders, with the schema's descriptions as documentation. Profiles map an API's custom scalars, such as GitHub's or Cloudflare's.")
 (tags (graphql codegen))
 (depends (ocaml (>= 4.14)) dune (openapi-gen (>= 0.1.0)) (yojson (>= 2.0.0)) (graphql-select (and (= :version) :with-test))))
