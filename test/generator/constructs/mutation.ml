(** The root of mutations, [Mut].

The root of mutations. *)

open Graphql_select
include Graphql_select.Mutation

let rename ~(input : Types.rename_input) (sel : ('a, Types.thing) Selection.t) : ('a option, Types.mutation) Selection.t =
  Field.obj "rename" "Thing" Field.named ~args:[ Field.arg "input" "RenameInput!" Input.jsont input ] sel

(** [in_context q] is [q] with the directive [@inContext] on its operation.

The context of the operation.

{ul
 {- [country]: The locale.}} *)
let in_context ?country ~label (q : 'a t) : 'a t =
  Field.directive "inContext" [ Field.opt "country" "Locale" Locale.jsont country; Field.arg "label" "String!" Jsont.string label ] q
