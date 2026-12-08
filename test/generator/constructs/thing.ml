(** The object type [Thing].

A thing, with {e Markdown} in its [description]. *)

open Graphql_select

type t = Types.thing

let id : (t Id.t, t) Selection.t =
  Field.scalar "id" "ID" Field.(non_null named) Id.jsont

let name : (string, t) Selection.t =
  Field.scalar "name" "string" Field.(non_null named) Jsont.string
[@@ocaml.doc "Its name (* which does not end a comment here."]

let type_ : (Types.kind option, t) Selection.t =
  Field.scalar "type" "Kind" Field.named Kind.jsont

let sides : (int64, t) Selection.t =
  Field.scalar "sides" "uint64" Field.(non_null named) Scalar.int

let area ?unit () : (float option, t) Selection.t =
  Field.scalar "area" "float64" Field.named ~args:[ Field.opt "unit" "string" Jsont.string unit ] Jsont.number

let url : (Types.url option, t) Selection.t =
  Field.scalar "url" "Url" Field.named Url.jsont

include (
  struct
    let homepage : (Types.url option, t) Selection.t =
      Field.scalar "homepage" "Url" Field.named Url.jsont
  end :
    sig
      val homepage : (Types.url option, t) Selection.t
      [@@ocaml.deprecated "Use url."]
    end)

let tags : (string list, t) Selection.t =
  Field.scalar "tags" "string" Field.(non_null (list (non_null named))) Jsont.string

let parent (sel : ('a, Types.thing) Selection.t) : ('a option, t) Selection.t =
  Field.obj "parent" "Thing" Field.named sel

let date : (Ptime.date option, t) Selection.t =
  Field.scalar "date" "Date" Field.named Scalar.date

let at : (Ptime.t option, t) Selection.t =
  Field.scalar "at" "Time" Field.named Scalar.date_time

let list (sel : ('a, Types.list_2) Selection.t) : ('a option, t) Selection.t =
  Field.obj "list" "List" Field.named sel

(** An identifier of something else. *)
let other_id : (Types.any Id.t option, t) Selection.t =
  Field.scalar "otherId" "ID" Field.named Id.jsont

(** A connection under an object that the root cannot fetch again: no \[_paged\] variant. *)
let children ?first ?after (sel : ('a, Types.thing_connection) Selection.t) : ('a option, t) Selection.t =
  Field.obj "children" "ThingConnection" Field.named
    ~args:
      [
        Field.opt "first" "Int" Scalar.small_int first;
        Field.opt "after" "String" Jsont.string after;
      ]
    sel
