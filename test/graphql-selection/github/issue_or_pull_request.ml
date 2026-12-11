(** The union [IssueOrPullRequest].

Used for return value of Repository.issueOrPullRequest. *)

open Graphql_select

type t = Types.issue_or_pull_request

(** [on_issue sel] is [sel] on the objects of type [Issue], and [None] on the others. *)
let on_issue (sel : ('a, Types.issue) Selection.t) : ('a option, t) Selection.t = Field.on "Issue" [ "Issue" ] sel

(** [on_pull_request sel] is [sel] on the objects of type [PullRequest], and [None] on the others. *)
let on_pull_request (sel : ('a, Types.pull_request) Selection.t) : ('a option, t) Selection.t = Field.on "PullRequest" [ "PullRequest" ] sel

(** [on_node sel] is [sel] on the objects that implement [Node], and [None] on the others. *)
let on_node (sel : ('a, Types.node) Selection.t) : ('a option, t) Selection.t =
  Field.on "Node" [ "Issue"; "PullRequest" ] sel

(** [cases ~other ()] gives, for each object, the value of the case of its type, or [other] of its [__typename] for the types without a case, such as those added to the union since. *)
let cases ?(issue : ('a, Types.issue) Selection.t option) ?(pull_request : ('a, Types.pull_request) Selection.t option) ~(other : string -> 'a) () : ('a, t) Selection.t =
  Field.cases ~other
    [ Option.map (Field.case "Issue" [ "Issue" ]) issue;
      Option.map (Field.case "PullRequest" [ "PullRequest" ]) pull_request ]
