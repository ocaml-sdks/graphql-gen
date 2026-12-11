(** The union [SearchResultItem].

The results of a search. *)

open Graphql_select

type t = Types.search_result_item

(** [on_issue sel] is [sel] on the objects of type [Issue], and [None] on the others. *)
let on_issue (sel : ('a, Types.issue) Selection.t) : ('a option, t) Selection.t = Field.on "Issue" [ "Issue" ] sel

(** [on_pull_request sel] is [sel] on the objects of type [PullRequest], and [None] on the others. *)
let on_pull_request (sel : ('a, Types.pull_request) Selection.t) : ('a option, t) Selection.t = Field.on "PullRequest" [ "PullRequest" ] sel

(** [on_repository sel] is [sel] on the objects of type [Repository], and [None] on the others. *)
let on_repository (sel : ('a, Types.repository) Selection.t) : ('a option, t) Selection.t = Field.on "Repository" [ "Repository" ] sel

(** [on_user sel] is [sel] on the objects of type [User], and [None] on the others. *)
let on_user (sel : ('a, Types.user) Selection.t) : ('a option, t) Selection.t = Field.on "User" [ "User" ] sel

(** [on_actor sel] is [sel] on the objects that implement [Actor], and [None] on the others. *)
let on_actor (sel : ('a, Types.actor) Selection.t) : ('a option, t) Selection.t =
  Field.on "Actor" [ "User" ] sel

(** [on_node sel] is [sel] on the objects that implement [Node], and [None] on the others. *)
let on_node (sel : ('a, Types.node) Selection.t) : ('a option, t) Selection.t =
  Field.on "Node" [ "Issue"; "PullRequest"; "Repository"; "User" ] sel

(** [on_starrable sel] is [sel] on the objects that implement [Starrable], and [None] on the others. *)
let on_starrable (sel : ('a, Types.starrable) Selection.t) : ('a option, t) Selection.t =
  Field.on "Starrable" [ "Repository" ] sel

(** [cases ~other ()] gives, for each object, the value of the case of its type, or [other] of its [__typename] for the types without a case, such as those added to the union since. *)
let cases ?(issue : ('a, Types.issue) Selection.t option) ?(pull_request : ('a, Types.pull_request) Selection.t option) ?(repository : ('a, Types.repository) Selection.t option) ?(user : ('a, Types.user) Selection.t option) ~(other : string -> 'a) () : ('a, t) Selection.t =
  Field.cases ~other
    [ Option.map (Field.case "Issue" [ "Issue" ]) issue;
      Option.map (Field.case "PullRequest" [ "PullRequest" ]) pull_request;
      Option.map (Field.case "Repository" [ "Repository" ]) repository;
      Option.map (Field.case "User" [ "User" ]) user ]
