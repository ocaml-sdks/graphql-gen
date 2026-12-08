# To do

The work planned on graphql-select, graphql-select-openapi and
graphql-gen. A finished item is deleted from this list:
[CHANGES.md](CHANGES.md) says what was done.
[The design note](doc/graphql-select-design.md) explains the executor.

## The executor

- **Next pages of many parents in one request.** `drain` sends one
  request per parent: draining the labels of 50 issues costs a request
  for each issue whose labels do not fit in one page. The executor is to
  group the next queries of one depth into one request.
- **`map_p`**, lookups by ID (`fetch_node`, batched with `nodes`), and
  the splitting of a query that would cost too much, with a provider
  policy that says how each API counts the cost and reports its rate
  limits.

## The generator

- **`@oneOf` input objects** as variants. They are built with `make`
  today, whose optional arguments do not say that exactly one must be
  given.
- **Type conditions on interfaces**: `on_<type>` exists only for object
  types, not for an interface that another one implements.
- **Filters of Cloudflare's Analytics API.** Its filter inputs have up
  to 946 fields, about 90 dimensions with `eq`, `neq`, `gt`, `in`,
  `like` and others each, which want a small language of predicates
  rather than a `make` with 946 arguments.
