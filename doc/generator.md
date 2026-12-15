# Generating the modules of a GraphQL API

A typed query of `graphql-select` is built from one OCaml module per
GraphQL type, with one value per field. `graphql-gen` writes these
modules from the API's schema. This page is for those who make them,
for an SDK or for a program of their own: it shows how to run the
generator, how much it writes, and what is left to do. [The modules of
an API's types](type-modules.md) shows what the modules contain, for
those who write queries with them.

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
it, or if the generator reaches it from another type. The types of the
arguments of a directive on operations, such as Shopify's `@inContext`,
are kept too.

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
