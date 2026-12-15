(** The input object [RenameInput]. *)

open Graphql_select

type t = Types.rename_input

(** [make ()] is the input object with the fields given.

A field whose argument is not given is left out of the object. To send it as [null] instead, pass the object to the field's [clear_] function: [make ~id ~name () |> clear_note]. The two differ: a mutation that updates an object often keeps a value whose field is left out, and erases one whose field is [null].

{ul
 {- [target]: Another way to name the thing.}} *)
let make ~id ~name ?note ?target () : t =
  Input.make
    [
      Input.field "id" Id.jsont id;
      Input.field "name" Jsont.string name;
      Input.opt "note" Jsont.string note;
      Input.opt "target" Input.jsont (target : Types.thing_ref option);
    ]

(** [clear_note t] is [t] with the field [note] set to [null], whatever [make] gave it. This is not the same as leaving [~note] out of [make]: see {!make}. *)
let clear_note (t : t) : t = Input.clear "note" t

(** [clear_target t] is [t] with the field [target] set to [null], whatever [make] gave it. This is not the same as leaving [~target] out of [make]: see {!make}. *)
let clear_target (t : t) : t = Input.clear "target" t
