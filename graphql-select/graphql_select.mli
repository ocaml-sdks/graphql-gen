(** Typed GraphQL queries: build them from selections, print them as
    documents, and decode the responses.

    A {b selection} says which fields to fetch from an object of one
    GraphQL type, and how to turn them into an OCaml value. Its type,
    [('a, 'k) Selection.t], records both: ['a] is the type of the value,
    and ['k] is a {b phantom type}, a type without values that stands for
    the GraphQL type. Selections on the same type combine with [let+] and
    [and+], and a field that returns an object takes a selection on that
    object's type. A selection on the root type [Query] is a whole query:
    {!Query.request} prints it as one GraphQL document with its variables,
    and {!Query.decode} reads the server's response into the selection's
    value.

    Each GraphQL type of an API needs an OCaml module with one value per
    field, made with the functions of {!Field}. graphql-gen writes them
    from the API's schema: see
    {{:https://github.com/ocaml-sdks/graphql-gen/blob/main/doc/type-modules.md}The
    modules of an API's types} for what they contain. The repository's tests have a few of
    GitHub's, generated from a part of its schema, in
    {{:https://github.com/ocaml-sdks/graphql-gen/tree/main/test/graphql-selection/github}
    the library [github_graphql]}, and this example uses them:
    {[
      open Github_graphql
      open Selection

      let issue =
        let+ number = Issue.number
        and+ title = Issue.title
        and+ labels = Issue.labels ~first:10 (Connection.nodes Label.name) in
        (number, title, labels)

      let q : _ Query.t =
        Query.repository ~owner:"ocaml" ~name:"dune"
          (Repository.issues ~first:50 ~states:[ `OPEN ]
             (Connection.nodes issue))
    ]}
    [issue] selects the number and title of an issue, and the names of its
    first ten labels. [q] asks for the first 50 open issues of ocaml/dune,
    with that selection on each, and gives a value of type
    [(int * string * string list option) list option]. The options are
    the fields that GitHub's schema lets be [null]: [repository] and
    [labels].

    [Query.request q] prints this document:
    {v
    query($name: String!, $owner: String!, $first: Int, $states: [IssueState!], $first_2: Int) {
      repository(name: $name, owner: $owner) {
        issues(first: $first, states: $states) {
          nodes {
            number
            title
            labels(first: $first_2) {
              nodes {
                name
              }
            }
          }
        }
      }
    }
    v}
    Every argument is a variable. The request's [variables] give their
    values: ["dune"] for [$name], ["ocaml"] for [$owner], [50] for
    [$first], [["OPEN"]] for [$states] and [10] for [$first_2], the
    [first] argument of [labels].

    This library sends nothing. It has no I/O, depends only on jsont and
    ptime, and nothing in it is specific to one API. The package
    [graphql-select-openapi] sends queries with openapi-gen's runners: see
    [Graphql_select_openapi].

    A program that writes queries needs only part of this module. The rest
    is for those who write the modules of an API's types, as graphql-gen
    does, and for those who send queries without graphql-select-openapi:
    the last section, {!section-implementers}, and the parts of other
    modules under the headings "For generated modules" and "For what sends
    queries". *)

(** {1 Responses}

    A GraphQL request is sent as a JSON object,
    [{"query": ..., "variables": ..., "operationName": ...}], which
    {!Request} builds. The server answers with
    [{"data": ..., "errors": [...]}]: data, errors, or both when part of
    the query failed. *)

(** What a GraphQL server sends back. *)
module Response : sig
  type location = { line : int; column : int }
  (** A position in the document, by line and column. *)

  type path_item =
    | Field of string
    | Index of int
        (** A step in a {!type-path}: a member of an object, or an element of a
      list, by its index. A field's value is the member named after its
      {b response key}: the field's alias if the document gives it one,
      else its name. *)

  type error = {
    message : string;
    path : path_item list;  (** The path of the value the error is about. *)
    locations : location list;  (** Where the error is in the document. *)
    extensions : Jsont.json option;
        (** The error's [extensions] member, as the server sent it. It holds
            the error's [code], when there is one, and whatever else the
            server adds. *)
    type_ : string option;
        (** The error's top-level [type] member. It is not in the GraphQL
            specification, but GitHub puts its error codes there, such as
            [NOT_FOUND] or [RATE_LIMITED]. *)
  }
  (** An error that the server reports. A missing [message] reads as the
      empty string, and a missing or [null] [path] or [locations] as the
      empty list. *)

  val code : error -> string option
  (** [code e] is the machine-readable code of the error [e]: its
      [extensions.code], as the GraphQL specification suggests and Linear
      and Shopify send, or else its [type], as GitHub sends. What a code
      means depends on the API, so this library does not interpret it. *)

  val pp_error : Format.formatter -> error -> unit
  (** Prints an error: its message, then its code and its path, when it
      has them. *)

  type 'a reply = {
    data : 'a option;
    errors : error list;
    extensions : Jsont.json option;
  }
  (** A response: its [data], [None] when it is absent or [null], its
      [errors], and its [extensions], as the server sent them. A reply with
      data and errors is a {b partial result}: the parts of the query that
      failed are [null] in [data], and [errors] says why. Servers put in
      [extensions] what the GraphQL specification does not cover, such as
      Shopify's cost of the query and the points left
      ([Graphql_select_openapi.Budget]). *)

  type t = Jsont.json reply
  (** A response whose data is left as JSON, as {!Query.decode} takes it. *)

  (** {2 For what sends queries} *)

  val error_jsont : error Jsont.t
  (** The codec of an error. *)

  val errors_jsont : error list Jsont.t
  (** Decodes the [errors] member of a response and ignores the other
      members. A response without [errors], or with [null], has none.
      [Graphql_select_openapi.Document.errors] uses it on the body of a response
      that a runner rejected. *)

  val reply_jsont : 'a Jsont.t -> 'a reply Jsont.t
  (** [reply_jsont data] is the codec of a response whose [data] has the
      codec [data]. *)
end

type path = Response.path_item list
(** A path in the response, from its [data] down to a value: response
    keys and list indices. *)

(** {1 Errors}

    Decoding reads each field's value under the response key that the
    printer gave the field. When a field fails, GraphQL reports an error
    whose path leads to that field, and replaces with [null] the nearest
    value above it that may be null. So when decoding reads a [null] and an
    error's path starts with the path of that [null], the [null] comes from
    that error: the selection fails with [`Field], and does not give
    [None]. {!Selection.catch} turns such a failure into a value, so that
    the rest of the query can still succeed.

    This function decodes a response to the query [q] of the first
    example, and prints the titles of the issues, or why there are none:
    {[
      let print_titles response =
        match Query.decode q response with
        | Ok (Some issues) -> List.iter (fun (_, title, _) -> print_endline title) issues
        | Ok None -> print_endline "No repository"
        | Error e -> Format.printf "%a@." Error.pp e
    ]}
    When the repository does not exist, GitHub answers with
    [{"data": {"repository": null}, "errors": [...]}], and the error has
    the path [["repository"]]. That error explains the [null], so the
    result is not [Ok None], and [print_titles] prints:
    {v
    null at repository:
      Could not resolve to a Repository with the name 'ocaml/dune'. (NOT_FOUND) at repository
    v} *)

(** How a response fails to give a selection's value. *)
module Error : sig
  type t =
    [ `Rejected of Response.error list
      (** The response has errors and no data: the server rejected the
          whole document. That happens when it does not parse or
          validate, or when it asks for too many nodes, as GitHub's
          [MAX_NODE_LIMIT_EXCEEDED] says. The paths of these errors may not
          be paths in the response: GitHub gives a validation error the path
          of the field in the document, such as
          [["query"; "repository"; "stars"]]. *)
    | `Field of path * Response.error list
      (** [`Field (path, errors)]: a value that the selection reads is
          [null] at [path], because of [errors], whose paths are [path] or
          lead below it. A response with data also fails this way when it
          has errors that no such [null] explains, with the empty path. *)
    | `Null of path
      (** A value that the selection needs is [null] at [path], and no
          error explains it. The selection needs a value for a field that
          the schema says is never [null], and where
          {!Selection.required} asks for one. *)
    | `Decode of path * string
      (** [`Decode (path, message)]: the value at [path] does not decode,
          or its response key is missing, and [message] says why. A
          response with neither data nor errors also fails this way, with
          the empty path, and so does one whose data is not an object. *)
    ]
  (** Why a response does not give a selection's value. It is a
      polymorphic variant, so that what sends documents can add failures
      of its own, such as no response or an error status, and keep one
      flat type: [Graphql_select_openapi.Failure.t] adds [`Failed]. *)

  val errors : t -> Response.error list
  (** [errors e] is the GraphQL errors of the failure [e]: those of
      [`Rejected] and [`Field], and none for the others.
      {!Response.code} gives their codes. *)

  val pp : Format.formatter -> t -> unit
  (** Prints a failure, with its path and its errors. *)
end

(** {1 Selections} *)

(** Selections, and how to combine them. *)
module Selection : sig
  type (+'a, +'k) t
  (** [('a, 'k) t] fetches fields of an object of GraphQL type ['k], and
      decodes them to a value of type ['a]. A selection is an ordinary
      value: build it once and use it in as many queries as needed. *)

  val pure : 'a -> ('a, 'k) t
  (** [pure x] selects no field and gives [x]. *)

  val map : ('a -> 'b) -> ('a, 'k) t -> ('b, 'k) t
  (** [map f s] selects what [s] does, and gives [f] of its value. *)

  val both : ('a, 'k) t -> ('b, 'k) t -> ('a * 'b, 'k) t
  (** [both a b] selects the fields of [a] and those of [b] on the same
      object, and gives both values. *)

  val ( let+ ) : ('a, 'k) t -> ('a -> 'b) -> ('b, 'k) t
  (** [let+ x = s in e] is [map (fun x -> e) s]. *)

  val ( and+ ) : ('a, 'k) t -> ('b, 'k) t -> ('a * 'b, 'k) t
  (** [and+] is {!both}: [let+ x = a and+ y = b in e] selects the fields
      of [a] and [b] together. *)

  val list : ('a, 'k) t list -> ('a list, 'k) t
  (** [list l] selects the fields of every selection of [l], and gives
      their values in order. It combines a number of selections known only
      at run time, such as one per issue number. *)

  val required : ('a option, 'k) t -> ('a, 'k) t
  (** [required s] is [s] without the option: a [null] fails decoding with
      [`Null], unless an error explains it, which gives [`Field]. The
      failure's path is that of the field when [s] is a field, even after
      {!map}, and that of the object otherwise. When [s] is a type
      condition, made by {!Graphql_select.Field.on}, that the object does not meet, the
      failure is [`Decode] at the object, since nothing there is null. *)

  val catch : ('a, 'k) t -> (('a, Error.t) result, 'k) t
  (** [catch s] gives the failure of [s] as a value, so that the rest of
      the query still succeeds. For example, among repositories fetched
      together, one that does not exist gives an [Error (`Field _)] with
      GitHub's code [NOT_FOUND], and the others give their values. *)

  val typename : (string, 'k) t
  (** Selects [__typename]: the name of the object's GraphQL type. *)
end

(** {2 Phantom types shared by all APIs}

    Each API defines the phantom types of its own GraphQL types. These are
    the few that this library needs to know. *)

type query
(** The phantom type of the root type [Query]. A selection on it is a
    query: {!Query.t}. *)

type mutation
(** The phantom type of the root type [Mutation]. A selection on it is a
    mutation: {!Mutation.t}. *)

type (+'node, +'self) connection
(** The phantom type of a connection type. A {b connection} is how GraphQL
    APIs that follow Relay's convention return a long list, one page at a
    time: an object with the page's [nodes], and a [pageInfo] that says how
    to request the next page. ['node] is the phantom type of the nodes.
    Several connection types can have the same nodes, and ['self] tells
    them apart. GitHub's connection of issues, for example, is
    [type issue_connection = (issue, [ `IssueConnection ]) connection].
    {!Connection} has the fields that all connection types share. *)

(** {1 Values} *)

(** Codecs of the scalars [Int], [BigInt], [DateTime] and [Date].

    They are the scalars that OCaml's [int] and [string] do not suit, for
    the modules of an API's types. Integers are [int64], since
    an [int] has only 31 bits with wasm_of_ocaml, except those that are
    small by nature, with {!Scalar.small_int}. Dates and times are Ptime
    values. *)
module Scalar : sig
  val int : int64 Jsont.t
  (** The [Int] scalar. It decodes a JSON number, or a string that holds a
      decimal integer, and fails on a number with a fraction. Beyond
      2{^53}, a JSON number decodes to the value of the nearest float,
      since jsont reads numbers as floats. It encodes a JSON number, or a
      decimal string beyond 2{^53}, as jsont's [int64] codec does. *)

  val small_int : int Jsont.t
  (** The [Int] scalar as an OCaml [int], for counts and numbers, such as
      an issue's number. It decodes as {!int} does, and fails on a value
      beyond [max_int], which is 2{^30}-1 in WebAssembly, smaller than
      GraphQL's largest [Int], 2{^31}-1. *)

  val big_int : int64 Jsont.t
  (** GitHub's and Shopify's [BigInt] scalar, for integers beyond 32 bits,
      which they send as strings. It decodes as {!int} does, and encodes a decimal
      string. *)

  val date_time : Ptime.t Jsont.t
  (** The [DateTime] scalar, an ISO 8601 date and time, such as GitHub's
      [2026-12-02T10:15:40Z], in UTC. It also suits GitHub's
      [PreciseDateTime], which has milliseconds, and [GitTimestamp], which
      has the commit's UTC offset. The value does not keep that offset.

      It decodes an RFC 3339 date and time, with any UTC offset and any
      number of fractional digits, and also accepts [t], [z] and a space
      where RFC 3339 has [T] and [Z]. A time without an offset is in UTC.
      It encodes the time in UTC, with [Z] and as many fractional digits
      as needed, nine at most. *)

  val date : Ptime.date Jsont.t
  (** The [Date] scalar: [YYYY-MM-DD], which must be a valid date. *)
end

(** Identifiers: the [ID] scalar.

    The phantom type of an identifier says
    which kind of object it identifies, so an issue's [id] field gives an
    [issue Id.t]. Arguments take any [_ Id.t], since the schema gives them
    the type [ID] whatever the object. *)
module Id : sig
  type +'k t = private string
  (** An identifier of an object of type ['k]. It is a private string, so
      [(id :> string)] gives the string. *)

  val of_string : string -> 'k t
  (** An identifier from its string, such as one that was saved. Nothing
      checks that it identifies a ['k]. *)

  val to_string : 'k t -> string
  (** The identifier's string. *)

  val jsont : 'k t Jsont.t
  (** The codec of identifiers: JSON strings. *)

  val equal : 'k t -> 'k t -> bool
  (** Whether two identifiers are the same string. *)

  val compare : 'k t -> 'k t -> int
  (** Compares identifiers as strings. *)

  val pp : Format.formatter -> 'k t -> unit
  (** Prints the identifier's string. *)
end

(** The fields of every connection: nodes and page info.

    Every connection type has [nodes], and [pageInfo] with [hasNextPage]
    and [endCursor]. A connection type's other fields,
    such as [totalCount] or [edges], belong to its own module. *)
module Connection : sig
  type page_info = { has_next_page : bool; end_cursor : string option }
  (** Where a page ends. [has_next_page] says whether more nodes follow,
      and [end_cursor] is the cursor to pass as the [after] argument to
      get the next page. *)

  val nodes : ('a, 'n) Selection.t -> ('a list, ('n, 'c) connection) Selection.t
  (** [nodes sel] selects the page's nodes, with [sel] on each. A [null]
      node is left out, and a [null] list gives the empty list, unless an
      error explains the [null]. *)

  val page_info : (page_info, ('n, 'c) connection) Selection.t
  (** Selects [pageInfo { hasNextPage endCursor }]. *)

  val page :
    ('a, 'n) Selection.t ->
    ('a list * page_info, ('n, 'c) connection) Selection.t
  (** [page sel] selects a page: its nodes, with [sel] on each, as
      {!nodes} does, and its {!type-page_info}. It is what
      [Graphql_select_openapi.Make.fold_pages] follows. *)

  val last_page : page_info
  (** The {!type-page_info} of a page with no next one. *)

  val or_empty :
    (('a list * page_info) option, 'k) Selection.t ->
    ('a list * page_info, 'k) Selection.t
  (** [or_empty s] is [s], with [null] read as an empty page with no next
      one: for a page whose parent may be [null], such as the issues of
      [Query.repository]. A [null] that an error explains is still a
      failure: GitHub answers a repository that does not exist with
      [null] and a [NOT_FOUND] error, so that the query fails. *)

  (** {2 Codecs for documents written by hand} *)

  val page_info_jsont : page_info Jsont.t
  (** The codec of a [pageInfo] object. A missing [hasNextPage] reads as
      [false], and a missing or [null] [endCursor] as [None]. *)

  val jsont : 'a Jsont.t -> ('a list * page_info) Jsont.t
  (** [jsont node] decodes a connection whose document selects
      [{ nodes { ... } pageInfo { hasNextPage endCursor } }], with [node]
      the codec of a node. It gives the nodes and the page's
      {!type-page_info}. [null] nodes are left out, missing [nodes] give
      the empty list, and a missing [pageInfo] says there is no next
      page. *)
end

(** Values of input object types, for arguments.

    The module of an input object type has a [make] function with one argument per
    field, optional for the fields that may be omitted, and an omitted
    argument leaves the field out. Setting a field to [null] is not the
    same as leaving it out, and some mutations erase a value that way. So
    the module also has a function [clear_<field>] for each field that may
    be [null], which sets it to [null]:
    [Add_star_input.(make ~starrable_id () |> clear_client_mutation_id)]. *)
module Input : sig
  type +'k t
  (** An input object of type ['k], a phantom type. *)

  (** {2 For generated modules} *)

  type field
  (** A field of an input object, or none. *)

  val field : string -> 'a Jsont.t -> 'a -> field
  (** [field name codec v] is the field [name], set to [v] encoded with
      [codec]. Raises [Invalid_argument] if [codec] cannot encode [v]. *)

  val opt : string -> 'a Jsont.t -> 'a option -> field
  (** [opt name codec v] is as {!val-field} with the value of [v], or no
      field if [v] is [None]. *)

  val make : field list -> 'k t
  (** [make fields] is the input object with the given fields. When a
      field name appears more than once, the last value wins. *)

  val clear : string -> 'k t -> 'k t
  (** [clear name t] is [t] with the field [name] set to [null], whatever
      its value was. *)

  val jsont : 'k t Jsont.t
  (** Encodes an input object, for {!Field.val-arg}. It does not decode. *)
end

(** Filters, input objects whose fields compare a value with each of
    their columns, as Cloudflare's: a field [date] for equality, and
    [date_geq], [date_lt], [date_in] and so on for the other comparisons,
    with [AND] and [OR] for lists of filters. A generated module has one
    {!Filter.type-column} for each, and a [make] that takes the conditions:

    {[
      F.make Filter.[ geq F.date (2026, 12, 1); eq F.script_name "worker" ]
    ]}

    A column's type says which comparisons the filter has for it: [like]
    applies only to a column whose filter has [_like]. *)
module Filter : sig
  type ('a, 'ops, 'k) column
  (** A column of type ['a], with the comparisons ['ops], of the filter
      whose phantom type is ['k Input.t]. *)

  type 'k condition
  (** A condition on a column, a field of the filter. *)

  type ordered = [ `Eq | `Neq | `Gt | `Geq | `Lt | `Leq | `In | `Notin ]
  (** The comparisons of most columns. *)

  type text = [ ordered | `Like | `Notlike | `Ilike ]
  (** The comparisons of most columns of strings. *)

  type array = [ `Has | `Hasall | `Hasany | `Nothas | `Isempty ]
  (** The comparisons of an array column, of type ['a] for an array of
      ['a]: [has], [hasall], [hasany], [nothas] and [isempty]. *)

  val make : 'k condition list -> 'k Input.t
  (** [make conditions] is the filter of all [conditions]. *)

  val eq : ('a, [> `Eq ], 'k) column -> 'a -> 'k condition
  (** [eq c v]: the column [c] is [v]. *)

  val neq : ('a, [> `Neq ], 'k) column -> 'a -> 'k condition
  val gt : ('a, [> `Gt ], 'k) column -> 'a -> 'k condition
  val geq : ('a, [> `Geq ], 'k) column -> 'a -> 'k condition
  val lt : ('a, [> `Lt ], 'k) column -> 'a -> 'k condition
  val leq : ('a, [> `Leq ], 'k) column -> 'a -> 'k condition

  val in_ : ('a, [> `In ], 'k) column -> 'a list -> 'k condition
  (** [in_ c l]: the column [c] is one of [l]. *)

  val notin : ('a, [> `Notin ], 'k) column -> 'a list -> 'k condition

  val like : (string, [> `Like ], 'k) column -> string -> 'k condition
  (** [like c pattern]: the column [c] matches [pattern], where [%] is
      any text, as SQL's [LIKE]. *)

  val notlike : (string, [> `Notlike ], 'k) column -> string -> 'k condition

  val ilike : (string, [> `Ilike ], 'k) column -> string -> 'k condition
  (** [ilike] is {!like}, in any case. *)

  val has : ('a, [> `Has ], 'k) column -> 'a -> 'k condition
  (** [has c v]: the array column [c] has [v]. *)

  val nothas : ('a, [> `Nothas ], 'k) column -> 'a -> 'k condition

  val hasall : ('a, [> `Hasall ], 'k) column -> 'a list -> 'k condition
  (** [hasall c l]: the array column [c] has every value of [l]. *)

  val hasany : ('a, [> `Hasany ], 'k) column -> 'a list -> 'k condition
  (** [hasany c l]: the array column [c] has one of [l], at least. *)

  val isempty : ('a, [> `Isempty ], 'k) column -> bool -> 'k condition
  (** [isempty c b]: whether the array column [c] is empty is [b]. *)

  val and_ : 'k condition list list -> 'k condition
  (** [and_ filters]: every filter of [filters] holds, each the
      conditions of a {!make}. *)

  val or_ : 'k condition list list -> 'k condition
  (** [or_ filters]: one of [filters] holds, at least. *)

  (** {2 For generated modules} *)

  val column :
    ?list:'a list Jsont.t -> string -> 'a Jsont.t -> ('a, 'ops, 'k) column
  (** [column name codec] is the column [name], whose values [codec]
      encodes, and lists of them [list], by default [Jsont.list codec]. *)

  val bytes : int list Jsont.t
  (** Encodes a list of bytes, from 0 to 255, as a string in base64, as
      Cloudflare's [bytes], which takes the lists of its columns of type
      [uint8]: [isPreview_in]. Raises [Invalid_argument] on a value out of
      range. *)
end

(** Orders, enums whose values are each column with [_ASC] or [_DESC]
    after it, as Cloudflare's [date_ASC] or [sum_requests_DESC], and
    which only queries' arguments take. A generated module has one
    {!Order.type-column} for each:

    {[
      [ Order.desc O.sum_requests; Order.asc O.date ]
    ]} *)
module Order : sig
  type 'k column
  (** A column of the enum whose phantom type is ['k t]. *)

  type 'k t
  (** An order, a value of the enum. *)

  val asc : 'k column -> 'k t
  (** [asc c] orders by [c], ascending: the value [c_ASC]. *)

  val desc : 'k column -> 'k t
  (** [desc c] orders by [c], descending: the value [c_DESC]. *)

  val to_string : 'k t -> string
  (** [to_string t] is the enum's value, such as ["date_ASC"]. *)

  (** {2 For generated modules} *)

  val column : string -> 'k column
  (** [column name] is the column [name]. *)

  val jsont : 'k t Jsont.t
  (** Encodes an order, for {!Graphql_select.Field.val-arg}. *)
end

(** {1 Queries and mutations}

    A query is a selection on the root type [Query]. Combining queries
    with [and+] gives one query, and so one document and one request.
    This is how a selection becomes a document:

    - Two occurrences of a field with equal arguments are {b merged}: the
      document asks for the field once, with the sub-selections of both,
      merged in turn. Fields are never merged at the root of a mutation.
    - Occurrences that cannot be merged get {b aliases}, as two
      repositories with other names do: [repository_1], [repository_2],
      and so on, numbered in their order of appearance within their
      selection set, and skipping names that other fields already use. A
      field that appears once keeps its name. Occurrences with other
      arguments cannot be merged, and neither can occurrences with other
      types: GraphQL requires the fields that share a response key to have
      the same type, even in fragments on different types. A field with a
      sub-selection that appears under two type conditions is not merged
      either, so that each fragment fetches only its own sub-selection.
    - Every argument is a {b variable}, named after the argument and typed
      as the schema says: [$first], then [$first_2] if the name is taken.
      So nothing needs escaping, and the document depends only on the
      shape of the query and on which arguments are equal, not on their
      values.
    - [__typename] is selected wherever a type condition is, to tell which
      applies, and in a selection set that would be empty otherwise,
      since GraphQL does not allow empty ones. *)

(** A GraphQL request: a document and its variables. *)
module Request : sig
  type t = {
    query : string;
    variables : (string * Jsont.json) list;
    operation_name : string option;
  }
  (** The document [query], the values of its [variables] by name, and the
      name of the operation to run, if the request gives one. *)

  (** {2 For what sends queries} *)

  val to_json : t -> Jsont.json
  (** The request's JSON body:
      [{"query": ..., "variables": ..., "operationName": ...}].
      [variables] is left out when there are none, and [operationName]
      when there is no operation name. *)

  val is_mutation : string -> bool
  (** [is_mutation doc] is whether an operation of the document [doc] is
      a mutation. Fragment definitions before or between operations are
      skipped. A document that cannot be read, such as one with unbalanced
      braces, counts as a mutation, the safe answer: a mutation is not sent
      again after a failure. [Graphql_select_openapi.Document.op] uses it to tell
      whether a request may be sent again. *)
end

(** Queries: selections on the root type [Query]. *)
module Query : sig
  type 'a t = ('a, query) Selection.t
  (** A query that gives a value of type ['a]. *)

  val request : ?compact:bool -> ?operation_name:string -> 'a t -> Request.t
  (** [request q] is the document of the query [q], with its variables.
      The document is indented, with one field per line. With
      [~compact:true], it is on one line, with no blanks but the spaces
      between names. [operation_name] names the operation in the document
      and in the request; raises [Invalid_argument] if it is not a valid
      GraphQL name. *)

  val decode : 'a t -> Response.t -> ('a, Error.t) result
  (** [decode q r] is the value of the query [q] read from the response [r]
      to [request q], or why there is none. *)

  (** {2 For what sends queries}

      [Graphql_select_openapi], in the package graphql-select-openapi,
      sends the request and decodes the response. To do it yourself, send
      {!Graphql_select.Request.to_json} of [request q] as the JSON body of
      a [POST] to the API's GraphQL endpoint, and read the body of the
      response with the codec [Response.reply_jsont Jsont.json]. With the
      library [jsont.bytesrw], which this package does not depend on:
      {[
        let body = Jsont_bytesrw.encode_string Jsont.json (Request.to_json (Query.request q))

        let decode_body body =
          match Jsont_bytesrw.decode_string (Response.reply_jsont Jsont.json) body with
          | Ok response -> Query.decode q response
          | Error message -> Error (`Decode ([], message))
      ]}
      [body] is [Ok s], with [s] the body to send. [decode_body] reports a
      body that is not a GraphQL response as a [`Decode] failure. *)

  val prepare :
    ?compact:bool ->
    ?operation_name:string ->
    'a t ->
    Request.t * (Response.t -> ('a, Error.t) result)
  (** [prepare q] is [request q] and [decode q], with the document printed
      once rather than twice, as [Graphql_select_openapi.Query.op] uses
      them. *)

  val directives_key : 'a t -> string
  (** [directives_key q] is the directives of the operation that [q]
      carries, with their arguments, as a string: two queries can share a
      batch ({!prepare_batch}) when their keys are equal. [""] for a query
      without any. *)

  val prepare_batch :
    ?compact:bool ->
    ?operation_name:string ->
    'a t list ->
    Request.t * (Response.t -> (('a, Error.t) result list, Error.t) result)
  (** [prepare_batch qs] is the request of the queries [qs], in one
      document, and its decoder, which gives the result of each query of
      [qs], in order. The queries do not share fields: each one's root
      fields have response keys of their own, even when two queries select
      the same field with the same arguments, so that a [null] in one
      cannot spoil another.

      An error goes to the query whose root field its path starts with,
      and fails that query alone. The decoder fails as a whole when the
      response has no data, which is [`Rejected] when the server rejects
      the whole document, for example because it costs too much, and when
      an error belongs to none of the queries.
      [Graphql_select_openapi.Make.drain_all] uses it to get the next
      pages of many connections at once.

      The queries share the operation, and so its directives: they must
      carry the same ({!directives_key}), or [prepare_batch] raises
      [Invalid_argument]. A query of a country's prices and one without a
      country cannot share a request. *)
end

(** Mutations: selections on the root type [Mutation].

    They work as queries do, except
    that the fields at the root are never merged. GraphQL runs them one
    after the other, in the order of the document, so two identical
    mutations are two aliased fields, which run twice. A mutation must not
    be sent again after a failure that it may have survived, such as a
    timeout: [Graphql_select_openapi.Mutation.op] tells the runners so. *)
module Mutation : sig
  type 'a t = ('a, mutation) Selection.t
  (** A mutation that gives a value of type ['a]. *)

  val request : ?compact:bool -> ?operation_name:string -> 'a t -> Request.t
  (** As {!Graphql_select.Query.request}. *)

  val decode : 'a t -> Response.t -> ('a, Error.t) result
  (** As {!Graphql_select.Query.decode}. *)

  (** {2 For what sends queries} *)

  val prepare :
    ?compact:bool ->
    ?operation_name:string ->
    'a t ->
    Request.t * (Response.t -> ('a, Error.t) result)
  (** As {!Graphql_select.Query.prepare}. *)
end

(** Pages that know how to get the next one.

    A connection gives a page of nodes at a time. The type modules have,
    for each connection field whose next page a query can reach, a
    variant of the field with [_paged] after its name. It gives the page
    as a value of type ['a Page.t]: the nodes, and the query that gets the
    next page, if there is one. For example, with GitHub's schema, the
    titles of a repository's issues, and the names of each issue's labels:
    {[
      Query.repository ~owner:"ocaml" ~name:"dune"
        (Repository.issues_paged ~first:50
           (let+ title = Issue.title and+ labels = Issue.labels_paged ~first:10 Label.name in
            (title, labels)))
    ]}
    The next query of a connection under an object selects that
    connection alone, through the field [node] of the root type [Query],
    with the object's [id]: an issue with more than 10 labels gets the rest
    with a query of its own, without the repository's other issues. The
    next query of a connection under [Query] selects that field again,
    with the next cursor.

    So a type module has [_paged] variants for the connection fields of
    the object types that have an [id] that [Query.node] takes, and for
    those of [Query]. The connection must take the arguments [first] and
    [after]. [Graphql_select_openapi.Make.drain] runs the next queries
    until the last page. *)
module Page : sig
  type 'a t = {
    items : 'a list;  (** The page's nodes. *)
    next : 'a t Query.t option;
        (** The query that gets the next page, or [None] after the last
            page. A page whose [endCursor] was already asked for is the
            last too: asking again would loop. *)
  }

  (** {2 For generated modules} *)

  val field :
    typename:string ->
    (string option -> ('a list * Connection.page_info, 'k) Selection.t) ->
    string option ->
    ('a t, 'k) Selection.t
  (** [field ~typename conn after] is the page that [conn after] selects
      on an object of the type [typename], with the object's [id].
      [conn cursor] is the connection field with the argument
      [after: cursor] and the selection {!Connection.page}. The next page's
      query is [node(id: ...) { ... on typename { conn cursor } }]. That
      query fails when [node] is [null], or not of the type [typename]:
      the object was deleted, or its [id] now names something else. *)

  val root :
    (string option -> ('a list * Connection.page_info, query) Selection.t) ->
    string option ->
    ('a t, query) Selection.t
  (** [root conn after] is the page that [conn after] selects on [Query].
      The next page's query is [conn cursor]. *)
end

(** What a query costs, by an API's rule.

    APIs limit what a single request may ask for: GitHub at 500,000
    nodes, Shopify at 1,000 points, Linear at 10,000. A rule estimates a
    query's cost before it is sent, from its fields and the page sizes of
    its connections, so that [Graphql_select_openapi]'s batches stay under
    the limit. It counts the document as printed: fields that merge count
    once. An estimate can be wrong either way, since an API may give
    fields costs of their own; the server's answer has the last word. *)
module Cost : sig
  type t
  (** A rule, with the most that a request may cost. *)

  type field = {
    name : string;  (** The field's name. *)
    type_name : string;  (** Its type's name, without [!] or [[]]. *)
    args : (string * Jsont.json) list;  (** Its arguments, as sent. *)
    leaf : bool;  (** Whether it is a scalar or an enum. *)
  }
  (** A field of a query, as a rule sees it. *)

  val make :
    ?fragments:[ `Sum | `Max ] ->
    ?scale:int ->
    max:int ->
    (field -> sub:int -> int) ->
    t
  (** [make ~max cost] is the rule whose fields cost [cost f ~sub], with
      [sub] the cost of [f]'s sub-selection, 0 for a leaf; a selection
      costs the sum of its fields, and of its type conditions, or the
      dearest of them with [~fragments:`Max]. Costs are in units of
      [1/scale] points, 1 by default, and a request is to cost at most
      [max] units. Raises [Invalid_argument] if [scale] is below 1. *)

  val github : ?max:int -> unit -> t
  (** GitHub's node limit, 500,000 by default: each connection counts its
      page size, [first] or [last], times the pages of the connections
      around it, as GitHub's documentation computes it, and a lookup's
      [nodes(ids:)] its IDs. Large queries can time out well below the
      limit: a lower [max] makes smaller requests. *)

  val shopify : ?max:int -> unit -> t
  (** Shopify's requested cost of a query, 1,000 points at most by
      default: an object 1 point, a scalar 0, a connection 2 points and
      its nodes' cost times [max 1 (floor (2 ln first))], or 0 for a page
      of 0, a lookup's [nodes(ids:)] 1 point plus its IDs times each node's
      cost, and of type conditions, the dearest. Shopify documents the
      categories only; this formula is the one that its Admin API's
      public proxy gave in December 2026. Some objects cost Shopify
      nothing, such as a shop's address, so it estimates more, and the
      Storefront API counts less. A mutation's root field costs 10 points
      instead of 1, which this rule does not count. *)

  val linear : ?max:int -> unit -> t
  (** Linear's complexity, 10,000 points at most by default, as its
      documentation gives it: a property 0.1 point, an object 1, and a
      connection its page size, 50 by default, times its nodes' cost
      (excluding [pageInfo]), rounded up. *)

  val estimate : t -> ('a, 'k) Selection.t -> int
  (** [estimate t q] is what [q] costs by [t], in points, rounded up,
      merging fields as in a query. *)

  val limit : t -> int
  (** [limit t] is the most that a request may cost by [t], in points. *)
end

(** {1:implementers For the modules of an API's types}

    Generated modules, and modules written by hand in their style, define
    their fields and their lookups with these functions. A program that
    only writes queries does not need them. *)

(** Lookups of many objects by their ID.

    The type modules have, for each object type that [Query.node] can
    find, a function [lookup] that selects some objects of that type by
    their IDs, through the root field [nodes(ids: [ID!]!)]. For example,
    with GitHub's schema, the titles of some issues:
    {[
      Issue.lookup Issue.title [ Id.of_string "I_kwDOAvmw1s5abc"; Id.of_string "I_kwDOAvmw1s5def" ]
    ]}
    [Graphql_select_openapi.Make.lookup] sends such queries, with the IDs
    in chunks. *)
module Lookup : sig
  val nodes :
    typename:string ->
    ('a, 'k) Selection.t ->
    'k Id.t list ->
    (('a option, Error.t) result list, query) Selection.t
  (** [nodes ~typename sel ids] selects [sel] on the objects of the type
      [typename] whose IDs are [ids], in order, with
      [nodes(ids: ...) { ... on typename { ... } }]. Each ID gives its
      own result: [Ok (Some v)], or [Ok None] when [nodes] gives [null]
      without an error, as for an object that has gone, or [Error] when it
      gives [null] with an error, when the object is of another type than
      [typename], or when its value does not decode. *)
end

(** {2 Defining fields}

    The modules of an API's types define their fields with these
    functions. These are two fields of GitHub's [Repository] type, in the
    style of the test modules:
    {[
      (* Repository.name: String! *)
      let name : (string, Types.repository) Selection.t =
        Field.scalar "name" "String" Field.(non_null named) Jsont.string

      (* Repository.issues(first: Int, states: [IssueState!]): IssueConnection! *)
      let issues ?first ?states sel =
        Field.obj "issues" "IssueConnection" Field.(non_null named)
          ~args:
            [ Field.opt "first" "Int" Jsont.int first;
              Field.opt "states" "[IssueState!]" (Jsont.list Issue_state.jsont) states ]
          sel
    ]}
    [Types.repository] is the phantom type of [Repository], and
    [Issue_state.jsont] the codec of the enum [IssueState]. *)

(** Fields, their arguments, and type conditions. *)
module Field : sig
  type ('a, 'b) typ
  (** The type of a field, such as [String!] or [[Label]]. ['a] is the
      OCaml type of its named type, and ['b] the type of the field's value,
      with an option for each level that may be [null] and a list for each
      list. *)

  val named : ('a, 'a option) typ
  (** A named type that may be [null], [T]: an option. *)

  val non_null : ('a, 'b option) typ -> ('a, 'b) typ
  (** [non_null t] is [t!], which is never [null]: the value without the
      option. A [null] fails decoding with [`Null], unless an error
      explains it. For example, [Field.(non_null (list (non_null named)))]
      is [[T!]!]. *)

  val list : ('a, 'b) typ -> ('a, 'b list option) typ
  (** [list t] is [[t]], a list that may be [null]. *)

  type arg
  (** An argument of a field, or none. *)

  val arg : string -> string -> 'a Jsont.t -> 'a -> arg
  (** [arg name type codec v] is the argument [name], of GraphQL type
      [type], such as ["String!"] or ["[IssueState!]"], set to [v] encoded
      with [codec]. The document passes [v] as a variable of that type.
      Raises [Invalid_argument] if [codec] cannot encode [v]. *)

  val opt : string -> string -> 'a Jsont.t -> 'a option -> arg
  (** [opt name type codec v] is as {!val-arg} with the value of [v], or no
      argument if [v] is [None]. *)

  val scalar :
    ?args:arg list ->
    string ->
    string ->
    ('a, 'b) typ ->
    'a Jsont.t ->
    ('b, 'k) Selection.t
  (** [scalar name type typ codec] is the field [name], whose named type
      [type] is a scalar or an enum, decoded with [codec]. [typ] says how
      the field's type wraps the named type, and [args] are the field's
      arguments. The type is not printed: it tells which occurrences of
      the field may be merged. *)

  val obj :
    ?args:arg list ->
    string ->
    string ->
    ('a, 'b) typ ->
    ('a, 'm) Selection.t ->
    ('b, 'k) Selection.t
  (** [obj name type typ sel] is the field [name], whose named type [type]
      is an object, an interface or a union, with the selection [sel] on
      it. The rest is as for {!scalar}. *)

  val directive :
    string -> arg list -> ('a, 'k) Selection.t -> ('a, 'k) Selection.t
  (** [directive name args q] is the query or mutation [q] with the
      directive [@name(args)] on its operation, such as Shopify's
      [@inContext(country: $country)]: its arguments are variables, as a
      field's. It is for the roots, [Query] and [Mutation], whose modules
      have a function for each directive that the schema allows on an
      operation, such as [Query.in_context].

      Combined with [and+], or in a batch, the queries share their
      operation, and so its directives: each is printed once, and the
      same directive with other arguments raises [Invalid_argument] when
      the request is built. The queries of the next pages
      ({!Graphql_select.Page}) keep the directives of the query whose
      page they follow. *)

  val on :
    string -> string list -> ('a, 'm) Selection.t -> ('a option, 'k) Selection.t
  (** [on type possible sel] is the type condition
      [... on type { sel }]. It gives the value of [sel] when the object's
      [__typename] is one of [possible], the object types that are [type]
      or implement it, and [None] otherwise. The modules of interfaces and
      unions use it for their [on_<type>] functions. *)

  type ('a, 'k) case
  (** A case of {!cases}. *)

  val case : string -> string list -> ('a, 'm) Selection.t -> ('a, 'k) case
  (** [case type possible sel] is the case of the objects of type [type],
      as for {!on}. *)

  val cases :
    ('a, 'k) case option list -> other:(string -> 'a) -> ('a, 'k) Selection.t
  (** [cases l ~other] gives, for an object, the value of the first case
      of [l] whose [possible] types include the object's [__typename], or
      else [other] applied to the [__typename]. [None] items are ignored,
      so the module of a union can take one optional argument per member.
      [other] covers the members that the server adds later. *)
end
