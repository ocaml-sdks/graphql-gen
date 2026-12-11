# To do

The work planned on graphql-select, graphql-select-openapi and
graphql-gen. A finished item is deleted from this list:
[CHANGES.md](CHANGES.md) says what was done.
[The design note](doc/graphql-select-design.md) explains the executor.

## The executor

- **Splitting a query that would cost too much before it is sent**,
  with a provider policy that says how each API counts the cost and
  reports its rate limits, for `Make.fetch` and `drain_all`.

