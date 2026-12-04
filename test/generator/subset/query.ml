(** The root of queries, [Root].

The root of queries, named otherwise than Query. *)

open Graphql_select
include Graphql_select.Query

let search ~text ?type_ (sel : ('a, Types.search_result) Selection.t) : ('a option list option, Types.query) Selection.t =
  Field.obj "search" "SearchResult" Field.(list named)
    ~args:
      [
        Field.arg "text" "string!" Jsont.string text;
        Field.opt "type" "Kind" Kind.jsont type_;
      ]
    sel

(** A scalar field with a required argument only. *)
let count ~since : (int64, Types.query) Selection.t =
  Field.scalar "count" "uint64" Field.(non_null named) ~args:[ Field.arg "since" "Date!" Scalar.date since ] Scalar.int

let shape ~sides (sel : ('a, Types.shape) Selection.t) : ('a option, Types.query) Selection.t =
  Field.obj "shape" "Shape" Field.named ~args:[ Field.arg "sides" "uint64!" Scalar.int sides ] sel
