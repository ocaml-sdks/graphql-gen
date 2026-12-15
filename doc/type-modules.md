# The modules of an API's types

This page is for those who write queries with `graphql-select`. It
shows what the modules of an API's types contain: one module per
GraphQL type, with one value per field, and how they follow the schema.
graphql-gen writes these modules from the API's schema; [Generating the
modules of a GraphQL API](generator.md) shows how, for those who make
them.

The examples use `Github_graphql`, a few of GitHub's types, and
`Constructs`, a schema made up for the tests. Both are generated in the
repository's tests.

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
- **Input objects** have a `make` function, with one argument per
  field, optional for the fields that the schema does not require. An
  argument that is not given leaves its field out of the object. Sending
  a field as `null` is not the same: a mutation that updates an object
  often keeps a value whose field is left out, and erases one whose
  field is `null`. So each field that may be `null` also has a
  `clear_<field>` function, which sets it to `null`:
  `Add_star_input.(make ~starrable_id () |> clear_client_mutation_id)`.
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
other name clashes do: `thing_2`.

## How names are translated

`camelCase` becomes `snake_case`, as in openapi-gen. A name that is an
OCaml keyword gets a final underscore: GitHub's `type` argument is
`~type_`. A module whose name would hide one of the standard library's,
or one that the generated code uses, gets a number: a type `List` is
`List_2`. So does a field of `Query` named `request`, which is a function
of `Graphql_select.Query`.
