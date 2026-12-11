## 0.1.0

First release. These packages were part of
[openapi-gen](https://github.com/ocaml-sdks/openapi-gen) until its 0.1.0.

- `graphql-select`: typed GraphQL queries. Selections are combined with
  `let+` and `and+`, and printed as one document with typed variables,
  fields of equal arguments merged and the others aliased. Type
  conditions, connections and their pages (`Connection.page`), pages
  that carry the query of the next one (`Page`), and errors routed to
  the field they concern.
  Codecs of GraphQL's scalars: `Int` and `BigInt` as `int64`, `Int`
  also as an `int` that fails beyond `max_int`, `DateTime` and `Date` as
  Ptime values. A field renders its arguments when the
  query is built, so that js_of_ocaml and wasm_of_ocaml leave out the
  fields a program does not use. It depends only on jsont and ptime. Its
  error messages are plain text, without the ANSI escapes that jsont adds
  in a terminal.
- `graphql-select`'s `Filter` and `Order`, and with graphql-gen's
  `cloudflare` profile, filters and orders as columns: a dataset's
  filter has a value for each column, typed with its comparisons, rather
  than a `make` with an argument for each comparison of each column, and
  its order a value for each column, rather than an enum with two cases
  for each. A filter compiles to about a twentieth of its former size,
  and a program links only the filters and orders of the datasets it
  queries.
- `graphql-gen`: the generator. It reads a schema's introspection and
  writes one module per type for `graphql-select`: phantom types, one
  value per field with its arguments, options where the schema allows
  `null`, enums as polymorphic variants with `` `Unknown ``, input
  objects' `make` and `clear_<field>`, and for `@oneOf` input objects,
  which take exactly one field, a function for each field, interfaces' and unions' type
  conditions, on their object types and on the other interfaces that
  these implement, Relay connections, descriptions as documentation and
  deprecations as alerts. A connection field has a variant that gives a
  `Page.t`, `<field>_paged`, under `Query` and under the objects that
  the root field `node` finds by their `id`, and these objects have a
  `lookup` of many by their IDs, through the root field `nodes`. A
  directive that the schema allows on an operation, such as Shopify's
  `@inContext`, is a function of `Query` or `Mutation` that wraps a
  query (`Graphql_select.Field.directive`), printed once in the
  document and kept by the queries of the next pages. `drain_all` sends
  the next pages of queries with other directives in requests of their
  own, and `Query.prepare_batch` refuses to mix them. Profiles map the custom scalars of GitHub,
  of Cloudflare's Analytics API and of Shopify's Admin API, and say which integers are small enough
  for an `int`, by name: page sizes, and with GitHub's, every integer but
  ids, sizes in bytes and amounts in cents. `--keep` writes only the types that a
  list of types and fields reaches. Enum codecs are built on first use,
  so that js_of_ocaml and wasm_of_ocaml leave out those a program does
  not use. The GitHub types of the tests are now generated from a part
  of GitHub's schema.
- `graphql-select-openapi`: GraphQL requests as operations of
  `openapi-runtime`, for every runner of openapi-gen. `classify` lets an
  API's retry rules recognise rate limits reported in a 200 response, as
  GitHub, Linear and Shopify do. Connections are followed page by page,
  in documents written by hand (`fold_connection`) and in typed queries
  (`fold_pages`, and `fold_next` and `drain` for a `Page.t`).
  `drain_all` drains many pages at once, with the next pages of a round
  in one request (`Graphql_select.Query.prepare_batch`), each query's
  failure its own, and a request that the server rejects split in two.
  `lookup` gets objects by their IDs, each once, in chunks of up to 100,
  with a result for each ID. `Fetch` and `Make.fetch` run queries that
  depend on each other's results in rounds, as Haxl does: `let*` waits
  for a round, `and*` and `map_p` put fetches in the same one, and each
  round's queries and lookups by ID (`fetch_node`) go out together, the
  lookups of a selection in one `nodes` field, by the same rules as
  `drain_all`. `Fetch.drain` follows pages in rounds. It is a monad
  rather than OCaml 5's effects, so that it works on OCaml 4.14 and
  under js_of_ocaml and wasm_of_ocaml with effects turned off.
  `Graphql_select.Cost` estimates what a query costs by an API's rule,
  with rules for GitHub's node limit, Shopify's points and Linear's
  complexity; given one, `drain_all`, `fetch` and `lookup` keep each
  request under its limit. A runner's
  `Make` sends a typed query with `query client q`, and a mutation with
  `mutation client m`.
  Queries are paced as reads, and mutations as mutations. With the pacing
  of the GitHub SDK, queries go up to four at once, and
  mutations one at a time and a second apart.
