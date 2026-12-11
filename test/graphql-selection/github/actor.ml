(** The interface [Actor].

Represents an object which can take actions on GitHub. Typically a User or Bot. *)

open Graphql_select

type t = Types.actor

(** A URL pointing to the actor's public avatar.

{ul
 {- [size]: The size of the resulting square image.}} *)
let avatar_url ?size () : (Types.uri, t) Selection.t =
  Field.scalar "avatarUrl" "URI" Field.(non_null named) ~args:[ Field.opt "size" "Int" Scalar.int size ] Uri.jsont

(** The username of the actor. *)
let login : (string, t) Selection.t =
  Field.scalar "login" "String" Field.(non_null named) Jsont.string

(** The HTTP URL for this actor. *)
let url : (Types.uri, t) Selection.t =
  Field.scalar "url" "URI" Field.(non_null named) Uri.jsont

(** [on_user sel] is [sel] on the objects of type [User], and [None] on the others. *)
let on_user (sel : ('a, Types.user) Selection.t) : ('a option, t) Selection.t = Field.on "User" [ "User" ] sel

(** [on_node sel] is [sel] on the objects that implement [Node], and [None] on the others. *)
let on_node (sel : ('a, Types.node) Selection.t) : ('a option, t) Selection.t =
  Field.on "Node" [ "User" ] sel
