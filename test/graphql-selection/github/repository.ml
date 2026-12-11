(** The object type [Repository].

A repository contains the content for a project. *)

open Graphql_select

type t = Types.repository

(** Identifies the date and time when the object was created. *)
let created_at : (Ptime.t, t) Selection.t =
  Field.scalar "createdAt" "DateTime" Field.(non_null named) Scalar.date_time

(** The description of the repository. *)
let description : (string option, t) Selection.t =
  Field.scalar "description" "String" Field.named Jsont.string

(** The Node ID of the Repository object *)
let id : (t Id.t, t) Selection.t =
  Field.scalar "id" "ID" Field.(non_null named) Id.jsont

(** Returns a single issue from the current repository by number.

{ul
 {- [number]: The number for the issue to be returned.}} *)
let issue ~number (sel : ('a, Types.issue) Selection.t) : ('a option, t) Selection.t =
  Field.obj "issue" "Issue" Field.named ~args:[ Field.arg "number" "Int!" Scalar.small_int number ] sel

(** Returns a single issue-like object from the current repository by number.

{ul
 {- [number]: The number for the issue to be returned.}} *)
let issue_or_pull_request ~number (sel : ('a, Types.issue_or_pull_request) Selection.t) : ('a option, t) Selection.t =
  Field.obj "issueOrPullRequest" "IssueOrPullRequest" Field.named ~args:[ Field.arg "number" "Int!" Scalar.small_int number ] sel

(** A list of issues that have been opened in the repository.

{ul
 {- [order_by]: Ordering options for issues returned from the connection.}
 {- [labels]: A list of label names to filter the pull requests by.}
 {- [states]: A list of states to filter the issues by.}
 {- [after]: Returns the elements in the list that come after the specified cursor.}
 {- [before]: Returns the elements in the list that come before the specified cursor.}
 {- [first]: Returns the first {e n} elements from the list.}
 {- [last]: Returns the last {e n} elements from the list.}} *)
let issues ?order_by ?labels ?states ?after ?before ?first ?last (sel : ('a, Types.issue_connection) Selection.t) : ('a, t) Selection.t =
  Field.obj "issues" "IssueConnection" Field.(non_null named)
    ~args:
      [
        Field.opt "orderBy" "IssueOrder" Input.jsont (order_by : Types.issue_order option);
        Field.opt "labels" "[String!]" (Jsont.list Jsont.string) labels;
        Field.opt "states" "[IssueState!]" (Jsont.list Issue_state.jsont) states;
        Field.opt "after" "String" Jsont.string after;
        Field.opt "before" "String" Jsont.string before;
        Field.opt "first" "Int" Scalar.small_int first;
        Field.opt "last" "Int" Scalar.small_int last;
      ]
    sel

(** The name of the repository. *)
let name : (string, t) Selection.t =
  Field.scalar "name" "String" Field.(non_null named) Jsont.string

(** The repository's name with owner. *)
let name_with_owner : (string, t) Selection.t =
  Field.scalar "nameWithOwner" "String" Field.(non_null named) Jsont.string

(** Returns a single pull request from the current repository by number.

{ul
 {- [number]: The number for the pull request to be returned.}} *)
let pull_request ~number (sel : ('a, Types.pull_request) Selection.t) : ('a option, t) Selection.t =
  Field.obj "pullRequest" "PullRequest" Field.named ~args:[ Field.arg "number" "Int!" Scalar.small_int number ] sel

(** A list of pull requests that have been opened in the repository.

{ul
 {- [states]: A list of states to filter the pull requests by.}
 {- [labels]: A list of label names to filter the pull requests by.}
 {- [head_ref_name]: The head ref name to filter the pull requests by.}
 {- [base_ref_name]: The base ref name to filter the pull requests by.}
 {- [order_by]: Ordering options for pull requests returned from the connection.}
 {- [after]: Returns the elements in the list that come after the specified cursor.}
 {- [before]: Returns the elements in the list that come before the specified cursor.}
 {- [first]: Returns the first {e n} elements from the list.}
 {- [last]: Returns the last {e n} elements from the list.}} *)
let pull_requests ?states ?labels ?head_ref_name ?base_ref_name ?order_by ?after ?before ?first ?last (sel : ('a, Types.pull_request_connection) Selection.t) : ('a, t) Selection.t =
  Field.obj "pullRequests" "PullRequestConnection" Field.(non_null named)
    ~args:
      [
        Field.opt "states" "[PullRequestState!]" (Jsont.list Pull_request_state.jsont) states;
        Field.opt "labels" "[String!]" (Jsont.list Jsont.string) labels;
        Field.opt "headRefName" "String" Jsont.string head_ref_name;
        Field.opt "baseRefName" "String" Jsont.string base_ref_name;
        Field.opt "orderBy" "IssueOrder" Input.jsont (order_by : Types.issue_order option);
        Field.opt "after" "String" Jsont.string after;
        Field.opt "before" "String" Jsont.string before;
        Field.opt "first" "Int" Scalar.small_int first;
        Field.opt "last" "Int" Scalar.small_int last;
      ]
    sel

(** Returns a count of how many stargazers there are on this object *)
let stargazer_count : (int, t) Selection.t =
  Field.scalar "stargazerCount" "Int" Field.(non_null named) Scalar.small_int

(** The HTTP URL for this repository *)
let url : (Types.uri, t) Selection.t =
  Field.scalar "url" "URI" Field.(non_null named) Uri.jsont

(** [issues] page by page: the page after the cursor [after], with the query that gets the next one. See {!Page}.

{ul
 {- [order_by]: Ordering options for issues returned from the connection.}
 {- [labels]: A list of label names to filter the pull requests by.}
 {- [states]: A list of states to filter the issues by.}
 {- [after]: Returns the elements in the list that come after the specified cursor.}
 {- [first]: Returns the first {e n} elements from the list.}} *)
let issues_paged ?order_by ?labels ?states ?after ?first (sel : ('a, Types.issue) Selection.t) : ('a Page.t, t) Selection.t =
  Page.field ~typename:"Repository" (fun after -> issues ?order_by ?labels ?states ?after ?first (Connection.page sel)) after

(** [pull_requests] page by page: the page after the cursor [after], with the query that gets the next one. See {!Page}.

{ul
 {- [states]: A list of states to filter the pull requests by.}
 {- [labels]: A list of label names to filter the pull requests by.}
 {- [head_ref_name]: The head ref name to filter the pull requests by.}
 {- [base_ref_name]: The base ref name to filter the pull requests by.}
 {- [order_by]: Ordering options for pull requests returned from the connection.}
 {- [after]: Returns the elements in the list that come after the specified cursor.}
 {- [first]: Returns the first {e n} elements from the list.}} *)
let pull_requests_paged ?states ?labels ?head_ref_name ?base_ref_name ?order_by ?after ?first (sel : ('a, Types.pull_request) Selection.t) : ('a Page.t, t) Selection.t =
  Page.field ~typename:"Repository" (fun after -> pull_requests ?states ?labels ?head_ref_name ?base_ref_name ?order_by ?after ?first (Connection.page sel)) after

(** [lookup sel ids] is [sel] on the objects of type [Repository] whose IDs are [ids], through the root field [nodes], with a result for each ID, in order: [Ok None] for an ID that [nodes] gives [null] for without an error. It is graphql-select's [Lookup.nodes]. *)
let lookup (sel : ('a, t) Selection.t) (ids : t Id.t list) : (('a option, Error.t) result list, Types.query) Selection.t =
  Lookup.nodes ~typename:"Repository" sel ids
