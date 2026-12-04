# Generating the modules of a GraphQL API

A typed query of `graphql-select` is built from one OCaml module per
GraphQL type, with one value per field. `graphql-gen` writes these
modules from the API's schema. This page shows how to run it, what it
writes, and what is left to do.

## Running it

The generator reads the schema as an introspection query returns it: a
JSON file with a `__schema` object, alone or as the `data` of a
response. GitHub publishes one, and
[octokit/graphql-schema](https://github.com/octokit/graphql-schema)
keeps a copy as `schema.json`. For other APIs, send the standard
introspection query.

<!-- $MDX skip -->
```sh
graphql-gen --profile github schema.json github/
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

## Profiles

APIs differ in their custom scalars. A **profile** says which OCaml type
each one maps to, and which integer arguments are small enough for an
`int`. There are three:

- `default`: the custom scalars all become types of their own;
- `github`: `DateTime`, `PreciseDateTime` and `GitTimestamp` are
  `Ptime.t`, `Date` is `Ptime.date`, `BigInt` is an `int64` sent as a
  string, and `CustomPropertyValue` is JSON;
- `cloudflare`: the Analytics API's scalars, named after Go's types:
  `uint64` and the other 32- and 64-bit integers are `int64`, the smaller
  ones `int`, `float64` a `float`, `Date` and `Time` Ptime values, and
  `string` and `bool` OCaml's.

## What it writes

Take GitHub's `Repository` type. Its module has one value per field:

```ocaml
# Github_graphql.Repository.name ;;
- : (string, Github_graphql.Types.repository) Graphql_select.Selection.t =
<abstr>
# Github_graphql.Repository.issue ;;
- : number:int64 ->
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
- **Integers.** `Int` is an `int64`, since an `int` has only 31 bits
  under wasm\_of\_ocaml. Arguments that are small by nature, `first` and
  `last`, are `int`s; the profile names them.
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
- **Other custom scalars** are types of their own over a string, such as
  `type uri = Uri of string`, with `of_string` and `to_string`.
- **Interfaces and unions** have an `on_<type>` function for each type
  that implements them, and unions a `cases` function.
- **Connections**, the types with Relay's `nodes` and `pageInfo`, are
  `Graphql_select.connection` types, so `Connection.nodes` and
  `Connection.page_info` apply to them.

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

## Names

`camelCase` becomes `snake_case`, as in openapi-gen. A name that is an
OCaml keyword gets a final underscore: GitHub's `type` argument is
`~type_`. A module whose name would hide one of the standard library's,
or one that the generated code uses, gets a number: a type `List` is
`List_2`. So does a field of `Query` named `request`, which is a function
of `Graphql_select.Query`.

## Sizes

The modules of a whole schema are many, and compiling them takes a
while. These are the numbers for GitHub's schema and Cloudflare's
Analytics schema, natively, on an 8-core machine:

| | GitHub | Cloudflare |
|---|---|---|
| Types in the schema | 1,882 | 2,274 |
| Modules written | 1,866 | 2,262 |
| Lines of OCaml | 78,600 | 354,000 |
| Generation | 0.5 s | 1.9 s |
| Build, bytecode and native | 2 min 52 s (9 min 25 s of CPU) | 5 min 21 s (22 min 31 s of CPU) |
| Installed size | 56 MiB | 282 MiB |
| A program's growth, natively | +0.6 MB | +6.9 MB |
| With js\_of\_ocaml | +34 KB | +955 KB |
| With wasm\_of\_ocaml | +48 KB | +1.3 MB |

The last three rows compare a small program that builds a query and
decodes a response with one that uses graphql-select alone: a GitHub
query on a repository's issues and labels, and Cloudflare's query of a
zone's daily traffic and of an account's Workers. Each program links
the modules of the types it uses, and of the enums that their fields'
arguments take. Cloudflare's `Account` and `Zone` types each have
hundreds of fields, one per dataset, each with an `orderBy` enum of its
own, so its program links far more.

## Not done yet

- **`@oneOf` input objects** are built with `make`, whose optional
  arguments do not say that exactly one must be given. The design asks
  for a variant.
- **Deprecated enum values and arguments** carry no alert: OCaml has no
  place for one on a variant's case or a function's argument.
- **Fragments on interfaces**: `on_<type>` exists only for object types,
  not for an interface that another one implements.
- **A subset of the schema**: the generator writes every type. A mode
  that writes only the types that some fields reach would cut the build
  time for programs that need a few of them.
