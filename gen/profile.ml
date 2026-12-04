(* What differs between GraphQL APIs: how their custom scalars map to OCaml
   types, and which integer arguments are small enough for an [int]. *)

type scalar = {
  typ : string;  (** The OCaml type, such as ["Ptime.t"]. *)
  codec : string;  (** Its codec, such as ["Scalar.date_time"]. *)
}

type t = {
  name : string;
  scalars : (string * scalar) list;
      (** Custom scalars that map to existing types. Each of the others
          gets a type of its own, a string: [type uri = Uri of string]. *)
  small_args : string list;
      (** Arguments that are small by nature, such as [first]: an [int]
          rather than an [int64], when their type is in [small_scalars]. *)
  small_scalars : string list;
}

let scalar typ codec = { typ; codec }
let date_time = scalar "Ptime.t" "Scalar.date_time"
let date = scalar "Ptime.date" "Scalar.date"
let json = scalar "Jsont.json" "Jsont.json"
let int64 = scalar "int64" "Scalar.int"
let int = scalar "int" "Jsont.int"
let float = scalar "float" "Jsont.number"
let default = { name = "default"; scalars = []; small_args = [ "first"; "last" ]; small_scalars = [ "Int" ] }

(* GitHub's DateTime, PreciseDateTime and GitTimestamp are dates and times;
   BigInt comes as a string; CustomPropertyValue is a string or a list of
   strings, and _Any anything. *)
let github =
  {
    default with
    name = "github";
    scalars =
      [
        ("DateTime", date_time);
        ("PreciseDateTime", date_time);
        ("GitTimestamp", date_time);
        ("Date", date);
        ("BigInt", scalar "int64" "Scalar.big_int");
        ("CustomPropertyValue", json);
        ("_Any", json);
      ];
  }

(* Cloudflare's GraphQL Analytics API names its scalars after Go's types,
   and sends integers as JSON numbers. A [limit] is small. *)
let cloudflare =
  {
    name = "cloudflare";
    scalars =
      [
        ("string", scalar "string" "Jsont.string");
        ("bytes", scalar "string" "Jsont.string");
        ("bool", scalar "bool" "Jsont.bool");
        ("float32", float);
        ("float64", float);
        ("int8", int);
        ("int16", int);
        ("uint8", int);
        ("uint16", int);
        ("int32", int64);
        ("uint32", int64);
        ("int64", int64);
        ("uint64", int64);
        ("Date", date);
        ("Time", date_time);
      ];
    small_args = [ "first"; "last"; "limit" ];
    small_scalars = [ "Int"; "uint64" ];
  }

let all = [ default; github; cloudflare ]
let find name = List.find_opt (fun p -> p.name = name) all
