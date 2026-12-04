(** The enum [IssueState].

The possible states of an issue.

{ul
 {- [`OPEN]: An issue that is still open}
 {- [`CLOSED]: An issue that has been closed}} *)

type t = Types.issue_state

let to_string : t -> string = function
  | `OPEN -> "OPEN"
  | `CLOSED -> "CLOSED"
  | `Unknown s -> s

let of_string : string -> t = function
  | "OPEN" -> `OPEN
  | "CLOSED" -> `CLOSED
  | s -> `Unknown s

let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"IssueState" ~dec:of_string ~enc:to_string Jsont.string))
