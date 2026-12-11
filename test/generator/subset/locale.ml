(** The enum [Locale].

A locale, which only a directive takes. *)

type t = Types.locale

let to_string : t -> string = function
  | `EN -> "EN"
  | `FR -> "FR"
  | `Unknown s -> s

let of_string : string -> t = function
  | "EN" -> `EN
  | "FR" -> `FR
  | s -> `Unknown s

let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"Locale" ~dec:of_string ~enc:to_string Jsont.string))
