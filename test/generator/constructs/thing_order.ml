(** The enum [ThingOrder]: [Order.asc c] and [Order.desc c] for each column [c], from the library's [Order]. *)

open Graphql_select

type t = Types.thing_order

let date : [ `ThingOrder ] Order.column = Order.column "date"
