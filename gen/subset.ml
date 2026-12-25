(* A part of a schema: the types reachable from the root of queries and
   from the types that a keep list names, with only the fields it names
   for those. See subset.mli. *)

open Introspection

type t = (string * string list) list

let of_string s =
  String.split_on_char '\n' s
  |> List.filter_map (fun line ->
      let line =
        match String.index_opt line '#' with
        | Some i -> String.sub line 0 i
        | None -> line
      in
      match
        List.filter (( <> ) "")
          (String.split_on_char ' '
             (String.map (function '\t' | '\r' -> ' ' | c -> c) line))
      with
      | [] -> None
      | ty :: fields -> Some (ty, fields))

let of_file f = of_string (In_channel.with_open_bin f In_channel.input_all)
let rec named = function Named n -> n | Non_null t | List t -> named t

let apply (keep : t) (schema : schema) =
  let types = Hashtbl.create 1024 in
  List.iter (fun (t : full_type) -> Hashtbl.replace types t.name t) schema.types;
  (* The fields a type keeps: those listed across all of its entries, or all
     of them when none are listed. *)
  let kept (t : full_type) =
    match
      List.filter_map (fun (n, fs) -> if n = t.name then Some fs else None) keep
    with
    | [] -> t.fields
    | entries ->
        let names = List.concat entries in
        List.iter
          (fun n ->
            if not (List.exists (fun (f : field) -> f.name = n) t.fields) then
              failwith (Printf.sprintf "keep: %s has no field %s" t.name n))
          names;
        if List.exists (( = ) []) entries then t.fields
        else List.filter (fun (f : field) -> List.mem f.name names) t.fields
  in
  let seen = Hashtbl.create 1024 in
  let rec visit n =
    match Hashtbl.find_opt types n with
    | Some t when not (Hashtbl.mem seen n) ->
        let t = { t with fields = kept t } in
        Hashtbl.replace seen n t;
        List.iter
          (fun (f : field) ->
            visit (named f.typ);
            List.iter (fun (a : input_value) -> visit (named a.typ)) f.args)
          t.fields;
        List.iter (fun (a : input_value) -> visit (named a.typ)) t.input_fields
    | _ -> ()
  in
  List.iter
    (fun (n, _) ->
      if not (Hashtbl.mem types n) then
        failwith (Printf.sprintf "keep: the schema has no type %s" n))
    keep;
  Option.iter visit schema.query;
  List.iter (fun (n, _) -> visit n) keep;
  (* The arguments of the directives of the operations that are kept. *)
  let directive_args location root =
    if Option.is_some root then
      List.iter
        (fun (d : directive) ->
          List.iter (fun (a : input_value) -> visit (named a.typ)) d.args)
        (operation_directives location schema)
  in
  directive_args "QUERY" schema.query;
  directive_args "MUTATION"
    (Option.bind schema.mutation (fun m ->
         if Hashtbl.mem seen m then Some m else None));
  let types =
    List.filter_map
      (fun (t : full_type) -> Hashtbl.find_opt seen t.name)
      schema.types
  in
  let mutation =
    Option.bind schema.mutation (fun m ->
        if Hashtbl.mem seen m then Some m else None)
  in
  { schema with types; mutation }
