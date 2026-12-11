# graphql-gen

graphql-gen gives you typed GraphQL queries in OCaml. You send them with
Lwt, Eio or Async in native programs, or with Lwt in JavaScript.

- **`graphql-select`** builds GraphQL queries from typed **selections**,
  prints them as one document, and decodes the response. It depends only
  on jsont and ptime.
- **`graphql-select-openapi`** sends GraphQL requests as operations of
  [openapi-gen](https://github.com/ocaml-sdks/openapi-gen)'s runtime, so
  that its runners, retries and pacing apply to them.
- **`graphql-gen`** generates, from an API's schema, the modules that
  typed queries use: one module per GraphQL type, with one value per
  field.

## Installing

The packages are not released yet. Pin them from this repository and
from openapi-gen:

<!-- $MDX skip -->
```sh
opam pin add -n git+https://github.com/ocaml-sdks/openapi-gen.git
opam pin add -n git+https://github.com/ocaml-sdks/graphql-gen.git
opam install graphql-select-openapi openapi-lwt-curl
```

## Sending a GraphQL request

OpenAPI does not describe GraphQL APIs, such as GitHub's API v4.
`Graphql_select_openapi.op` turns a GraphQL request into an operation
that openapi-gen's runners can send. It takes a GraphQL document and a jsont
codec for its `data`:

```ocaml
module Github_v4 = struct
  include Openapi_runner.Env_api (struct
    let name = "GITHUB"
    let base_url = Some "https://api.github.com"
    let credentials = [ ("GITHUB_TOKEN", fun t -> Openapi_runner.Token t) ]
    let headers = []
  end)

  let retry_rules =
    let rules = Openapi_runner.Retry.github_rules in
    { rules with classify = Graphql_select_openapi.classify rules.classify }

  let pacing = Openapi_runner.Pacing.make ~max_concurrent:4 ~max_concurrent_mutations:1 ~mutation_interval:1. ()
end

module Github = Openapi_lwt.Make (Github_v4)

let viewer =
  Jsont.Object.map Fun.id
  |> Jsont.Object.mem "viewer"
       (Jsont.Object.map Fun.id |> Jsont.Object.mem "login" Jsont.string ~enc:Fun.id |> Jsont.Object.finish)
       ~enc:Fun.id
  |> Jsont.Object.finish

let viewer_login client =
  Lwt.map Graphql_select_openapi.data
    (Github.run client (Graphql_select_openapi.op ~query:"{ viewer { login } }" viewer))
```

`Github_v4` describes the API for the runner: GitHub's base URL, a token
from `GITHUB_TOKEN`, GitHub's retry rules, and a **pacing**, which limits
how many requests go out and how fast. It is the pacing of the
[GitHub SDK](https://github.com/ocaml-sdks/github), which allows at most
four requests at once, and sends mutations one at a time, a second
apart. A GraphQL query does not count as a mutation, even though it is
sent with `POST`. `Graphql_select_openapi.classify` extends GitHub's
retry rules to the rate limits that GraphQL servers report in a 200
response. `Github` is the runner, here with Lwt. The package
`openapi-lwt-curl` sends its requests with libcurl.

A GraphQL server answers with `data` and `errors`, and with status 200
even when there are errors. When a response has both, `op` returns both,
as a partial result. A response with errors and no data fails, and
`Graphql_select_openapi.errors` gives its errors.

A **connection** is a GraphQL list that the server returns one page at a
time. `Graphql_select_openapi.Make (Runner)` follows the pages of a
connection with `fold_connection`, and those of a typed query with
`drain`, as the next section shows.

## Typed queries that match the schema

`Graphql_select` gives GraphQL queries OCaml types. A selection picks
fields of one GraphQL type, and `let+` and `and+` combine selections.
With a module for each GraphQL type and a value for each field, every
query that type-checks is valid against the schema:

```ocaml
open Github_graphql
open Selection

let issue =
  let+ number = Issue.number and+ title = Issue.title in
  (number, title)

let two_repositories =
  let+ dune = Query.repository ~owner:"ocaml" ~name:"dune" (Repository.issues ~first:10 (Connection.nodes issue))
  and+ opam = Query.repository ~owner:"ocaml" ~name:"opam" Repository.stargazer_count in
  (dune, opam)

module Graphql = Graphql_select_openapi.Make (Github.Runner)

let fetch client = Graphql.query client two_repositories
```

This sends one document, which asks for both repositories, and decodes
the response into a pair. `Github_graphql` is the library in
`test/graphql-selection/github`, which graphql-gen generated from part
of GitHub's schema. [Generating the modules](doc/generator.md) shows
how.

### Fetching every page of a connection

Each connection field that a query can page through has a variant whose
name ends in `_paged`, such as `Repository.issues_paged`. The variant gives the page's nodes
and the query for the next page. `drain` runs these queries until the
last page:

```ocaml
let issue_titles client =
  let open Lwt.Syntax in
  let q = Query.repository ~owner:"ocaml" ~name:"dune" (Repository.issues_paged ~first:100 Issue.title) in
  let* r = Graphql.query client q in
  match r with
  | Error e -> Lwt.return (Error e)
  | Ok None -> Lwt.return (Ok [])
  | Ok (Some page) -> Graphql.drain client page
```

When a connection belongs to an object, the query for its next page
asks for that connection alone. It finds the object again by its `id`
through GitHub's root field `node`, and the `_paged` variant selects
that `id` along with the page. So with `Issue.labels_paged` inside
`Repository.issues_paged`, each issue has its own page of labels, and
the next pages of an issue's labels come without the repository's other
issues. `Graphql.drain_all` drains the labels of many issues at once.
It sends the next pages together, ten to a request.

`Graphql.fetch` runs queries that depend on each other's results in
**rounds**, as in Haxl, a Haskell library from Facebook. The queries of a
round go out together. `let*` waits for the previous round, and `map_p`
puts fetches in the same round. The example below fetches, in one
round, the issues of a repository and the title of each issue that a
list of IDs names, in one `nodes(ids: ...)` field:

```ocaml
let titles = Issue.lookup Issue.title

let issues_and_titles client ids =
  Graphql.fetch client
    Graphql_select_openapi.Fetch.(
      let* issues =
        fetch (Query.repository ~owner:"ocaml" ~name:"dune" (Repository.issues ~first:10 (Connection.nodes Issue.number)))
      and* titles = map_p (fun id -> fetch_node titles id) ids in
      return (issues, titles))
```

Both go out in the same request, each under its own key. A failed fetch
fails the whole computation, unless `Fetch.catch` turns the failure into
a value.

APIs limit how much a single request may ask for: GitHub to 500,000
nodes, Shopify to 1,000 points. `Graphql_select.Cost` estimates the
cost of a query by an API's rule. When you give such a rule to `fetch`,
`drain_all` or `lookup`, they put no more queries in a request than the
rule's limit allows, and send fewer IDs at once to a lookup of costly
objects. The example below uses GitHub's rule with a lower limit, since
large queries can time out before they reach GitHub's own:

```ocaml
let issues_and_titles' client ids =
  Graphql.fetch client ~cost:(Graphql_select.Cost.github ~max:50_000 ())
    Graphql_select_openapi.Fetch.(map_p (fun id -> fetch_node titles id) ids)
```

## Documentation

- [Generating the modules of a GraphQL API](doc/generator.md):
  graphql-gen, its profiles, and what it writes.
- [The design of graphql-select](doc/graphql-select-design.md):
  selections, printing, decoding and errors, the generator, and the
  executor.
- [The API documentation](https://ocaml-sdks.github.io/graphql-gen/).
- [Running operations](https://github.com/ocaml-sdks/openapi-gen/blob/main/doc/runners.md),
  in openapi-gen: clients, retries, pacing and logs.

## Packages

| Package | Contents |
|---|---|
| `graphql-select` | `Graphql_select`: selections, documents, responses and errors, and codecs of GraphQL's scalars |
| `graphql-select-openapi` | `Graphql_select_openapi`: GraphQL requests as operations of `openapi-runtime`, for every runner of openapi-gen |
| `graphql-gen` | The `graphql-gen` command, and its library `Graphql_gen`: modules for `graphql-select` from a schema's introspection |

All three work with OCaml 4.14 or later. openapi-gen's Eio and Async runners
need OCaml 5.1 or later.

## Development

To work on this repository and openapi-gen together, put a checkout of
openapi-gen in this directory, for example as a symbolic link. Git
ignores it, and dune builds it with the rest:

<!-- $MDX skip -->
```sh
git clone https://github.com/ocaml-sdks/openapi-gen.git ../openapi-gen
ln -s ../openapi-gen openapi-gen
```

CI pins openapi-gen to a commit, in `.github/workflows/ci.yml`. Bump it
together with the code that needs it.

The repository's directories:

- `graphql-select/` and `graphql-select-openapi/`: the two libraries;
- `gen/`: the generator, `graphql-gen`;
- `test/`: their tests, with the GitHub types of
  `test/graphql-selection/github`, generated from `schema.json` there,
  and the constructs of `test/generator/constructs`;
- `checks/graphql/`: GraphQL requests with every runner of openapi-gen,
  against a fake server (`run.sh`), which CI runs;
- `doc/`: the generator's guide and the design note.

## Licence

ISC.
