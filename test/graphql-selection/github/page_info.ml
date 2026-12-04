(** The object type [PageInfo].

Information about pagination in a connection. *)

open Graphql_select

type t = Types.page_info

(** When paginating forwards, the cursor to continue. *)
let end_cursor : (string option, t) Selection.t =
  Field.scalar "endCursor" "String" Field.named Jsont.string

(** When paginating forwards, are there more items? *)
let has_next_page : (bool, t) Selection.t =
  Field.scalar "hasNextPage" "Boolean" Field.(non_null named) Jsont.bool
