(** The interface [Starrable].

Things that can be starred. *)

open Graphql_select

type t = Types.starrable

(** The Node ID of the Starrable object *)
let id : (t Id.t, t) Selection.t =
  Field.scalar "id" "ID" Field.(non_null named) Id.jsont

(** Returns a count of how many stargazers there are on this object *)
let stargazer_count : (int, t) Selection.t =
  Field.scalar "stargazerCount" "Int" Field.(non_null named) Scalar.small_int

(** Returns a boolean indicating whether the viewing user has starred this starrable. *)
let viewer_has_starred : (bool, t) Selection.t =
  Field.scalar "viewerHasStarred" "Boolean" Field.(non_null named) Jsont.bool

(** [on_repository sel] is [sel] on the objects of type [Repository], and [None] on the others. *)
let on_repository (sel : ('a, Types.repository) Selection.t) : ('a option, t) Selection.t = Field.on "Repository" [ "Repository" ] sel

(** [on_node sel] is [sel] on the objects that implement [Node], and [None] on the others. *)
let on_node (sel : ('a, Types.node) Selection.t) : ('a option, t) Selection.t =
  Field.on "Node" [ "Repository" ] sel
