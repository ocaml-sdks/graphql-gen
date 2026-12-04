(** The scalar [Url].

A URL, a custom scalar that the profile does not map. *)

type t = Types.url = Url of string [@@unboxed]

let of_string s = Url s
let to_string (Url s) = s
let jsont : t Jsont.t = Jsont.rec' (lazy (Jsont.map ~kind:"Url" ~dec:of_string ~enc:to_string Jsont.string))
