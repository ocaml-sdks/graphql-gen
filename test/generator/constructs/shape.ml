(** The interface [Shape].

Something with sides. *)

open Graphql_select

type t = Types.shape

let sides : (int64, t) Selection.t =
  Field.scalar "sides" "uint64" Field.(non_null named) Scalar.int

include (
  struct
    let area ?unit () : (float option, t) Selection.t =
      Field.scalar "area" "float64" Field.named ~args:[ Field.opt "unit" "string" Jsont.string unit ] Jsont.number
  end :
    sig
      val area : ?unit:string -> unit -> (float option, t) Selection.t
      [@@ocaml.deprecated "Areas are approximate."]
    end)

(** [on_thing sel] is [sel] on the objects of type [Thing], and [None] on the others. *)
let on_thing (sel : ('a, Types.thing) Selection.t) : ('a option, t) Selection.t = Field.on "Thing" [ "Thing" ] sel
