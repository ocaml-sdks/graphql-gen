# To do

The work planned on graphql-select, graphql-select-openapi and
graphql-gen. A finished item is deleted from this list:
[CHANGES.md](CHANGES.md) says what was done.
[The design note](doc/graphql-select-design.md) explains the executor.

## The executor

- **`map_p`**, and lookups by ID inside it (`fetch_node`, grouped by
  selection into `nodes` fields of one request, as `Make.lookup` does
  for one selection), and the splitting of a query that would cost too
  much before it is sent, with a provider policy that says how each API
  counts the cost and reports its rate limits.

## The generator

- **`@oneOf` input objects** as variants. They are built with `make`
  today, whose optional arguments do not say that exactly one must be
  given.
- **Type conditions on interfaces**: `on_<type>` exists only for object
  types, not for an interface that another one implements.
