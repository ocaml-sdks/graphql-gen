(** The input object [ThingFilter].

A filter, which may nest. *)

open Graphql_select

type t = Types.thing_filter

(** [make ()] is the input object with the fields given. *)
let make ?date_geq ?and_ ?name ?kind ?sel ?limit () : t =
  Input.make
    [
      Input.opt "date_geq" Scalar.date date_geq;
      Input.opt "AND" (Jsont.list Input.jsont) (and_ : Types.thing_filter list option);
      Input.opt "name" Jsont.string name;
      Input.opt "kind" Kind.jsont kind;
      Input.opt "sel" Jsont.string sel;
      Input.opt "limit" Scalar.small_int limit;
    ]

(** [clear_date_geq t] is [t] with [date_geq] set to [null]. *)
let clear_date_geq (t : t) : t = Input.clear "date_geq" t

(** [clear_and_ t] is [t] with [AND] set to [null]. *)
let clear_and_ (t : t) : t = Input.clear "AND" t

(** [clear_name t] is [t] with [name] set to [null]. *)
let clear_name (t : t) : t = Input.clear "name" t

(** [clear_kind t] is [t] with [kind] set to [null]. *)
let clear_kind (t : t) : t = Input.clear "kind" t

(** [clear_sel t] is [t] with [sel] set to [null]. *)
let clear_sel (t : t) : t = Input.clear "sel" t

(** [clear_limit t] is [t] with [limit] set to [null]. *)
let clear_limit (t : t) : t = Input.clear "limit" t
