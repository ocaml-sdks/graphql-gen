# Generating the modules of a GraphQL API

A typed query of `graphql-select` is built from one OCaml module per
GraphQL type, with one value per field. `graphql-gen` writes these
modules from the API's schema. This page shows how to run it, what it
writes, and what is left to do.

## Running the generator

The generator reads the schema in the form that an **introspection
query**, the GraphQL query that asks a server for its schema, returns.
This is a JSON file with a `__schema` object, either alone or as the
`data` of a response. GitHub publishes one, and
[octokit/graphql-schema](https://github.com/octokit/graphql-schema)
keeps a copy as `schema.json`. For other APIs, send the standard
introspection query yourself. If the server has `@oneOf` input objects,
as Shopify does, add `isOneOf` to the fields that the query asks for
each type. Without it, these input objects look like any other.

<!-- $MDX skip -->
```sh
graphql-gen --library github_graphql --profile github schema.json github/
```

This writes one `.ml` file per type into `github/`. A dune file then
makes them a library:

<!-- $MDX skip -->
```dune
(library
 (name github_graphql)
 (libraries graphql-select jsont ptime))
```

The repository's tests do this with a small part of GitHub's schema, in
`test/graphql-selection/github`. Its dune file runs the generator and
promotes its output, so the generated files are committed and a release
build does not need the generator.

## Generating only the types a program uses

A program rarely needs all of a schema's types. Cloudflare's has over
two thousand, and a program that reads a Worker's invocations and a
zone's traffic uses about thirty of them. With a **keep list**, passed
with `--keep`, the generator writes only those:

<!-- $MDX skip -->
```sh
graphql-gen --library cloudflare_graphql --profile cloudflare --keep cloudflare.keep schema.json cloudflare/
```

Each line names a type, followed by the fields to keep. A `#` starts a
comment:

<!-- $MDX skip -->
```
# An account's Workers and a zone's daily traffic.
Query viewer cost
viewer accounts zones budget
account accountTag workersInvocationsAdaptive
zone zoneTag httpRequests1dGroups
```

A type on the list keeps the fields that its line names, or all its
fields if the line names none. Starting from the root of queries and
from each type on the list, the generator then follows the kept fields,
their arguments and the fields of input objects. It writes every type
that it reaches, with all its fields. Here, `workersInvocationsAdaptive`
brings in its filter, its `orderBy` enum and the types of its `sum` and
`dimensions`. The root of mutations is written only if the list names
it, or if the generator reaches it from another type.

The generator does not follow a union or an interface to its other
types. The union then has an `on_<type>` function only for the types
and interfaces that are written. A type or a field that the schema does
not have is an error, which keeps the list in step with the schema.

## Profiles map an API's scalars to OCaml types

APIs differ in their **custom scalars**, the scalar types that a schema
defines beyond GraphQL's `Int`, `Float`, `String`, `Boolean` and `ID`.
A **profile** says which OCaml type each one maps to. It also names the
integers that are small enough for an `int`. The profiles are:

- `default`: every custom scalar becomes a type of its own. The
  arguments `first` and `last` are `int`s.
- `github`: `DateTime`, `PreciseDateTime` and `GitTimestamp` are
  `Ptime.t`, `Date` is `Ptime.date`, `BigInt` is an `int64` sent as a
  string, and `CustomPropertyValue` is JSON. Integers, such as an
  issue's `number` or a connection's `totalCount`, are `int`s. The
  exceptions are ids (`databaseId`, `repositoryId`...), sizes in bytes
  (`size`, `diskUsage`...) and amounts in cents, which stay `int64`s.
- `cloudflare`: the Analytics API's scalars are named after Go's types.
  `uint64` and the other 32- and 64-bit integers are `int64`s, and the
  smaller ones are `int`s. `float64` is a `float`, `Date` and `Time` are
  Ptime values, and `string` and `bool` are OCaml's. The arguments
  `first`, `last` and `limit` are `int`s. The filters and orders of the
  datasets become columns, as described below.
- `shopify`: the Admin API's `DateTime` is a `Ptime.t`, `Date` a
  `Ptime.date`, `BigInt` an `int64` sent as a string, and `JSON` is JSON.
  Its integers are all `int`s: quantities, counts, positions and sizes in
  pixels. `Money`, `Decimal` and `UnsignedInt64` stay strings, wrapped in
  types of their own, since a float would lose their precision or range.

## One module per type, one value per field

Take GitHub's `Repository` type. Its module has one value per field:

```ocaml
# Github_graphql.Repository.name ;;
- : (string, Github_graphql.Types.repository) Graphql_select.Selection.t =
<abstr>
# Github_graphql.Repository.issue ;;
- : number:int ->
    ('a, Github_graphql.Types.issue) Graphql_select.Selection.t ->
    ('a option, Github_graphql.Types.repository) Graphql_select.Selection.t
= <fun>
```

A scalar field, such as `name`, is a selection. A field whose type is an
object takes a selection on that object. Arguments are labelled, and
optional unless the schema requires them. The values follow the schema:

- **Nullable fields are options.** `issue` may be `null`, so it gives an
  `'a option`. A list may be `null`, and so may its elements, each giving
  an option of its own.
- **Integers.** `Int` is an `int64`, since GraphQL's `Int` has 32 bits
  and an `int` only 31 under wasm\_of\_ocaml. Integers that are small
  by nature, such as `first`, `last` and an issue's `number`, are `int`s,
  and the profile names them. They decode with `Scalar.small_int`, which
  fails on a value beyond `max_int` rather than return a wrong one.
- **Identifiers.** A type's `id` field gives an identifier tied to the
  type, a `Repository.t Id.t`. Arguments take any identifier.
- **Enums** are polymorphic variants, with an `` `Unknown `` case for the
  values added to the schema since the code was generated:
  `` [ `OPEN | `CLOSED | `Unknown of string ] ``. A value that starts
  with a lower-case letter is capitalised: Cloudflare's `date_ASC` is
  `` `Date_ASC ``.
- **Input objects** have a `make` function, with one argument per field,
  and a `clear_<field>` function for each field that may be `null`, to
  send `null` rather than leave the field out.
- **`@oneOf` input objects** take exactly one of their fields. Instead
  of `make`, they have a function for each field, which builds the
  object with that field alone. Shopify's `productUpdate` names its
  product with `Product_update_identifiers.handle "red-shirt"`, `.id` or
  `.custom_id`, and the types ensure that there is one.
- **Other custom scalars** are types of their own over a string, such as
  `type uri = Uri of string`, with `of_string` and `to_string`.
- **Interfaces and unions** have an `on_<type>` function for each type
  that implements them, and unions also have a `cases` function. They
  have one more `on_` function for each interface that some of their
  types implement, other than the interfaces that the interface itself
  implements. For example,
  `Node.on_uniform_resource_locatable Uniform_resource_locatable.url`
  gives the URL of a node that has one, such as an issue or a
  repository, and `None` for a label. In Shopify's Storefront API,
  `Node.on_has_metafields` reads the metafields of whatever object an ID
  names.
- **Connections**, the types with Relay's `nodes` and `pageInfo`, are
  `Graphql_select.connection` types, so `Connection.nodes` and
  `Connection.page_info` apply to them.
- **Paged connections.** A connection field that takes `first` and
  `after` has a second version, with `_paged` added to its name. This
  version drops the arguments `before` and `last`, which page backwards.
  It gives a `Graphql_select.Page.t`, which holds the page's nodes and
  the query for the next page. Under `Query`, that query is the same
  field with the next cursor. Under an object, it asks for the field
  alone, on the object that the root field `node(id: ID!)` finds by its
  `id`. So `_paged` versions exist only under `Query` and under the
  objects that have an `id` of type `ID!` and implement the interface
  that `node` returns, `Node` in GitHub's schema. A schema with connections but without
  `node`, such as Linear's or GitLab's, has them under `Query` only, and
  so does a keep list that leaves out the field `node` of `Query`.
  Deprecated connection fields have none.
- **Lookups by ID.** The same objects have a function `lookup`, when
  the root has `nodes(ids: [ID!]!)`, as GitHub's and Shopify's do:
  `Issue.lookup sel ids` selects `sel` on the issues whose IDs are
  `ids`, with a result for each ID. `Graphql_select_openapi.Make.lookup`
  sends it with the IDs in chunks.
- **Filters**, with the `cloudflare` profile. In the schema, a dataset's
  filter has a field for each column, such as `date`, and one for each
  comparison on that column, such as `date_geq` and `date_in`. With
  `AND` and `OR`, that makes a hundred fields or more. The generated
  module has instead a value for each column, whose type says which
  comparisons the schema allows on it. Its `make` function takes a list
  of conditions, built with `Filter`. The tests' schema has such a
  filter:

```ocaml
# let module F = Constructs.Event_filter in
  F.make Graphql_select.Filter.[ geq F.date (2026, 12, 1); like F.name "api-%" ] ;;
- : Constructs.Types.event_filter = <abstr>
# let module F = Constructs.Event_filter in
  F.make Graphql_select.Filter.[ like F.date "api-%" ] ;;
Line 2, characters 39-45:
Error: The value F.date has type
         (Ptime.date, [ `Eq | `Geq | `In | `Lt ], [ `EventFilter ]) column
       but an expression was expected of type (string, [> `Like ], 'a) column
       Type Ptime.date = int * int * int is not compatible with type string
```

A dataset's order is an enum whose values are the columns followed by
`_ASC` or `_DESC`, such as `date_ASC`. Its module also has a value for
each column, which you pass to `Order.asc` or `Order.desc`, as in
`Order.desc O.sum_requests`. An enum becomes an order only if no field
returns it, since an order cannot be decoded.

An array column, with comparisons such as `tags_has` and `tags_hasany`,
takes `Filter.has` and the similar functions of `Filter`. Cloudflare's
`isPreview_in`, like the `_in` of its other `uint8` columns, takes a
`bytes`, which holds the list's bytes in base64. `Filter.in_` encodes
its list of `int`s this way. Any other comparison whose type differs
from its column's is left out, and the column's documentation says so.

These pieces combine as in the README:

```ocaml
open Github_graphql
open Selection

let open_issues =
  Query.repository ~owner:"ocaml" ~name:"dune"
    (Repository.issues ~first:20 ~states:[ `OPEN ]
       (Connection.nodes
          (let+ number = Issue.number
           and+ title = Issue.title
           and+ author = Issue.author Actor.login in
           (number, title, author))))
```

The schema's descriptions become the documentation of the values, with
their Markdown turned into odoc's markup. A deprecated field carries
OCaml's `deprecated` alert, with the schema's reason, so a program that
uses it gets a warning.

`Types` holds the types only: the phantom types of objects, interfaces
and unions, and the types of enums, scalars and input objects. The other
modules refer to each other through it, so no module is recursive, and a
program links only the modules that it uses. `Query` and `Mutation` are
the roots, whatever the schema calls them, and include
`Graphql_select.Query` and `Graphql_select.Mutation`.

A directive that the schema allows on a whole operation becomes a
function of the root, which takes the directive's arguments and a query.
Shopify's Storefront API has `@inContext`, which asks for the prices of
a country or the text of a language:
``Query.in_context ~country:`FR (Query.products_paged ~first:10 Product.title)``.
The test schema's `@inContext` has a required argument and an optional
one:

```ocaml
# Constructs.Query.in_context ;;
- : ?country:Constructs.Types.locale ->
    label:string -> 'a Constructs.Query.t -> 'a Constructs.Query.t
= <fun>
```

Its arguments are sent as variables, like a field's. The directive is
printed once after the variables, even when several queries combined
with `and+` carry it. The queries for the next pages keep it. A
directive with the same name as a field of the root gets a number, as
other name clashes do: `thing_2`. With `--keep`, the types of its
arguments are kept too.

## How names are translated

`camelCase` becomes `snake_case`, as in openapi-gen. A name that is an
OCaml keyword gets a final underscore: GitHub's `type` argument is
`~type_`. A module whose name would hide one of the standard library's,
or one that the generated code uses, gets a number: a type `List` is
`List_2`. So does a field of `Query` named `request`, which is a function
of `Graphql_select.Query`.

## A whole schema is big, a kept part is small

A whole schema gives many modules, and compiling them takes a while.
The table below gives the numbers for GitHub's schema, Cloudflare's
Analytics schema, and the part of Cloudflare's that the keep list above
names, natively, on an 8-core machine. They were measured before type
conditions on interfaces were added. These add about a twentieth to
GitHub's lines, and nothing to Cloudflare's, which has no interfaces.

| | GitHub | Cloudflare | Cloudflare, kept part |
|---|---|---|---|
| Modules written | 1,867 | 2,384 | 40 |
| Lines of OCaml | 81,200 | 109,200 | 1,400 |
| Generation | 0.5 s | 1.5 s | 0.6 s |
| Build, bytecode and native | 1 min 47 s (7 min of CPU) | 3 min 25 s (14 min 26 s of CPU) | 1.1 s |
| Installed size | 91 MiB | 138 MiB | 2 MiB |
| A program's growth, natively | +610 KB | +818 KB | +83 KB |
| With js\_of\_ocaml | +0.5 KB | +0.1 KB | +0.1 KB |
| With wasm\_of\_ocaml | +1.1 KB | +0.3 KB | +0.3 KB |

The installed size is what `dune install` writes, sources included. The
last three rows compare a small program that builds a query and decodes
a response with one that builds the same query with graphql-select
alone. Both are built in the release profile. The GitHub query asks for
the titles of a repository's issues, and the Cloudflare query for the
requests that an account's Workers served each day.

A native program links each module that it uses in full, with all its
fields. Cloudflare's `Account` type has hundreds of fields, one per
dataset, each with filter and `orderBy` types of its own. With the
`cloudflare` profile, a dataset's field refers to these only through
graphql-select's `Filter` and `Order`. A program then links only the
filters and orders of the datasets that it queries, not those of every
dataset of `Account`. Two zone datasets that are kept but not queried
add 3 KB to a native program, rather than 140 KB.

js\_of\_ocaml and wasm\_of\_ocaml go further: they leave out the values
that the program does not use. The generated code makes this possible.
A field without arguments is a value whose construction only allocates,
and an enum's codec is built the first time it is used.

## What is not done yet

- **Deprecated enum values and arguments** carry no alert: OCaml has no
  place for one on a variant's case or a function's argument.
