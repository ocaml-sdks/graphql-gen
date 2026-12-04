(** The enum [OrderDirection].

Possible directions in which to order a list of items when provided an [orderBy] argument.

{ul
 {- [`ASC]: Specifies an ascending order for a given [orderBy] argument.}
 {- [`DESC]: Specifies a descending order for a given [orderBy] argument.}} *)

type t = Types.order_direction

let to_string : t -> string = function
  | `ASC -> "ASC"
  | `DESC -> "DESC"
  | `Unknown s -> s

let of_string : string -> t = function
  | "ASC" -> `ASC
  | "DESC" -> `DESC
  | s -> `Unknown s

let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"OrderDirection" ~dec:of_string ~enc:to_string Jsont.string))
