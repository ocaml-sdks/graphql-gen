# To do

The work planned on graphql-select, graphql-select-openapi and
graphql-gen. A finished item is deleted from this list:
[CHANGES.md](CHANGES.md) says what was done.
[The design note](doc/graphql-select-design.md) explains the executor.

## The executor

- **Rate limits**: reading each API's remaining budget, from GitHub's
  `rateLimit`, Shopify's `throttleStatus` or Linear's headers, to pace
  `Make.fetch` and `drain_all`, and adding a selection such as
  `rateLimit` to every request.
- **Cost rules for GitLab**, by complexity and query length, if an SDK
  needs them. Cloudflare limits each query by its scope instead.

