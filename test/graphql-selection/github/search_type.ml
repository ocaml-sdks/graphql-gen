(** The enum [SearchType].

Represents the individual results of a search.

{ul
 {- [`ISSUE]: Returns results matching issues in repositories.}
 {- [`ISSUE_ADVANCED]: Returns results matching issues in repositories.}
 {- [`ISSUE_SEMANTIC]: Returns results matching issues using semantic search.}
 {- [`ISSUE_HYBRID]: Returns results matching issues using hybrid (lexical + semantic) search.}
 {- [`REPOSITORY]: Returns results matching repositories.}
 {- [`USER]: Returns results matching users and organizations on GitHub.}
 {- [`DISCUSSION]: Returns matching discussions in repositories.}} *)

type t = Types.search_type

let to_string : t -> string = function
  | `ISSUE -> "ISSUE"
  | `ISSUE_ADVANCED -> "ISSUE_ADVANCED"
  | `ISSUE_SEMANTIC -> "ISSUE_SEMANTIC"
  | `ISSUE_HYBRID -> "ISSUE_HYBRID"
  | `REPOSITORY -> "REPOSITORY"
  | `USER -> "USER"
  | `DISCUSSION -> "DISCUSSION"
  | `Unknown s -> s

let of_string : string -> t = function
  | "ISSUE" -> `ISSUE
  | "ISSUE_ADVANCED" -> `ISSUE_ADVANCED
  | "ISSUE_SEMANTIC" -> `ISSUE_SEMANTIC
  | "ISSUE_HYBRID" -> `ISSUE_HYBRID
  | "REPOSITORY" -> `REPOSITORY
  | "USER" -> `USER
  | "DISCUSSION" -> `DISCUSSION
  | s -> `Unknown s

let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"SearchType" ~dec:of_string ~enc:to_string Jsont.string))
