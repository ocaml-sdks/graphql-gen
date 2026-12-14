(** The schema's types, with no values: the phantom types of its objects, interfaces and unions, its connections, enums, custom scalars and input objects. The modules of the types refer to each other through these, without recursive modules. *)

type query = Graphql_select.query
type mutation = Graphql_select.mutation

(** The type of the identifiers that the schema does not tie to a type. *)
type any

(* Objects, interfaces and unions. *)

type actor
(** @canonical Github_graphql.Actor.t *)

type add_star_payload
(** @canonical Github_graphql.Add_star_payload.t *)

type issue
(** @canonical Github_graphql.Issue.t *)

type issue_or_pull_request
(** @canonical Github_graphql.Issue_or_pull_request.t *)

type label
(** @canonical Github_graphql.Label.t *)

type node
(** @canonical Github_graphql.Node.t *)

type page_info
(** @canonical Github_graphql.Page_info.t *)

type pull_request
(** @canonical Github_graphql.Pull_request.t *)

type rate_limit
(** @canonical Github_graphql.Rate_limit.t *)

type repository
(** @canonical Github_graphql.Repository.t *)

type search_result_item
(** @canonical Github_graphql.Search_result_item.t *)

type starrable
(** @canonical Github_graphql.Starrable.t *)

type user
(** @canonical Github_graphql.User.t *)

(* Connections. *)

type issue_connection = (issue, [ `IssueConnection ]) Graphql_select.connection
(** @canonical Github_graphql.Issue_connection.t *)

type label_connection = (label, [ `LabelConnection ]) Graphql_select.connection
(** @canonical Github_graphql.Label_connection.t *)

type pull_request_connection = (pull_request, [ `PullRequestConnection ]) Graphql_select.connection
(** @canonical Github_graphql.Pull_request_connection.t *)

type search_result_item_connection = (search_result_item, [ `SearchResultItemConnection ]) Graphql_select.connection
(** @canonical Github_graphql.Search_result_item_connection.t *)

(* Enums. *)

type issue_order_field = [ `CREATED_AT | `UPDATED_AT | `COMMENTS | `Unknown of string ]
(** @canonical Github_graphql.Issue_order_field.t *)

type issue_state = [ `OPEN | `CLOSED | `Unknown of string ]
(** @canonical Github_graphql.Issue_state.t *)

type order_direction = [ `ASC | `DESC | `Unknown of string ]
(** @canonical Github_graphql.Order_direction.t *)

type pull_request_state = [ `OPEN | `CLOSED | `MERGED | `Unknown of string ]
(** @canonical Github_graphql.Pull_request_state.t *)

type search_type = [ `ISSUE | `ISSUE_ADVANCED | `ISSUE_SEMANTIC | `ISSUE_HYBRID | `REPOSITORY | `USER | `DISCUSSION | `Unknown of string ]
(** @canonical Github_graphql.Search_type.t *)

(* Custom scalars. *)

type uri = Uri of string [@@unboxed]
(** @canonical Github_graphql.Uri.t *)

(* Input objects. *)

type add_star_input = [ `AddStarInput ] Graphql_select.Input.t
(** @canonical Github_graphql.Add_star_input.t *)

type issue_order = [ `IssueOrder ] Graphql_select.Input.t
(** @canonical Github_graphql.Issue_order.t *)
