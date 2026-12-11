(** The object type [PullRequest].

A repository pull request. *)

open Graphql_select

type t = Types.pull_request

(** The actor who authored the comment. *)
let author (sel : ('a, Types.actor) Selection.t) : ('a option, t) Selection.t =
  Field.obj "author" "Actor" Field.named sel

(** [true] if the pull request is closed *)
let closed : (bool, t) Selection.t =
  Field.scalar "closed" "Boolean" Field.(non_null named) Jsont.bool

(** Identifies the date and time when the object was created. *)
let created_at : (Ptime.t, t) Selection.t =
  Field.scalar "createdAt" "DateTime" Field.(non_null named) Scalar.date_time

(** The Node ID of the PullRequest object *)
let id : (t Id.t, t) Selection.t =
  Field.scalar "id" "ID" Field.(non_null named) Id.jsont

(** A list of labels associated with the object.

{ul
 {- [after]: Returns the elements in the list that come after the specified cursor.}
 {- [before]: Returns the elements in the list that come before the specified cursor.}
 {- [first]: Returns the first {e n} elements from the list.}
 {- [last]: Returns the last {e n} elements from the list.}} *)
let labels ?after ?before ?first ?last (sel : ('a, Types.label_connection) Selection.t) : ('a option, t) Selection.t =
  Field.obj "labels" "LabelConnection" Field.named
    ~args:
      [
        Field.opt "after" "String" Jsont.string after;
        Field.opt "before" "String" Jsont.string before;
        Field.opt "first" "Int" Scalar.small_int first;
        Field.opt "last" "Int" Scalar.small_int last;
      ]
    sel

(** Whether or not the pull request was merged. *)
let merged : (bool, t) Selection.t =
  Field.scalar "merged" "Boolean" Field.(non_null named) Jsont.bool

(** Identifies the pull request number. *)
let number : (int, t) Selection.t =
  Field.scalar "number" "Int" Field.(non_null named) Scalar.small_int

(** The repository associated with this node. *)
let repository (sel : ('a, Types.repository) Selection.t) : ('a, t) Selection.t =
  Field.obj "repository" "Repository" Field.(non_null named) sel

(** Identifies the state of the pull request. *)
let state : (Types.pull_request_state, t) Selection.t =
  Field.scalar "state" "PullRequestState" Field.(non_null named) Pull_request_state.jsont

(** Identifies the pull request title. *)
let title : (string, t) Selection.t =
  Field.scalar "title" "String" Field.(non_null named) Jsont.string

(** The HTTP URL for this pull request. *)
let url : (Types.uri, t) Selection.t =
  Field.scalar "url" "URI" Field.(non_null named) Uri.jsont

(** [labels] page by page: the page after the cursor [after], with the query that gets the next one. See {!Page}.

{ul
 {- [after]: Returns the elements in the list that come after the specified cursor.}
 {- [first]: Returns the first {e n} elements from the list.}} *)
let labels_paged ?after ?first (sel : ('a, Types.label) Selection.t) : ('a Page.t, t) Selection.t =
  Page.field ~typename:"PullRequest" (fun after -> Connection.or_empty (labels ?after ?first (Connection.page sel))) after

(** [lookup sel ids] is [sel] on the objects of type [PullRequest] whose IDs are [ids], through the root field [nodes], with a result for each ID, in order: [Ok None] for an ID that [nodes] gives [null] for without an error. It is graphql-select's [Lookup.nodes]. *)
let lookup (sel : ('a, t) Selection.t) (ids : t Id.t list) : (('a option, Error.t) result list, Types.query) Selection.t =
  Lookup.nodes ~typename:"PullRequest" sel ids
