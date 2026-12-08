(** The object type [PageInfo]. *)

open Graphql_select

type t = Types.page_info

let has_next_page : (bool, t) Selection.t =
  Field.scalar "hasNextPage" "Boolean" Field.(non_null named) Jsont.bool

let end_cursor : (string option, t) Selection.t =
  Field.scalar "endCursor" "String" Field.named Jsont.string
