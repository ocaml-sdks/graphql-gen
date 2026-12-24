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
  in a terminal. The codecs that graphql-gen generates are built when
  first used: a decode or an encode that meets one that another domain
  or thread is building runs again once that build is over.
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
  `openapi-runtime`, for every runner of openapi-gen. A runner's `Make`
  sends a typed query with `query client q`, and a mutation with
  `mutation client m`, with a GraphQL client (`Make.Client`) that holds
  the runner's client and the endpoint's settings: its path, the number
  of queries and IDs a request holds, and a cost rule. Queries are paced
  as reads, and mutations as mutations. With the pacing of the GitHub
  SDK, queries go up to four at once, and mutations one at a time and a
  second apart. `classify` lets an API's retry rules recognise rate
  limits reported in a 200 response, as GitHub, Linear and Shopify do.
  Failures are a `Failure.t`, and documents written by hand go through
  `Document`.
  - Paging: connections are followed page by page, in documents written
    by hand (`Make.Document.fold_connection`) and in typed queries
    (`fold_pages`, and `fold_next` and `drain` for a `Page.t`). Each
    fold has an `_until` variant that can stop before the last page.
    `drain`, `drain_all` and `Fetch.drain` take `~max_pages`, and fail
    with `` `Page_limit `` rather than get more pages. `drain_all`
    drains many pages at once, with the next pages of a round in one
    request (`Graphql_select.Query.prepare_batch`), each query's failure
    its own, and a request that the server rejects split in two.
  - Queries that depend on each other: `Fetch` and `Make.fetch` run them
    in rounds. `let*` waits for a round's results, `and*` and `map_p`
    put fetches in the same round, and each round's queries and lookups
    by ID (`fetch_node`) go out together, the lookups of a selection in
    one `nodes` field. `Fetch.drain` follows pages in rounds, and
    `lookup` gets objects by their IDs, each once, with a result for
    each ID. A `Fetch.t` can be run as often as wanted. `Fetch` does not
    use OCaml 5's effects, so that it works on OCaml 4.14, and under
    js_of_ocaml and wasm_of_ocaml without support for effects.
  - Costs and rate limits: `Graphql_select.Cost` estimates what a query
    costs by an API's rule, with rules for GitHub's node limit,
    Shopify's points and Linear's complexity; given one, the client
    keeps each request under its limit. `Budget` reads what is left of
    an API's rate limit from a response's headers, as GitHub and Linear
    send it, or from its body, as Shopify does. The client's
    `on_budget` gets Shopify's for each response, throttled ones
    included.
- With openapi-gen's runners, the requests go through httpc
  (ocaml-sdks/navette), their default: a native program needs no backend
  of its own. With Eio, `Openapi_eio.make` takes a switch, which holds
  the connections.
  Plain http only goes to this machine and its local link, unless the
  client is made with `~allow_http:true`, as for a mock server on
  another host.
