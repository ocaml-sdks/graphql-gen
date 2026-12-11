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
        Field.opt "orderBy" "[ThingOrder!]" (Jsont.list Order.jsont) order_by;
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

(** A connection under the root, which may be null. *)
let all_things ?first ?after ?before ?last (sel : ('a, Types.thing_connection) Selection.t) : ('a option, Types.query) Selection.t =
  Field.obj "allThings" "ThingConnection" Field.named
    ~args:
      [
        Field.opt "first" "Int" Scalar.small_int first;
        Field.opt "after" "String" Jsont.string after;
        Field.opt "before" "String" Jsont.string before;
        Field.opt "last" "Int" Scalar.small_int last;
      ]
    sel

include (
  struct
    let old_things ?first ?after (sel : ('a, Types.thing_connection) Selection.t) : ('a, Types.query) Selection.t =
      Field.obj "oldThings" "ThingConnection" Field.(non_null named)
        ~args:
          [
            Field.opt "first" "Int" Scalar.small_int first;
            Field.opt "after" "String" Jsont.string after;
          ]
        sel
  end :
    sig
      val old_things : ?first:int -> ?after:string -> ('a, Types.thing_connection) Selection.t -> ('a, Types.query) Selection.t
      [@@ocaml.deprecated "Use allThings."]
    end)

(** The names of the events that the filter keeps. *)
let events ~(filter : Types.event_filter) : (string option list option, Types.query) Selection.t =
  Field.scalar "events" "string" Field.(list named) ~args:[ Field.arg "filter" "EventFilter!" Input.jsont filter ] Jsont.string

(** A thing, by a key. *)
let thing_by ~(ref : Types.thing_ref) (sel : ('a, Types.thing) Selection.t) : ('a option, Types.query) Selection.t =
  Field.obj "thingBy" "Thing" Field.named ~args:[ Field.arg "ref" "ThingRef!" Input.jsont ref ] sel

(** [all_things] page by page: the page after the cursor [after], with the query that gets the next one. See {!Page}. *)
let all_things_paged ?first ?after (sel : ('a, Types.thing) Selection.t) : ('a Page.t, Types.query) Selection.t =
  Page.root (fun after -> Connection.or_empty (all_things ?first ?after (Connection.page sel))) after

(** [in_context q] is [q] with the directive [@inContext] on its operation.

The context of the operation.

{ul
 {- [country]: The locale.}} *)
let in_context ?country ~label (q : 'a t) : 'a t =
  Field.directive "inContext" [ Field.opt "country" "Locale" Locale.jsont country; Field.arg "label" "String!" Jsont.string label ] q

(** [thing_2 q] is [q] with the directive [@thing] on its operation.

A directive named as a field of the root. *)
let thing_2 (q : 'a t) : 'a t =
  Field.directive "thing" [] q
