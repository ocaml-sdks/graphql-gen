(** Send GraphQL requests with openapi-gen's runners.

    GraphQL APIs, such as GitHub's API v4, are not described by OpenAPI.
    This module makes a GraphQL request an {b operation}, a value of type
    ['a Openapi_runtime.op] that describes a request and how to decode its
    response. Any of openapi-gen's {b runners} sends it: with Lwt, Eio or
    Async, natively, or with Lwt in JavaScript. The runner's credentials,
    retries, pacing and logs then apply to GraphQL requests as they do to
    REST ones.

    The request is a [POST] to [/graphql], whose body is the document and
    its variables. The document is written by hand, for {!Document.op}, or printed
    from a typed query of {!Graphql_select}, by {!Query.op} and
    {!Mutation.op}. With a runner [Github] for GitHub's API, this function
    gets the login of the token's owner with Lwt:
    {[
      module Graphql = Graphql_select_openapi.Make (Github.Runner)

      let login client : (string, Graphql_select_openapi.failure) result Lwt.t =
        Graphql.query client Github_graphql.(Query.viewer User.login)
    ]}
    [Github] is [Openapi_lwt.Make (Github_v4)], where [Github_v4] gives
    GitHub's base URL, credentials, retry rules and pacing, as
    {{:https://github.com/ocaml-sdks/graphql-gen#sending-a-graphql-request}
    the README shows}. [Github_graphql] holds a few of GitHub's types,
    generated in
    {{:https://github.com/ocaml-sdks/graphql-gen/tree/main/test/graphql-selection/github}
    the repository's tests}.

    GitHub documents these limits for its GraphQL API. A query costs
    points, at least one and more for large connections, from a budget of
    5,000 points an hour. A connection takes a [first] or [last] argument
    from 1 to 100, and a query asks for at most 500,000 nodes in all. A
    query that takes more than 10 seconds is stopped with a 502 or a 504
    status, and still counts against the budget. The runners send a query
    again after a 5xx status, since queries are idempotent, but not a
    mutation. *)

(** {1 Documents written by hand} *)

(** Requests whose document is a string written by hand, and whose
    response's [data] decodes with a codec of its own. Typed queries, built
    with {!Graphql_select}, go through {!Query} and {!Mutation} instead. *)
module Document : sig
  val op :
    ?base_url:string ->
    ?path:string ->
    ?operation_name:string ->
    ?variables:(string * Jsont.json) list ->
    ?idempotent:bool ->
    ?mutation:bool ->
    query:string ->
    'a Jsont.t ->
    'a Graphql_select.Response.reply Openapi_runtime.op
  (** [op ~query data] is the operation that sends the GraphQL document
      [query] and decodes the response's [data] with the codec [data].

      - [variables] are the values of the document's variables, by name.
        {!var} encodes one.
      - [operation_name] names the operation to run, when the document has
        several.
      - [path] is the path of the GraphQL endpoint, by default [/graphql],
        relative to the base URL. GitHub's base URL is
        [https://api.github.com], so its endpoint is
        [https://api.github.com/graphql].
      - [base_url] is the operation's own base URL. A runner's [~base_url],
        or a client's base URL, overrides it. GitHub Enterprise Server has
        its REST API under [https://HOST/api/v3] and its GraphQL API at
        [https://HOST/api/graphql], so use a client with the base URL
        [https://HOST/api].
      - [idempotent] says whether the runners may send the request again
        after a failure that leaves unknown whether the server ran it,
        such as a timeout. By default, they may, unless it is a
        mutation.
      - [mutation] says whether the request changes something. An API's
        pacing, which limits how many requests go out and how fast, can
        treat mutations apart: GitHub's sends them one at a time, and a
        query as any other read ({!Query.op}). By default, the
        request is a mutation if the document has one, as
        {!Graphql_select.Request.is_mutation} tells, whatever
        [operation_name] selects: pass [~mutation:false] for a query in a
        document that also defines a mutation. It is sent with
        [POST] either way.

      A GraphQL server answers with data, errors or both, and with status
      200 even when there are errors. When the response has data, the
      operation gives a reply with the data and the errors, if any: a
      partial result when there are both. {!data} turns the reply into a
      result. When the response has errors and no data, the operation
      fails, as it does with a response that does not decode: the runners
      report an [Openapi_runner.Unexpected] error with status 200, whose
      body {!Document.errors} decodes. The errors then go through the API's retry
      rules, so that {!classify} can recognise a rate limit among them. A
      response with neither data nor errors is not a GraphQL response, and
      the operation fails with [Openapi_runner.Unexpected]. *)

  val var : 'a Jsont.t -> 'a -> Jsont.json
  (** [var codec v] is the value of a variable, [v] encoded with [codec], for
      [~variables]. Raises [Invalid_argument] if [codec] cannot encode [v]. *)

  val data :
    'a Graphql_select.Response.reply ->
    ('a, Graphql_select.Response.error list) result
  (** [data r] is the data of the reply [r] when it has data and no errors,
      and [Error errors] otherwise. An operation never gives a reply with
      neither data nor errors. *)

  val errors : Openapi_runner.error -> Graphql_select.Response.error list
  (** [errors e] is the GraphQL errors of a failed operation, when the
      failure is a response without data. They are read from the body that
      the runner's error holds: an [Openapi_runner.Unexpected] error, or an
      [Openapi_runner.Rate_limited] one around it. Other failures have
      none. *)
end

(** {1 Rate limits in a 200 response}

    A runner asks the API's retry rules what to do with a response that
    failed, and the rules decide from its status, headers and body that it
    is a rate limit, an error worth retrying, or a failure. GraphQL APIs
    report some rate limits in a response with status 200, which the
    default rules do not see as one. {!classify} adds them to an API's
    rules. *)

val rate_limit_codes : string list
(** The codes by which GraphQL APIs report a rate limit, as
    {!Graphql_select.Response.code} reads them: [RATE_LIMITED], in
    GitHub's [type]; [RATELIMITED], in Linear's [extensions.code]; and
    [THROTTLED], in Shopify's. *)

val classify :
  ?codes:string list ->
  (now:float ->
  status:int ->
  headers:(string * string) list ->
  string ->
  Openapi_runner.Retry.verdict) ->
  now:float ->
  status:int ->
  headers:(string * string) list ->
  string ->
  Openapi_runner.Retry.verdict
(** [classify base] classifies failed responses as the classification
    [base] does, except that a 2xx GraphQL response that reports a rate
    limit is a rate limit. Such a response has errors, and one of these
    signs:
    - an error whose code is one of [codes];
    - the header [x-ratelimit-remaining: 0], as GitHub sends when the
      hourly budget is spent;
    - an error whose message mentions a secondary rate limit or abuse
      detection, in upper or lower case. GitHub's {b secondary rate limits} cap how
      fast requests come, whatever the budget left, and their errors say
      so.

    The runner then waits as [Retry-After] says, or else until a second
    after the time in [x-ratelimit-reset], or else the minimum delay of
    the client's retry policy, or else that of the API's retry rules.
    After a secondary rate limit with
    requests remaining, it ignores [x-ratelimit-reset], which is the
    hourly budget's. Without [Retry-After], it then waits a minute, as
    GitHub asks, and twice as long at each new attempt, unless the
    client's retry policy sets its own delay.

    [codes] replaces {!rate_limit_codes}, the default:
    [~codes:(rate_limit_codes @ [ "SLOW_DOWN" ])] adds a code. An API's
    retry rules use it in their [classify] field:
    [{ rules with classify = classify rules.classify }].

    It is [Openapi_runner.Retry.graphql_rate_limits]. The
    {{:https://github.com/ocaml-sdks/github}GitHub SDK}'s retry rules use
    it already. *)

(** {1 The budget left}

    APIs say, with each response, how much of their rate limit is left:
    GitHub and Linear in its headers, Shopify in its body. The runner's
    retry rules wait when it is spent. A program that wants to know
    before then, to slow down or to report it, reads it with {!Budget}. *)

(** What is left of an API's rate limit, as a response reports it. *)
module Budget : sig
  type t = {
    remaining : float;  (** The points, or requests, left. *)
    limit : float option;  (** The most there can be. *)
    reset : float option;
        (** When the budget is full again, in seconds since the epoch, if
            the API says. *)
    restore_rate : float option;
        (** The points restored each second, for an API whose budget
            fills again little by little, as Shopify's does. *)
    cost : float option;
        (** What the request cost, if the API says: Linear's
            [X-Complexity], or Shopify's actual cost, or the requested
            cost of a query that was throttled. *)
  }

  val of_headers : (string * string) list -> t option
  (** [of_headers headers] is the budget that a response's headers
      report, whatever the case of their names: Linear's points ([X-RateLimit-Complexity-*]),
      or else Linear's requests ([X-RateLimit-Requests-*]), or else
      GitHub's points ([x-ratelimit-remaining], [x-ratelimit-limit] and
      [x-ratelimit-reset]). A runner's [Client.with_ ~on_response] gives
      the headers of each response:
      {[
        let watch client =
          Github.Client.with_
            ~on_response:(fun _status headers ->
              match Graphql_select_openapi.Budget.of_headers headers with
              | Some b when b.remaining < 100. -> prerr_endline "few points left"
              | _ -> ())
            client
      ]} *)

  val of_extensions : Jsont.json -> t option
  (** [of_extensions e] is the budget that a response's [extensions]
      report: Shopify's [cost], with the points left in its
      [throttleStatus]. {!Make.Client.make}'s [on_budget] gets it for
      each response. *)
end

(** {1 Typed queries}

    {!Graphql_select}'s queries and mutations as operations. *)

(** Why a typed query fails. *)
module Failure : sig
  type t =
    [ Graphql_select.Error.t
    | `Failed of Openapi_runner.error
    | `Page_limit of int ]
  (** A failure of {!Graphql_select.Error.t}, where a response with
      GraphQL errors and no data is [`Rejected], or [`Failed] when the
      request fails otherwise. That is the case when no response comes,
      when the request hits a rate limit, and when the status is an error
      and the body has no GraphQL errors. [`Page_limit n] says that a
      connection has more than [n] pages, so that a drain with
      [~max_pages:n] stopped ({!Make.drain}). *)

  val of_error : Openapi_runner.error -> t
  (** [of_error e] is the failure for the runner's error [e]: [`Rejected]
      when [e] is an [Openapi_runner.Unexpected] error whose body has
      GraphQL errors and whose status is 2xx or 400, and [`Failed e]
      otherwise, rate limits and authentication errors (401, 403)
      included. A server error is a failed request even when its body has
      GraphQL errors: GitHub, for one, answers 502 with errors when a
      query takes more than 10 seconds. *)

  val errors : t -> Graphql_select.Response.error list
  (** [errors f] is the GraphQL errors of the failure [f], if any: those
      that {!Graphql_select.Error.errors} gives, or for [`Failed e], those
      that [Document.errors e] gives. *)

  val pp : Format.formatter -> t -> unit
  (** Prints a failure. *)
end

type failure = Failure.t
(** {!Failure.t}. *)

(** The operations of queries. *)
module Query : sig
  val op :
    ?base_url:string ->
    ?path:string ->
    ?compact:bool ->
    ?operation_name:string ->
    'a Graphql_select.Query.t ->
    ('a, Graphql_select.Error.t) result Openapi_runtime.op
  (** [op q] is the operation for the query [q]. It sends the document and
      the variables that {!Graphql_select.Query.request} prints, and
      decodes the response as {!Graphql_select.Query.decode} does.
      [compact] prints the document on one line. The other arguments are
      those of {!Document.op}.

      The operation is idempotent, so the runners send it again after a
      502 or a 504. It is not a mutation, so the runners pace it as a
      read. The [Api] modules that openapi-gen generates with its [github]
      profile pace requests with
      [Openapi_runner.Pacing.make ~max_concurrent:4 ~max_concurrent_mutations:1 ~mutation_interval:1. ()]:
      at most four requests at once, mutations one at a time and a second
      apart. With that pacing, up to four queries go at once, with no wait
      between them. An [Api] module made with [Openapi_runner.Env_api]
      alone does not pace requests.

      A runner reports a response without data as its own failure:
      {!result} turns it into [`Rejected]. *)

  val batch_op :
    ?base_url:string ->
    ?path:string ->
    ?compact:bool ->
    ?operation_name:string ->
    'a Graphql_select.Query.t list ->
    (('a, Graphql_select.Error.t) result list, Graphql_select.Error.t) result
    Openapi_runtime.op
  (** [batch_op qs] is the operation for the queries [qs], sent in one
      request, as {!Graphql_select.Query.prepare_batch} prints and decodes
      them: the result of each query, or the failure of the whole
      request. *)
end

(** The operations of mutations. *)
module Mutation : sig
  val op :
    ?base_url:string ->
    ?path:string ->
    ?compact:bool ->
    ?operation_name:string ->
    'a Graphql_select.Mutation.t ->
    ('a, Graphql_select.Error.t) result Openapi_runtime.op
  (** [op m] is the operation for the mutation [m], as {!Query.op}, but not
      idempotent: the runners do not send it again after a failure that it
      may have survived, such as a timeout. They do after a rate limit,
      since the server did not run the mutation. It is paced as a
      mutation: with the pacing of the GitHub SDK, one at a time and a
      second apart. *)
end

val result :
  (('a, Graphql_select.Error.t) result, Openapi_runner.error) result ->
  ('a, failure) result
(** [result r] turns a runner's result for {!Query.op} or {!Mutation.op}
    into one result. The runner's error becomes a {!type-failure}, as
    {!Failure.of_error} says. *)

(** {1 Fetches in rounds} *)

(** Queries that depend on each other's results, sent in rounds: the
    queries of a round, and the objects that it looks up by their IDs, go
    out together, in as few requests as the batches allow, and a query
    that needs a result of an earlier one waits for the next round.
    {!Make.fetch} runs a computation, a value of type ['a t]:

    {[
      let comments_of_bugs client q =
        Run.fetch client
          Fetch.(
            let* issues = fetch q in
            map_p (fun (id, _) -> fetch_node comments id) (List.filter is_bug issues))
    ]}

    [let*] makes a round wait for the one before: here, the issues come
    first, then the comments of all the bugs, in one request, with one
    [nodes(ids: ...)] field. [and*] and {!Fetch.map_p} put fetches in the same
    round. A query in a round keeps its own fields, which are not merged
    with another query's, so that a failure stays its own.

    A failed fetch fails the computation, unless {!Fetch.catch} makes it a
    value. A computation is a value like a selection: it can be run as
    often as wanted, and several times at once. Each run sends its own
    requests. [both t t] runs [t] twice in the same rounds, and sends its
    queries twice. Open [Fetch.Syntax] rather than [Fetch] where a
    selection is written: [Fetch] has its own [map] and [both]. *)
module Fetch : sig
  type 'a t
  (** A computation that fetches, and gives an ['a]. *)

  val fetch : 'a Graphql_select.Query.t -> 'a t
  (** [fetch q] is the value of the query [q]. *)

  val fetch_node :
    ('k Graphql_select.Id.t list ->
    ('a option, Graphql_select.Error.t) result list Graphql_select.Query.t) ->
    'k Graphql_select.Id.t ->
    'a option t
  (** [fetch_node nodes id] is the object whose ID is [id], with [nodes] the
      [lookup] of a type module, such as [Issue.lookup sel]: [None] when
      [nodes] gives [null] without an error, as for an object that has
      gone. The lookups of a round whose [nodes] give the same document,
      IDs aside, ask for their IDs together, each once, in one [nodes]
      field, whether [nodes] is one value or is made for each. Partially
      applying [fetch_node nodes] once (for example,
      [let get = fetch_node (Issue.lookup sel) in map_p get ids]) computes
      its key once and decodes each chunk of up to {!Make.fetch}'s [ids]
      objects once rather than once per ID. *)

  val return : 'a -> 'a t
  (** [return v] fetches nothing and gives [v]. *)

  val fail : failure -> 'a t
  (** [fail e] fails with [e]. *)

  val map : ('a -> 'b) -> 'a t -> 'b t
  (** [map f t] is [t], with [f] applied to its value. *)

  val bind : 'a t -> ('a -> 'b t) -> 'b t
  (** [bind t f] is [f] applied to the value of [t], whose fetches come in
      the rounds after [t]'s. *)

  val both : 'a t -> 'b t -> ('a * 'b) t
  (** [both a b] is the values of [a] and [b], whose fetches share rounds.
      It fails as soon as one of them does. *)

  val all : 'a t list -> 'a list t
  (** [all l] is the values of [l], in order, whose fetches share
      rounds. *)

  val map_p : ('a -> 'b t) -> 'a list -> 'b list t
  (** [map_p f l] is [all (List.map f l)]. *)

  val drain : ?max_pages:int -> 'a Graphql_select.Page.t -> 'a list t
  (** [drain p] is the items of [p] and of the pages after it, a page a
      round: [map_p drain pages] gets the next pages of all of [pages] in
      the same rounds, beside the other fetches of each round, as
      {!Make.drain_all} does. With [~max_pages:n], it fails with
      [`Page_limit n] rather than get more than [n] pages, [p] included.
      Raises [Invalid_argument] if [max_pages] is below 1. *)

  val catch : 'a t -> ('a, failure) result t
  (** [catch t] gives the failure of [t] as a value, so that it does not
      fail the computation: [map_p (fun id -> catch (fetch_node nodes id))]
      gives a result for each ID. *)

  module Syntax : sig
    val ( let* ) : 'a t -> ('a -> 'b t) -> 'b t
    (** [bind]. *)

    val ( and* ) : 'a t -> 'b t -> ('a * 'b) t
    (** [both]. *)
  end

  val ( let* ) : 'a t -> ('a -> 'b t) -> 'b t
  (** [bind]. *)

  val ( and* ) : 'a t -> 'b t -> ('a * 'b) t
  (** [both]. *)
end

(** {1 Running} *)

(** Runs operations with any runner.

    [Make (Runner)] runs GraphQL operations with [Runner], a runner seen
    as [Openapi_runner.RUNNER]: for example, [Github.Runner] when [Github]
    is [Openapi_lwt.Make (Github_v4)]. The same code then works with every
    runner, and [Runner.Io.t] is the runner's type of results: a promise
    with Lwt, the value itself with Eio.

    Its functions take a {!Make.Client.t}, which holds the runner's client
    and the settings of the API's GraphQL endpoint:
    {[
      module Graphql = Graphql_select_openapi.Make (Github.Runner)

      let graphql = Graphql.Client.make (Github.Client.from_env ())
    ]} *)
module Make (Runner : Openapi_runner.RUNNER) : sig
  (** A GraphQL client: the runner's client, and the settings of an API's
      GraphQL endpoint, kept for every call. *)
  module Client : sig
    type t

    val make :
      ?path:string ->
      ?compact:bool ->
      ?batch:int ->
      ?ids:int ->
      ?cost:Graphql_select.Cost.t ->
      ?on_budget:(Budget.t -> unit) ->
      Runner.client ->
      t
    (** [make runner] is the GraphQL client that sends its requests with
        the runner's client [runner], whose credentials, base URL, retries
        and pacing apply. The settings:
        - [path] is the path of the GraphQL endpoint, relative to the base
          URL, [/graphql] by default: Shopify's Admin API has
          [/admin/api/VERSION/graphql.json], GitLab's [/api/graphql].
        - [compact] prints documents on one line, [false] by default.
        - [batch] is the most queries in a request, for {!drain_all} and
          {!fetch}, 10 by default.
        - [ids] is the most IDs in a lookup's [nodes] field, for {!fetch}
          and {!lookup}, 100 by default, which is the most that GitHub's
          [nodes] takes.
        - [cost] is a rule, such as [Graphql_select.Cost.shopify ()]: with
          it, {!drain_all}, {!fetch} and {!lookup} put no more in a
          request than its limit allows, by their estimates. There is
          none by default.
        - [on_budget] is called with the budget that each response
          reports in its body ({!Budget.of_extensions}), as Shopify's do,
          throttled ones included. GitHub and Linear report theirs in
          headers, which the runner's client gives
          ({!Budget.of_headers}).

        The base URL is the runner client's: GitHub Enterprise Server has
        its GraphQL API at [https://HOST/api/graphql], so give it a runner
        client with the base URL [https://HOST/api].

        Raises [Invalid_argument] if [batch] or [ids] is below 1. *)

    val with_ :
      ?path:string ->
      ?compact:bool ->
      ?batch:int ->
      ?ids:int ->
      ?cost:Graphql_select.Cost.t ->
      ?on_budget:(Budget.t -> unit) ->
      t ->
      t
    (** [with_ c] is the client [c] with other settings, such as
        [with_ ~batch:2 c] for requests that time out. The settings not
        given are those of [c]. *)

    val with_cost : t -> Graphql_select.Cost.t option -> t
    (** [with_cost c cost] is the client [c] with [cost] as its cost rule,
        or none if [cost] is [None]. *)

    val with_on_budget : t -> (Budget.t -> unit) option -> t
    (** [with_on_budget c f] is the client [c] with [f] as its budget
        callback, or none if [f] is [None]. *)

    val runner : t -> Runner.client
    (** The runner's client. *)
  end

  val run :
    Client.t ->
    ('a, Graphql_select.Error.t) result Openapi_runtime.op ->
    ('a, failure) result Runner.Io.t
  (** [run client op] runs [op], made by {!Query.op} or {!Mutation.op},
      with the runner's client of [client], and gives its value or its
      failure. The settings of [client] do not apply: [op] has its own. *)

  val query :
    Client.t ->
    ?operation_name:string ->
    'a Graphql_select.Query.t ->
    ('a, failure) result Runner.Io.t
  (** [query client q] sends the query [q] to the client's endpoint, and
      gives its value or its failure. [operation_name] names the operation
      in the document and in the request. *)

  val mutation :
    Client.t ->
    ?operation_name:string ->
    'a Graphql_select.Mutation.t ->
    ('a, failure) result Runner.Io.t
  (** [mutation client m] sends the mutation [m], as {!query} sends a
      query. *)

  (** Connections of documents written by hand. *)
  module Document : sig
    val fold_connection :
      Client.t ->
      ?operation_name:string ->
      ?variables:(string * Jsont.json) list ->
      ?cursor:string ->
      query:string ->
      'a Jsont.t ->
      connection:('a -> 'item list * Graphql_select.Connection.page_info) ->
      ('acc -> 'item list -> 'acc Runner.Io.t) ->
      'acc ->
      ('acc, failure) result Runner.Io.t
    (** [fold_connection client ~query data ~connection f acc] requests the
        pages of a connection one after the other, and folds [f] over the
        nodes of each page, starting from [acc]. [query] is a document
        written by hand, whose response's data decodes with [data].
        [connection] finds in the data the page's nodes and its
        [pageInfo], which {!Graphql_select.Connection.jsont} decodes.

        The document takes the cursor as a variable, named [after] by
        default, or [cursor]. The first request sends the cursor of
        [variables], if it has one. Each next request sets the cursor to
        the previous page's [endCursor], as long as [hasNextPage] is true
        and the cursor has not been asked for yet.

        A page with errors stops the fold with [`Field ([], errors)], even
        if it has data: the fold cannot tell which part of the data the
        errors concern. A failed request stops it with the failure that
        {!Failure.of_error} gives, which is [`Rejected] for a response with
        errors and no data. The other optional arguments are those of
        {!Graphql_select_openapi.Document.op}. The client's [path]
        applies. *)

    val fold_connection_until :
      Client.t ->
      ?operation_name:string ->
      ?variables:(string * Jsont.json) list ->
      ?cursor:string ->
      query:string ->
      'a Jsont.t ->
      connection:('a -> 'item list * Graphql_select.Connection.page_info) ->
      ('acc -> 'item list -> [ `Continue of 'acc | `Stop of 'acc ] Runner.Io.t) ->
      'acc ->
      ('acc, failure) result Runner.Io.t
    (** [fold_connection_until] is {!fold_connection}, but [f] says whether
        to go on, as for {!Make.fold_pages_until}. *)
  end

  val fold_pages :
    Client.t ->
    ?operation_name:string ->
    ?after:string ->
    (string option ->
    ('items * Graphql_select.Connection.page_info) Graphql_select.Query.t) ->
    ('acc -> 'items -> 'acc Runner.Io.t) ->
    'acc ->
    ('acc, failure) result Runner.Io.t
  (** [fold_pages client query f acc] runs the queries [query None],
      [query (Some c1)], [query (Some c2)]... and folds [f] over their
      pages, starting from [acc]. Each query selects a page of a
      connection, with {!Graphql_select.Connection.page};
      [query cursor] passes [cursor] as the connection's [after]
      argument. The next query takes the page's [endCursor], as long as
      [hasNextPage] is true and the cursor has not been asked for yet.
      [after] is the first cursor; there is none by default.

      For example, with the module [Repository] that graphql-gen
      generates from GitHub's schema, the titles of a repository's open
      issues, a hundred at a time:

      {[
        let open_issues after =
          Query.repository ~owner:"ocaml" ~name:"dune"
            (Repository.issues ~first:100 ?after ~states:[ `OPEN ] (Connection.page Issue.title))
          |> Connection.or_empty

        let titles client =
          Run.fold_pages client open_issues (fun acc l -> Runner.Io.return (acc @ l)) []
      ]}

      [Query.repository] may be [null], and
      {!Graphql_select.Connection.or_empty} reads [null] as an empty
      page. GitHub answers a repository that does not exist with [null]
      and a [NOT_FOUND] error: the fold then fails with that error. Each
      query is sent whole again, with the new cursor: the other
      fields it selects are fetched again with each page. The first
      failure stops the fold, and gives the failure, as {!run} does.
      {!fold_pages_until} can stop before the last page. *)

  val fold_pages_until :
    Client.t ->
    ?operation_name:string ->
    ?after:string ->
    (string option ->
    ('items * Graphql_select.Connection.page_info) Graphql_select.Query.t) ->
    ('acc -> 'items -> [ `Continue of 'acc | `Stop of 'acc ] Runner.Io.t) ->
    'acc ->
    ('acc, failure) result Runner.Io.t
  (** [fold_pages_until client query f acc] is {!fold_pages}, but [f] says
      whether to go on: [`Continue acc] asks for the next page, if there
      is one, and [`Stop acc] ends the fold with [acc], without asking for
      more. For example, the first open issue whose title starts with
      "Windows", with [open_issues] as above:
      {[
        let first_windows_issue client =
          Run.fold_pages_until client open_issues
            (fun _ titles ->
              Runner.Io.return
                (match List.find_opt (String.starts_with ~prefix:"Windows") titles with
                | Some t -> `Stop (Some t)
                | None -> `Continue None))
            None
      ]} *)

  val fold_next :
    Client.t ->
    ?operation_name:string ->
    'a Graphql_select.Page.t ->
    ('acc -> 'a list -> 'acc Runner.Io.t) ->
    'acc ->
    ('acc, failure) result Runner.Io.t
  (** [fold_next client page f acc] folds [f] over the nodes of [page],
      then over those of the next pages, which it gets one after the
      other with the queries of {!Graphql_select.Page.t}, starting from
      [acc]. The first failure stops the fold, and gives the failure, as
      {!run} does: [f] has seen the pages before it. *)

  val fold_next_until :
    Client.t ->
    ?operation_name:string ->
    'a Graphql_select.Page.t ->
    ('acc -> 'a list -> [ `Continue of 'acc | `Stop of 'acc ] Runner.Io.t) ->
    'acc ->
    ('acc, failure) result Runner.Io.t
  (** [fold_next_until client page f acc] is {!fold_next}, but [f] says
      whether to go on, as for {!fold_pages_until}. For example, the
      first 200 labels of an issue at most, from a page of them:
      {[
        let first_labels client (labels : string Graphql_select.Page.t) =
          Run.fold_next_until client labels
            (fun acc l ->
              let acc = acc @ l in
              Runner.Io.return
                (if List.length acc >= 200 then `Stop (List.filteri (fun i _ -> i < 200) acc)
                 else `Continue acc))
            []
      ]} *)

  val drain :
    Client.t ->
    ?operation_name:string ->
    ?max_pages:int ->
    'a Graphql_select.Page.t ->
    ('a list, failure) result Runner.Io.t
  (** [drain client page] is the nodes of [page] and of the pages after
      it, in order, as {!fold_next} gets them. With [~max_pages:n], it
      fails with [`Page_limit n] rather than get more than [n] pages,
      [page] included: a guard against a connection far longer than
      expected. Raises [Invalid_argument] if [max_pages] is below 1. To
      keep the nodes of the first pages, use
      {!fold_next_until}. For example, the names of
      all the labels of an issue, from the page that a query got with
      [Issue.labels_paged ~first:100 Label.name]:
      {[
        let label_names client (labels : string Graphql_select.Page.t) = Run.drain client labels
      ]}
      Each page of a connection under an object costs a request: draining
      the labels of 50 issues sends at least one request for each issue
      that has more labels than the first page holds. {!drain_all} sends
      them together. *)

  val drain_all :
    Client.t ->
    ?operation_name:string ->
    ?max_pages:int ->
    'a Graphql_select.Page.t list ->
    ('a list, failure) result list Runner.Io.t
  (** [drain_all client pages] is what {!drain} gives for each page of
      [pages], in order, but it gets the next pages of all of them
      together, in rounds: a round asks for the next page of each
      connection that has one, with up to the client's [batch] queries in
      a request. With the default [batch] of 10, draining the labels of 50
      issues costs one request for every 10 issues that have more labels
      than the first page holds, and
      as many rounds as the longest list of labels has pages after the
      first:
      {[
        let all_labels client (issues : (int * string Graphql_select.Page.t) list) =
          Runner.Io.map (List.combine (List.map fst issues)) (Run.drain_all client (List.map snd issues))
      ]}
      The queries of a request do not share fields, and each one's
      failure is its own: a parent that has gone fails the draining of its
      connection, not the others'. Nor do they mix directives of the
      operation: the pages of a query made with Shopify's [in_context ~country]
      get their next pages in requests of their own, with the directive.

      A request that fails as a whole, with an error of the document,
      such as a cost that the API refuses, or with a gateway's timeout (502
      or 504), is split in two halves, which are sent again, down to a
      single query, whose failure is then its own. Other failures, such as
      a rate limit that outlasts the runner's retries, fail each query of
      the request. With the client's [cost] rule, a request holds no more
      queries than the rule's limit allows, by their estimates, so that an
      API that limits the cost of a request, such as Shopify, does not
      reject it. The requests are sent one after another. [max_pages] is
      as for {!drain}, for each page of [pages]; raises [Invalid_argument]
      if it is below 1. *)

  val fetch :
    Client.t ->
    ?operation_name:string ->
    'a Fetch.t ->
    ('a, failure) result Runner.Io.t
  (** [fetch client t] runs [t], a round at a time, and gives its value or
      its failure. A round's queries and lookups go out together, with up
      to the client's [batch] queries in a request, as with {!drain_all}.
      Queries with different directives of the operation, such as
      Shopify's [in_context], go in different requests. A request that
      fails as a whole is split in two and sent again, down to the halves
      of a single lookup's IDs. A lookup asks for up to the client's [ids]
      IDs in one field. The requests are sent one after another.

      With the client's [cost] rule, a request holds no more queries than
      the rule's limit allows, by their estimates, so that the API does not
      reject it for its cost before any query in it runs. A lookup that
      would cost too much is cut in halves, as long as fewer IDs cost
      less. A query whose own estimate is over the limit is sent alone. *)

  val lookup :
    Client.t ->
    ?operation_name:string ->
    ('k Graphql_select.Id.t list ->
    ('a option, Graphql_select.Error.t) result list Graphql_select.Query.t) ->
    'k Graphql_select.Id.t list ->
    ('a option, failure) result list Runner.Io.t
  (** [lookup client nodes l] is the result of each ID of [l], in order,
      from the queries [nodes chunk], where [nodes] is the [lookup] of a
      type module, such as [Issue.lookup sel], and [chunk] up to the
      client's [ids] IDs of [l]. Each chunk is a request of its own, and
      each ID is asked for once, however often it comes in [l]. For
      example, the titles of some issues:
      {[
        let titles client ids = Run.lookup client (Issue.lookup Issue.title) ids
      ]}
      An ID gives [Ok None] when [nodes] gives [null] for it without an
      error, and [Error] when it gives an error, as for an ID that names no
      object, or an object of another type. A request that fails as a
      whole is split in two halves and sent again, as with {!drain_all},
      and otherwise fails each of its IDs. With the client's [cost] rule, a
      chunk that would cost more than its limit is halved before it is
      sent, as long as fewer IDs cost less. The requests are sent one
      after another. *)
end
