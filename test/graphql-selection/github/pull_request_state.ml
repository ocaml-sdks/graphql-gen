(** The enum [PullRequestState].

The possible states of a pull request.

{ul
 {- [`OPEN]: A pull request that is still open.}
 {- [`CLOSED]: A pull request that has been closed without being merged.}
 {- [`MERGED]: A pull request that has been closed by being merged.}} *)

type t = Types.pull_request_state

let to_string : t -> string = function
  | `OPEN -> "OPEN"
  | `CLOSED -> "CLOSED"
  | `MERGED -> "MERGED"
  | `Unknown s -> s

let of_string : string -> t = function
  | "OPEN" -> `OPEN
  | "CLOSED" -> `CLOSED
  | "MERGED" -> `MERGED
  | s -> `Unknown s

let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"PullRequestState" ~dec:of_string ~enc:to_string Jsont.string))
