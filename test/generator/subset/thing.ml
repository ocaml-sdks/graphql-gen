(** The object type [Thing].

A thing, with {e Markdown} in its [description]. *)

open Graphql_select

type t = Types.thing

let id : (t Id.t, t) Selection.t =
  Field.scalar "id" "ID" Field.(non_null named) Id.jsont

let name : (string, t) Selection.t =
  Field.scalar "name" "string" Field.(non_null named) Jsont.string
[@@ocaml.doc "Its name (* which does not end a comment here."]
