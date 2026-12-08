(** The root of queries, [Query].

The query root of GitHub's GraphQL interface. *)

open Graphql_select
include Graphql_select.Query

(** Fetches an object given its ID.

{ul
 {- [id]: ID of the object.}} *)
let node ~id (sel : ('a, Types.node) Selection.t) : ('a option, Types.query) Selection.t =
  Field.obj "node" "Node" Field.named ~args:[ Field.arg "id" "ID!" Id.jsont id ] sel

(** Lookup nodes by a list of IDs.

{ul
 {- [ids]: The list of node IDs.}} *)
let nodes ~ids (sel : ('a, Types.node) Selection.t) : ('a option list, Types.query) Selection.t =
  Field.obj "nodes" "Node" Field.(non_null (list named)) ~args:[ Field.arg "ids" "[ID!]!" (Jsont.list Id.jsont) ids ] sel

(** The client's rate limit information.

{ul
 {- [dry_run]: If true, calculate the cost for the query without evaluating it}} *)
let rate_limit ?dry_run (sel : ('a, Types.rate_limit) Selection.t) : ('a option, Types.query) Selection.t =
  Field.obj "rateLimit" "RateLimit" Field.named ~args:[ Field.opt "dryRun" "Boolean" Jsont.bool dry_run ] sel

(** Lookup a given repository by the owner and repository name.

{ul
 {- [owner]: The login field of a user or organization}
 {- [name]: The name of the repository}
 {- [follow_renames]: Follow repository renames. If disabled, a repository referenced by its old name will return an error.}} *)
let repository ~owner ~name ?follow_renames (sel : ('a, Types.repository) Selection.t) : ('a option, Types.query) Selection.t =
  Field.obj "repository" "Repository" Field.named
    ~args:
      [
        Field.arg "owner" "String!" Jsont.string owner;
        Field.arg "name" "String!" Jsont.string name;
        Field.opt "followRenames" "Boolean" Jsont.bool follow_renames;
      ]
    sel

(** Perform a search across resources, returning a maximum of 1,000 results.

{ul
 {- [after]: Returns the elements in the list that come after the specified cursor.}
 {- [before]: Returns the elements in the list that come before the specified cursor.}
 {- [first]: Returns the first {e n} elements from the list.}
 {- [last]: Returns the last {e n} elements from the list.}
 {- [query]: The search string to look for. GitHub search syntax is supported. For more information, see "{{:https://docs.github.com/search-github/searching-on-github} Searching on GitHub}," "{{:https://docs.github.com/search-github/getting-started-with-searching-on-github/understanding-the-search-syntax} Understanding the search syntax}," and "{{:https://docs.github.com/search-github/getting-started-with-searching-on-github/sorting-search-results} Sorting search results}."}
 {- [type_]: The types of search items to search within.}} *)
let search ?after ?before ?first ?last ~query ~type_ (sel : ('a, Types.search_result_item_connection) Selection.t) : ('a, Types.query) Selection.t =
  Field.obj "search" "SearchResultItemConnection" Field.(non_null named)
    ~args:
      [
        Field.opt "after" "String" Jsont.string after;
        Field.opt "before" "String" Jsont.string before;
        Field.opt "first" "Int" Scalar.small_int first;
        Field.opt "last" "Int" Scalar.small_int last;
        Field.arg "query" "String!" Jsont.string query;
        Field.arg "type" "SearchType!" Search_type.jsont type_;
      ]
    sel

(** The currently authenticated user. *)
let viewer (sel : ('a, Types.user) Selection.t) : ('a, Types.query) Selection.t =
  Field.obj "viewer" "User" Field.(non_null named) sel

(** [search] page by page: the page after the cursor [after], with the query that gets the next one. See {!Graphql_select.Page}.

{ul
 {- [after]: Returns the elements in the list that come after the specified cursor.}
 {- [first]: Returns the first {e n} elements from the list.}
 {- [query]: The search string to look for. GitHub search syntax is supported. For more information, see "{{:https://docs.github.com/search-github/searching-on-github} Searching on GitHub}," "{{:https://docs.github.com/search-github/getting-started-with-searching-on-github/understanding-the-search-syntax} Understanding the search syntax}," and "{{:https://docs.github.com/search-github/getting-started-with-searching-on-github/sorting-search-results} Sorting search results}."}
 {- [type_]: The types of search items to search within.}} *)
let search_paged ?after ?first ~query ~type_ (sel : ('a, Types.search_result_item) Selection.t) : ('a Page.t, Types.query) Selection.t =
  Page.root (fun after -> search ?after ?first ~query ~type_ (Connection.page sel)) after
