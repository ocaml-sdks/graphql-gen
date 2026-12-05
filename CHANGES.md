## 0.1.0

First release. These packages were part of
[openapi-gen](https://github.com/ocaml-sdks/openapi-gen) until its 0.1.0.

- `graphql-select`: typed GraphQL queries. Selections are combined with
  `let+` and `and+`, and printed as one document with typed variables,
  fields of equal arguments merged and the others aliased. Type
  conditions, connections, and errors routed to the field they concern.
  Codecs of GraphQL's scalars: `Int` and `BigInt` as `int64`, `DateTime`
  and `Date` as Ptime values. It depends only on jsont and ptime. Its
  error messages are plain text, without the ANSI escapes that jsont adds
  in a terminal.
- `graphql-select-openapi`: GraphQL requests as operations of
  `openapi-runtime`, for every runner of openapi-gen. `classify` lets an
  API's retry rules recognise rate limits reported in a 200 response, as
  GitHub, Linear and Shopify do. Connections are followed page by page.
  Queries are paced as reads, and mutations as mutations. With the pacing
  of openapi-gen's `github` profile, queries go up to four at once, and
  mutations one at a time and a second apart.
