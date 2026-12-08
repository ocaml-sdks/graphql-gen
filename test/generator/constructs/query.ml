(** The root of queries, [Root].

The root of queries, named otherwise than Query. *)

open Graphql_select
include Graphql_select.Query

(** A field named as a function of Graphql_select.Query. *)
let request_2 : (string option, Types.query) Selection.t =
  Field.scalar "request" "string" Field.named Jsont.string

let thing ~id (sel : ('a, Types.thing) Selection.t) : ('a option, Types.query) Selection.t =
  Field.obj "thing" "Thing" Field.named ~args:[ Field.arg "id" "ID!" Id.jsont id ] sel

(** Things, filtered and sorted.

{ul
 {- [limit]: At most this many things.}} *)
let things ~limit ~(filter : Types.thing_filter) ?order_by (sel : ('a, Types.thing) Selection.t) : ('a list, Types.query) Selection.t =
  Field.obj "things" "Thing" Field.(non_null (list (non_null named)))
    ~args:
      [
        Field.arg "limit" "uint64!" Scalar.small_int limit;
        Field.arg "filter" "ThingFilter!" Input.jsont filter;
        Field.opt "orderBy" "[ThingOrder!]" (Jsont.list Thing_order.jsont) order_by;
      ]
    sel

let search ~text ?type_ (sel : ('a, Types.search_result) Selection.t) : ('a option list option, Types.query) Selection.t =
  Field.obj "search" "SearchResult" Field.(list named)
    ~args:
      [
        Field.arg "text" "string!" Jsont.string text;
        Field.opt "type" "Kind" Kind.jsont type_;
      ]
    sel

(** Lists of lists, nullable at every level. *)
let matrix : (int64 option list option list option, Types.query) Selection.t =
  Field.scalar "matrix" "uint64" Field.(list (list named)) Scalar.int

(** A scalar field with a required argument only. *)
let count ~since : (int64, Types.query) Selection.t =
  Field.scalar "count" "uint64" Field.(non_null named) ~args:[ Field.arg "since" "Date!" Scalar.date since ] Scalar.int

include (
  struct
    let old : (string option, Types.query) Selection.t =
      Field.scalar "old" "string" Field.named Jsont.string
  end :
    sig
      val old : (string option, Types.query) Selection.t
      [@@ocaml.deprecated "Use thing."]
    end)

let shape ~sides (sel : ('a, Types.shape) Selection.t) : ('a option, Types.query) Selection.t =
  Field.obj "shape" "Shape" Field.named ~args:[ Field.arg "sides" "uint64!" Scalar.int sides ] sel
