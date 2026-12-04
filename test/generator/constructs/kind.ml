(** The enum [Kind].

Lower-case values, and one named Unknown.

{ul
 {- [`LARGE]: Large ones.}} *)

type t = Types.kind

let to_string : t -> string = function
  | `Small -> "small"
  | `LARGE -> "LARGE"
  | `Unknown_2 -> "Unknown"
  | `Date_ASC -> "date_ASC"
  | `OLD -> "OLD"
  | `Unknown s -> s

let of_string : string -> t = function
  | "small" -> `Small
  | "LARGE" -> `LARGE
  | "Unknown" -> `Unknown_2
  | "date_ASC" -> `Date_ASC
  | "OLD" -> `OLD
  | s -> `Unknown s

let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"Kind" ~dec:of_string ~enc:to_string Jsont.string))
