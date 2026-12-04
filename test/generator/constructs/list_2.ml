(** The object type [List].

A type whose module would hide the standard library's. *)

open Graphql_select

type t = Types.list_2

let items : (string option list option, t) Selection.t =
  Field.scalar "items" "string" Field.(list named) Jsont.string
