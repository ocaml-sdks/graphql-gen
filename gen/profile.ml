(* What differs between GraphQL APIs: how their custom scalars map to OCaml
   types, and which integers are small enough for an [int]. *)

type scalar = {
  typ : string;  (** The OCaml type, such as ["Ptime.t"]. *)
  codec : string;  (** Its codec, such as ["Scalar.date_time"]. *)
}

type t = {
  name : string;
  scalars : (string * scalar) list;
      (** Custom scalars that map to existing types. Each of the others
          gets a type of its own, a string: [type uri = Uri of string]. *)
  small : string -> bool;
      (** The arguments, input fields and fields that are small by nature,
          by name, such as [first]: an [int] rather than an [int64], when
          their type is in [small_scalars]. *)
  small_scalars : string list;
  filters : bool;
      (** Whether input objects that compare columns, as Cloudflare's
          filters ([date], [date_geq], [date_in], ...), get a column per
          field ([Graphql_select.Filter]) rather than an argument of [make]
          per comparison. *)
}

let scalar typ codec = { typ; codec }
let date_time = scalar "Ptime.t" "Scalar.date_time"
let date = scalar "Ptime.date" "Scalar.date"
let json = scalar "Jsont.json" "Jsont.json"
let int64 = scalar "int64" "Scalar.int"
let int = scalar "int" "Jsont.int"
let float = scalar "float" "Jsont.number"

let default =
  {
    name = "default";
    scalars = [];
    small = (fun n -> n = "first" || n = "last");
    small_scalars = [ "Int" ];
    filters = false;
  }

(* GitHub's DateTime, PreciseDateTime and GitTimestamp are dates and times;
   BigInt comes as a string; CustomPropertyValue is a string or a list of
   strings, and _Any anything. Its integers are small, such as an issue's
   [number] or a [totalCount], except ids, sizes in bytes and amounts in
   cents, which may pass 2{^30}, the largest [int] in WebAssembly. *)
let github_large n =
  String.ends_with ~suffix:"Id" n
  || String.ends_with ~suffix:"InCents" n
  || List.mem n
       [
         "size";
         "totalSize";
         "byteSize";
         "diskUsage";
         "totalDiskUsage";
         "maxFileSize";
       ]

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
    small = (fun n -> not (github_large n));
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
    small = (fun n -> List.mem n [ "first"; "last"; "limit" ]);
    small_scalars = [ "Int"; "uint64" ];
    filters = true;
  }

(* Shopify's Admin API sends dates and times in ISO 8601, and its BigInt
   as a string. Its Int is 32 bits, and holds quantities, counts,
   positions and sizes in pixels: small. Money, Decimal and UnsignedInt64
   are strings of digits, with more precision or range than a number:
   they get types of their own. *)
let shopify =
  {
    name = "shopify";
    scalars =
      [
        ("DateTime", date_time);
        ("Date", date);
        ("BigInt", scalar "int64" "Scalar.big_int");
        ("JSON", json);
      ];
    small = (fun _ -> true);
    small_scalars = [ "Int" ];
    filters = false;
  }

let all = [ default; github; cloudflare; shopify ]
let find name = List.find_opt (fun p -> p.name = name) all
