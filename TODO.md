# To do

The work planned on graphql-select, graphql-select-openapi and
graphql-gen. A finished item is deleted from this list:
[CHANGES.md](CHANGES.md) says what was done.
[The design note](doc/graphql-select-design.md) explains the executor.

## The executor

- **Pacing by the budget left**: `Budget` reads it, but nothing slows
  down before it is spent; the runners' retry rules wait once it is.
  Waiting before a request whose estimated cost is more than the budget
  left needs a clock and a sleep, which a runner does not give: the
  client would take them, or openapi-gen's `IO` would need them.
- **Cost rules for GitLab**, by complexity and query length, if an SDK
  needs them. Cloudflare limits each query by its scope instead.

