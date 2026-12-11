(** The interface [Node].

An object with an ID. *)

open Graphql_select

type t = Types.node

(** ID of the object. *)
let id : (t Id.t, t) Selection.t =
  Field.scalar "id" "ID" Field.(non_null named) Id.jsont

(** [on_issue sel] is [sel] on the objects of type [Issue], and [None] on the others. *)
let on_issue (sel : ('a, Types.issue) Selection.t) : ('a option, t) Selection.t = Field.on "Issue" [ "Issue" ] sel

(** [on_label sel] is [sel] on the objects of type [Label], and [None] on the others. *)
let on_label (sel : ('a, Types.label) Selection.t) : ('a option, t) Selection.t = Field.on "Label" [ "Label" ] sel

(** [on_pull_request sel] is [sel] on the objects of type [PullRequest], and [None] on the others. *)
let on_pull_request (sel : ('a, Types.pull_request) Selection.t) : ('a option, t) Selection.t = Field.on "PullRequest" [ "PullRequest" ] sel

(** [on_query sel] is [sel] on the objects of type [Query], and [None] on the others. *)
let on_query (sel : ('a, Types.query) Selection.t) : ('a option, t) Selection.t = Field.on "Query" [ "Query" ] sel

(** [on_repository sel] is [sel] on the objects of type [Repository], and [None] on the others. *)
let on_repository (sel : ('a, Types.repository) Selection.t) : ('a option, t) Selection.t = Field.on "Repository" [ "Repository" ] sel

(** [on_user sel] is [sel] on the objects of type [User], and [None] on the others. *)
let on_user (sel : ('a, Types.user) Selection.t) : ('a option, t) Selection.t = Field.on "User" [ "User" ] sel

(** [on_actor sel] is [sel] on the objects that implement [Actor], and [None] on the others. *)
let on_actor (sel : ('a, Types.actor) Selection.t) : ('a option, t) Selection.t =
  Field.on "Actor" [ "User" ] sel

(** [on_starrable sel] is [sel] on the objects that implement [Starrable], and [None] on the others. *)
let on_starrable (sel : ('a, Types.starrable) Selection.t) : ('a option, t) Selection.t =
  Field.on "Starrable" [ "Repository" ] sel
