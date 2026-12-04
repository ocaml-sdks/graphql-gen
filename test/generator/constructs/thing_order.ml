(** The enum [ThingOrder]. *)

type t = Types.thing_order

let to_string : t -> string = function
  | `Date_ASC -> "date_ASC"
  | `Date_DESC -> "date_DESC"
  | `Unknown s -> s

let of_string : string -> t = function
  | "date_ASC" -> `Date_ASC
  | "date_DESC" -> `Date_DESC
  | s -> `Unknown s

let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"ThingOrder" ~dec:of_string ~enc:to_string Jsont.string))
