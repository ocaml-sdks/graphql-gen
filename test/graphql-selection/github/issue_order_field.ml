(** The enum [IssueOrderField].

Properties by which issue connections can be ordered.

{ul
 {- [`CREATED_AT]: Order issues by creation time}
 {- [`UPDATED_AT]: Order issues by update time}
 {- [`COMMENTS]: Order issues by comment count}} *)

type t = Types.issue_order_field

let to_string : t -> string = function
  | `CREATED_AT -> "CREATED_AT"
  | `UPDATED_AT -> "UPDATED_AT"
  | `COMMENTS -> "COMMENTS"
  | `Unknown s -> s

let of_string : string -> t = function
  | "CREATED_AT" -> `CREATED_AT
  | "UPDATED_AT" -> `UPDATED_AT
  | "COMMENTS" -> `COMMENTS
  | s -> `Unknown s

let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"IssueOrderField" ~dec:of_string ~enc:to_string Jsont.string))
