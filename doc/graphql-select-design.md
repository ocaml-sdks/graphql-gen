# The design of graphql-select

This note is for those who work on graphql-gen's libraries, or build on
them. It explains how they work and why, and what was considered and
left aside. To write queries, read the
[README](../README.md) and [The modules of an API's types](type-modules.md)
instead.

It started as the design of an SDK for GitHub's GraphQL API, which is
still its main example.

## Summary

This note describes an OCaml SDK for GitHub's GraphQL API, and the
libraries it rests on. Queries are built with **combinators**, functions
that a generator is to write from GitHub's schema, and the first version
has no PPX. A query is an ordinary OCaml value: a syntax tree and a decoder.
So the SDK can merge independent queries into one request, as
[Haxl](https://github.com/facebook/Haxl), Facebook's Haskell library,
batches data fetches.

The design has four layers:

1. **Selections**: an applicative over the fields of one GraphQL type,
   generated from the schema, with no side effects.
2. **Queries**: complete operations, also applicative, so that queries
   combined with `and+` at the root are sure to be a single request.
3. **Executor**: runs queries in rounds, and batches independent fetches,
   lookups by ID and the requests for further pages. A Haxl-style `Fetch`
   monad lets users compose dependent and parallel fetches over any of
   the runners: Lwt, Eio, Async or fetch.
4. **Optional front-end**: literal `.graphql` files compiled to layer 1
   by a dune rule. Deferred until there is demand.

Layers 1 and 2 exist, in the
[graphql-gen](https://github.com/ocaml-sdks/graphql-gen) repository.
They are the `graphql-select` package, module `Graphql_select`, which
depends only on jsont and ptime, so they use neither effects nor an I/O
library, and the SDK stays usable from Eio, Lwt and js\_of\_ocaml.
Requests go through the `graphql-select-openapi` package, module
`Graphql_select_openapi`, which sends them with the runners of
[openapi-gen](https://github.com/ocaml-sdks/openapi-gen), as the REST
bindings do. So authentication, retries, rate limits, pacing, logging
and the runners are shared, not rewritten.

The generator exists too, as a first version: the `graphql-gen`
package writes the modules of a schema's types from its introspection.
The tests' GitHub types, in `test/graphql-selection/github`, are
generated from a part of GitHub's schema. The executor exists, with
cost-based splitting before requests are sent; the front-end is planned.
Each section below says what exists.

## Goals and non-goals

Goals:

- **Type safety by construction.** A query that type-checks is a valid
  GraphQL document for the schema it was generated from.
- **Composability.** Reusable pieces of selection are ordinary OCaml
  values, with no separate fragment mechanism.
- **One request when one is possible.** Independent queries merge
  automatically. Dependent ones cost one request per round, never N+1.
- **Good tooling.** Merlin completion, type errors and deprecation
  warnings apply to query code.
- **I/O independence.** The core does not depend on a concurrency
  library.

Non-goals:

- **Static query text.** Persisted queries and allowlisting are not
  supported, and GitHub does not need them.
- **Subscriptions, `@defer` and `@stream`.** GitHub does not offer them.
  Adding them would not change the selection types.
- **A normalised client cache**, such as Apollo's, which stores each
  object once by its ID. The executor only removes duplicate IDs among
  the lookups of a round.
- **The REST API.** The bindings that openapi-gen generates cover it, and
  the GraphQL SDK shares only openapi-gen's runtime with them.

## Architecture

The core, `graphql-select`, has no side effects and no I/O dependency.
Each layer depends only on the ones beneath it. Beneath them all is the
transport, which exists: `Graphql_select_openapi.Document.op` turns a document,
its variables and a decoder for `data` into an ordinary
`Openapi_runtime` operation, which any runner sends. The transport
decodes `data` together with `errors`, with their paths and locations.
`Graphql_select_openapi.classify` recognises the rate limits that GitHub
reports in a 200 response: an error of type `RATE_LIMITED`, or errors
with the header `x-ratelimit-remaining: 0`. It also knows Linear's and
Shopify's codes. `Graphql_select_openapi.Make` follows a connection's
pages by cursor: with `Document.fold_connection` for documents written by hand,
with `fold_pages` for typed queries, and with `drain` for the pages that
the `_paged` variants give.

```
 Executor (Fetch.t)          API modules (generated         .graphql front-end
   Make.fetch / drain_all      by graphql-gen)                (optional, planned)
            │                             │                            │
            ▼                             ▼                            │
   Queries (Query.t, Mutation.t) ──▶ Selections (Selection.t) ◀────────┘
            │                       graphql-select: printer, decoder, scalars
            ▼
   Transport: graphql-select-openapi ──▶ openapi-runtime runners (Lwt, Eio, Async, fetch)
```

Arrows run from a layer to the one it depends on. The optional
`.graphql` front-end would sit beside the generated combinators and
target the same `Selection.t`.

## Selections

This layer exists: `Graphql_select.Selection`. A **selection** describes
which fields to fetch from one GraphQL type and how to decode them. It is
an applicative, indexed by a **phantom type**, a type without values that
names the GraphQL type it applies to.

```ocaml
type ('a, 'k) Selection.t
(* fetches and decodes an ['a] from an object of GraphQL type ['k] *)

val pure : 'a -> ('a, 'k) t
val map  : ('a -> 'b) -> ('a, 'k) t -> ('b, 'k) t
val both : ('a, 'k) t -> ('b, 'k) t -> ('a * 'b, 'k) t
val ( let+ ) : ('a, 'k) t -> ('a -> 'b) -> ('b, 'k) t
val ( and+ ) : ('a, 'k) t -> ('b, 'k) t -> ('a * 'b, 'k) t
```

### One module per GraphQL type

The generator emits one module per GraphQL type and one value per
field. Scalar fields are selections. Object fields take a child
selection. Required arguments are labelled and optional ones are
optional. The generated modules have this form:

```ocaml
module Repository : sig
  val name : (string, repository) Selection.t
  val stargazer_count : (int, repository) Selection.t
  val issues :
    ?first:int -> ?after:string -> ?states:issue_state list ->
    ('a, issue_connection) Selection.t -> ('a, repository) Selection.t
end
```

### A nested query is one request

Nesting is composition of selections, not bind. The child selection is
the same for every element and is known before any data arrives, so a
nested query is one request:

```ocaml
type issue_info = { number : int; title : string; labels : string list option }

let issue_info =
  let+ number = Issue.number
  and+ title  = Issue.title
  and+ labels = Issue.labels ~first:10 (Connection.nodes Label.name) in
  { number; title; labels }

let q : issue_info list option Query.t =
  Query.repository ~owner:"ocaml" ~name:"dune"
    (Repository.issues ~first:50 ~states:[`OPEN] (Connection.nodes issue_info))
```

Selections are OCaml values, so a selection that recurses to a depth
computed at run time, such as a Git tree three levels deep, is an
ordinary recursive function.

### Interfaces and unions

- **Interface fields** are repeated in the module of each type that
  implements the interface, so `Issue.id` and `Repository.id` both
  exist.
- **Type conditions** are `on_<type>` combinators that return an option:
  `Node.on_issue : ('a, issue) t -> ('a option, node) t`. They exist for
  the object types of an interface or union, and for the other
  interfaces that some of these implement: `Node.on_closable` selects
  the fields of `Closable` on the issues, pull requests and others that
  have them. Such a condition gives `Some` for the object types that the
  two share, which are listed in the generated code.
- **Matching on a union** uses a `cases` combinator, with one optional
  argument per member and a mandatory `~other` function for the rest,
  since the server can add members.
- **`__typename`** is selected implicitly wherever a type condition is
  used.

### Nullable fields are options

Nullable fields decode to `option`, and most GitHub fields are nullable.
`Selection.required : ('a option, 'k) t -> ('a, 'k) t` turns a null into
a decoding error that carries the field's path.

### Arguments and inputs

- **Enums** are polymorphic variants with an `` `Unknown of string ``
  case, in both directions. When decoding, it holds the values that the
  server added since. When encoding, it lets callers pass a value that
  GitHub added before the SDK was regenerated.
- **Integers.** GraphQL's `Int` has 32 bits, more than an `int` holds
  under wasm\_of\_ocaml, which has 31. GitHub's identifiers outgrew it:
  `databaseId` has a successor, `fullDatabaseId`, of type `BigInt`. `Int`
  and `BigInt` decode to `int64`, and `BigInt` comes as a string.
  Integers that are small by nature, such as `first`, `last` and an
  issue's number, are `int`s.
- **Dates.** `DateTime` is `Ptime.t` and `Date` is `Ptime.date`, as in
  the REST bindings. `Graphql_select.Scalar` has the codecs.
- **Other custom scalars**, such as `URI`, `GitObjectID` and `HTML`, are
  types of their own with string conversions: `URI` is
  `Uri of string`.
- **`@oneOf` input objects**, standard GraphQL that Shopify uses, take
  exactly one of their fields. They have a function for each field,
  which builds the object with that field alone, rather than a `make`
  with optional fields, where passing two or none fails at run time:
  `Product_identifier_input.handle "red-shirt"`. A variant,
  `` [ `Id of ... | `Handle of ... ] ``, would say the same, but it
  would be a type of `Types`, where an ID has to be of one type, while
  a function takes any `_ Id.t`, as other arguments do. The object's
  type stays an `Input.t`, so it goes wherever another input object
  does, and `Input.make` still builds any object by hand.
- **Input objects** are built by `make` functions with plain optional
  arguments, `?field:'a`, where omitting an argument leaves the field
  out.
- **Explicit null.** Each nullable field of an input object also gets a
  function `clear_<field> : t -> t` that sets it to null, for mutations
  that use null to erase a value:
  `Update_issue_input.(make ~id ~title () |> clear_milestone_id)`.
  Per-field functions complete well under Merlin, and each can carry its
  own `[@@ocaml.deprecated]`. The generator needs no heuristic about
  which inputs are updates.
- **Null on field arguments is not supported.** GraphQL lets a nullable
  argument with a non-null default tell omission, which means the
  default, from an explicit null. GitHub's schema rarely if ever relies
  on this, so explicit null is limited to input objects.
- **Directives of the operation**, such as Shopify's
  `@inContext(country: FR)`, wrap a query: `Query.in_context ~country q`.
  They belong to the operation rather than to a field, so a query
  carries them up to the document, which prints each once; two queries
  that disagree on one fail when the request is built. They pass to the
  queries of the next pages, which a `Page.t` builds while decoding: the
  plan hands them to the decoder. A batch shares one operation, so
  `drain_all` puts the next pages of each set of directives in requests
  of their own: a page of French prices never gets its next page in the
  request of a page without a country.
- **IDs** carry a phantom type in responses: `issue Id.t`. Arguments
  accept any `_ Id.t`, since GitHub's schema gives them all the type
  `ID`. Schemas with typed ID scalars, such as GitLab's `IssueID` and
  `ProjectID`, need no special case: custom scalars are types of their
  own, which makes arguments safer still.

## Printing and decoding

This layer exists, in `Graphql_select`, and nothing in it is specific to
GitHub. A selection is a pair of a syntax tree of fields and a decoder.
`graphql-select` prints the tree as a GraphQL document, and passes each
part of the response to its decoder.

```ocaml
module Query : sig
  type 'a t = ('a, query) Selection.t
  val request : ?compact:bool -> ?operation_name:string -> 'a t -> Request.t
  val decode : 'a t -> Response.t -> ('a, Error.t) result
end
```

`Query.request` gives the document and its variables, and
`Mutation` has the same functions. Both roots are plain selections, so
one `let+` and `and+` syntax serves nested selections and the root. The
phantom type keeps a mutation from being sent as a query:
`Graphql_select_openapi.Query.op` takes only queries. Combining two
queries with `and+` gives one query, and so one request.

### Printing a document

- **Ordered fields.** A selection set is an ordered list of fields. The
  printer merges fields; the data structure does not.
- **Field merging.** Inside a query, two occurrences of the same field
  with equal arguments are merged, and their child selections are merged
  in turn. Merging is disabled at the mutation root.
- **Same response shape.** GraphQL requires the fields that share a
  **response key**, the name under which a field's value appears in the
  response, to have the same type, even in fragments on different types.
  These are the specification's rules *FieldsInSetCanMerge* and
  *SameResponseShape*. So `... on Issue { state }` next to
  `... on PullRequest { state }` is invalid, since `IssueState` and
  `PullRequestState` differ, and so is `String` next to `String!`. Fields
  whose types differ get distinct aliases, whatever their arguments. An
  object field under different type conditions also gets one alias per
  condition, even with the same type, because under a shared key each
  fragment would fetch the others' sub-selections. Identical scalar
  fields may still share a key.
- **Aliases.** Occurrences that cannot merge, because of other arguments
  or another type, get numbered aliases, `issues_1` and `issues_2`,
  scoped to their selection set and assigned in order of appearance.
  Aliases do not depend on the values of arguments, except through
  merging: two occurrences merge when their arguments are equal, so the
  document depends on which arguments are equal, not on the values
  themselves.
- **Variables.** Every argument value becomes a variable, typed from the
  schema. Users never write variables, nothing needs escaping, and the
  text of the document depends only on the shape of the query.
- **Empty selections.** `pure x` on an object would print `{ }`, which is
  invalid, so the printer inserts `__typename`.
- **No named fragments** in the first version. Repeated sub-selections
  are printed inline.
- **Compact printing.** An option prints the document without
  indentation or line breaks. GitLab caps the text of a query at 10,000
  characters, so heavy batching there needs it. Moving repeated
  selections into named fragments may follow.

### Errors go to the field they concern

- **Partial failure.** A GraphQL response can carry both `data` and
  `errors`, and each error has a path.
- **Nulls caused by errors.** When a non-null field fails, GraphQL nulls
  the nearest nullable ancestor but reports the error at the failing
  field. So a decoder that reads null at a path looks for any error whose
  path extends that path, and reports that error rather than `None`.
- **Errors by path.** Each error goes to the sub-selection that its full
  path names, not only to the root response key. Paths name response
  keys, aliases included, so each decoder knows the response key that
  the printer gave its field, not only the field's name. An error that no
  null explains fails the query.
- **Errors of the whole request.** Some errors fail the whole document
  rather than a path: a parse or validation error,
  `MAX_NODE_LIMIT_EXCEEDED`, or a timeout, which GitHub reports with a
  502 or 504 after 10 seconds. A response with errors and no data is
  `` `Rejected ``, and a server error, such as that timeout, is a failed
  request even when its body has errors. The batching rules below say how the executor
  keeps such errors from failing unrelated fetches.
- **Coupling inside a query.** A single `Query.t` has one result, so an
  error under a merged field fails that query as a whole, unless
  `Selection.catch` turns the failure into a value. The executor
  isolates independent fetches: see the batching rules.
- **Error codes.** Servers put machine-readable codes in different
  places. GitHub uses a top-level `type`, outside the specification, such
  as `NOT_FOUND` or `RATE_LIMITED`. Linear, Shopify and most servers
  that follow Apollo's conventions use `extensions.code`, as the GraphQL
  specification suggests. The core keeps errors generic: message, path,
  locations and the raw `extensions`, with a function `code` that reads
  `extensions.code`, then `type`. Turning codes into a variant, such as
  `` `Not_found `` and `` `Rate_limited `` with `` `Unknown `` for the
  rest, is the generated SDK's job, not the core's. `Error.t` is a
  polymorphic variant, `` `Rejected ``, `` `Field ``, `` `Null `` or
  `` `Decode ``, that transports extend: `Graphql_select_openapi.Failure.t`
  adds `` `Failed `` and `` `Page_limit ``.

## The executor: one request per round

`Graphql_select_openapi.Make.fetch` sends queries in **rounds**, as
Haxl does: everything that is independent goes out together, and a fetch
that depends on earlier results waits for the next round.
`Make.drain_all` and `Make.lookup` follow the same rules for the next
pages of many connections and for objects by their IDs.

### A monad rather than effects

The fetches are values of type `'a Fetch.t`: done, failed, or blocked on
the requests of a round with what follows once their results are in.
The design first asked for OCaml 5's effects, with `fetch : 'a Query.t
-> 'a` in direct style inside a handler. A monad does as well, and works
where effects do not: graphql-gen supports OCaml 4.14, and Cloudflare's
Workers built with js_of_ocaml or wasm_of_ocaml with Lwt turn effects
off.

Neither can tell which fetches are independent by itself, so the code
says so either way:

- **Inside a query**, selections stay an applicative, which combines
  fields with `let+` and `and+` into one document.
- **Sequential fetches do not batch.** `let* a = fetch q1 in let* b =
  fetch q2 in ...` is two rounds, as two effects performed one after the
  other would be.
- **`and*`, `all` and `map_p` batch**: the requests of all that they
  combine go in one round, as those of sibling fibres would.

### Its interface

```ocaml
module Fetch : sig
  type 'a t
  val fetch      : 'a Query.t -> 'a t
  val fetch_node : ('k Id.t list -> ('a option, Error.t) result list Query.t) -> 'k Id.t -> 'a option t
  val both       : 'a t -> 'b t -> ('a * 'b) t
  val map_p      : ('a -> 'b t) -> 'a list -> 'b list t
  val catch      : 'a t -> ('a, failure) result t
  ...
end

val Make.fetch : client -> 'a Fetch.t -> ('a, failure) result io
```

`fetch_node` takes the `lookup` of a type module, such as `Issue.lookup
sel`. `Make.fetch` is a loop over a runner, so it returns the runner's
`'a Io.t`: with Eio that is `'a` itself, with Lwt `'a Lwt.t`. There is no
yield or debounce heuristic, so batching is deterministic in tests and a
single query sees no added latency: it is sent as `Make.query` would.

```ocaml
Run.fetch client
  Fetch.(
    let* issues = fetch q in                                     (* round 1 *)
    map_p (fun i -> fetch_node comments i.id) (List.filter is_bug issues))
                                                (* round 2: one request *)
```

A failed fetch fails the computation, as an exception would in direct
style, unless `catch` makes it a value.

### Batching rules

- **Fault isolation.** Queries of the same round share one document but
  are never merged: each one's root fields get their own aliases.
  Otherwise a failing non-null field in one query could null a shared
  ancestor and spoil another's valid result. The cost is a slightly
  larger document.
- **Lookups by ID.** `fetch_node` calls are grouped by the document of
  their lookup, IDs aside, with its variables. Each group asks for its
  distinct IDs in one `nodes(ids:)` field, up to 100 to a field. The
  lookups of a group are given the same IDs, so that the printer merges
  their `nodes` fields into one, as it merges any two fields with the
  same arguments, and each lookup decodes the field with its own
  selection: their decoders are never compared, and a lookup made once
  or made for each ID groups alike. A node that is `null` or fails to
  decode fails its own ID's lookup only.
- **Deduplication within a group only.** Duplicate IDs are removed
  inside a group. The same ID looked up with two different selections
  appears once in each group, which keeps the two callers isolated.
- **No merging across selections.** Groups are not folded into a single
  `nodes` field with type-conditioned fragments. Nodes of the same type
  would then receive every group's fields, which fetches too much and
  couples their failures again.
- **Directives of the operation** belong to a whole request, so queries
  with other directives, such as Shopify's `@inContext(country:)`, go in
  requests of their own.
- **Failures of a whole request.** When a batched request fails as a
  whole, after a validation error, errors that no query owns, or a
  gateway's timeout, it is split in two and the halves are sent again,
  down to single queries, and a lookup's down to single IDs, before an
  error is reported to any of them.
  One query's oversized or invalid document must not fail the others. An
  error of the whole request on a single query is that query's error.
  The requests are sent one after another, since GitHub's secondary
  rate limits discourage concurrency.
- **Splitting before sending.** A cost rule, `Graphql_select.Cost.t`,
  estimates what a query costs from the printed document: each field's
  cost is a function of its name, type, arguments and the cost of its
  sub-selection, and type conditions add up or count the dearest. With a
  rule, a request holds no more queries than its limit allows, by their
  estimates, and a lookup's chunk of IDs is halved until it fits. There
  are rules for GitHub's node limit, Shopify's 1,000 points and Linear's
  complexity, each checked against the examples of the API's
  documentation, or for Shopify, against its proxy's answers. An
  estimate can be wrong either way, so a request that the server still
  rejects is split as above; a query whose own estimate is over the
  limit is sent alone rather than failed. A lower limit for GitHub
  would keep large queries from timing out with a 502 before they reach
  the node limit; `rateLimit(dryRun: true)` returns a query's cost
  without running it, against which to check that.
- **Rate limits.** An extra root selection added to every request, such
  as GitHub's `rateLimit`, would let a client track its remaining
  budget. That is not done either: the runners' retry rules read the
  limits from the responses.

### Pagination

`Graphql_select_openapi.Make` has `Document.fold_connection`, which follows one
connection of a document written by hand, and `fold_pages`, which
follows one connection of a typed query: the user writes a function from
a cursor to the query of a page. Both send the whole query again with
each new cursor, so that the other fields it selects are fetched again
with each page. Their `_until` variants, such as `fold_pages_until`, stop
when the folded function returns `` `Stop ``, and ask for no more
pages.

A connection selected through a `_paged` variant decodes to a page that
carries the query of the next one instead:

```ocaml
type 'a Page.t = { items : 'a list; next : 'a Page.t Query.t option }

val Make.drain : client -> 'a Page.t -> ('a list, failure) result io
```

For a connection under `Query`, `next` repeats the field with a new
cursor. For a connection under an object, the next query is a
`node(id: parent)` query that selects only that connection. `next` is
`None` when `hasNextPage` is false, when there is no cursor, or when
the cursor is the one that the page was asked with, which would give the
same page forever. This has three consequences:

- **Paging lives on the parent field.** A connection's own selection
  cannot see its parent's ID. So the generator emits a paged variant of
  each connection field, such as `Repository.issues_paged`, which
  selects the parent's `id` too. It is the same field as
  `Repository.id`, so that the two merge when both are selected.
- **Only under a parent that `node` finds.** The variant is generated
  under an object only when the schema has the root field
  `node(id: ID!)`, the object implements the interface that it returns,
  and the object has `id: ID!`. Other parents keep the plain connection
  field with manual cursors. Linear and GitLab, below, have connections
  but no `node`.
- **Vanishing parents.** If the parent no longer exists when a next
  query runs, `node` returns null. The query then fails, with the error
  that explains the null if there is one, and so does a `node` of
  another type: the list is never silently truncated.
  `Make.fold_next` gives the failure after folding over the pages before
  it.

`drain` runs the next queries one after the other, so that draining the
labels of 50 issues costs a request for each issue whose labels do not
fit in one page. `Make.drain_all` takes the pages of many parents and
gets their next pages in rounds: each round sends the next query of
every connection that has one, a batch of them to a request, so that
the 50 issues cost a request per page depth and per batch, not one per
parent. It follows the batching rules above. The queries of a request
are kept apart (`Graphql_select.Query.prepare_batch`), each one's
failure is its own, and a request that the server rejects as a whole is
split in two halves, down to a single query. `Fetch.drain` does the same
inside a computation: `map_p Fetch.drain pages` gets the next pages of
all of them in rounds, beside the other fetches of each round.

### Mutations run in order, alone

GraphQL runs the root fields of a mutation one after the other, in the
order of the document. This part exists: `Mutation.t` keeps that order,
because root fields are kept as an ordered list, and the printer never
merges fields at the mutation root. The same mutation called twice with
identical arguments prints as two aliased fields. `Fetch` has no
mutations: a mutation goes on its own, with `Make.mutation`, never
combined with other fetches, deduplicated or retried.

### Retries and pacing are the runtime's

Retries exist, and belong to openapi-gen's runtime, not to the
executor. GitHub's retry rules are `Openapi_runner.Retry.github_rules`,
with `Graphql_select_openapi.classify` for the rate limits reported in a
200 response. Queries are marked idempotent, so they are retried with
capped exponential backoff and jitter on network errors and timeouts, on
a 408 or a 5xx status, and on rate limits. After a rate limit, the wait
honours `Retry-After`, `x-ratelimit-reset` or GitHub's one-minute
minimum for secondary limits. Mutations are not idempotent: they are
retried only when the server says it did not run them, after a rate
limit, never after a timeout or a lost connection.

Pacing is the runtime's too. The `Api` modules of openapi-gen's `github`
profile allow four requests at once, and mutations one at a time and a
second apart. By default, the runtime counts any request other than
`GET`, `HEAD` and `OPTIONS` as a mutation, but an operation can say
otherwise, with its `mutation` field. GraphQL requests are all `POST`
requests, so `graphql-select-openapi` says which they are: `Query.op`
makes reads, `Mutation.op` mutations, and `op` looks at the document,
unless told with `~mutation`. With GitHub's pacing, queries go up to
four at once, and mutations one at a time, a second apart.

That is what GitHub asks. Its guidance is to avoid concurrent requests
and to pause at least one second between mutative requests. A query is
not mutative: it costs 1 point of the secondary limit, and a request
with a mutation costs 5. GitHub's own throttling plugin for JavaScript,
[octokit/plugin-throttling.js](https://github.com/octokit/plugin-throttling.js/),
is stricter: it sends every GraphQL request through its write gate, a
second apart.

### GitHub's limits

GitHub's page
[Rate limits and query limits for the GraphQL API](https://docs.github.com/en/graphql/overview/rate-limits-and-query-limits-for-the-graphql-api)
sets the limits that queries must respect. They are subject to change.

**The primary limit** is in points per hour: 5,000 for a user, 10,000
for an app of a GitHub Enterprise Cloud organisation, and 1,000 per
repository for the `GITHUB_TOKEN` of GitHub Actions. A query's cost
assumes that each connection returns as many nodes as its `first` or
`last` asks for: the number of requests needed to fetch them all,
divided by 100, at least 1. The `rateLimit` field of a query gives its
cost and what remains, and every response has the `x-ratelimit-*`
headers. A query over the limit gets a 200 with errors and
`x-ratelimit-remaining: 0`; `Graphql_select_openapi.classify`
recognises it, and the runner waits until `x-ratelimit-reset`.

**Secondary limits** cap the rate rather than the total: at most 100
concurrent requests, shared with the REST API, 2,000 points a minute for
GraphQL, 60 seconds of CPU time a minute, and about 80 requests that
create content a minute, 500 an hour. A secondary limit comes as a 200
or a 403 whose message says so. GitHub asks clients to wait as long as
`Retry-After` says, or else until `x-ratelimit-reset` when no points
remain, or else at least a minute, then longer and longer. The runtime
recognises both forms, the 200 by the message of one of its errors, and
waits in that order.

**Query limits** apply before a query runs. Every connection needs a
`first` or `last` argument between 1 and 100, and one call cannot ask for
more than 500,000 nodes in all. A query that uses too many resources
while it runs is stopped, and its response has partial data with an
error, which the decoding reports at the paths concerned. A query that
takes more than 10 seconds gets a 502 or 504, and GitHub deducts extra
points from the next hour's limit. Queries are idempotent, so the runner
sends a timed-out query again, and each try may time out and cost
points again. For a heavy query, smaller pages or a split query are
better than retries, which a client made with `~retry:no_retry`, such as
`Github.Client.make ~retry:Github.no_retry auth` with the README's
`Github`, does not make.

### Single queries without `Fetch`

`Graphql_select_openapi.Make (Runner).query client q` sends a single
query directly without `Fetch`, returning `('a, failure) result io`
(where `failure` extends `Error.t` with the request's own failures). It
still merges queries combined with `and+` at the root.

The executor, `Make.fetch`, runs a `Fetch.t` with any runner, Lwt's
included, on OCaml 4.14 and under js\_of\_ocaml and wasm\_of\_ocaml
with effects turned off.

## Code generation

The generator, `graphql-gen`, reads a schema as an introspection query
returns it, such as the one GitHub publishes, and emits plain OCaml
modules. Nothing in it is specific to GitHub: a **profile** maps an
API's custom scalars to OCaml types, and names the integer arguments
small enough for an `int`. There are profiles for GitHub, for
Cloudflare's Analytics API and for Shopify's Admin API. [Generating the
modules](generator.md) shows how to run it, and [The modules of an API's
types](type-modules.md) what it writes.

### Module layout

The generator writes this layout, plus `Selection`, `Id` and
`Connection`, which include graphql-select's, so that opening the
library is enough.

- **`Types`**: type definitions only. It holds the phantom types of every
  object, interface and union, the enum variant types, the scalar types
  and the abstract input-object types, with no values. Field combinators
  mention other types only as phantom parameters, so this one module
  removes the need for recursive modules, and adds nothing to link.
- **One module per type**: `Repository`, `Issue`, `Pull_request` and so
  on, each a separate compilation unit. Input objects and enums get
  their own units too, which hold the `make` functions and conversions,
  so unused builders are not linked.
- **`Query` and `Mutation`**: the root types.

### Size

GitHub's schema is large, and the generated library is too. With one
compilation unit per type, a program links only the modules it
references, so the cost falls on installation, not on each user build.
Stripe's REST bindings showed that the cost of a large generated library
is mostly compile time, and so it is here:

| | GitHub | Cloudflare |
|---|---|---|
| Modules written | 1,867 | 2,384 |
| Build, bytecode and native, 8 cores | 1 min 47 s | 3 min 25 s |
| Installed size | 91 MiB | 138 MiB |
| A program's growth: native, js, wasm | +610 KB, +0.5 KB, +1.1 KB | +818 KB, +0.1 KB, +0.3 KB |

A native program links whole the modules it uses, and a type with many
fields brings in the types of all their arguments: Cloudflare's
`Account` has hundreds of datasets, each with its own filter and
`orderBy` enum. js\_of\_ocaml and wasm\_of\_ocaml leave out the values
that a program does not use, provided that building them has no
effect. Two things in the generated code made them keep almost all of
them, and Cloudflare's programs grew by 762 KB in JavaScript and 1 MB in
WebAssembly: each enum's codec, a call to `Jsont.map`, and each field,
whose construction computed its arguments and its type's name. An
enum's codec is now `Jsont.rec' (lazy ...)`, built on first use, and a
field keeps its arguments and its type as given, for `resolve` to
render. The first change took Cloudflare's program from +762 KB to
+32 KB of JavaScript, and the second GitHub's from +14 KB to +4 KB.
Natively, Cloudflare's whole schema added 5.8 MB to a program. Part of
that was the `orderBy` enums of all the datasets of a type, which their
fields linked through their codecs, and part the filter it used, with
an argument for each comparison of each column. With filters and orders
as columns ([The modules of an API's types](type-modules.md)), it adds 0.8 MB.

The generator's `--keep` mode writes only the types that a list of
types and fields reaches. With the account's Workers and a zone's
daily traffic, that is a few dozen modules for Cloudflare, which build
in about a second, install in 2 MiB, and make the native program grow
by less than 100 KB.

### Where it lives

The core is the `graphql-select` package, in the graphql-gen
repository, and its transport is the `graphql-select-openapi` package.
Both were part of openapi-gen until its 0.1.0. The generator is the
`graphql-gen` package, in the same repository. It uses openapi-gen's
conversion of descriptions to odoc, `Openapi_gen.Markdown_odoc`, and its
naming rules, so it depends on the `openapi-gen` package; the generated
code does not. The generated GitHub bindings will live in their own repository,
as the Cloudflare bindings do.

### Conventions

- **Names**: `camelCase` becomes `snake_case`, and an OCaml keyword gets
  a trailing underscore.
- **Documentation**: schema descriptions become odoc comments.
- **Deprecations**: deprecated fields carry `[@@ocaml.deprecated]` with
  the schema's reason. OCaml takes that attribute only in a signature,
  so a deprecated field's value is wrapped in one:
  `include (struct let f = ... end : sig val f : ... [@@ocaml.deprecated "..."] end)`.
  Deprecated enum values and arguments carry nothing, since OCaml has no
  place for an alert there.
- **Connections**: the generator recognises Relay's connection pattern,
  a `nodes` list and a `pageInfo`, and makes the type a
  `Graphql_select.connection`, so that `Connection.nodes` and
  `Connection.page_info` apply. Its `_paged` variants give pages that
  carry the query of the next one.

### Schema evolution

- **Additions**, such as enum values, union members and interface
  implementations, must not break compiled programs. The
  `` `Unknown `` cases and `~other` functions are there for them.
- **Removals** surface as compile errors when the SDK is upgraded, which
  is the desired behaviour.
- **Versioning**: each SDK release records the date of the schema it was
  generated from.

## Other GraphQL APIs

Layers 1 and 2, with the selections, the printer and the decoder, carry
over to other GraphQL APIs, and the generator is to as well. What is
GitHub's sits in the executor and in two rules of the generator. Some APIs
compare as follows:

| API | Relay connections | `node`/`nodes(ids:)` | Rate-limit signal | Per-request ceiling |
| --- | --- | --- | --- | --- |
| GitHub | yes | yes | a `rateLimit` field in the query; `type: RATE_LIMITED` | 500,000 estimated nodes |
| Shopify | yes | yes (`gid://`) | `extensions.cost.throttleStatus` in every response | 1,000 cost points; token bucket |
| Linear | yes (default page 50) | no: `issue(id:)`, `user(id:)` | HTTP headers (`X-RateLimit-*`, `X-Complexity`); `extensions.code: RATELIMITED` | 10,000 complexity points |
| GitLab | yes (default page 100) | no: `fullPath`, `iid`, typed `gid://` | optional `queryComplexity` field, HTTP limits | complexity 250 (200 unauthenticated), 10,000 characters of query text |
| Cloudflare Analytics | no (filters and limits) | no | HTTP limits | 10 zones or 1 account per query; per-dataset caps |
| Hasura, Contentful, PostGraphile | PostGraphile only | Relay-mode schemas only | per deployment | per deployment |

What this asks of the design:

- **`Node` is a capability of the schema.** The generator is to emit
  `fetch_node` and lookup batching only when the schema has the `Node`
  interface and the root fields `node` and `nodes`, as GitHub's and
  Shopify's do. It emits the paged variants of nested connections only
  when the schema has `node`. Top-level pagination and root merging work
  everywhere.
- **The executor is to take a provider policy**, a record of three hooks,
  instead of GitHub's rules:
  - *query decoration*, optional: GitHub adds `rateLimit`, and others add
    nothing;
  - *cost estimation and splitting*: GitHub's node count, Shopify's 1,000
    points and Linear's complexity, with its implicit page of 50 when
    `first` is omitted, are done as `Graphql_select.Cost` rules; GitLab's
    complexity and query length, and Cloudflare's scope limits, are
    not;
  - *budget reading*: from decoded data for GitHub, from `extensions` for
    Shopify's `throttleStatus`, or from HTTP headers for Linear and
    Cloudflare, feeding pacing and backoff.
- **Error codes are read the same way for every API**, from
  `extensions.code`, then `type`, and each SDK classifies them: see
  "Errors go to the field they concern". This exists, and so does the
  recognition of rate limits reported in a 200 response by their code,
  `RATE_LIMITED`, `RATELIMITED` or `THROTTLED`. The policy's budget
  reader is to add the other signals. The `userErrors` of Shopify's and
  GitLab's mutations are ordinary typed fields.
- **Out of scope**, as in the non-goals, are schemas that only accept
  persisted queries, known by their hashes, and subscriptions.

## Alternatives considered

| Approach | What it offers | Why not the core |
| --- | --- | --- |
| PPX with embedded GraphQL | Queries pasted from the GitHub Explorer; types inferred per query; code only for what is used | Emits static text and per-query types, so queries cannot be merged at run time. The schema becomes a build-time input. No Merlin support inside the string. Adds a PPX dependency for every user. |
| Dune rule over `.graphql` files | Same literal syntax, no PPX; output is ordinary modules | Sound, and compatible with this design if it targets `Selection.t`. Deferred, not rejected: it is layer 4. |
| OCaml 5 effects for the executor | Direct style: a fetch looks like a function call | Needs OCaml 5, and effects turned on under js_of_ocaml and wasm_of_ocaml. The Haxl-style `Fetch` monad works everywhere, at the price of `let*`, which ends a round. |
| Free-form query strings with hand-written decoders | No generated code | No type safety and no composition. |

### What selections give up

- **Copy and paste from the Explorer.** The `.graphql` front-end would
  restore it.
- **Inferred result records.** Users write their own record or tuple in
  the `let+` body. In exchange, two queries that fetch the same thing
  share one domain type.

## Open questions

- **Splitter defaults.** GitHub documents no limit on the number of IDs
  in `nodes(ids:)`. Chunks of 50 to 100 are client folklore for avoiding
  502 timeouts. The default chunk size and the default complexity
  ceiling are to be measured against the live API in milestone 4.
- **Package names.** The opam name `github` is taken. The core, its
  transport and the generator are graphql-gen's packages, and the
  generated bindings need a name.

## Milestones

1. **Core.** Done: `Selection`, the printer with its merging, aliases and
   variables, decoding and the attribution of errors, with hand-written
   modules for a few types, sent through `Graphql_select_openapi`. The
   tests decode canned responses. `checks/graphql` also runs
   `Graphql_select_openapi` with every runner against a fake server,
   with documents written by hand.
2. **Generator.** Done: `graphql-gen` writes the modules of GitHub's,
   Cloudflare's and Shopify's schemas, supports `--keep` subsets, and
   generates the tests' GitHub types. Measurements are under "Size".
   Left to do: the generated GitHub bindings' own repository.
3. **Clients.** Done: `Graphql_select_openapi.Make` runs queries,
   mutations, pagination and lookups over every runner with the REST
   bindings' authentication, retries and pacing.
4. **Executor.** Mostly there: `Make.fetch` runs a `Fetch.t` in rounds
   over any runner, with batched lookups by ID, and `drain_all` and
   `Fetch.drain` get the next pages of many parents in one request. Left
   to do: tracking rate limits, and adding a selection such as GitHub's
   `rateLimit` to every request.
5. **`.graphql` front-end.** Only if users ask for it.
