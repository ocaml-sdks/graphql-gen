(* OCaml modules from a GraphQL schema, in the layout of graphql-select's
   design: [Types], with the types only; one module per object, interface,
   union, enum, input object and custom scalar, with one value per field;
   [Query] and [Mutation], the roots; and [Selection], [Id] and
   [Connection], which include graphql-select's. *)

open Introspection
module N = Openapi_gen.Normalise
module Md = Openapi_gen.Markdown_odoc

let builtin = [ "Int"; "Float"; "String"; "Boolean"; "ID" ]

(* Type names that the generated code or OCaml's predefined types use. *)
let reserved_types =
  [
    "query";
    "mutation";
    "any";
    "int";
    "float";
    "string";
    "bool";
    "unit";
    "char";
    "bytes";
    "list";
    "option";
    "array";
    "exn";
    "int32";
    "int64";
    "nativeint";
    "format";
    "format4";
    "format6";
    "lazy_t";
    "result";
    "seq";
    "ref";
    "extension_constructor";
    "floatarray";
  ]

(* Module names that the generated code uses, or that would hide a module
   of the standard library from a program that opens the library. With the
   profile's [filters], [Filter] and [Order] too ([filter_modules]): the
   library has modules of these names. *)
let filter_modules = [ "Filter"; "Order" ]

let reserved_modules =
  [
    "Types";
    "Query";
    "Mutation";
    "Selection";
    "Connection";
    "Page";
    "Lookup";
    "Id";
    "Field";
    "Input";
    "Scalar";
    "Response";
    "Error";
    "Request";
    "Graphql_select";
    "Jsont";
    "Ptime";
    "Stdlib";
    "Option";
    "List";
    "String";
    "Int";
    "Int32";
    "Int64";
    "Float";
    "Bool";
    "Fun";
    "Format";
    "Printf";
    "Array";
    "Seq";
    "Result";
    "Char";
    "Bytes";
    "Buffer";
    "Hashtbl";
    "Map";
    "Set";
    "Lazy";
    "Printexc";
    "Sys";
    "Unit";
    "Uchar";
    "Obj";
    "Gc";
    "Either";
    "Atomic";
    "Domain";
    "Effect";
    "Filename";
    "Lexing";
    "Parsing";
    "Queue";
    "Stack";
    "Random";
    "Scanf";
    "Stream";
    "Weak";
    "Complex";
    "Digest";
    "Marshal";
    "Oo";
    "Callback";
    "Ephemeron";
    "Nativeint";
    "Mutex";
    "Condition";
    "Semaphore";
    "Thread";
    "Unix";
  ]

type ctx = {
  profile : Profile.t;
  schema : schema;
  types : (string, full_type) Hashtbl.t;
  names : (string, string * string) Hashtbl.t;
      (** GraphQL name -> (type name in [Types], module name) *)
  connections : (string, string) Hashtbl.t;
      (** connection type -> its nodes' type *)
  outputs : (string, unit) Hashtbl.t;
      (** The types of fields, which responses carry. *)
}

let rec named = function Named n -> n | Non_null t | List t -> named t

let rec gql = function
  | Named n -> n
  | Non_null t -> gql t ^ "!"
  | List t -> "[" ^ gql t ^ "]"

let is_introspection n = String.length n >= 2 && String.sub n 0 2 = "__"
let uniq used base = N.uniq used base

(* ---------------------------------------------------------------------- *)
(* Names *)

let mapped ctx n = List.mem_assoc n ctx.profile.scalars

let emitted ctx (t : full_type) =
  (not (is_introspection t.name))
  && (not (List.mem t.name builtin))
  && not (t.kind = Scalar && mapped ctx t.name)

(* "pageInfo" and "nodes", the latter a list of objects: Relay's connection
   pattern, whose fields Graphql_select.Connection has. *)
let connection_node types (t : full_type) =
  if t.kind <> Object then None
  else
    let field n = List.find_opt (fun (f : field) -> f.name = n) t.fields in
    match (field "pageInfo", field "nodes") with
    | Some p, Some ({ typ; _ } : field) when named p.typ = "PageInfo" -> (
        let rec is_list = function
          | List _ -> true
          | Non_null t -> is_list t
          | Named _ -> false
        in
        let node = named typ in
        match Hashtbl.find_opt types node with
        | Some { kind = Object | Interface | Union; _ } when is_list typ ->
            Some node
        | _ -> None)
    | _ -> None

let make_ctx profile (schema : schema) =
  let types = Hashtbl.create 1024 in
  List.iter (fun (t : full_type) -> Hashtbl.replace types t.name t) schema.types;
  let outputs = Hashtbl.create 1024 in
  List.iter
    (fun (t : full_type) ->
      List.iter
        (fun (f : field) -> Hashtbl.replace outputs (named f.typ) ())
        t.fields)
    schema.types;
  let ctx =
    {
      profile;
      schema;
      types;
      names = Hashtbl.create 1024;
      connections = Hashtbl.create 64;
      outputs;
    }
  in
  let reserved =
    reserved_modules @ if profile.Profile.filters then filter_modules else []
  in
  let used_types = ref reserved_types
  and used_modules = ref (List.map String.lowercase_ascii reserved) in
  let root n m tn =
    match n with Some n -> Hashtbl.replace ctx.names n (tn, m) | None -> ()
  in
  root schema.query "Query" "query";
  root schema.mutation "Mutation" "mutation";
  List.iter
    (fun (t : full_type) ->
      if emitted ctx t && not (Hashtbl.mem ctx.names t.name) then (
        let tn = uniq !used_types (N.value_name t.name) in
        used_types := tn :: !used_types;
        let m = N.snake t.name in
        let m =
          if m = "" || (m.[0] >= '0' && m.[0] <= '9') then "m" ^ m else m
        in
        let m = String.capitalize_ascii (uniq !used_modules m) in
        used_modules := String.lowercase_ascii m :: !used_modules;
        Hashtbl.replace ctx.names t.name (tn, m);
        match connection_node types t with
        | Some n -> Hashtbl.replace ctx.connections t.name n
        | None -> ()))
    schema.types;
  ctx

let type_name ctx n = fst (Hashtbl.find ctx.names n)
let module_name ctx n = snd (Hashtbl.find ctx.names n)

let kind ctx n =
  match Hashtbl.find_opt ctx.types n with Some t -> t.kind | None -> Scalar

(* Orders: with the profile's [filters], an enum that no field returns,
   whose values are columns with [_ASC] and [_DESC] after them, each with
   both, as Cloudflare's [date_ASC] and [date_DESC]. Its columns, in
   order, or [None] if it is not one. *)
let order_columns ctx (t : full_type) =
  let split (v : enum_value) =
    let cut s = String.sub v.name 0 (String.length v.name - String.length s) in
    if String.ends_with ~suffix:"_ASC" v.name then Some (cut "_ASC", true)
    else if String.ends_with ~suffix:"_DESC" v.name then
      Some (cut "_DESC", false)
    else None
  in
  if
    not
      (ctx.profile.filters && t.kind = Enum && t.enum_values <> []
      && not (Hashtbl.mem ctx.outputs t.name))
  then None
  else
    let l = List.map split t.enum_values in
    if List.mem None l then None
    else
      let l = List.filter_map Fun.id l in
      let columns = List.sort_uniq compare (List.map fst l) in
      if
        List.for_all
          (fun c -> List.mem (c, true) l && List.mem (c, false) l)
          columns
        && List.length l = 2 * List.length columns
      then
        Some (List.filter_map (fun (c, asc) -> if asc then Some c else None) l)
      else None

let is_order ctx n =
  match Hashtbl.find_opt ctx.types n with
  | Some t -> order_columns ctx t <> None
  | None -> false

(* The phantom type of an object, interface or union, as other modules
   refer to it. *)
let phantom ctx n = "Types." ^ type_name ctx n

(* Enum values as polymorphic variants: [`OPEN], [`Date_ASC]. *)
let tags (values : enum_value list) =
  let used = ref [ "Unknown" ] in
  List.map
    (fun (v : enum_value) ->
      let base = String.capitalize_ascii v.name in
      let tag = uniq !used base in
      used := tag :: !used;
      (v, tag))
    values

(* ---------------------------------------------------------------------- *)
(* Types and codecs *)

(* The OCaml type and the codec of a field's named type, a scalar or an
   enum. [self] is the type of the field's object, for its [id]. *)
let leaf ctx ~self ~field n =
  match List.assoc_opt n ctx.profile.scalars with
  | _
    when field <> ""
         && List.mem n ctx.profile.small_scalars
         && ctx.profile.small field ->
      ("int", "Scalar.small_int")
  | Some (s : Profile.scalar) -> (s.typ, s.codec)
  | None -> (
      match n with
      | "Int" -> ("int64", "Scalar.int")
      | "Float" -> ("float", "Jsont.number")
      | "String" -> ("string", "Jsont.string")
      | "Boolean" -> ("bool", "Jsont.bool")
      | "ID" ->
          ((if field = "id" then self else "Types.any") ^ " Id.t", "Id.jsont")
      | n -> (phantom ctx n, module_name ctx n ^ ".jsont"))

(* The OCaml type and codec of an argument or input field, lists included
   (their elements' nullability left aside), and whether the codec is
   polymorphic (input objects), so that the value needs a type. *)
let rec input ctx ~small = function
  | Non_null t -> input ctx ~small t
  | List t ->
      let ty, codec, poly = input ctx ~small:false t in
      (ty ^ " list", "(Jsont.list " ^ codec ^ ")", poly)
  | Named "ID" -> ("_ Id.t", "Id.jsont", false)
  | Named n when small && List.mem n ctx.profile.small_scalars ->
      ("int", "Scalar.small_int", false)
  | Named n when kind ctx n = Input_object ->
      (phantom ctx n, "Input.jsont", true)
  | Named n when kind ctx n = Enum && is_order ctx n ->
      (phantom ctx n, "Order.jsont", false)
  | Named n ->
      let ty, codec = leaf ctx ~self:"" ~field:"" n in
      (ty, codec, false)

(* The type of a field's value, with [elem] for the named type. *)
let rec output elem = function
  | Non_null (Named _) -> elem
  | Non_null (List t) -> output elem t ^ " list"
  | Non_null (Non_null t) -> output elem (Non_null t)
  | Named _ -> elem ^ " option"
  | List t -> output elem t ^ " list option"

(* Field.typ's expression for a field's type. *)
let typ_expr t =
  let rec go = function
    | Named _ -> "named"
    | Non_null x -> "non_null " ^ paren x
    | List x -> "list " ^ paren x
  and paren = function Named _ -> "named" | x -> "(" ^ go x ^ ")" in
  match t with Named _ -> "Field.named" | t -> "Field.(" ^ go t ^ ")"

(* ---------------------------------------------------------------------- *)
(* Documentation *)

let md s = Option.bind s Md.convert

let join l =
  match List.filter (( <> ) "") l with
  | [] -> None
  | l -> Some (String.concat "\n\n" l)

(* A doc comment before an item, or an attribute after it when the text
   would not lex inside a comment. *)
let item_doc = function
  | None -> ("", "")
  | Some d when Md.comment_safe d -> (Printf.sprintf "(** %s *)\n" d, "")
  | Some d -> ("", Printf.sprintf "\n[@@ocaml.doc %S]" d)

let module_doc b = function
  | None -> ()
  | Some d when Md.comment_safe d -> Printf.bprintf b "(** %s *)\n\n" d
  | Some d -> Printf.bprintf b "[@@@ocaml.text %S]\n\n" d

let canonical_type ~library ctx (t : full_type) =
  Printf.sprintf "(** @canonical %s.%s.t *)\n"
    (String.capitalize_ascii library)
    (module_name ctx t.name)

let deprecated = function
  | None -> ""
  | Some r -> Printf.sprintf "\n[@@ocaml.deprecated %S]" r

let list_doc items =
  match
    List.filter_map
      (fun (k, d) ->
        Option.map (fun d -> Printf.sprintf "{- [%s]: %s}" k d) (md d))
      items
  with
  | [] -> ""
  | l -> "{ul\n " ^ String.concat "\n " l ^ "}"

let item b ~doc ~deprecation text =
  let before, after = item_doc doc in
  Printf.bprintf b "\n%s%s%s%s\n" before text after (deprecated deprecation)

(* ---------------------------------------------------------------------- *)
(* Fields *)

type arg = {
  a : input_value;
  label : string;
  required : bool;
  ty : string;
  codec : string;
  poly : bool;
}

let is_required (a : input_value) =
  (match a.typ with Non_null _ -> true | _ -> false) && a.default = None

let args ctx ~avoid (l : input_value list) =
  let used = ref avoid in
  List.map
    (fun (a : input_value) ->
      let label = uniq !used (N.value_name a.name) in
      used := label :: !used;
      let required = is_required a in
      let small = ctx.profile.small a.name in
      let ty, codec, poly = input ctx ~small a.typ in
      { a; label; required; ty; codec; poly })
    l

let param (x : arg) =
  if x.required then
    if x.poly then Printf.sprintf "~(%s : %s)" x.label x.ty else "~" ^ x.label
  else "?" ^ x.label

(* The argument's or input field's value, typed when its codec is
   polymorphic. *)
let value (x : arg) =
  if not x.poly then x.label
  else if x.required then x.label
  else Printf.sprintf "(%s : %s option)" x.label x.ty

let arg_item (x : arg) =
  if x.required then
    Printf.sprintf "Field.arg %S %S %s %s" x.a.name (gql x.a.typ) x.codec
      x.label
  else
    Printf.sprintf "Field.opt %S %S %s %s" x.a.name (gql x.a.typ) x.codec
      (value x)

let field_doc (f : field) (xs : arg list) =
  join
    [
      Option.value (md f.description) ~default:"";
      list_doc (List.map (fun x -> (x.label, x.a.description)) xs);
    ]

(* The type of a parameter, in a signature: [_ Id.t] gets a variable of
   its own. *)
let sig_param i (x : arg) =
  let ty =
    match String.index_opt x.ty '_' with
    | Some 0 ->
        Printf.sprintf "'id%d" i ^ String.sub x.ty 1 (String.length x.ty - 1)
    | _ -> x.ty
  in
  (if x.required then "" else "?") ^ x.label ^ ":" ^ ty ^ " -> "

(* A field, deprecated: OCaml takes [@@ocaml.deprecated] in a signature
   only, so the value gets one. *)
let deprecated_item b ~doc ~reason ~name ~ty text =
  let before, after = item_doc doc in
  let before = if before = "" then "" else before ^ "      " in
  Printf.bprintf b
    "\n\
     include (\n\
    \  struct\n\
    \    %s\n\
    \  end :\n\
    \    sig\n\
    \      %sval %s : %s%s\n\
    \      [@@ocaml.deprecated %S]\n\
    \    end)\n"
    (String.concat "\n    " (String.split_on_char '\n' text))
    before name ty after reason

(* Emits the value of the field [f], and gives its name. *)
let emit_field ctx b ~self ~used (f : field) =
  let name = uniq !used (N.value_name f.name) in
  used := name :: !used;
  let n = named f.typ in
  let sel =
    uniq (List.map (fun (a : input_value) -> N.value_name a.name) f.args) "sel"
  in
  let xs = args ctx ~avoid:[ sel ] f.args in
  let params = String.concat "" (List.map (fun x -> param x ^ " ") xs) in
  let sig_params = String.concat "" (List.mapi sig_param xs) in
  let args_expr =
    match xs with
    | [] -> ""
    | [ x ] -> Printf.sprintf " ~args:[ %s ]" (arg_item x)
    | xs ->
        Printf.sprintf "\n    ~args:\n      [\n        %s;\n      ]\n   "
          (String.concat ";\n        " (List.map arg_item xs))
  in
  let doc = field_doc f xs in
  let emit ~ty text =
    match f.deprecated with
    | None -> item b ~doc ~deprecation:None text
    | Some reason -> deprecated_item b ~doc ~reason ~name ~ty text
  in
  (match kind ctx n with
  | Object | Interface | Union ->
      let target = phantom ctx n in
      let result =
        Printf.sprintf "(%s, %s) Selection.t" (output "'a" f.typ) self
      in
      emit
        ~ty:
          (Printf.sprintf "%s('a, %s) Selection.t -> %s" sig_params target
             result)
        (Printf.sprintf
           "let %s %s(%s : ('a, %s) Selection.t) : %s =\n\
           \  Field.obj %S %S %s%s %s"
           name params sel target result f.name n (typ_expr f.typ) args_expr sel)
  | Scalar | Enum | Input_object ->
      let elem, codec = leaf ctx ~self ~field:f.name n in
      let optional = List.exists (fun x -> not x.required) xs in
      let unit = if optional then "() " else "" in
      let result =
        Printf.sprintf "(%s, %s) Selection.t" (output elem f.typ) self
      in
      emit
        ~ty:(sig_params ^ (if optional then "unit -> " else "") ^ result)
        (Printf.sprintf "let %s %s%s: %s =\n  Field.scalar %S %S %s%s %s" name
           params unit result f.name n (typ_expr f.typ) args_expr codec));
  name

(* ---------------------------------------------------------------------- *)
(* Pages *)

(* The interface that the root field [node(id: ID!)] gives, if the schema
   has that field: an object that implements it, with an [id: ID!], can be
   fetched again by its [id], and so can the next pages of its
   connections. *)
let node_interface ctx =
  match Option.bind ctx.schema.query (Hashtbl.find_opt ctx.types) with
  | None -> None
  | Some q -> (
      match List.find_opt (fun (f : field) -> f.name = "node") q.fields with
      | Some
          {
            args = [ { name = "id"; typ = Non_null (Named "ID"); _ } ];
            typ = Named i;
            deprecated = None;
            _;
          }
        when kind ctx i = Interface ->
          Some i
      | _ -> None)

(* Whether the root has [nodes(ids: [ID!]!): [I]!], with [I] the interface
   of [node]: then the objects that [node] finds have a [lookup] by IDs. *)
let nodes_field ctx =
  match
    ( Option.bind ctx.schema.query (Hashtbl.find_opt ctx.types),
      node_interface ctx )
  with
  | Some q, Some i ->
      List.exists
        (fun (f : field) ->
          f.name = "nodes" && f.deprecated = None
          && (match f.args with
            | [
             { name = "ids"; typ = Non_null (List (Non_null (Named "ID"))); _ };
            ] ->
                true
            | _ -> false)
          && f.typ = Non_null (List (Named i)))
        q.fields
  | _ -> false

let refetchable ctx (t : full_type) =
  t.kind = Object
  && (match node_interface ctx with
    | Some i -> List.mem i t.interfaces
    | None -> false)
  && List.exists
       (fun (f : field) ->
         f.name = "id" && f.typ = Non_null (Named "ID") && f.args = [])
       t.fields

(* A connection field that takes [first] and [after: String], and is not
   deprecated: a variant that calls a deprecated value would trigger the
   alert in the generated code. *)
let pageable ctx (f : field) =
  f.deprecated = None
  && (match f.typ with
    | Named n | Non_null (Named n) -> Hashtbl.mem ctx.connections n
    | _ -> false)
  && List.exists (fun (a : input_value) -> a.name = "first") f.args
  && List.exists
       (fun (a : input_value) -> a.name = "after" && a.typ = Named "String")
       f.args
  && not
       (List.exists
          (fun (a : input_value) ->
            (a.name = "before" || a.name = "last") && is_required a)
          f.args)

(* The [_paged] variant of the connection field [f], whose value is
   [plain], on an object of type [parent], or on the root of queries if
   [parent] is [None]. It takes the field's arguments but [before] and
   [last], which page backwards. *)
let emit_paged ctx b ~self ~used ~parent ~plain (f : field) =
  let name = uniq !used (N.value_name f.name ^ "_paged") in
  used := name :: !used;
  let sel =
    uniq (List.map (fun (a : input_value) -> N.value_name a.name) f.args) "sel"
  in
  let xs =
    List.filter
      (fun x -> x.a.name <> "before" && x.a.name <> "last")
      (args ctx ~avoid:[ sel ] f.args)
  in
  let after = (List.find (fun x -> x.a.name = "after") xs).label in
  let params = String.concat "" (List.map (fun x -> param x ^ " ") xs) in
  let call =
    String.concat ""
      (List.map (fun x -> (if x.required then "~" else "?") ^ x.label ^ " ") xs)
  in
  let node = phantom ctx (Hashtbl.find ctx.connections (named f.typ)) in
  let page = Printf.sprintf "%s %s(Connection.page %s)" plain call sel in
  let page =
    match f.typ with
    | Non_null _ -> page
    | _ -> Printf.sprintf "Connection.or_empty (%s)" page
  in
  let make =
    match parent with
    | Some p -> Printf.sprintf "Page.field ~typename:%S" p
    | None -> "Page.root"
  in
  let doc =
    join
      [
        Printf.sprintf
          "[%s] page by page: the page after the cursor [%s], with the query \
           that gets the next one. See {!Page}."
          plain after;
        list_doc (List.map (fun x -> (x.label, x.a.description)) xs);
      ]
  in
  item b ~doc ~deprecation:None
    (Printf.sprintf
       "let %s %s(%s : ('a, %s) Selection.t) : ('a Page.t, %s) Selection.t =\n\
       \  %s (fun %s -> %s) %s"
       name params sel node self make after page after)

(* The fields [fields] of a type, and then the [_paged] variants of its
   connection fields, so that a variant never takes the name of a field. *)
let emit_fields ctx b ~self ~used ~paged ~parent fields =
  let names = List.map (emit_field ctx b ~self ~used) fields in
  if paged then
    List.iter2
      (fun (f : field) plain ->
        if pageable ctx f then emit_paged ctx b ~self ~used ~parent ~plain f)
      fields names

(* ---------------------------------------------------------------------- *)
(* Modules *)

let header b (t : full_type) what =
  let desc = Option.value (md t.description) ~default:"" in
  module_doc b (join [ Printf.sprintf "The %s [%s]." what t.name; desc ])

let possible ctx (t : full_type) =
  List.filter
    (fun n -> Hashtbl.mem ctx.names n && kind ctx n = Object)
    t.possible_types

(* The kept interfaces, other than [t] and those that [t] implements,
   that some of [t]'s object types implement: those on which a type
   condition under [t] is valid and selects fields that [t] lacks. *)
let interfaces_of ctx (t : full_type) =
  List.filter
    (fun (i : full_type) ->
      i.kind = Interface && i.name <> t.name
      && Hashtbl.mem ctx.names i.name
      && (not (List.mem i.name t.interfaces))
      && List.exists (fun p -> List.mem p t.possible_types) i.possible_types)
    ctx.schema.types

let type_module ctx (t : full_type) =
  let b = Buffer.create 4096 in
  let what =
    match t.kind with
    | Interface -> "interface"
    | Union -> "union"
    | _ -> "object type"
  in
  header b t what;
  let conn = Hashtbl.mem ctx.connections t.name in
  let fields =
    List.filter
      (fun (f : field) ->
        not (conn && (f.name = "nodes" || f.name = "pageInfo")))
      t.fields
  in
  let possible = possible ctx t in
  if fields <> [] || possible <> [] || interfaces_of ctx t <> [] then
    Buffer.add_string b "open Graphql_select\n\n";
  Printf.bprintf b "type t = %s\n" (phantom ctx t.name);
  if conn then
    Buffer.add_string b
      "(* [nodes] and [pageInfo] are Connection's: [Connection.nodes], \
       [Connection.page_info]. *)\n";
  let used = ref [] in
  emit_fields ctx b ~self:"t" ~used ~paged:(refetchable ctx t)
    ~parent:(Some t.name) fields;
  if refetchable ctx t && nodes_field ctx then begin
    let name = uniq !used "lookup" in
    used := name :: !used;
    item b
      ~doc:
        (Some
           (Printf.sprintf
              "[%s sel ids] is [sel] on the objects of type [%s] whose IDs are \
               [ids], through the root field [nodes], with a result for each \
               ID, in order: [Ok None] for an ID that [nodes] gives [null] for \
               without an error. It is graphql-select's [Lookup.nodes]."
              name t.name))
      ~deprecation:None
      (Printf.sprintf
         "let %s (sel : ('a, t) Selection.t) (ids : t Id.t list) : (('a \
          option, Error.t) result list, Types.query) Selection.t =\n\
         \  Lookup.nodes ~typename:%S sel ids"
         name t.name)
  end;
  List.iter
    (fun p ->
      let name = uniq !used ("on_" ^ N.value_name p) in
      used := name :: !used;
      item b
        ~doc:
          (Some
             (Printf.sprintf
                "[%s sel] is [sel] on the objects of type [%s], and [None] on \
                 the others."
                name p))
        ~deprecation:None
        (Printf.sprintf
           "let %s (sel : ('a, %s) Selection.t) : ('a option, t) Selection.t = \
            Field.on %S [ %S ] sel"
           name (phantom ctx p) p p))
    possible;
  (* Type conditions on the interfaces that some of these objects
     implement, other than those that [t] implements itself, whose fields
     it has. An object here is of one of [t]'s types, so they give [Some]
     for those that implement the interface, kept or not. *)
  List.iter
    (fun (i : full_type) ->
      let name = uniq !used ("on_" ^ N.value_name i.name) in
      used := name :: !used;
      item b
        ~doc:
          (Some
             (Printf.sprintf
                "[%s sel] is [sel] on the objects that implement [%s], and \
                 [None] on the others."
                name i.name))
        ~deprecation:None
        (Printf.sprintf
           "let %s (sel : ('a, %s) Selection.t) : ('a option, t) Selection.t =\n\
           \  Field.on %S [ %s ] sel"
           name (phantom ctx i.name) i.name
           (String.concat "; "
              (List.map (Printf.sprintf "%S")
                 (List.filter
                    (fun p -> List.mem p t.possible_types)
                    i.possible_types)))))
    (interfaces_of ctx t);
  (if t.kind = Union && possible <> [] then
     let name = uniq !used "cases" in
     let labels = ref [ "other" ] in
     let members =
       List.map
         (fun p ->
           let l = uniq !labels (N.value_name p) in
           labels := l :: !labels;
           (p, l))
         possible
     in
     item b
       ~doc:
         (Some
            "[cases ~other ()] gives, for each object, the value of the case \
             of its type, or [other] of its [__typename] for the types without \
             a case, such as those added to the union since.")
       ~deprecation:None
       (Printf.sprintf
          "let %s %s ~(other : string -> 'a) () : ('a, t) Selection.t =\n\
          \  Field.cases ~other\n\
          \    [ %s ]"
          name
          (String.concat " "
             (List.map
                (fun (p, l) ->
                  Printf.sprintf "?(%s : ('a, %s) Selection.t option)" l
                    (phantom ctx p))
                members))
          (String.concat ";\n      "
             (List.map
                (fun (p, l) ->
                  Printf.sprintf "Option.map (Field.case %S [ %S ]) %s" p p l)
                members))));
  Buffer.contents b

(* A directive of the operation, such as [@inContext(country: ...)]: a
   function of the query or mutation. *)
let emit_directive ctx b ~used (d : directive) =
  let name = uniq !used (N.value_name d.name) in
  used := name :: !used;
  let q =
    uniq (List.map (fun (a : input_value) -> N.value_name a.name) d.args) "q"
  in
  let xs = args ctx ~avoid:[ q ] d.args in
  let params = String.concat "" (List.map (fun x -> param x ^ " ") xs) in
  let doc =
    join
      [
        Printf.sprintf
          "[%s q] is [q] with the directive [@%s] on its operation." name d.name;
        Option.value (md d.description) ~default:"";
        list_doc (List.map (fun x -> (x.label, x.a.description)) xs);
      ]
  in
  item b ~doc ~deprecation:None
    (Printf.sprintf "let %s %s(%s : 'a t) : 'a t =\n  Field.directive %S %s %s"
       name params q d.name
       (match xs with
       | [] -> "[]"
       | xs -> "[ " ^ String.concat "; " (List.map arg_item xs) ^ " ]")
       q)

let root_module ctx (t : full_type) ~m ~phantom:ph ~what =
  let b = Buffer.create 4096 in
  module_doc b
    (join
       [
         Printf.sprintf "The root of %s, [%s]." what t.name;
         Option.value (md t.description) ~default:"";
       ]);
  Printf.bprintf b "open Graphql_select\ninclude Graphql_select.%s\n" m;
  let used =
    ref [ "request"; "decode"; "prepare"; "directives_key"; "prepare_batch" ]
  in
  emit_fields ctx b ~self:ph ~used ~paged:(m = "Query") ~parent:None t.fields;
  List.iter
    (fun (d : directive) -> emit_directive ctx b ~used d)
    (operation_directives (String.uppercase_ascii m) ctx.schema);
  Buffer.contents b

(* An enum's or custom scalar's codec, built on first use: [Jsont.rec']
   of a [lazy] is an allocation, which js_of_ocaml's and wasm_of_ocaml's
   dead code elimination drops when the program does not use the codec,
   whereas it keeps a call to [Jsont.map], which it cannot prove free of
   effects, with the type's tables. *)
let lazy_codec name =
  Printf.sprintf
    "Jsont.rec' (lazy (Jsont.map ~kind:%S ~dec:of_string ~enc:to_string \
     Jsont.string))"
    name

let order_module ctx (t : full_type) columns =
  let b = Buffer.create 1024 in
  module_doc b
    (join
       [
         Printf.sprintf
           "The enum [%s]: [Order.asc c] and [Order.desc c] for each column \
            [c], from the library's [Order]."
           t.name;
         Option.value (md t.description) ~default:"";
       ]);
  Buffer.add_string b "open Graphql_select\n\n";
  Printf.bprintf b "type t = %s\n" (phantom ctx t.name);
  let tag = "[ `" ^ String.capitalize_ascii t.name ^ " ]" in
  let used = ref [] in
  List.iter
    (fun c ->
      let name = uniq !used (N.value_name c) in
      used := name :: !used;
      Printf.bprintf b "\nlet %s : %s Order.column = Order.column %S\n" name tag
        c)
    columns;
  Buffer.contents b

let enum_module ctx (t : full_type) =
  let b = Buffer.create 1024 in
  let ts = tags t.enum_values in
  let values =
    list_doc
      (List.map (fun ((v : enum_value), tag) -> ("`" ^ tag, v.description)) ts)
  in
  module_doc b
    (join
       [
         Printf.sprintf "The enum [%s]." t.name;
         Option.value (md t.description) ~default:"";
         values;
       ]);
  Printf.bprintf b "type t = %s\n\n" (phantom ctx t.name);
  Printf.bprintf b
    "let to_string : t -> string = function\n%s  | `Unknown s -> s\n\n"
    (String.concat ""
       (List.map
          (fun ((v : enum_value), tag) ->
            Printf.sprintf "  | `%s -> %S\n" tag v.name)
          ts));
  Printf.bprintf b
    "let of_string : string -> t = function\n%s  | s -> `Unknown s\n\n"
    (String.concat ""
       (List.map
          (fun ((v : enum_value), tag) ->
            Printf.sprintf "  | %S -> `%s\n" v.name tag)
          ts));
  Printf.bprintf b "let jsont : t Jsont.t = %s\n" (lazy_codec t.name);
  Buffer.contents b

let scalar_module ctx (t : full_type) =
  let b = Buffer.create 512 in
  header b t "scalar";
  let m = module_name ctx t.name in
  Printf.bprintf b "type t = %s = %s of string [@@unboxed]\n\n"
    (phantom ctx t.name) m;
  Printf.bprintf b "let of_string s = %s s\nlet to_string (%s s) = s\n" m m;
  Printf.bprintf b "let jsont : t Jsont.t = %s\n" (lazy_codec t.name);
  Buffer.contents b

(* Filters: an input object whose fields are columns [c], each with
   comparisons [c_<op>] of the same type ([c_in] and [c_notin] of a list
   of it), array columns, with [c_has], [c_hasall] and so on but no [c],
   and [AND] and [OR], lists of the object, which a filter needs to be one:
   Cloudflare's [ZoneFilter], [zoneTag], [zoneTag_gt] and [zoneTag_in],
   chooses the zones, and keeps its [make]. Cloudflare's [isPreview_in] is
   [bytes] (Go's [[]uint8]) for a [uint8]: a list in base64. Any other
   comparison whose type is not its column's is left out. Its columns, with their names, types, comparisons
   and the fields left out, or [None] if it is not one. *)
let comparisons =
  [
    ("neq", "Neq");
    ("gt", "Gt");
    ("geq", "Geq");
    ("lt", "Lt");
    ("leq", "Leq");
    ("in", "In");
    ("notin", "Notin");
    ("like", "Like");
    ("notlike", "Notlike");
    ("ilike", "Ilike");
  ]

let array_comparisons =
  [
    ("has", "Has");
    ("hasall", "Hasall");
    ("hasany", "Hasany");
    ("nothas", "Nothas");
    ("isempty", "Isempty");
  ]

let list_ops = [ "in"; "notin"; "hasall"; "hasany" ]

let filter_columns ctx (t : full_type) =
  let fields = t.input_fields in
  let named = function Non_null (Named n) | Named n -> Some n | _ -> None in
  let list_of = function Non_null (List x) | List x -> named x | _ -> None in
  let is_field b = List.exists (fun (g : input_value) -> g.name = b) fields in
  let split (f : input_value) =
    match String.rindex_opt f.name '_' with
    | None -> None
    | Some i -> (
        let b = String.sub f.name 0 i
        and op = String.sub f.name (i + 1) (String.length f.name - i - 1) in
        match
          (List.assoc_opt op comparisons, List.assoc_opt op array_comparisons)
        with
        | Some tag, _ when is_field b -> Some (b, op, tag)
        | _, Some tag -> Some (b, op, tag)
        | _ -> None)
  in
  let self = function
    | Non_null (List x) | List x -> named x = Some t.name
    | _ -> false
  in
  let has n = List.exists (fun (g : input_value) -> g.name = n) fields in
  if not (ctx.profile.filters && has "AND" && has "OR") then None
  else
    (* For each column, in order: its element type, and its comparisons. *)
    let ok = ref true
    and order = ref []
    and typ = Hashtbl.create 16
    and ops = Hashtbl.create 16 in
    let dropped = Hashtbl.create 4 and bytes = Hashtbl.create 4 in
    let base b = List.find_opt (fun (g : input_value) -> g.name = b) fields in
    let set_type b ty =
      if not (List.mem b !order) then order := b :: !order;
      match (Hashtbl.find_opt typ b, ty) with
      | _, None -> ok := false
      | None, Some n -> Hashtbl.replace typ b n
      | Some m, Some n -> if m <> n then ok := false
    in
    List.iter
      (fun (f : input_value) ->
        if f.name = "AND" || f.name = "OR" then (
          if not (self f.typ) then ok := false)
        else
          match split f with
          | Some (b, "isempty", tag) ->
              if not (List.mem b !order) then order := b :: !order;
              (* Cloudflare's Boolean is its scalar [bool]. *)
              (match named f.typ with
              | Some n
                when (fun (ty, _, _) -> ty = "bool")
                       (input ctx ~small:false (Named n)) ->
                  ()
              | _ -> ok := false);
              Hashtbl.add ops b tag
          | Some (b, op, tag) -> (
              let ty =
                if List.mem op list_ops then list_of f.typ else named f.typ
              in
              match base b with
              | Some g
                when List.mem op [ "in"; "notin" ]
                     && named f.typ = Some "bytes"
                     && named g.typ = Some "uint8" ->
                  Hashtbl.replace bytes b ();
                  Hashtbl.add ops b tag
              | Some g when ty <> named g.typ -> Hashtbl.add dropped b f.name
              | _ ->
                  set_type b ty;
                  Hashtbl.add ops b tag)
          | None ->
              set_type f.name (named f.typ);
              Hashtbl.add ops f.name "Eq")
      fields;
    let order = List.rev !order in
    let input_object b =
      match Hashtbl.find_opt typ b with
      | Some n -> kind ctx n = Input_object
      | None -> true
    in
    if
      (not !ok)
      || Hashtbl.length ops = List.length order
      || List.exists input_object order
    then None
    else
      Some
        (List.map
           (fun b ->
             let tags = List.rev (Hashtbl.find_all ops b) in
             let description =
               Option.bind
                 (List.find_opt (fun (g : input_value) -> g.name = b) fields)
                 (fun (g : input_value) -> g.description)
             in
             ( b,
               Hashtbl.find typ b,
               description,
               tags,
               List.rev (Hashtbl.find_all dropped b),
               Hashtbl.mem bytes b ))
           order)

let filter_module ctx (t : full_type) columns =
  let b = Buffer.create 1024 in
  header b t "input object";
  Buffer.add_string b "open Graphql_select\n\n";
  let tag = "[ `" ^ String.capitalize_ascii t.name ^ " ]" in
  Printf.bprintf b "type t = %s\n" (phantom ctx t.name);
  item b
    ~doc:
      (Some
         (Printf.sprintf
            "[make conditions] is the filter of the [conditions] on its \
             columns, such as [Filter.eq c v], from the library's [Filter]."))
    ~deprecation:None
    (Printf.sprintf "let make : %s Filter.condition list -> t = Filter.make" tag);
  let has l = List.for_all (fun x -> List.mem x l) in
  let ops_type l =
    let sorted =
      List.filter
        (fun (_, tag) -> List.mem tag l)
        ((("", "Eq") :: comparisons) @ array_comparisons)
      |> List.map snd
    in
    let ordered = [ "Eq"; "Neq"; "Gt"; "Geq"; "Lt"; "Leq"; "In"; "Notin" ] in
    let text = ordered @ [ "Like"; "Notlike"; "Ilike" ] in
    if has l text && has text l then "Filter.text"
    else if has l ordered && has ordered l then "Filter.ordered"
    else if
      has l [ "Has"; "Hasall"; "Hasany"; "Nothas"; "Isempty" ]
      && List.length l = 5
    then "Filter.array"
    else "[ " ^ String.concat " | " (List.map (fun t -> "`" ^ t) sorted) ^ " ]"
  in
  let used = ref [ "make" ] in
  List.iter
    (fun (column, typ, description, ops, dropped, bytes) ->
      let name = uniq !used (N.value_name column) in
      used := name :: !used;
      let ty, codec, _ =
        if typ = "ID" then ("Types.any Id.t", "Id.jsont", false)
        else input ctx ~small:(ctx.profile.small column) (Named typ)
      in
      let note =
        match dropped with
        | [] -> ""
        | l ->
            Printf.sprintf "The schema's %s, of another type, %s not here."
              (String.concat " and " (List.map (Printf.sprintf "[%s]") l))
              (if List.length l = 1 then "is" else "are")
      in
      item b
        ~doc:(join [ Option.value (md description) ~default:""; note ])
        ~deprecation:None
        (Printf.sprintf
           "let %s : (%s, %s, %s) Filter.column = Filter.column %s%S %s" name ty
           (ops_type ops) tag
           (if bytes then "~list:Filter.bytes " else "")
           column codec))
    columns;
  Buffer.contents b

let input_module ctx (t : full_type) =
  match filter_columns ctx t with
  | Some columns -> filter_module ctx t columns
  | None ->
      let b = Buffer.create 1024 in
      if t.one_of then
        module_doc b
          (join
             [
               Printf.sprintf
                 "The input object [%s], which takes exactly one of its fields \
                  (@oneOf): a function for each builds it."
                 t.name;
               Option.value (md t.description) ~default:"";
             ])
      else header b t "input object";
      Buffer.add_string b "open Graphql_select\n\n";
      Printf.bprintf b "type t = %s\n" (phantom ctx t.name);
      let xs = args ctx ~avoid:[] t.input_fields in
      if t.one_of then begin
        (* @oneOf: exactly one field, which is not null. A function for each
       field builds the object with it alone, rather than a make whose
       optional arguments would let one pass none or two. *)
        List.iter
          (fun (x : arg) ->
            item b
              ~doc:
                (join
                   [
                     Printf.sprintf
                       "[%s v] is the input object whose one field is [%s], \
                        set to [v]."
                       x.label x.a.name;
                     Option.value (md x.a.description) ~default:"";
                   ])
              ~deprecation:None
              (Printf.sprintf
                 "let %s (v : %s) : t = Input.make [ Input.field %S %s v ]"
                 x.label x.ty x.a.name x.codec))
          xs;
        Buffer.contents b
      end
      else
        let field (x : arg) =
          if x.required then
            Printf.sprintf "Input.field %S %s %s" x.a.name x.codec x.label
          else Printf.sprintf "Input.opt %S %s %s" x.a.name x.codec (value x)
        in
        (* The fields that may be null, with their clear_ functions. *)
        let clears =
          let used = ref [ "make" ] in
          List.filter_map
            (fun (x : arg) ->
              match x.a.typ with
              | Non_null _ -> None
              | _ ->
                  let name = uniq !used ("clear_" ^ x.label) in
                  used := name :: !used;
                  Some (x, name))
            xs
        in
        let clear_doc =
          match clears with
          | [] -> None
          | (_, name) :: _ ->
              let required =
                List.filter_map
                  (fun (x : arg) ->
                    if x.required then Some ("~" ^ x.label ^ " ") else None)
                  xs
              in
              Some
                (Printf.sprintf
                   "A field whose argument is not given is left out of the \
                    object. To send it as [null] instead, pass the object to \
                    the field's [clear_] function: [make %s() |> %s]. The two \
                    differ: a mutation that updates an object often keeps a \
                    value whose field is left out, and erases one whose field \
                    is [null]."
                   (String.concat "" required)
                   name)
        in
        let body =
          match xs with
          | [] -> "Input.make []"
          | _ ->
              Printf.sprintf "Input.make\n    [\n      %s;\n    ]"
                (String.concat ";\n      " (List.map field xs))
        in
        item b
          ~doc:
            (join
               [
                 "[make ()] is the input object with the fields given.";
                 Option.value clear_doc ~default:"";
                 list_doc (List.map (fun x -> (x.label, x.a.description)) xs);
               ])
          ~deprecation:None
          (Printf.sprintf "let make %s() : t =\n  %s"
             (String.concat "" (List.map (fun x -> param x ^ " ") xs))
             body);
        List.iter
          (fun ((x : arg), name) ->
            item b
              ~doc:
                (Some
                   (Printf.sprintf
                      "[%s t] is [t] with the field [%s] set to [null], \
                       whatever [make] gave it. This is not the same as \
                       leaving [~%s] out of [make]: see {!make}."
                      name x.a.name x.label))
              ~deprecation:None
              (Printf.sprintf "let %s (t : t) : t = Input.clear %S t" name
                 x.a.name))
          clears;
        Buffer.contents b

let types_module ~library ctx =
  let b = Buffer.create 65536 in
  module_doc b
    (Some
       "The schema's types, with no values: the phantom types of its objects, \
        interfaces and unions, its connections, enums, custom scalars and \
        input objects. The modules of the types refer to each other through \
        these, without recursive modules.");
  Buffer.add_string b
    "type query = Graphql_select.query\n\
     type mutation = Graphql_select.mutation\n\n";
  Buffer.add_string b
    "(** The type of the identifiers that the schema does not tie to a type. *)\n\
     type any\n";
  let section title p f =
    let l =
      List.filter
        (fun (t : full_type) -> Hashtbl.mem ctx.names t.name && p t)
        ctx.schema.types
    in
    let l =
      List.filter
        (fun (t : full_type) ->
          Some t.name <> ctx.schema.query && Some t.name <> ctx.schema.mutation)
        l
    in
    if l <> [] then (
      Printf.bprintf b "\n(* %s *)\n" title;
      List.iter
        (fun t ->
          Buffer.add_char b '\n';
          Buffer.add_string b (f t);
          Buffer.add_string b (canonical_type ~library ctx t))
        l)
  in
  let conn (t : full_type) = Hashtbl.mem ctx.connections t.name in
  section "Objects, interfaces and unions."
    (fun t ->
      (t.kind = Object || t.kind = Interface || t.kind = Union) && not (conn t))
    (fun t -> Printf.sprintf "type %s\n" (type_name ctx t.name));
  section "Connections." conn (fun t ->
      Printf.sprintf "type %s = (%s, [ `%s ]) Graphql_select.connection\n"
        (type_name ctx t.name)
        (type_name ctx (Hashtbl.find ctx.connections t.name))
        (String.capitalize_ascii t.name));
  section "Orders."
    (fun t -> order_columns ctx t <> None)
    (fun t ->
      Printf.sprintf "type %s = [ `%s ] Graphql_select.Order.t\n"
        (type_name ctx t.name)
        (String.capitalize_ascii t.name));
  section "Enums."
    (fun t -> t.kind = Enum && order_columns ctx t = None)
    (fun t ->
      Printf.sprintf "type %s = [ %s ]\n" (type_name ctx t.name)
        (String.concat " | "
           (List.map (fun (_, tag) -> "`" ^ tag) (tags t.enum_values)
           @ [ "`Unknown of string" ])));
  section "Custom scalars."
    (fun t -> t.kind = Scalar)
    (fun t ->
      Printf.sprintf "type %s = %s of string [@@unboxed]\n"
        (type_name ctx t.name) (module_name ctx t.name));
  section "Input objects."
    (fun t -> t.kind = Input_object)
    (fun t ->
      Printf.sprintf "type %s = [ `%s ] Graphql_select.Input.t\n"
        (type_name ctx t.name)
        (String.capitalize_ascii t.name));
  Buffer.contents b

let file m = String.uncapitalize_ascii m ^ ".ml"

(* The files of the library, by name, in a stable order. *)
let files profile ~library (schema : schema) =
  let ctx = make_ctx profile schema in
  let root n m what =
    match n with
    | None -> []
    | Some n -> (
        match Hashtbl.find_opt ctx.types n with
        | Some t ->
            [
              ( file m,
                root_module ctx t ~m
                  ~phantom:("Types." ^ String.lowercase_ascii m)
                  ~what );
            ]
        | None -> failwith ("schema: no type " ^ n))
  in
  let modules =
    List.filter_map
      (fun (t : full_type) ->
        if
          (not (emitted ctx t))
          || Some t.name = schema.query
          || Some t.name = schema.mutation
        then None
        else
          let m = module_name ctx t.name in
          let body =
            match t.kind with
            | Object | Interface | Union -> type_module ctx t
            | Enum -> (
                match order_columns ctx t with
                | Some c -> order_module ctx t c
                | None -> enum_module ctx t)
            | Scalar -> scalar_module ctx t
            | Input_object -> input_module ctx t
          in
          Some (file m, body))
      schema.types
  in
  [ ("types.ml", types_module ~library ctx) ]
  @ root schema.query "Query" "queries"
  @ root schema.mutation "Mutation" "mutations"
  @ [
      ("selection.ml", "include Graphql_select.Selection\n");
      ("id.ml", "include Graphql_select.Id\n");
    ]
  @ (if
       List.exists
         (fun (t : full_type) ->
           emitted ctx t && t.kind = Input_object
           && filter_columns ctx t <> None)
         schema.types
     then [ ("filter.ml", "include Graphql_select.Filter\n") ]
     else [])
  @ (if
       List.exists
         (fun (t : full_type) -> emitted ctx t && order_columns ctx t <> None)
         schema.types
     then [ ("order.ml", "include Graphql_select.Order\n") ]
     else [])
  @ (if Hashtbl.length ctx.connections > 0 then
       [
         ("connection.ml", "include Graphql_select.Connection\n");
         ("page.ml", "include Graphql_select.Page\n");
       ]
     else [])
  @ List.sort (fun (a, _) (b, _) -> compare a b) modules
