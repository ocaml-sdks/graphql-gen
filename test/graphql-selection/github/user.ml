(** The object type [User].

A user is an individual's account on GitHub that owns repositories and can make new content. *)

open Graphql_select

type t = Types.user

(** Identifies the date and time when the object was created. *)
let created_at : (Ptime.t, t) Selection.t =
  Field.scalar "createdAt" "DateTime" Field.(non_null named) Scalar.date_time

(** The Node ID of the User object *)
let id : (t Id.t, t) Selection.t =
  Field.scalar "id" "ID" Field.(non_null named) Id.jsont

(** The username used to login. *)
let login : (string, t) Selection.t =
  Field.scalar "login" "String" Field.(non_null named) Jsont.string

(** The user's public profile name. *)
let name : (string option, t) Selection.t =
  Field.scalar "name" "String" Field.named Jsont.string

(** The HTTP URL for this user *)
let url : (Types.uri, t) Selection.t =
  Field.scalar "url" "URI" Field.(non_null named) Uri.jsont
