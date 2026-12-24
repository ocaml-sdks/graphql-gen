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

Most of this page is for those who write queries and send them. [Building
on graphql-gen](#building-on-graphql-gen) is for those who make the
modules of an API's types, for an SDK or for a program of their own, or
who send queries in their own way. [Contributing](#contributing) is for
those who work on this repository.

## Installing

The packages are not released yet. Pin them from this repository, from
openapi-gen, and from navette, whose httpc sends openapi-gen's requests:

<!-- $MDX skip -->
```sh
for p in navette-kit navette-wire httpc httpd navette-lwt navette-eio navette-async; do
  opam pin add -n $p.0.1 git+https://github.com/ocaml-sdks/navette.git
done
opam pin add -n git+https://github.com/ocaml-sdks/openapi-gen.git
opam pin add -n git+https://github.com/ocaml-sdks/graphql-gen.git
opam install graphql-select-openapi openapi-lwt
```

## Sending a GraphQL request

OpenAPI does not describe GraphQL APIs, such as GitHub's API v4.
`Graphql_select_openapi.Document.op` turns a GraphQL request into an operation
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
  Lwt.map Graphql_select_openapi.Document.data
    (Github.run client (Graphql_select_openapi.Document.op ~query:"{ viewer { login } }" viewer))
```

`Github_v4` describes the API for the runner: GitHub's base URL, a token
from `GITHUB_TOKEN`, GitHub's retry rules, and a **pacing**, which limits
how many requests go out and how fast. It is the pacing of the
[GitHub SDK](https://github.com/ocaml-sdks/github), which allows at most
four requests at once, and sends mutations one at a time, a second
apart. A GraphQL query does not count as a mutation, even though it is
sent with `POST`. `Graphql_select_openapi.classify` extends GitHub's
retry rules to the rate limits that GraphQL servers report in a 200
response. `Github` is the runner, here with Lwt, which sends its
requests with httpc.

A GraphQL server answers with `data` and `errors`, and with status 200
even when there are errors. When a response has both, `op` returns both,
as a partial result. A response with errors and no data fails, and
`Graphql_select_openapi.Document.errors` gives its errors.

A **connection** is a GraphQL list that the server returns one page at a
time. `Graphql_select_openapi.Make (Runner)` follows the pages of a
connection with `Document.fold_connection`, and those of a typed query with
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

let client () = Graphql.Client.make (Github.Client.from_env ())

let fetch client = Graphql.query client two_repositories
```

`Graphql.Client.make` makes a GraphQL client from the runner's client.
It also holds the settings of the API's GraphQL endpoint, for every
call: its path, which is `/graphql` by default, and how many queries go
in a request. `fetch` sends one document, which asks for both
repositories, and decodes the response into a pair. `Github_graphql` is the library in
`test/graphql-selection/github`, which graphql-gen generated from part
of GitHub's schema. [The modules of an API's types](doc/type-modules.md)
shows what such modules contain.

### Mutations

A mutation is a selection on the root type `Mutation`, whose module has
a function for each of the schema's mutations. Their arguments are
often input objects, whose modules have a `make` function. This
function stars a repository, and gives its number of stars afterwards:

```ocaml
let star client (repository : Types.repository Id.t) =
  Graphql.mutation client
    (Mutation.add_star
       ~input:(Add_star_input.make ~starrable_id:repository ())
       (Add_star_payload.starrable Starrable.stargazer_count))
```

The result is an `int option option`, since GitHub's schema lets both
`addStar` and its `starrable` be `null`. A mutation takes IDs, which a
query gives first:

```ocaml
let star_dune client =
  let open Lwt.Syntax in
  let* r = Graphql.query client (Query.repository ~owner:"ocaml" ~name:"dune" Repository.id) in
  match r with
  | Error e -> Lwt.return (Error e)
  | Ok None -> Lwt.return (Ok None)
  | Ok (Some id) -> star client id
```

The runners do not send a mutation again after a failure that it may
have survived, such as a timeout, since it would then run twice. With
the pacing of `Github_v4`, they send mutations one at a time, a second
apart. Mutations combined with `and+` go in one document, and the server
runs them in order. Two identical ones run twice: unlike a query's,
a mutation's fields are never merged.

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

`drain` gets every page. `Graphql.fold_next_until` stops when its
function says so, for example after the first hundred titles, and
`drain ~max_pages:n` fails rather than get more than `n` pages, a guard
against a connection far longer than expected.

When a connection belongs to an object, the query for its next page
asks for that connection alone. It finds the object again by its `id`
through GitHub's root field `node`, and the `_paged` variant selects
that `id` along with the page. So with `Issue.labels_paged` inside
`Repository.issues_paged`, each issue has its own page of labels, and
the next pages of an issue's labels come without the repository's other
issues. `Graphql.drain_all` drains the labels of many issues at once.
It sends the next pages together, ten to a request.

### Queries in rounds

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

Both go out in the same request, each under its own key.

`let*` alone starts a new round. The function below fetches the open
issues of a repository, with the first page of each issue's labels, then
the other pages of the labels of every issue that has more, all of them
in the rounds that follow:

```ocaml
let issue_with_labels =
  let+ title = Issue.title and+ labels = Issue.labels_paged ~first:10 Label.name in
  (title, labels)

let open_issues_with_labels client =
  Graphql.fetch client
    Graphql_select_openapi.Fetch.(
      let* issues =
        fetch
          (Query.repository ~owner:"ocaml" ~name:"dune"
             (Repository.issues ~first:50 ~states:[ `OPEN ] (Connection.nodes issue_with_labels)))
      in
      map_p
        (fun (title, labels) -> map (fun labels -> (title, labels)) (drain labels))
        (Option.value issues ~default:[]))
```

The first round is one request. Each following round asks for the next
page of every issue that has one, ten to a request, until no issue has
more labels.

A failed fetch fails the whole computation, unless `Fetch.catch` turns
the failure into a value. Here, the number of stars of each of a list of
repositories: one that does not exist gives an error, and the others
their number:

```ocaml
let stars client repositories =
  Graphql.fetch client
    Graphql_select_openapi.Fetch.(
      map_p
        (fun (owner, name) -> catch (fetch (Query.repository ~owner ~name Repository.stargazer_count)))
        repositories)
```

All the repositories go in one request. GitHub answers one that does
not exist with `null` and a `NOT_FOUND` error, which fails its fetch
alone.

APIs limit how much a single request may ask for: GitHub to 500,000
nodes, Shopify to 1,000 points. `Graphql_select.Cost` estimates the
cost of a query by an API's rule. When a client has such a rule,
`fetch`, `drain_all` and `lookup` put no more queries in a request than
the rule's limit allows, and send fewer IDs at once to a lookup of
costly objects. The example below uses GitHub's rule with a lower limit,
since large queries can time out before they reach GitHub's own:

```ocaml
let issues_and_titles' client ids =
  let client = Graphql.Client.with_ ~cost:(Graphql_select.Cost.github ~max:50_000 ()) client in
  Graphql.fetch client Graphql_select_openapi.Fetch.(map_p (fun id -> fetch_node titles id) ids)
```

`Graphql.Client.make` takes the rule too, for every call of the client.

## Building on graphql-gen

The queries above need a module for each GraphQL type of the API.
graphql-gen writes them from the API's schema, as an introspection query
returns it:

<!-- $MDX skip -->
```sh
graphql-gen --library github_graphql --profile github schema.json github/
```

A **profile** maps the API's custom scalars to OCaml types, and a
**keep list** restricts the output to the types that a program uses: a
whole schema can give thousands of modules, which take minutes to
build. [Generating the modules of a GraphQL API](doc/generator.md)
explains both.

The generated modules define their fields with `Graphql_select.Field`,
and their `_paged` and `lookup` functions with `Graphql_select.Page` and
`Graphql_select.Lookup`. A program that sends queries in its own way,
rather than with graphql-select-openapi, uses
`Graphql_select.Query.prepare`, which gives a query's request and the
decoder of its response. The API documentation puts these parts under
headings of their own, since a program that only writes queries does
not need them.

## Documentation

For those who write queries:

- [The modules of an API's types](doc/type-modules.md): what the
  generated modules contain, and how they follow the schema.
- [The API documentation](https://ocaml-sdks.github.io/graphql-gen/).
- [Running operations](https://github.com/ocaml-sdks/openapi-gen/blob/main/doc/runners.md),
  in openapi-gen: clients, retries, pacing and logs.

For those who build on graphql-gen, or work on it:

- [Generating the modules of a GraphQL API](doc/generator.md):
  graphql-gen, its keep lists and profiles, and the size of what it
  writes.
- [The design of graphql-select](doc/graphql-select-design.md):
  selections, printing, decoding and errors, the generator, and the
  executor, with the choices made and the alternatives.

## Packages

| Package | Contents |
|---|---|
| `graphql-select` | `Graphql_select`: selections, documents, responses and errors, and codecs of GraphQL's scalars |
| `graphql-select-openapi` | `Graphql_select_openapi`: GraphQL requests as operations of `openapi-runtime`, for every runner of openapi-gen |
| `graphql-gen` | The `graphql-gen` command, and its library `Graphql_gen`: modules for `graphql-select` from a schema's introspection |

All three work with OCaml 4.14 or later. openapi-gen's Eio and Async runners
need OCaml 5.1 or later.

## Contributing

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
- `doc/`: the guides and the design note.

## Licence

ISC.
