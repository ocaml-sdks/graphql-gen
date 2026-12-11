(** The input object [RenameInput]. *)

open Graphql_select

type t = Types.rename_input

(** [make ()] is the input object with the fields given.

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

(** [clear_note t] is [t] with [note] set to [null]. *)
let clear_note (t : t) : t = Input.clear "note" t

(** [clear_target t] is [t] with [target] set to [null]. *)
let clear_target (t : t) : t = Input.clear "target" t
