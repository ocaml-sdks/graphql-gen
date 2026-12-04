(** The input object [RenameInput]. *)

open Graphql_select

type t = Types.rename_input

(** [make ()] is the input object with the fields given. *)
let make ~id ~name ?note () : t =
  Input.make
    [
      Input.field "id" Id.jsont id;
      Input.field "name" Jsont.string name;
      Input.opt "note" Jsont.string note;
    ]

(** [clear_note t] is [t] with [note] set to [null]. *)
let clear_note (t : t) : t = Input.clear "note" t
