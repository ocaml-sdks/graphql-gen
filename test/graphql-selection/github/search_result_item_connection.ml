(** The object type [SearchResultItemConnection].

A list of results that matched against a search query. Regardless of the number of matches, a maximum of 1,000 results will be available across all types, potentially split across many pages. *)

open Graphql_select

type t = Types.search_result_item_connection
(* [nodes] and [pageInfo] are Connection's: [Connection.nodes], [Connection.page_info]. *)

(** The total number of issues that matched the search query. Regardless of the total number of matches, a maximum of 1,000 results will be available across all types. *)
let issue_count : (int, t) Selection.t =
  Field.scalar "issueCount" "Int" Field.(non_null named) Scalar.small_int

(** The total number of repositories that matched the search query. Regardless of the total number of matches, a maximum of 1,000 results will be available across all types. *)
let repository_count : (int, t) Selection.t =
  Field.scalar "repositoryCount" "Int" Field.(non_null named) Scalar.small_int
