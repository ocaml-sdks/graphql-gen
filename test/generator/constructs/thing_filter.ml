(** The input object [ThingFilter].

A filter, which may nest. *)

open Graphql_select

type t = Types.thing_filter

(** [make ()] is the input object with the fields given.

A field whose argument is not given is left out of the object. To send it as [null] instead, pass the object to the field's [clear_] function: [make () |> clear_date_geq]. The two differ: a mutation that updates an object often keeps a value whose field is left out, and erases one whose field is [null]. *)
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

(** [clear_date_geq t] is [t] with the field [date_geq] set to [null], whatever [make] gave it. This is not the same as leaving [~date_geq] out of [make]: see {!make}. *)
let clear_date_geq (t : t) : t = Input.clear "date_geq" t

(** [clear_and_ t] is [t] with the field [AND] set to [null], whatever [make] gave it. This is not the same as leaving [~and_] out of [make]: see {!make}. *)
let clear_and_ (t : t) : t = Input.clear "AND" t

(** [clear_name t] is [t] with the field [name] set to [null], whatever [make] gave it. This is not the same as leaving [~name] out of [make]: see {!make}. *)
let clear_name (t : t) : t = Input.clear "name" t

(** [clear_kind t] is [t] with the field [kind] set to [null], whatever [make] gave it. This is not the same as leaving [~kind] out of [make]: see {!make}. *)
let clear_kind (t : t) : t = Input.clear "kind" t

(** [clear_sel t] is [t] with the field [sel] set to [null], whatever [make] gave it. This is not the same as leaving [~sel] out of [make]: see {!make}. *)
let clear_sel (t : t) : t = Input.clear "sel" t

(** [clear_limit t] is [t] with the field [limit] set to [null], whatever [make] gave it. This is not the same as leaving [~limit] out of [make]: see {!make}. *)
let clear_limit (t : t) : t = Input.clear "limit" t
