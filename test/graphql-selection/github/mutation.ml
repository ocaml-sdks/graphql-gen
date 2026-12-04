(** The root of mutations, [Mutation].

The root query for implementing GraphQL mutations. *)

open Graphql_select
include Graphql_select.Mutation

(** Adds a star to a Starrable.

{ul
 {- [input]: Parameters for AddStar}} *)
let add_star ~(input : Types.add_star_input) (sel : ('a, Types.add_star_payload) Selection.t) : ('a option, Types.mutation) Selection.t =
  Field.obj "addStar" "AddStarPayload" Field.named ~args:[ Field.arg "input" "AddStarInput!" Input.jsont input ] sel
