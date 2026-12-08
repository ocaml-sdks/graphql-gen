(** The object type [LabelConnection].

The connection type for Label. *)

open Graphql_select

type t = Types.label_connection
(* [nodes] and [pageInfo] are Connection's: [Connection.nodes], [Connection.page_info]. *)

(** Identifies the total count of items in the connection. *)
let total_count : (int, t) Selection.t =
  Field.scalar "totalCount" "Int" Field.(non_null named) Scalar.small_int
