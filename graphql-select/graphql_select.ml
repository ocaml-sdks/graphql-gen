(* Typed GraphQL selections: see the interface.

   A selection is an ordered list of nodes (fields, [__typename], type
   conditions) and a decoder. The printer resolves the nodes of a
   document (merging, aliases, variables) into a tree of response keys
   aligned with them ([res]), which the decoders read: a selection's
   decoder takes the array of its parent's resolutions and the offset of
   its own first node. *)

(* GraphQL's wire types and codecs. *)
module Response = struct
  type location = { line : int; column : int }
  type path_item = Field of string | Index of int

  type error = {
    message : string;
    path : path_item list;
    locations : location list;
    extensions : Jsont.json option;
    type_ : string option;
  }

  type 'a reply = {
    data : 'a option;
    errors : error list;
    extensions : Jsont.json option;
  }

  type t = Jsont.json reply

  let location_jsont =
    Jsont.Object.map ~kind:"location" (fun line column -> { line; column })
    |> Jsont.Object.mem "line" Jsont.int ~dec_absent:0 ~enc:(fun l -> l.line)
    |> Jsont.Object.mem "column" Jsont.int ~dec_absent:0 ~enc:(fun l ->
        l.column)
    |> Jsont.Object.skip_unknown |> Jsont.Object.finish

  let path_item_jsont =
    let field =
      Jsont.map ~kind:"path item" ~dec:(fun s -> Field s) Jsont.string
    in
    let index = Jsont.map ~kind:"path item" ~dec:(fun i -> Index i) Jsont.int in
    Jsont.any ~kind:"path item" ~dec_string:field ~dec_number:index
      ~enc:(function
        | Field _ ->
            Jsont.map
              ~enc:(function Field s -> s | Index i -> string_of_int i)
              Jsont.string
        | Index _ ->
            Jsont.map ~enc:(function Index i -> i | Field _ -> 0) Jsont.int)
      ()

  (* Lenient: absent or null lists are empty. *)
  let list t =
    Jsont.map ~dec:(Option.value ~default:[]) ~enc:Option.some
      (Jsont.option (Jsont.list t))

  let error_jsont =
    Jsont.Object.map ~kind:"GraphQL error"
      (fun message type_ path locations extensions ->
        {
          message;
          type_ = Option.join type_;
          path;
          locations;
          extensions = Option.join extensions;
        })
    |> Jsont.Object.mem "message" Jsont.string ~dec_absent:"" ~enc:(fun e ->
        e.message)
    |> Jsont.Object.opt_mem "type" (Jsont.option Jsont.string) ~enc:(fun e ->
        Some e.type_)
    |> Jsont.Object.mem "path" (list path_item_jsont) ~dec_absent:[]
         ~enc:(fun e -> e.path)
    |> Jsont.Object.mem "locations" (list location_jsont) ~dec_absent:[]
         ~enc:(fun e -> e.locations)
    |> Jsont.Object.opt_mem "extensions" (Jsont.option Jsont.json)
         ~enc:(fun (e : error) -> Some e.extensions)
    |> Jsont.Object.skip_unknown |> Jsont.Object.finish

  let errors_jsont =
    Jsont.Object.map ~kind:"GraphQL response" Fun.id
    |> Jsont.Object.mem "errors" (list error_jsont) ~dec_absent:[] ~enc:Fun.id
    |> Jsont.Object.skip_unknown |> Jsont.Object.finish

  let reply_jsont data =
    Jsont.Object.map ~kind:"GraphQL response" (fun data errors extensions ->
        { data = Option.join data; errors; extensions = Option.join extensions })
    |> Jsont.Object.opt_mem "data" (Jsont.option data) ~enc:(fun r ->
        Some r.data)
    |> Jsont.Object.mem "errors" (list error_jsont) ~dec_absent:[]
         ~enc:(fun r -> r.errors)
    |> Jsont.Object.opt_mem "extensions" (Jsont.option Jsont.json)
         ~enc:(fun r -> Some r.extensions)
    |> Jsont.Object.skip_unknown |> Jsont.Object.finish

  let path_to_string path =
    String.concat "."
      (List.map (function Field f -> f | Index i -> string_of_int i) path)

  let code (e : error) =
    let ext =
      match e.extensions with
      | Some (Object (mems, _)) -> (
          match Jsont.Json.find_mem "code" mems with
          | Some (_, String (c, _)) -> Some c
          | _ -> None)
      | _ -> None
    in
    match ext with Some _ -> ext | None -> e.type_

  let pp_error ppf e =
    Format.fprintf ppf "%s%s%s" e.message
      (match code e with Some k -> " (" ^ k ^ ")" | None -> "")
      (match e.path with [] -> "" | p -> " at " ^ path_to_string p)
end

module G = Response

type path = G.path_item list
type query
type mutation
type (+'node, +'self) connection

let path_to_string = G.path_to_string

module Error = struct
  type t =
    [ `Rejected of G.error list
    | `Field of path * G.error list
    | `Null of path
    | `Decode of path * string ]

  let errors : t -> _ = function
    | `Rejected l | `Field (_, l) -> l
    | `Null _ | `Decode _ -> []

  let at = function [] -> "" | p -> " at " ^ path_to_string p

  let pp_errors ppf l =
    Format.pp_print_list
      ~pp_sep:(fun ppf () -> Format.fprintf ppf ";@ ")
      G.pp_error ppf l

  let pp ppf : t -> unit = function
    | `Rejected l -> Format.fprintf ppf "@[<hov 2>rejected:@ %a@]" pp_errors l
    | `Field ([], errors) ->
        Format.fprintf ppf "@[<hov 2>errors:@ %a@]" pp_errors errors
    | `Field (path, errors) ->
        Format.fprintf ppf "@[<hov 2>null%s:@ %a@]" (at path) pp_errors errors
    | `Null path -> Format.fprintf ppf "null%s" (at path)
    | `Decode (path, message) ->
        Format.fprintf ppf "cannot decode%s: %s" (at path) message
end

exception Fail of Error.t

(* A jsont error on one line, in plain text: jsont adds ANSI escapes
   (colours) to its messages when TERM is set and NO_COLOR is not, and
   under js_of_ocaml; messages here must read the same everywhere. As
   openapi-runtime's json_error. *)
let plain s =
  let b = Buffer.create (String.length s) in
  let n = String.length s in
  let rec go i =
    if i < n then
      if s.[i] = '\027' && i + 1 < n && s.[i + 1] = '[' then (
        let j = ref (i + 2) in
        while !j < n && not (s.[!j] >= '@' && s.[!j] <= '~') do
          incr j
        done;
        go (!j + 1))
      else (
        Buffer.add_char b s.[i];
        go (i + 1))
  in
  go 0;
  Buffer.contents b

let json_error ((context, _, kind) : Jsont.Error.t) =
  let path =
    String.concat ""
      (List.map
         (fun (_, (i : Jsont.Path.index)) ->
           match i with
           | Mem (n, _) -> "." ^ n
           | Nth (k, _) -> Printf.sprintf "[%d]" k)
         context)
  in
  let msg =
    String.map
      (function '\n' -> ' ' | c -> c)
      (plain (Jsont.Error.kind_to_string kind))
  in
  if path = "" then msg else Printf.sprintf "%s (at %s)" msg path

(* graphql-gen's codecs are built when first used: a [Jsont.rec'] of a
   lazy value. When another domain or thread is building the same codec,
   [Lazy.force] raises [Lazy.Undefined]. Decoding and encoding have no
   effects, so [f] runs again until that build is over. A codec whose build
   needs itself raises [Lazy.Undefined] however long it waits: after a
   second of processor time, the exception goes up. As openapi-runtime's
   Tagged.protect. *)
let first_use f =
  let rec again since =
    match f () with
    | v -> v
    | exception Lazy.Undefined when Sys.time () -. since < 1. -> again since
  in
  match f () with v -> v | exception Lazy.Undefined -> again (Sys.time ())

(* The AST. *)

(* A field's argument as the program gives it ([None] leaves it out), and
   as the query writes it. *)
type field_arg = { name : string; typ : string; value : Jsont.json option }
type arg = { a_name : string; a_type : string; a_value : Jsont.json }

type node =
  | Fld of fld
  | Typename
  | Cond of string * string list * node list  (** [... on T { ... }] *)

(* The arguments and the type name of a field are put in their query form
   when the query is built ([resolve]), not when the field is: a field
   without arguments is then made of allocations only, which js_of_ocaml's
   and wasm_of_ocaml's dead code elimination drops when the program does
   not use it. *)
and fld = {
  name : string;
  args : field_arg list;
  tname : string;
  wrap : string -> string;
  sub : node list option;
}

(* Resolutions: the response key of each field, aligned with the nodes
   (the sub-selection's, for a field; the fragment's, for a type
   condition). *)
type res = Key of string * res array | Frag of res array

(* A directive of the operation, such as Shopify's
   [@inContext(country: $country)]: its arguments are variables, as a
   field's. *)
type directive = { d_name : string; d_args : arg list }

(* An object's members: small objects stay lists; larger ones use a hash
   table so decoding big root batches stays O(N) instead of O(N^2). *)
type obj = List of Jsont.object' | Table of (string, Jsont.json) Hashtbl.t

let of_object (mems : Jsont.object') =
  let rec longer_than n = function
    | [] -> false
    | _ :: l -> n <= 0 || longer_than (n - 1) l
  in
  if longer_than 16 mems then (
    let t = Hashtbl.create (List.length mems) in
    List.iter (fun ((n, _), v) -> Hashtbl.replace t n v) mems;
    Table t)
  else List mems

(* The errors of a reply, those already attributed to a [null], and the
   directives of the operation, which the queries of the next pages keep. *)
type env = { errors : G.error array; used : bool array; dirs : directive list }
type 'a dec = env -> G.path_item list -> obj -> res array -> int -> 'a
(* [dec env rpath obj rs off]: [rpath] is the object's path, reversed,
   [obj] its members, [rs.(off)...] the resolutions of the selection's
   nodes. *)

let rec strip_prefix p l =
  match (p, l) with
  | [], rest -> Some rest
  | x :: p, y :: l when x = y -> strip_prefix p l
  | _ -> None

let is_prefix p l = strip_prefix p l <> None
let rec strip_indices = function G.Index _ :: l -> strip_indices l | l -> l

(* Whether a response path suffix [tail] leads into one of the resolutions
   [rs.(off .. off + len - 1)], so that a caught failure claims sibling
   errors under the caught selection without claiming errors under an
   uncaught selection merged on the same ancestor. *)
let rec res_owns rs off len tail =
  let rec go i =
    if i >= off + len then false
    else
      let hit =
        match rs.(i) with
        | Frag c -> res_owns c 0 (Array.length c) tail
        | Key (k, c) -> (
            match tail with
            | G.Field k' :: rest when k' = k -> (
                match strip_indices rest with
                | [] -> true
                | sub -> Array.length c > 0 && res_owns c 0 (Array.length c) sub
                )
            | _ -> false)
      in
      hit || go (i + 1)
  in
  go off

module Selection = struct
  type (+'a, +'k) t = {
    nodes : node list;
    len : int;
    dec : 'a dec;
    dirs : directive list;
  }

  let pure x = { nodes = []; len = 0; dec = (fun _ _ _ _ _ -> x); dirs = [] }

  let map f s =
    { s with dec = (fun env rp obj rs off -> f (s.dec env rp obj rs off)) }

  let both a b =
    {
      nodes = a.nodes @ b.nodes;
      len = a.len + b.len;
      dirs = a.dirs @ b.dirs;
      dec =
        (fun env rp obj rs off ->
          let x = a.dec env rp obj rs off in
          (x, b.dec env rp obj rs (off + a.len)));
    }

  let ( let+ ) s f = map f s
  let ( and+ ) = both

  let list l =
    {
      nodes = List.concat_map (fun s -> s.nodes) l;
      len = List.fold_left (fun n s -> n + s.len) 0 l;
      dirs = List.concat_map (fun s -> s.dirs) l;
      dec =
        (fun env rp obj rs off ->
          let _, l =
            List.fold_left
              (fun (off, acc) s ->
                (off + s.len, s.dec env rp obj rs off :: acc))
              (off, []) l
          in
          List.rev l);
    }

  let key = function Key (k, _) -> k | Frag _ -> assert false
  let children = function Key (_, c) -> c | Frag _ -> assert false
  let fragment = function Frag c -> c | Key _ -> assert false

  let catch s =
    {
      s with
      dec =
        (fun env rp obj rs off ->
          try Ok (s.dec env rp obj rs off)
          with Fail e ->
            let path = List.rev rp in
            Array.iteri
              (fun i (err : G.error) ->
                if not env.used.(i) then
                  match strip_prefix path err.path with
                  | Some tail when res_owns rs off s.len tail ->
                      env.used.(i) <- true
                  | _ -> ())
              env.errors;
            Error e);
    }

  let fail rp message = raise (Fail (`Decode (List.rev rp, message)))

  let member rp (obj : obj) k =
    match obj with
    | List mems -> (
        match List.find_opt (fun ((n, _), _) -> n = k) mems with
        | Some (_, v) -> v
        | None -> fail rp ("no member " ^ k))
    | Table t -> (
        match Hashtbl.find_opt t k with
        | Some v -> v
        | None -> fail rp ("no member " ^ k))

  let read_typename rp obj k =
    let rp = G.Field k :: rp in
    match member rp obj k with
    | String (s, _) -> s
    | _ -> fail rp "__typename: not a string"

  let required s =
    {
      s with
      dec =
        (fun env rp obj rs off ->
          match s.dec env rp obj rs off with
          | Some v -> v
          | None -> (
              match s.nodes with
              | [ Fld _ ] ->
                  raise (Fail (`Null (List.rev (G.Field (key rs.(off)) :: rp))))
              | [ Typename; Cond (tname, possible, _) ] ->
                  let actual = read_typename rp obj (key rs.(off)) in
                  if List.mem actual possible then
                    raise (Fail (`Null (List.rev rp)))
                  else
                    (* A type condition that does not hold: nothing is null. *)
                    fail rp (Printf.sprintf "%s is not a %s" actual tname)
              | _ -> raise (Fail (`Null (List.rev rp)))));
    }

  let typename =
    {
      nodes = [ Typename ];
      len = 1;
      dec = (fun _ rp obj rs off -> read_typename rp obj (key rs.(off)));
      dirs = [];
    }
end

(* A [null] at [rpath]: fails with the errors at or under it, if any. *)
let null env rpath =
  let path = List.rev rpath in
  let owned = ref [] in
  Array.iteri
    (fun i (e : G.error) ->
      if is_prefix path e.path then (
        env.used.(i) <- true;
        owned := e :: !owned))
    env.errors;
  match !owned with [] -> () | l -> raise (Fail (`Field (path, List.rev l)))

module Field = struct
  type ('a, 'b) typ = {
    wrap : string -> string;
    dec :
      (env -> G.path_item list -> Jsont.json -> 'a) ->
      env ->
      G.path_item list ->
      Jsont.json ->
      'b;
  }

  let named =
    {
      wrap = Fun.id;
      dec =
        (fun f env rp j ->
          match j with
          | Null _ ->
              null env rp;
              None
          | _ -> Some (f env rp j));
    }

  let non_null t =
    {
      wrap = (fun s -> t.wrap s ^ "!");
      dec =
        (fun f env rp j ->
          match t.dec f env rp j with
          | Some v -> v
          | None -> raise (Fail (`Null (List.rev rp))));
    }

  let list t =
    {
      wrap = (fun s -> "[" ^ t.wrap s ^ "]");
      dec =
        (fun f env rp j ->
          match j with
          | Null _ ->
              null env rp;
              None
          | Array (l, _) ->
              Some (List.mapi (fun i x -> t.dec f env (G.Index i :: rp) x) l)
          | _ -> Selection.fail rp "not a list");
    }

  type arg = field_arg = {
    name : string;
    typ : string;
    value : Jsont.json option;
  }

  let opt name typ codec v =
    let value =
      Option.map
        (fun v ->
          match first_use (fun () -> Jsont.Json.encode' codec v) with
          | Ok j -> j
          | Error e ->
              invalid_arg (Printf.sprintf "argument %s: %s" name (json_error e)))
        v
    in
    { name; typ; value }

  let arg name typ codec v = opt name typ codec (Some v)

  let present (l : arg list) =
    List.filter_map
      (fun (a : arg) ->
        Option.map
          (fun a_value -> { a_name = a.name; a_type = a.typ; a_value })
          a.value)
      l

  let field ?(args = []) ?(dirs = []) name tname ty sub dec : (_, _) Selection.t
      =
    let f : fld = { name; args; tname; wrap = ty.wrap; sub } in
    {
      nodes = [ Fld f ];
      len = 1;
      dirs;
      dec =
        (fun env rp obj rs off ->
          let k = Selection.key rs.(off) in
          let rp = G.Field k :: rp in
          ty.dec
            (dec (Selection.children rs.(off)))
            env rp
            (Selection.member rp obj k));
    }

  let scalar ?args name tname ty codec =
    field ?args name tname ty None (fun _ _ rp j ->
        match first_use (fun () -> Jsont.Json.decode' codec j) with
        | Ok v -> v
        | Error e -> Selection.fail rp (json_error e))

  let obj ?args name tname ty (sel : (_, _) Selection.t) =
    field ?args ~dirs:sel.dirs name tname ty (Some sel.nodes)
      (fun rs env rp j ->
        match j with
        | Object (obj, _) -> sel.dec env rp (of_object obj) rs 0
        | _ -> Selection.fail rp "not an object")

  let directive name args (sel : (_, _) Selection.t) : (_, _) Selection.t =
    { sel with dirs = { d_name = name; d_args = present args } :: sel.dirs }

  let on tname possible (sel : (_, _) Selection.t) : (_, _) Selection.t =
    {
      nodes = [ Typename; Cond (tname, possible, sel.nodes) ];
      len = 2;
      dirs = sel.dirs;
      dec =
        (fun env rp obj rs off ->
          if
            List.mem
              (Selection.read_typename rp obj (Selection.key rs.(off)))
              possible
          then Some (sel.dec env rp obj (Selection.fragment rs.(off + 1)) 0)
          else None);
    }

  type ('a, 'k) case = {
    tname : string;
    possible : string list;
    nodes : node list;
    cdec : 'a dec;
    cdirs : directive list;
  }

  let case tname possible (sel : (_, _) Selection.t) =
    { tname; possible; nodes = sel.nodes; cdec = sel.dec; cdirs = sel.dirs }

  let cases l ~other : (_, _) Selection.t =
    let l = List.filter_map Fun.id l in
    {
      nodes =
        Typename :: List.map (fun c -> Cond (c.tname, c.possible, c.nodes)) l;
      len = 1 + List.length l;
      dirs = List.concat_map (fun c -> c.cdirs) l;
      dec =
        (fun env rp obj rs off ->
          let t = Selection.read_typename rp obj (Selection.key rs.(off)) in
          let rec find i = function
            | [] -> other t
            | c :: _ when List.mem t c.possible ->
                c.cdec env rp obj (Selection.fragment rs.(off + 1 + i)) 0
            | _ :: l -> find (i + 1) l
          in
          find 0 l);
    }
end

module Scalar = struct
  let fail fmt =
    Printf.ksprintf (fun e -> Jsont.Error.msg Jsont.Meta.none e) fmt

  (* A number as written: the shortest form that reads back the same. *)
  let number_text f =
    let short = Printf.sprintf "%.15g" f in
    if float_of_string_opt short = Some f then short
    else Printf.sprintf "%.17g" f

  (* A decimal integer, with an optional sign: no other syntax (hex,
     underscores), unlike Int64.of_string. *)
  let of_decimal s =
    let n = String.length s in
    let start = if n > 0 && (s.[0] = '-' || s.[0] = '+') then 1 else 0 in
    let rec digits i =
      i >= n || match s.[i] with '0' .. '9' -> digits (i + 1) | _ -> false
    in
    if n > start && digits start then
      Int64.of_string_opt (if s.[0] = '+' then String.sub s 1 (n - 1) else s)
    else None

  (* Integral only; beyond 2^53, jsont's float is not exact: its value. *)
  let of_number f =
    if
      Float.is_integer f
      && f >= -9.223372036854775808e18
      && f < 9.223372036854775808e18
    then Some (Int64.of_float f)
    else None

  let integer ~kind ~enc =
    Jsont.any ~kind
      ~dec_number:
        (Jsont.map ~kind
           ~dec:(fun f ->
             match of_number f with
             | Some v -> v
             | None -> fail "%s is not %s" (number_text f) kind)
           Jsont.number)
      ~dec_string:
        (Jsont.map ~kind
           ~dec:(fun s ->
             match of_decimal s with
             | Some v -> v
             | None -> fail "%S is not %s" s kind)
           Jsont.string)
      ~enc:(fun _ -> enc)
      ()

  let int = integer ~kind:"Int" ~enc:Jsont.int64
  let big_int = integer ~kind:"BigInt" ~enc:Jsont.int64_as_string

  let small_int =
    Jsont.map ~kind:"Int"
      ~dec:(fun v ->
        if Int64.compare v (Int64.of_int min_int) < 0 then
          fail "%Ld is below the smallest int (%d)" v min_int
        else if Int64.compare v (Int64.of_int max_int) > 0 then
          fail "%Ld is beyond the largest int (%d)" v max_int
        else Int64.to_int v)
      ~enc:Int64.of_int int

  let one_line s =
    String.concat " "
      (List.filter (( <> ) "")
         (String.split_on_char ' '
            (String.map (function '\n' -> ' ' | c -> c) s)))

  (* Without an offset, UTC. *)
  let date_time_of_string s =
    match
      ( Ptime.of_rfc3339 ~strict:false s,
        lazy (Ptime.of_rfc3339 ~strict:false (s ^ "Z")) )
    with
    | Ok (t, _, _), _ | Error _, (lazy (Ok (t, _, _))) -> Ok t
    | Error (`RFC3339 (_, e)), _ ->
        Error
          (Printf.sprintf "%S is not a date-time: %s" s
             (one_line (Format.asprintf "%a" Ptime.pp_rfc3339_error e)))

  (* The fractional digits needed, at most 9. *)
  let frac_digits t =
    let _, ps = Ptime.Span.to_d_ps (Ptime.frac_s t) in
    let ns = Int64.to_int (Int64.div ps 1000L) in
    if ns = 0 then 0
    else
      let rec strip n d = if n mod 10 = 0 then strip (n / 10) (d - 1) else d in
      strip ns 9

  let date_time_to_string t =
    Ptime.to_rfc3339 ~tz_offset_s:0 ~frac_s:(frac_digits t) t

  let digits s i n =
    let rec go k acc =
      if k = n then Some acc
      else
        match s.[i + k] with
        | '0' .. '9' as c -> go (k + 1) ((acc * 10) + Char.code c - 48)
        | _ -> None
    in
    go 0 0

  let date_of_string s =
    let parsed =
      if String.length s <> 10 || s.[4] <> '-' || s.[7] <> '-' then None
      else
        match (digits s 0 4, digits s 5 2, digits s 8 2) with
        | Some y, Some m, Some d when Ptime.of_date (y, m, d) <> None ->
            Some (y, m, d)
        | _ -> None
    in
    match parsed with
    | Some d -> Ok d
    | None -> Error (Printf.sprintf "%S is not a date (YYYY-MM-DD)" s)

  let date_to_string (y, m, d) = Printf.sprintf "%04d-%02d-%02d" y m d

  (* A string codec; other kinds of values fail with the expected kind. *)
  let of_string ~kind ~enc of_string =
    let t =
      Jsont.map ~kind
        ~dec:(fun s ->
          match of_string s with Ok v -> v | Error e -> fail "%s" e)
        ~enc Jsont.string
    in
    Jsont.any ~kind ~dec_string:t ~enc:(fun _ -> t) ()

  let date_time =
    of_string ~kind:"DateTime" ~enc:date_time_to_string date_time_of_string

  let date = of_string ~kind:"Date" ~enc:date_to_string date_of_string
end

module Id = struct
  type 'k t = string

  let of_string s = s
  let to_string s = s
  let jsont = Jsont.string
  let equal = String.equal
  let compare = String.compare
  let pp = Format.pp_print_string
end

module Connection = struct
  type page_info = { has_next_page : bool; end_cursor : string option }

  (* [[T]] whatever the schema says ([[T!]!] would print the same): the
     type only tells the [nodes] fields of one object apart, which are
     all of the same type. *)
  let nodes_typ : ('a, 'a list) Field.typ =
    {
      wrap = (fun s -> "[" ^ s ^ "]");
      dec =
        (fun f env rp j ->
          match j with
          | Null _ ->
              null env rp;
              []
          | Array (l, _) ->
              List.concat
                (List.mapi
                   (fun i x ->
                     let rp = G.Index i :: rp in
                     match x with
                     | Jsont.Null _ ->
                         null env rp;
                         []
                     | _ -> [ f env rp x ])
                   l)
          | _ -> Selection.fail rp "not a list");
    }

  let nodes sel = Field.obj "nodes" "Node" nodes_typ sel

  let page_info =
    let open Selection in
    Field.obj "pageInfo" "PageInfo"
      Field.(non_null named)
      (let+ has_next_page =
         Field.scalar "hasNextPage" "Boolean" Field.(non_null named) Jsont.bool
       and+ end_cursor =
         Field.scalar "endCursor" "String" Field.named Jsont.string
       in
       { has_next_page; end_cursor })

  let page sel = Selection.both (nodes sel) page_info
  let last_page = { has_next_page = false; end_cursor = None }

  let or_empty s =
    Selection.map (function Some p -> p | None -> ([], last_page)) s

  let page_info_jsont =
    Jsont.Object.map ~kind:"pageInfo" (fun has_next_page end_cursor ->
        { has_next_page; end_cursor = Option.join end_cursor })
    |> Jsont.Object.mem "hasNextPage" Jsont.bool ~dec_absent:false
         ~enc:(fun p -> p.has_next_page)
    |> Jsont.Object.opt_mem "endCursor" (Jsont.option Jsont.string)
         ~enc:(fun p -> Some p.end_cursor)
    |> Jsont.Object.skip_unknown |> Jsont.Object.finish

  let jsont node =
    Jsont.Object.map ~kind:"connection" (fun nodes page_info ->
        (List.filter_map Fun.id nodes, page_info))
    |> Jsont.Object.mem "nodes"
         (G.list (Jsont.option node))
         ~dec_absent:[]
         ~enc:(fun (n, _) -> List.map Option.some n)
    |> Jsont.Object.mem "pageInfo" page_info_jsont
         ~dec_absent:{ has_next_page = false; end_cursor = None }
         ~enc:snd
    |> Jsont.Object.skip_unknown |> Jsont.Object.finish
end

module Input = struct
  type 'k t = (string * Jsont.json) list
  type field = (string * Jsont.json) option

  let field name codec v =
    match first_use (fun () -> Jsont.Json.encode' codec v) with
    | Ok j -> Some (name, j)
    | Error e ->
        invalid_arg (Printf.sprintf "input field %s: %s" name (json_error e))

  let opt name codec = function None -> None | Some v -> field name codec v

  let make l =
    let fields = List.filter_map Fun.id l in
    let seen = Hashtbl.create (List.length fields) in
    List.fold_left
      (fun acc ((n, _) as kv) ->
        if Hashtbl.mem seen n then acc
        else (
          Hashtbl.add seen n ();
          kv :: acc))
      [] (List.rev fields)

  let clear name t =
    List.filter (fun (n, _) -> n <> name) t @ [ (name, Jsont.Json.null ()) ]

  let to_json t =
    Jsont.Json.object'
      (List.map (fun (n, v) -> Jsont.Json.mem (Jsont.Json.name n) v) t)

  let jsont = Jsont.map ~kind:"input object" ~enc:to_json Jsont.json
end

module Filter = struct
  type ('a, 'ops, 'k) column = {
    name : string;
    codec : 'a Jsont.t;
    list : 'a list Jsont.t option;
  }

  type 'k condition = Input.field
  type ordered = [ `Eq | `Neq | `Gt | `Geq | `Lt | `Leq | `In | `Notin ]
  type text = [ ordered | `Like | `Notlike | `Ilike ]
  type array = [ `Has | `Hasall | `Hasany | `Nothas | `Isempty ]

  let column ?list name codec = { name; codec; list }
  let list c = match c.list with Some l -> l | None -> Jsont.list c.codec

  let base64 s =
    let a =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    in
    let n = String.length s in
    let b = Buffer.create ((n + 2) / 3 * 4) in
    let byte i = if i < n then Char.code s.[i] else 0 in
    let rec go i =
      if i < n then (
        let x = (byte i lsl 16) lor (byte (i + 1) lsl 8) lor byte (i + 2) in
        for k = 0 to 3 do
          Buffer.add_char b
            (if i + k - 1 < n then a.[(x lsr (18 - (6 * k))) land 63] else '=')
        done;
        go (i + 3))
    in
    go 0;
    Buffer.contents b

  let bytes =
    Jsont.map ~kind:"bytes"
      ~enc:(fun l ->
        let b = Bytes.create (List.length l) in
        List.iteri
          (fun i v ->
            if v < 0 || v > 255 then invalid_arg "Filter.bytes: not a byte"
            else Bytes.set b i (Char.chr v))
          l;
        base64 (Bytes.unsafe_to_string b))
      Jsont.string

  let make l = Input.make l
  let cmp suffix c v = Input.field (c.name ^ suffix) c.codec v
  let eq c v = Input.field c.name c.codec v
  let neq c v = cmp "_neq" c v
  let gt c v = cmp "_gt" c v
  let geq c v = cmp "_geq" c v
  let lt c v = cmp "_lt" c v
  let leq c v = cmp "_leq" c v
  let in_ c l = Input.field (c.name ^ "_in") (list c) l
  let notin c l = Input.field (c.name ^ "_notin") (list c) l
  let like c v = cmp "_like" c v
  let notlike c v = cmp "_notlike" c v
  let ilike c v = cmp "_ilike" c v
  let has c v = cmp "_has" c v
  let nothas c v = cmp "_nothas" c v
  let hasall c l = Input.field (c.name ^ "_hasall") (list c) l
  let hasany c l = Input.field (c.name ^ "_hasany") (list c) l
  let isempty c b = Input.field (c.name ^ "_isempty") Jsont.bool b

  let group name l =
    Input.field name (Jsont.list Input.jsont) (List.map Input.make l)

  let and_ l = group "AND" l
  let or_ l = group "OR" l
end

module Order = struct
  type 'k column = string
  type 'k t = string

  let column name = name
  let asc c = c ^ "_ASC"
  let desc c = c ^ "_DESC"
  let to_string t = t
  let jsont = Jsont.string
end

(* Resolution: merging, aliases, and the blocks to print. *)

type group = {
  gid : int;
  gname : string;
  gargs : arg list;
  gtyp : string;
  leaf : bool;
  conds : string list;  (** The type conditions it is under, innermost first. *)
  mutable key : string;
  mutable occs : (node list * res array ref) list;  (** Reversed. *)
  mutable block : block option;  (** The merged sub-selection. *)
  mutable vars : string list option;  (** Assigned when printed. *)
}

and block = {
  mutable items : item list;  (** Reversed. *)
  mutable has_typename : bool;
  gids : (int, unit) Hashtbl.t;
  conds_map : (string, block) Hashtbl.t;
}

and item = I_group of group | I_typename | I_cond of string * block

type skeleton =
  | S_field of group * res array ref
  | S_typename
  | S_cond of skeleton array

let same_args a b =
  List.length a = List.length b
  && List.for_all2
       (fun x y ->
         x.a_name = y.a_name && x.a_type = y.a_type
         && Jsont.Json.equal x.a_value y.a_value)
       a b

let new_block () =
  {
    items = [];
    has_typename = false;
    gids = Hashtbl.create 4;
    conds_map = Hashtbl.create 2;
  }

(* [members]: in a batch, the query that each node of [nodes] belongs to.
   Fields merge only within one query, so that each query's root fields
   have response keys of their own. *)
let rec resolve ~merge ?members nodes =
  let groups = ref [] and n = ref 0 in
  let by_name = Hashtbl.create 17 in
  (* Leaves merge across type conditions (they are the same field), and
     fields with a sub-selection only under the same ones: elsewhere, they
     get their own response key rather than the sub-selections of the
     others. *)
  let group member conds (f : fld) =
    let args = Field.present f.args and typ = f.wrap f.tname in
    let leaf = f.sub = None in
    let key = (member, f.name) in
    match
      if merge then
        match Hashtbl.find_opt by_name key with
        | None -> None
        | Some candidates ->
            List.find_opt
              (fun g ->
                g.gtyp = typ && g.leaf = leaf && same_args g.gargs args
                && (leaf || g.conds = conds))
              candidates
      else None
    with
    | Some g -> g
    | None ->
        incr n;
        let g =
          {
            gid = !n;
            gname = f.name;
            gargs = args;
            gtyp = typ;
            leaf;
            conds;
            key = f.name;
            occs = [];
            block = None;
            vars = None;
          }
        in
        groups := g :: !groups;
        if merge then
          Hashtbl.replace by_name key
            (g :: Option.value ~default:[] (Hashtbl.find_opt by_name key));
        g
  in
  let add block item =
    match item with
    | I_group g ->
        if not (Hashtbl.mem block.gids g.gid) then (
          Hashtbl.add block.gids g.gid ();
          block.items <- item :: block.items)
    | I_typename ->
        if not block.has_typename then (
          block.has_typename <- true;
          block.items <- item :: block.items)
    | I_cond _ -> block.items <- item :: block.items
  in
  let cond block t =
    match Hashtbl.find_opt block.conds_map t with
    | Some b -> b
    | None ->
        let b = new_block () in
        Hashtbl.add block.conds_map t b;
        block.items <- I_cond (t, b) :: block.items;
        b
  in
  let rec walk ?members conds block nodes =
    let member i = match members with Some a -> a.(i) | None -> 0 in
    Array.of_list
      (List.mapi
         (fun i -> function
           | Fld f ->
               let g = group (member i) conds f in
               let r = ref [||] in
               g.occs <- (Option.value f.sub ~default:[], r) :: g.occs;
               add block (I_group g);
               S_field (g, r)
           | Typename ->
               add block I_typename;
               S_typename
           | Cond (t, _, nodes) ->
               let members =
                 Option.map
                   (fun a -> Array.make (List.length nodes) a.(i))
                   members
               in
               S_cond (walk ?members (t :: conds) (cond block t) nodes))
         nodes)
  in
  let top = new_block () in
  let sk = walk ?members [] top nodes in
  let groups = List.rev !groups in
  (* Response keys: a field's name, unless several groups have it. *)
  let counts = Hashtbl.create 17 in
  List.iter
    (fun g ->
      let c = Option.value (Hashtbl.find_opt counts g.gname) ~default:0 in
      Hashtbl.replace counts g.gname (c + 1))
    groups;
  let count name = Option.value (Hashtbl.find_opt counts name) ~default:0 in
  let used = Hashtbl.create 17 in
  Hashtbl.replace used "__typename" ();
  List.iter
    (fun g -> if count g.gname = 1 then Hashtbl.replace used g.gname ())
    groups;
  let next = Hashtbl.create 17 in
  List.iter
    (fun g ->
      if count g.gname > 1 then begin
        let rec fresh i =
          let k = Printf.sprintf "%s_%d" g.gname i in
          if Hashtbl.mem used k then fresh (i + 1) else (k, i)
        in
        let k, i =
          fresh (Option.value (Hashtbl.find_opt next g.gname) ~default:1)
        in
        Hashtbl.replace used k ();
        Hashtbl.replace next g.gname (i + 1);
        g.key <- k
      end)
    groups;
  (* Sub-selections: those of a group's occurrences, resolved together. *)
  List.iter
    (fun g ->
      if not g.leaf then begin
        let occs = List.rev g.occs in
        let res, block = resolve ~merge:true (List.concat_map fst occs) in
        g.block <- Some block;
        ignore
          (List.fold_left
             (fun off (sub, r) ->
               let len = List.length sub in
               r := Array.sub res off len;
               off + len)
             0 occs)
      end)
    groups;
  let rec res = function
    | S_field (g, r) -> Key (g.key, !r)
    | S_typename -> Key ("__typename", [||])
    | S_cond a -> Frag (Array.map res a)
  in
  (Array.map res sk, top)

(* Printing. *)

(* [compact]: no newlines or indentation, and spaces only between names. *)
type printer = {
  buf : Buffer.t;
  compact : bool;
  mutable vars : (string * string * Jsont.json) list;
  var_names : (string, unit) Hashtbl.t;
}

let rec items block =
  List.filter
    (function I_cond (_, b) -> items b <> [] | I_group _ | I_typename -> true)
    (List.rev block.items)

let rec print_set p indent block =
  let b = p.buf in
  let items = match items block with [] -> [ I_typename ] | l -> l in
  if p.compact then begin
    Buffer.add_char b '{';
    List.iteri
      (fun i item ->
        (* A space between two names only: not after [}] or [)], nor
           before [...]. *)
        (match item with
        | I_cond _ -> ()
        | I_group _ | I_typename -> (
            if i > 0 then
              match Buffer.nth b (Buffer.length b - 1) with
              | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' ->
                  Buffer.add_char b ' '
              | _ -> ()));
        print_item p indent item)
      items;
    Buffer.add_char b '}'
  end
  else begin
    Buffer.add_string b "{\n";
    List.iter
      (fun item ->
        Buffer.add_string b (String.make (2 * (indent + 1)) ' ');
        print_item p (indent + 1) item;
        Buffer.add_char b '\n')
      items;
    Buffer.add_string b (String.make (2 * indent) ' ' ^ "}")
  end

and print_item p indent item =
  let b = p.buf in
  let sep = if p.compact then "" else " " in
  match item with
  | I_typename -> Buffer.add_string b "__typename"
  | I_cond (t, block) ->
      Buffer.add_string b ("..." ^ sep ^ "on " ^ t ^ sep);
      print_set p indent block
  | I_group g ->
      if g.key <> g.gname then Buffer.add_string b (g.key ^ ":" ^ sep);
      Buffer.add_string b g.gname;
      let vars =
        match g.vars with
        | Some v -> v
        | None ->
            let v = List.map (fun a -> variable p a) g.gargs in
            g.vars <- Some v;
            v
      in
      if g.gargs <> [] then begin
        Buffer.add_char b '(';
        Buffer.add_string b
          (String.concat ("," ^ sep)
             (List.map2
                (fun a v -> a.a_name ^ ":" ^ sep ^ "$" ^ v)
                g.gargs vars));
        Buffer.add_char b ')'
      end;
      Option.iter
        (fun block ->
          Buffer.add_string b sep;
          print_set p indent block)
        g.block

(* A variable for an argument: named after it, numbered from 2 if the
   name is taken. *)
and variable p a =
  let rec fresh i =
    let v = if i = 1 then a.a_name else Printf.sprintf "%s_%d" a.a_name i in
    if Hashtbl.mem p.var_names v then fresh (i + 1) else v
  in
  let v = fresh 1 in
  Hashtbl.replace p.var_names v ();
  p.vars <- (v, a.a_type, a.a_value) :: p.vars;
  v

module Request = struct
  type t = {
    query : string;
    variables : (string * Jsont.json) list;
    operation_name : string option;
  }

  let to_json r =
    let mem n v = Jsont.Json.mem (Jsont.Json.name n) v in
    Jsont.Json.object'
      ([ mem "query" (Jsont.Json.string r.query) ]
      @ (match r.variables with
        | [] -> []
        | l ->
            [
              mem "variables"
                (Jsont.Json.object' (List.map (fun (n, v) -> mem n v) l));
            ])
      @
      match r.operation_name with
      | Some o -> [ mem "operationName" (Jsont.Json.string o) ]
      | None -> [])

  (* Whether an operation of the document is a mutation. Its top-level
     definitions are read in turn: fragment definitions are skipped, with
     their selections (braces counted outside strings and comments), and
     the first word of each operation is its kind. A document that cannot
     be read this way is taken for a mutation, which is never resent. *)
  let is_mutation query =
    let n = String.length query in
    let name_char c =
      match c with
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true
      | _ -> false
    in
    let rec skip_comment i =
      if i >= n then n
      else
        match query.[i] with '\n' | '\r' -> i + 1 | _ -> skip_comment (i + 1)
    in
    let rec skip i =
      if i >= n then i
      else
        match query.[i] with
        | ' ' | '\t' | '\n' | '\r' | ',' -> skip (i + 1)
        | '#' -> skip (skip_comment (i + 1))
        | _ -> i
    in
    let word i =
      let j = ref i in
      while !j < n && name_char query.[!j] do
        incr j
      done;
      (String.sub query i (!j - i), !j)
    in
    (* The index after the selection set that starts at or after [i].
       Input object literals [{ ... }] only appear inside [( ... )], so
       braces inside parentheses do not open or close the selection set. *)
    let after_block i =
      let rec go i depth parens =
        if i >= n then None
        else
          match query.[i] with
          | '(' -> go (i + 1) depth (parens + 1)
          | ')' -> if parens = 0 then None else go (i + 1) depth (parens - 1)
          | '{' ->
              if parens > 0 then go (i + 1) depth parens
              else go (i + 1) (depth + 1) 0
          | '}' ->
              if parens > 0 then go (i + 1) depth parens
              else if depth = 0 then None
              else if depth = 1 then Some (i + 1)
              else go (i + 1) (depth - 1) 0
          | '#' -> go (skip_comment (i + 1)) depth parens
          | '"' when i + 2 < n && query.[i + 1] = '"' && query.[i + 2] = '"' ->
              let rec block j =
                if j + 2 >= n then None
                else if
                  query.[j] = '\\'
                  && j + 3 < n
                  && query.[j + 1] = '"'
                  && query.[j + 2] = '"'
                  && query.[j + 3] = '"'
                then block (j + 4)
                else if
                  query.[j] = '"' && query.[j + 1] = '"' && query.[j + 2] = '"'
                then go (j + 3) depth parens
                else block (j + 1)
              in
              block (i + 3)
          | '"' ->
              let rec str j =
                if j >= n then None
                else
                  match query.[j] with
                  | '\\' -> str (j + 2)
                  | '"' -> go (j + 1) depth parens
                  | _ -> str (j + 1)
              in
              str (i + 1)
          | _ -> go (i + 1) depth parens
      in
      go i 0 0
    in
    let rec definitions ~seen i =
      let i = skip i in
      if i >= n then not seen
      else if query.[i] = '{' then next i
      else
        match word i with
        | "mutation", _ -> true
        | ("query" | "subscription" | "fragment"), _ -> next i
        | _ -> true
    and next i =
      match after_block i with
      | Some j -> definitions ~seen:true j
      | None -> true
    in
    definitions ~seen:false 0
end

type plan = { request : Request.t; res : res array; dirs : directive list }

(* The operation's directives: each once, in the order of their first
   use; the same directive with other arguments is a mistake, which the
   server would reject. *)
let directives (l : directive list) =
  List.fold_left
    (fun acc d ->
      match List.find_opt (fun e -> e.d_name = d.d_name) acc with
      | None -> acc @ [ d ]
      | Some e when same_args e.d_args d.d_args -> acc
      | Some _ ->
          invalid_arg
            (Printf.sprintf
               "Graphql_select: @%s twice in an operation, with other arguments"
               d.d_name))
    [] l

(* The directives of an operation, as a string: two queries with the same
   can share a request, in a batch. *)
let directives_key (sel : (_, _) Selection.t) =
  directives sel.dirs
  |> List.map (fun d ->
      "@" ^ d.d_name ^ "("
      ^ String.concat ", "
          (List.map
             (fun a ->
               a.a_name ^ ":" ^ a.a_type ^ "="
               ^ Format.asprintf "%a" Jsont.pp_json a.a_value)
             d.d_args)
      ^ ")")
  |> List.sort compare |> String.concat " "

let valid_name s =
  let n = String.length s in
  n > 0
  && (match s.[0] with 'a' .. 'z' | 'A' .. 'Z' | '_' -> true | _ -> false)
  &&
  let rec go i =
    i >= n
    ||
    match s.[i] with
    | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> go (i + 1)
    | _ -> false
  in
  go 1

let plan ~mutation ?members ?(compact = false) ?operation_name
    (sel : (_, _) Selection.t) =
  Option.iter
    (fun o ->
      if not (valid_name o) then
        invalid_arg
          (Printf.sprintf "Graphql_select: invalid operation name %S" o))
    operation_name;
  let dirs = directives sel.dirs in
  let res, block = resolve ~merge:(not mutation) ?members sel.nodes in
  let p =
    {
      buf = Buffer.create 256;
      compact;
      vars = [];
      var_names = Hashtbl.create 17;
    }
  in
  print_set p 0 block;
  let body = Buffer.contents p.buf in
  let sep_ = if compact then "" else " " in
  let dir_text =
    String.concat ""
      (List.map
         (fun d ->
           (if compact then "@" else " @")
           ^ d.d_name
           ^
           match d.d_args with
           | [] -> ""
           | args ->
               "("
               ^ String.concat ("," ^ sep_)
                   (List.map
                      (fun a -> a.a_name ^ ":" ^ sep_ ^ "$" ^ variable p a)
                      args)
               ^ ")")
         dirs)
  in
  let vars = List.rev p.vars in
  let sep = if compact then "" else " " in
  let query =
    String.concat ""
      [
        (if mutation then "mutation" else "query");
        (match operation_name with Some o -> " " ^ o | None -> "");
        (match vars with
        | [] -> ""
        | l ->
            "("
            ^ String.concat ("," ^ sep)
                (List.map (fun (v, t, _) -> "$" ^ v ^ ":" ^ sep ^ t) l)
            ^ ")");
        dir_text;
        sep;
        body;
        (if compact then "" else "\n");
      ]
  in
  {
    request =
      {
        query;
        variables = List.map (fun (v, _, j) -> (v, j)) vars;
        operation_name;
      };
    res;
    dirs;
  }

let decode_plan plan (sel : (_, _) Selection.t) (reply : Jsont.json G.reply) =
  match reply.data with
  | None -> (
      match reply.errors with
      | [] -> Error (`Decode ([], "no data"))
      | l -> Error (`Rejected l))
  | Some (Object (obj, _)) -> (
      let errors = Array.of_list reply.errors in
      let env =
        {
          errors;
          used = Array.make (Array.length errors) false;
          dirs = plan.dirs;
        }
      in
      match sel.dec env [] (of_object obj) plan.res 0 with
      | v -> (
          match List.filteri (fun i _ -> not env.used.(i)) reply.errors with
          | [] -> Ok v
          | errors -> Error (`Field ([], errors)))
      | exception Fail e -> Error e)
  | Some _ -> Error (`Decode ([], "data: not an object"))

(* What a query costs, by an API's rule, counted on the document as
   printed: the fields that merge count once. *)
module Cost = struct
  type field = {
    name : string;
    type_name : string;
    args : (string * Jsont.json) list;
    leaf : bool;
  }

  type t = {
    field : field -> sub:int -> int;
    fragments : [ `Sum | `Max ];
    scale : int;
    max : int;
  }

  let sat_add a b =
    if a > 0 && b > max_int - a then max_int
    else if a < 0 && b < min_int - a then min_int
    else a + b

  let sat_mul a b =
    if a <= 0 || b <= 0 then 0 else if a > max_int / b then max_int else a * b

  let make ?(fragments = `Sum) ?(scale = 1) ~max field =
    if scale < 1 then invalid_arg "Graphql_select.Cost.make: scale < 1";
    { field; fragments; scale; max }

  (* [[Issue!]!] is [Issue]. *)
  let type_name typ =
    String.of_seq
      (Seq.filter
         (fun c -> c <> '!' && c <> '[' && c <> ']')
         (String.to_seq typ))

  let rec block_cost t block =
    let fields, conds =
      List.fold_left
        (fun (fields, conds) -> function
          | I_typename -> (fields, conds)
          | I_cond (_, b) -> (fields, block_cost t b :: conds)
          | I_group g ->
              let sub =
                match g.block with Some b -> block_cost t b | None -> 0
              in
              let f =
                {
                  name = g.gname;
                  type_name = type_name g.gtyp;
                  args = List.map (fun a -> (a.a_name, a.a_value)) g.gargs;
                  leaf = g.leaf;
                }
              in
              (sat_add fields (t.field f ~sub), conds))
        (0, []) (items block)
    in
    sat_add fields
      (match t.fragments with
      | `Sum -> List.fold_left sat_add 0 conds
      | `Max -> List.fold_left Stdlib.max 0 conds)

  let units t (sel : (_, _) Selection.t) =
    let _, block = resolve ~merge:true sel.nodes in
    block_cost t block

  let estimate t sel =
    let u = units t sel in
    if u <= 0 then 0 else ((u - 1) / t.scale) + 1

  let limit t = t.max / t.scale

  (* The page size that a field asks for, from [first] or [last]. *)
  let page (f : field) =
    List.find_map
      (fun (k, (v : Jsont.json)) ->
        match (k, v) with
        | ("first" | "last"), Number (n, _) when Float.is_finite n ->
            if n <= 0. then Some 0
            else if n >= float_of_int max_int then Some max_int
            else Some (int_of_float n)
        | _ -> None)
      f.args

  let github ?(max = 500_000) () =
    (* Nodes, as GitHub counts them against its limit of 500,000 a call:
       each connection's page size, times the pages of the connections
       around it. A lookup's [nodes(ids: ...)] counts its IDs as a page. *)
    make ~max (fun f ~sub ->
        match page f with
        | Some n -> sat_mul n (sat_add 1 sub)
        | None -> (
            match (f.name, List.assoc_opt "ids" f.args) with
            | "nodes", Some (Array (l, _)) ->
                sat_mul (List.length l) (sat_add 1 sub)
            | _ -> sub))

  let shopify ?(max = 1000) () =
    (* Shopify's requested cost of a query, as its proxy reported it on
       2026-12-11 (a mutation's root field costs 10 instead):
       an object 1 point, a scalar 0, a connection 2 and, for its nodes,
       their cost times about twice the logarithm of its page size; the
       objects of a connection's [edges] and [pageInfo] cost nothing, and
       of type conditions, the dearest counts. A lookup's [nodes(ids: ...)]
       counts 1 plus its IDs times each node's cost. *)
    make ~fragments:`Max ~max (fun f ~sub ->
        if f.leaf then 0
        else
          match page f with
          | Some n ->
              let m =
                if n <= 0 then 0
                else
                  Stdlib.max 1
                    (int_of_float
                       (Float.floor (2. *. Float.log (float_of_int n))))
              in
              sat_add 2 (sat_mul m sub)
          | None -> (
              match (f.name, List.assoc_opt "ids" f.args) with
              | "nodes", Some (Array (l, _)) ->
                  sat_add 1 (sat_mul (List.length l) (sat_add 1 sub))
              | _ ->
                  sat_add
                    (if f.name = "edges" || f.name = "pageInfo" then 0 else 1)
                    sub))

  let linear ?(max = 10_000) () =
    (* Linear's complexity, as its documentation gives it, in tenths: a
       property 0.1, an object 1, and a connection its page size, 50 by
       default, times its nodes'; [pageInfo] is not multiplied by the page
       size. *)
    make ~scale:10 ~max:(sat_mul max 10) (fun f ~sub ->
        if f.leaf then 1
        else if f.name = "pageInfo" then 0
        else if String.ends_with ~suffix:"Connection" f.type_name then
          sat_mul (Option.value (page f) ~default:50) sub
        else sat_add 10 sub)
end

module Root (M : sig
  type k

  val mutation : bool
end) =
struct
  type 'a t = ('a, M.k) Selection.t

  let request ?compact ?operation_name sel =
    (plan ~mutation:M.mutation ?compact ?operation_name sel).request

  let decode sel reply = decode_plan (plan ~mutation:M.mutation sel) sel reply

  let prepare ?compact ?operation_name sel =
    let p = plan ~mutation:M.mutation ?compact ?operation_name sel in
    (p.request, decode_plan p sel)
end

(* A batch: each query's value or failure. An error goes to the query
   whose root field its path starts with: one that the query's [null]s do
   not explain fails it, as in [decode_plan], and the others' values stand.
   Only an error that no query owns fails the whole batch. *)
let decode_batch plan (sels : (_, _) Selection.t list)
    (reply : Jsont.json G.reply) =
  match reply.data with
  | None -> (
      match reply.errors with
      | [] -> Error (`Decode ([], "no data"))
      | l -> Error (`Rejected l))
  | Some (Object (obj, _)) -> (
      let errors = Array.of_list reply.errors in
      let env =
        {
          errors;
          used = Array.make (Array.length errors) false;
          dirs = plan.dirs;
        }
      in
      let rec keys acc = function
        | Key (k, _) -> k :: acc
        | Frag a -> Array.fold_left keys acc a
      in
      let unused p =
        List.filter
          (fun i -> (not env.used.(i)) && p errors.(i))
          (List.init (Array.length errors) Fun.id)
      in
      let take l =
        List.iter (fun i -> env.used.(i) <- true) l;
        List.map (fun i -> errors.(i)) l
      in
      let obj = of_object obj in
      let _, results =
        List.fold_left
          (fun (off, acc) (s : _ Selection.t) ->
            let ks = Array.fold_left keys [] (Array.sub plan.res off s.len) in
            let owned () =
              unused (fun e ->
                  match e.path with
                  | G.Field k :: _ -> List.mem k ks
                  | _ -> false)
            in
            let r =
              match s.dec env [] obj plan.res off with
              | v -> (
                  match owned () with
                  | [] -> Ok v
                  | l -> Error (`Field ([], take l)))
              | exception Fail e ->
                  ignore (take (owned ()));
                  Error e
            in
            (off + s.len, r :: acc))
          (0, []) sels
      in
      match unused (fun _ -> true) with
      | [] -> Ok (List.rev results)
      | l -> Error (`Field ([], take l)))
  | Some _ -> Error (`Decode ([], "data: not an object"))

module Query = struct
  include Root (struct
    type k = query

    let mutation = false
  end)

  let directives_key = directives_key

  let prepare_batch ?compact ?operation_name (l : 'a t list) =
    (match List.sort_uniq compare (List.map directives_key l) with
    | [] | [ _ ] -> ()
    | _ ->
        invalid_arg
          "Graphql_select.Query.prepare_batch: the queries have other \
           directives of the operation");
    let members =
      Array.concat
        (List.mapi (fun i (s : _ Selection.t) -> Array.make s.len i) l)
    in
    let p =
      plan ~mutation:false ~members ?compact ?operation_name (Selection.list l)
    in
    (p.request, decode_batch p l)
end

module Mutation = Root (struct
  type k = mutation

  let mutation = true
end)

module Page = struct
  module String_set = Set.Make (String)

  type 'a t = { items : 'a list; next : 'a t Query.t option }

  (* The cursor of the next page: none when the page says that it is the
     last, or when it gives back a cursor that was already asked for,
     which would loop. *)
  let next_cursor seen (info : Connection.page_info) =
    match info with
    | { has_next_page = true; end_cursor = Some c }
      when not (String_set.mem c seen) ->
        Some c
    | _ -> None

  let initial_seen = function
    | Some c -> String_set.singleton c
    | None -> String_set.empty

  (* The same field as the [id] of the generated modules, so that the two
     merge when both are selected. *)
  let id () = Field.scalar "id" "ID" Field.(non_null named) Id.jsont

  (* A page whose decoder knows the operation's directives ([env.dirs]),
     which the query of the next page keeps: Shopify's [@inContext] asks
     for the prices of a country, on every page. *)
  let with_next f (s : (_, _) Selection.t) : (_, _) Selection.t =
    {
      s with
      dec = (fun env rp obj rs off -> f env.dirs (s.dec env rp obj rs off));
    }

  let keep dirs (q : (_, _) Selection.t) : (_, _) Selection.t =
    { q with dirs = dirs @ q.dirs }

  let rec field_seen ~typename ~seen conn after =
    with_next
      (fun dirs (id, (items, info)) ->
        {
          items;
          next =
            Option.map
              (fun c ->
                keep dirs
                  (node ~typename ~seen:(String_set.add c seen) conn id c))
              (next_cursor seen info);
        })
      (Selection.both (id ()) (conn after))

  (* A parent that has gone, or that is now of another type, fails the
     query: reading it as the end of the connection would drop its nodes
     without a word. *)
  and node ~typename ~seen conn id cursor =
    Selection.required
      (Field.obj "node" "Node" Field.named
         ~args:[ Field.arg "id" "ID!" Id.jsont id ]
         (Selection.required
            (Field.on typename [ typename ]
               (field_seen ~typename ~seen conn (Some cursor)))))

  let field ~typename conn after =
    field_seen ~typename ~seen:(initial_seen after) conn after

  let rec root_seen ~seen conn after =
    with_next
      (fun dirs (items, info) ->
        {
          items;
          next =
            Option.map
              (fun c ->
                keep dirs
                  (root_seen ~seen:(String_set.add c seen) conn (Some c)))
              (next_cursor seen info);
        })
      (conn after)

  let root conn after = root_seen ~seen:(initial_seen after) conn after
end

module Lookup = struct
  (* [[Node]!], each element read on its own: a node that is null with an
     error, or that does not decode, fails its own lookup only. *)
  let each : ('a, ('a option, Error.t) result list) Field.typ =
    {
      wrap = (fun s -> "[" ^ s ^ "]!");
      dec =
        (fun f env rp (j : Jsont.json) ->
          match j with
          | Array (l, _) ->
              List.mapi
                (fun i (x : Jsont.json) ->
                  let rp = G.Index i :: rp in
                  try
                    match x with
                    | Null _ ->
                        null env rp;
                        Ok None
                    | _ -> Ok (Some (f env rp x))
                  with Fail e ->
                    let path = List.rev rp in
                    Array.iteri
                      (fun j (err : G.error) ->
                        if is_prefix path err.path then env.used.(j) <- true)
                      env.errors;
                    Error e)
                l
          | Null _ ->
              null env rp;
              raise (Fail (`Null (List.rev rp)))
          | _ -> Selection.fail rp "not a list");
    }

  let nodes ~typename sel ids =
    Field.obj "nodes" "Node" each
      ~args:[ Field.arg "ids" "[ID!]!" (Jsont.list Id.jsont) ids ]
      (Selection.required (Field.on typename [ typename ] sel))
end
