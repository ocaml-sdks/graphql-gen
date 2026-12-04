(** The root of mutations, [Mut].

The root of mutations. *)

open Graphql_select
include Graphql_select.Mutation

let rename ~(input : Types.rename_input) (sel : ('a, Types.thing) Selection.t) : ('a option, Types.mutation) Selection.t =
  Field.obj "rename" "Thing" Field.named ~args:[ Field.arg "input" "RenameInput!" Input.jsont input ] sel
