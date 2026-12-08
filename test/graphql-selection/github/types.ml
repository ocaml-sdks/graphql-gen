(** The schema's types, with no values: the phantom types of its objects, interfaces and unions, its connections, enums, custom scalars and input objects. The modules of the types refer to each other through these, without recursive modules. *)

type query = Graphql_select.query
type mutation = Graphql_select.mutation

(** The type of the identifiers that the schema does not tie to a type. *)
type any

(* Objects, interfaces and unions. *)

type actor
type add_star_payload
type issue
type issue_or_pull_request
type label
type node
type page_info
type pull_request
type rate_limit
type repository
type search_result_item
type starrable
type user

(* Connections. *)

type issue_connection = (issue, [ `IssueConnection ]) Graphql_select.connection
type label_connection = (label, [ `LabelConnection ]) Graphql_select.connection
type pull_request_connection = (pull_request, [ `PullRequestConnection ]) Graphql_select.connection
type search_result_item_connection = (search_result_item, [ `SearchResultItemConnection ]) Graphql_select.connection

(* Enums. *)

type issue_order_field = [ `CREATED_AT | `UPDATED_AT | `COMMENTS | `Unknown of string ]
type issue_state = [ `OPEN | `CLOSED | `Unknown of string ]
type order_direction = [ `ASC | `DESC | `Unknown of string ]
type pull_request_state = [ `OPEN | `CLOSED | `MERGED | `Unknown of string ]
type search_type = [ `ISSUE | `ISSUE_ADVANCED | `ISSUE_SEMANTIC | `ISSUE_HYBRID | `REPOSITORY | `USER | `DISCUSSION | `Unknown of string ]

(* Custom scalars. *)

type uri = Uri of string [@@unboxed]

(* Input objects. *)

type add_star_input = [ `AddStarInput ] Graphql_select.Input.t
type issue_order = [ `IssueOrder ] Graphql_select.Input.t
